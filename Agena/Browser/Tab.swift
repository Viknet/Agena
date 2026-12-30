import AgenaCore
import Foundation
import Observation
import UniformTypeIdentifiers

/// A downloaded file that is deleted when nothing shows it any more.
final class TemporaryFile {
    let url: URL
    private let directory: URL

    /// Moves `file` into its own folder so that it can carry a readable name.
    init(moving file: URL, name: String) throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "Agena-\(UUID().uuidString)")
        url = directory.appending(path: name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: url)
    }

    isolated deinit { try? FileManager.default.removeItem(at: directory) }
}

struct Page {
    enum Body {
        case gemtext(GemtextDocument)
        case plain(String)
        case image(Data)
        case file(TemporaryFile, size: Int)
        case failure(GeminiError)
    }

    var body: Body
    var type = MIMEType.gemtext
    var isPossiblyIncomplete = false
    /// Nil without encryption, and for errors.
    var connection: ConnectionInfo?

    /// The original text, for View Source.
    var source: String? {
        switch body {
        case .gemtext(let document): document.source
        case .plain(let text): text
        default: nil
        }
    }

    /// The beginning of the text, for the tab overview.
    var preview: String? {
        guard case .gemtext(let document) = body, type.isGopherMenu else {
            return source.map { String($0.prefix(400)) }
        }
        // The source of a menu is full of codes, and its drawings don't survive the small size.
        let lines = document.blocks.prefix(20).flatMap { block -> [String] in
            switch block {
            case .link(_, let label): [label ?? ""]
            case .menuText(let text, _): text.split(separator: "\n").map(String.init)
            default: []
            }
        }
        return lines.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " |+-=*_#~")) }
            .filter { !$0.isEmpty }.prefix(12).joined(separator: "\n")
    }

    var isFailure: Bool { if case .failure = body { true } else { false } }
}

/// One step in a tab's back/forward list.
@Observable
final class Entry: Identifiable {
    let id = UUID()
    fileprivate(set) var url: PageURL
    fileprivate(set) var title: String
    fileprivate(set) var page: Page?
    /// The query answers a sensitive prompt, so it is never shown or stored.
    fileprivate(set) var isSensitive: Bool
    /// Views read this only when they appear. Nil means the top of the page.
    @ObservationIgnored var scroll: ScrollAnchor?

    fileprivate init(url: PageURL, title: String? = nil, isSensitive: Bool = false, scroll: ScrollAnchor? = nil) {
        self.url = url
        self.title = title ?? Self.fallbackTitle(url)
        self.isSensitive = isSensitive
        self.scroll = scroll
    }

    var displayURL: PageURL { isSensitive ? url.withoutQuery : url }

    /// File name to suggest when saving.
    var fileName: String {
        let name = (url.lastComponent ?? "")
            .replacing("/", with: "-").replacing("\0", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if name.isEmpty { return url.host }
        return name.utf8.count > 200 ? String(name.suffix(50)) : name
    }

    fileprivate static func fallbackTitle(_ url: PageURL) -> String {
        url.lastComponent ?? url.host
    }
}

/// Fetches an address, reporting the bytes received so far.
typealias PageLoad = @Sendable (PageURL, @escaping @Sendable (Int) -> Void) async throws -> LoadOutcome

@Observable
final class Tab: Identifiable {
    /// A question from the server. It owns the typed answer, so a layout change keeps it.
    @Observable
    final class Prompt: Identifiable {
        let url: PageURL
        let message: String
        let isSensitive: Bool
        var answer = ""

        init(url: PageURL, message: String, isSensitive: Bool) {
            self.url = url
            self.message = message
            self.isSensitive = isSensitive
        }

        var remainingBytes: Int { url.remainingInputBytes(for: answer) }
    }

    let id = UUID()
    private(set) var entries: [Entry] = []
    private(set) var index = -1
    private(set) var isLoading = false
    /// The address being loaded, without a sensitive answer.
    private(set) var pendingURL: PageURL?
    private(set) var bytesReceived = 0
    var showsSource = false
    var prompt: Prompt?
    /// A link or redirect that leaves the page's protocol or the app, waiting for confirmation.
    var externalURL: URL?

    @ObservationIgnored private let fetch: PageLoad
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Called after the current page changed. The entry is set when it should enter the history.
    @ObservationIgnored var didChange: (Entry?) -> Void = { _ in }

    /// Pages kept in memory on each side of the current one.
    private static let cachedNeighbours = 5

    init(fetch: @escaping PageLoad) { self.fetch = fetch }

    init(fetch: @escaping PageLoad, snapshot: SessionSnapshot.Tab) {
        self.fetch = fetch
        entries = snapshot.entries.map { Entry(url: $0.url, title: $0.title, scroll: $0.scroll) }
        index = min(max(snapshot.index, 0), entries.count - 1)
    }

    var snapshot: SessionSnapshot.Tab {
        .init(entries: entries.map { .init(url: $0.displayURL, title: $0.title, scroll: $0.scroll) },
              index: index)
    }

    var current: Entry? { entries.indices.contains(index) ? entries[index] : nil }
    var title: String { current?.title ?? pendingURL?.host ?? "New Tab" }
    /// What the address field shows: the page on its way, or else the current one.
    var displayedURL: PageURL? { pendingURL ?? current?.displayURL }
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index + 1 < entries.count }

    /// The page that Back or Forward leads to.
    func neighbour(_ direction: HistoryDirection) -> Entry? {
        let position = direction == .back ? index - 1 : index + 1
        return entries.indices.contains(position) ? entries[position] : nil
    }

