import AgenaCore
import Foundation
import Observation
import os

/// What all windows share: the library, trust in servers, and the list of windows itself.
@Observable
final class AppModel {
    let bookmarks: Bookmarks
    let history: History
    let identities: Identities
    /// How pages look, including the zoom.
    var style: PageStyle {
        didSet {
            guard style != oldValue else { return }
            saveStyle()
            // Laying out hidden pages again with every step would make changes slow.
            browsers.forEach { $0.releaseHiddenTabs() }
        }
    }
    @ObservationIgnored private let styleFile: URL
    @ObservationIgnored let trustStore: TrustStore
    @ObservationIgnored let fetch: PageLoad

    @ObservationIgnored let handoff: Handoff
    @ObservationIgnored private var pendingHandoff: Task<Void, Never>?

    /// Tabs that can be reopened, the latest last. A closed window leaves its tabs here as well.
    private(set) var closedTabs: [SessionSnapshot.Tab] = []

    /// The window used last, which menu commands apply to. Nil when none is open.
    private(set) var front: BrowserModel?

    /// The open windows, the one used last first.
    @ObservationIgnored private(set) var browsers: [BrowserModel] = []
    /// Windows from the last launch that aren't open yet, or the last window that was closed.
    @ObservationIgnored private var waiting: [WindowSession]
    /// Tabs that new windows start with.
    @ObservationIgnored private var newWindows: [UUID: (tab: Tab, frame: String?)] = [:]
    @ObservationIgnored private var hasReopenedWindows = false
    @ObservationIgnored private var isTerminating = false
    @ObservationIgnored private let sessionFile: JSONFile<[WindowSession]>
    /// The tab of a drag and drop that started in this app.
    @ObservationIgnored weak var draggedTab: Tab?

    /// - Parameters:
    ///   - identities: The keychain's by default. Tests leave the keychain alone.
    ///   - fetch: Replaces the network in tests.
    init(directory: URL = .applicationSupportDirectory.appending(path: "Agena"),
         identities: Identities? = nil, fetch: PageLoad? = nil) {
        let identities = identities
            ?? Identities(storage: fetch == nil ? KeychainIdentityStorage() : MemoryIdentityStorage())
        self.identities = identities
        styleFile = directory.appending(path: "style.json")
        style = (try? PageStyle(data: Data(contentsOf: styleFile))) ?? PageStyle()
        handoff = Handoff(isEnabled: fetch == nil)
        let cloud = fetch == nil ? ICloudStore() : nil
        bookmarks = Bookmarks(
            file: JSONFile(directory: directory, name: "bookmarks"),
            sync: cloud.map { BookmarkSync(cloud: $0, file: JSONFile(directory: directory, name: "bookmarks-sync")) })
        history = History(file: JSONFile(directory: directory, name: "history"))
        let trustStore = TrustStore(file: JSONFile(directory: directory, name: "trust"))
        self.trustStore = trustStore
        let lookup = identities.lookup
        self.fetch = fetch ?? { try await PageLoader(trust: trustStore, identities: lookup).load($0, progress: $1) }

        sessionFile = JSONFile(directory: directory, name: "windows")
        // Up to version 1.1.1 there was only one window.
        waiting = sessionFile.load()
            ?? JSONFile<SessionSnapshot>(directory: directory, name: "session").load()
                .map { [WindowSession(id: UUID(), session: $0)] } ?? []
    }

    // MARK: Windows

    /// The model of a window. The system remembers the identifier of each window.
    /// - Parameter isOnlyWindow: False when the system still knows of others, even if they aren't open.
    func browser(for id: UUID, isOnlyWindow: Bool = true) -> BrowserModel {
        if let browser = browsers.first(where: { $0.id == id }) { return browser }
        let browser: BrowserModel
        if let (tab, frame) = newWindows.removeValue(forKey: id) {
            browser = BrowserModel(app: self, id: id, tabs: [tab], frame: frame)
        } else {
            // A first window that the system knows nothing about continues where the user left off.
            let index = waiting.firstIndex { $0.id == id }
                ?? (browsers.isEmpty && isOnlyWindow ? waiting.firstIndex { !$0.session.tabs.isEmpty } : nil)
            let saved = index.map { waiting.remove(at: $0) }
            browser = BrowserModel(
                app: self, id: id, tabs: saved?.session.tabs.map { Tab(fetch: fetch, snapshot: $0) } ?? [],
                selected: saved?.session.selected ?? 0, frame: saved?.frame)
        }
        browsers.append(browser)
        return browser
    }