    /// The folder that contains the page, which not every site has something at.
    var enclosingURL: PageURL? { current?.url.parent }
    var canGoUp: Bool { enclosingURL != nil }

    // MARK: Navigation

    /// - Parameter scroll: Where to start reading. Nil means the top.
    func open(_ url: PageURL, isSensitive: Bool = false, scroll: ScrollAnchor? = nil) {
        let repeatsSecret = current.map { $0.isSensitive && $0.url == url } ?? false
        load(url, isSensitive: isSensitive || repeatsSecret, into: nil, scroll: scroll)
    }

    func follow(_ target: LinkTarget, openExternally: (URL) -> Void) {
        switch target {
        case .page(let url): open(url)
        case .external(let url):
            guard LinkTarget.isAllowedExternally(url) else { return }
            if LinkTarget.needsConfirmation(url) { externalURL = url } else { openExternally(url) }
        }
    }

    func submit(_ prompt: Prompt) {
        guard let url = try? prompt.url.answering(input: prompt.answer) else { return }
        self.prompt = nil
        open(url, isSensitive: prompt.isSensitive)
    }

    func goBack() { if canGoBack { move(to: index - 1) } }
    func goUp() { if let enclosingURL { open(enclosingURL) } }
    func goForward() { if canGoForward { move(to: index + 1) } }

    func reload() {
        guard let current else { return }
        load(current.url, isSensitive: current.isSensitive, into: current)
    }

    func stop() {
        task?.cancel()
        task = nil
        isLoading = false
        pendingURL = nil
    }

    /// Loads the current page if it isn't in memory, for example after a relaunch.
    func loadIfNeeded() {
        guard let current, current.page == nil, !isLoading else { return }
        reload()
    }

    private func move(to newIndex: Int) {
        stop()
        index = newIndex
        showsSource = false
        trimCache()
        loadIfNeeded()
        didChange(nil)
    }

    // MARK: Loading

    private func load(_ url: PageURL, isSensitive: Bool, into entry: Entry?, scroll: ScrollAnchor? = nil) {
        stop()
        isLoading = true
        pendingURL = isSensitive ? url.withoutQuery : url
        bytesReceived = 0
        task = Task { [weak self, fetch] in
            let result: Result<LoadOutcome, any Error>
            do {
                result = .success(try await fetch(url) { bytes in
                    Task { @MainActor in self?.reportProgress(bytes) }
                })
            } catch {
                result = .failure(error)
            }
            // `stop` runs on the main actor too, so this check can't race with a newer load.
            guard !Task.isCancelled, let self else {
                if case .success(.content(let content)) = result, case .file(let file, _) = content.body {
                    try? FileManager.default.removeItem(at: file)
                }
                return
            }
            switch result {
            case .success(.input(let url, let message, let isSensitive)):
                prompt = Prompt(url: url, message: message, isSensitive: isSensitive)
            case .success(.externalRedirect(let url)):
                externalURL = url
            case .success(.content(let content)):
                let keepsQuery = content.url.query != nil && content.url.query == url.query
                await show(Self.page(content), url: content.url,
                           isSensitive: isSensitive && keepsQuery, into: entry, scroll: scroll)
            case .failure(let error):
                let error = error as? GeminiError ?? .connection(error.localizedDescription)
                await show(Page(body: .failure(error)), url: url, isSensitive: isSensitive, into: entry)
            }
            if !Task.isCancelled {
                isLoading = false
                pendingURL = nil
            }
        }
    }

    private func reportProgress(_ bytes: Int) {
        if isLoading { bytesReceived = max(bytesReceived, bytes) }
    }

    private func show(_ page: Page, url: PageURL, isSensitive: Bool, into existing: Entry?,
                      scroll: ScrollAnchor? = nil) async {
        guard !Task.isCancelled else { return }
        let entry = existing ?? Entry(url: url, scroll: scroll)
        entry.url = url
        entry.isSensitive = isSensitive
        entry.page = page
        entry.title = Self.title(page, url: url)
        if existing == nil {
            entries.removeSubrange((index + 1)...)
            entries.append(entry)
            index = entries.count - 1
            showsSource = false
        }
        trimCache()
        didChange(page.isFailure || isSensitive ? nil : entry)
    }

    private func trimCache() {
        for (position, entry) in entries.enumerated()
        where abs(position - index) > Self.cachedNeighbours && entry.page != nil {
            entry.page = nil
        }
    }

    private static func title(_ page: Page, url: PageURL) -> String {
        if case .gemtext(let document) = page.body, let title = document.title { return title }
        return Entry.fallbackTitle(url)
    }

    @concurrent
    private static func decode(_ data: Data, type: MIMEType) async throws -> (String, GemtextDocument?) {
        let text = try type.decode(data)
        let document = type.isGemtext ? GemtextDocument(text) : type.isGopherMenu ? GopherMenu.document(text) : nil
        return (text, document)
    }

    private static func page(_ content: LoadedContent) async -> Page {
        let body: Page.Body
        do {
            switch content.body {
            case .text(let data):
                let (text, document) = try await decode(data, type: content.type)
                body = document.map { .gemtext($0) } ?? .plain(text)
            case .image(let data):
                body = .image(data)
            case .file(let file, let size):
                let name = Entry(url: content.url).fileName
                body = .file(try TemporaryFile(moving: file, name: name), size: size)
            }
        } catch {
            body = .failure(error as? GeminiError ?? .connection(error.localizedDescription))
        }
        return Page(body: body, type: content.type, isPossiblyIncomplete: content.isPossiblyIncomplete,
                    connection: content.connection)
    }
}