    /// Windows from the last launch that the system didn't bring back by itself. Only once.
    func windowsToReopen() -> [UUID] {
        guard !hasReopenedWindows else { return [] }
        hasReopenedWindows = true
        waiting.removeAll { $0.session.tabs.isEmpty }
        return waiting.map(\.id)
    }

    /// Forgets windows that the system no longer knows, because the user removed them.
    func forgetWaitingWindows() { waiting = [] }

    func markAsUsed(_ browser: BrowserModel) {
        guard let index = browsers.firstIndex(where: { $0 === browser }) else { return }
        if front !== browser { front = browser }
        updateHandoff()
        handoff.resume()
        guard index > 0 else { return }
        browsers.insert(browsers.remove(at: index), at: 0)
        saveSession()
    }

    /// Prepares a window that starts with a tab. The caller opens a window with the returned identifier.
    func newWindow(with tab: Tab, frame: String? = nil) -> UUID {
        let id = UUID()
        newWindows[id] = (tab, frame)
        return id
    }

    /// Prepares a window for a tab from another one. If the system refuses to open a window,
    /// the tab goes back.
    func newWindow(moving tab: Tab, from source: BrowserModel, frame: String?) -> UUID {
        let id = newWindow(with: tab, frame: frame)
        Task {
            try? await Task.sleep(for: .seconds(4))
            if newWindows.removeValue(forKey: id) != nil { source.take(tab) }
        }
        return id
    }

    func newWindow(opening url: PageURL) -> UUID {
        let tab = Tab(fetch: fetch)
        tab.open(url)
        return newWindow(with: tab)
    }

    /// Called after a window has closed. The tabs of the last one come back with the next window.
    func close(_ browser: BrowserModel) {
        guard !isTerminating, let index = browsers.firstIndex(where: { $0 === browser }) else { return }
        browsers.remove(at: index)
        if front === browser { front = browsers.first }
        browser.tabs.forEach { $0.stop() }
        if browsers.isEmpty, !browser.windowSession.session.tabs.isEmpty {
            waiting.insert(browser.windowSession, at: 0)
        } else {
            browser.tabs.forEach(rememberClosed)
        }
        saveSession()
    }

    func browser(containing tab: Tab) -> BrowserModel? {
        browsers.first { $0.tabs.contains { $0 === tab } }
    }

    private func saveStyle() {
        do {
            try FileManager.default.createDirectory(
                at: styleFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(style).write(to: styleFile, options: .atomic)
        } catch {
            Logger(subsystem: "me.viknet.Agena", category: "storage").error("Can’t save the style: \(error)")
        }
    }

    // MARK: Handoff

    private func updateHandoff() { handoff.offer(Handoff.Place(front?.selectedTab.current)) }

    /// Called for every scrolled frame, but updates twice a second at most.
    func scrollChanged() {
        guard pendingHandoff == nil else { return }
        pendingHandoff = Task {
            try? await Task.sleep(for: .milliseconds(500))
            pendingHandoff = nil
            updateHandoff()
        }
    }

    // MARK: Closed tabs

    func rememberClosed(_ tab: Tab) {
        guard tab.current != nil else { return }
        closedTabs.append(tab.snapshot)
        if closedTabs.count > 20 { closedTabs.removeFirst() }
    }

    /// - Parameter index: Nil for the tab closed last.
    func takeClosedTab(at index: Int? = nil) -> SessionSnapshot.Tab? {
        guard let index else { return closedTabs.popLast() }
        return closedTabs.indices.contains(index) ? closedTabs.remove(at: index) : nil
    }

    // MARK: Session

    func saveSession() {
        // An iPad can forget to tell about removed windows, so the list has a limit.
        updateHandoff()
        sessionFile.save(Array((browsers.map(\.windowSession) + waiting).prefix(30)))
    }

    func saveAll() {
        saveSession()
        history.flush()
    }

    /// From here on closing windows doesn't change what is saved.
    func terminate() {
        saveAll()
        isTerminating = true
    }
}
