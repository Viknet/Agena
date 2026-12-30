import Foundation
import Observation

public struct Bookmark: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public let url: PageURL
    /// Version 1.0 didn't store dates. `Bookmarks` fills them in.
    var added: Date?
    var changed: Date?

    init(id: UUID = UUID(), title: String, url: PageURL, added: Date? = nil, changed: Date? = nil) {
        self.id = id
        self.title = title
        self.url = url
        self.added = added
        self.changed = changed
    }

    /// The order in which they were added, the same on all devices.
    static func sorted(_ bookmarks: [Bookmark]) -> [Bookmark] {
        bookmarks.sorted {
            ($0.added ?? .distantPast, $0.url.string) < ($1.added ?? .distantPast, $1.url.string)
        }
    }
}

@MainActor @Observable
public final class Bookmarks {
    public private(set) var items: [Bookmark]
    public let sync: BookmarkSync?
    @ObservationIgnored private let file: JSONFile<[Bookmark]>

    public init(file: JSONFile<[Bookmark]>, sync: BookmarkSync? = nil) {
        self.file = file
        self.sync = sync
        // Old bookmarks get dates in the distant past that keep their order.
        items = (file.load() ?? []).enumerated().map { index, item in
            var item = item
            item.added = item.added ?? Date(timeIntervalSince1970: Double(index))
            item.changed = item.changed ?? item.added
            return item
        }
        sync?.cloud.didChange = { [weak self] in self?.merge() }
        merge()
    }

    public func contains(_ url: PageURL) -> Bool { items.contains { $0.url == url } }

    public func add(title: String, url: PageURL) {
        guard !contains(url) else { return }
        let bookmark = Bookmark(title: title, url: url, added: .now, changed: .now)
        items.append(bookmark)
        file.save(items)
        sync?.upload(bookmark)
    }

    public func remove(_ url: PageURL) {
        let removed = items.filter { $0.url == url }
        items.removeAll { $0.url == url }
        file.save(items)
        for bookmark in removed { sync?.delete(bookmark) }
    }

    public func rename(_ id: Bookmark.ID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].title = title
        items[index].changed = max(.now, (items[index].changed ?? .distantPast).addingTimeInterval(1))
        file.save(items)
        sync?.upload(items[index])
    }

    private func merge() {
        guard let merged = sync?.merge(items), merged != items else { return }
        items = merged
        file.save(items)
    }
}

public struct Visit: Codable, Hashable, Identifiable, Sendable {
    public let url: PageURL
    public var title: String
    public var date: Date
    public var id: PageURL { url }
}

/// Visited pages, newest first, one entry per address.
@MainActor @Observable
public final class History {
    public private(set) var visits: [Visit] { didSet { urls = Set(visits.map(\.url)) } }
    /// For quick lookups.
    @ObservationIgnored private var urls: Set<PageURL> = []
    @ObservationIgnored private let file: JSONFile<[Visit]>
    @ObservationIgnored private let limit: Int
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    public init(file: JSONFile<[Visit]>, limit: Int = 2000) {
        self.file = file
        self.limit = limit
        visits = file.load() ?? []
        urls = Set(visits.map(\.url))
    }

    public func contains(_ url: PageURL) -> Bool {
        // Reading the visits lets views notice changes.
        !visits.isEmpty && urls.contains(url)
    }

    public func record(_ url: PageURL, title: String, date: Date = .now) {
        visits.removeAll { $0.url == url }
        visits.insert(Visit(url: url, title: title, date: date), at: 0)
        if visits.count > limit { visits.removeLast(visits.count - limit) }
        scheduleSave()
    }

    public func remove(_ url: PageURL) {
        visits.removeAll { $0.url == url }
        flush()
    }

    public func clear() {
        visits = []
        flush()
    }

    public func matching(_ text: String) -> [Visit] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return visits }
        return visits.filter {
            $0.title.localizedStandardContains(text) || $0.url.string.localizedStandardContains(text)
        }
    }

    public func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        file.save(visits)
    }

    private func scheduleSave() {
        guard pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }
}

/// A scroll position that survives a change of width: a block and how far into it the top edge is.
public struct ScrollAnchor: Codable, Equatable, Sendable {
    public var block: Int
    /// Fraction of the block's height above the top edge.
    public var fraction: Double

    public init(block: Int, fraction: Double) {
        self.block = block
        self.fraction = fraction
    }
}

/// Open tabs, as saved between launches.
public struct SessionSnapshot: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var url: PageURL
        public var title: String
        public var scroll: ScrollAnchor?

        public init(url: PageURL, title: String, scroll: ScrollAnchor?) {
            self.url = url
            self.title = title
            self.scroll = scroll
        }
    }

    public struct Tab: Codable, Equatable, Sendable {
        public var entries: [Entry]
        public var index: Int

        public init(entries: [Entry], index: Int) {
            self.entries = entries
            self.index = index
        }
    }

    public var tabs: [Tab]
    public var selected: Int

    public init(tabs: [Tab], selected: Int) {
        self.tabs = tabs
        self.selected = selected
    }
}

/// One window and its tabs, as saved between launches.
public struct WindowSession: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var session: SessionSnapshot
    /// Where the window was on the screen. Only on the Mac.
    public var frame: String?

    public init(id: UUID, session: SessionSnapshot, frame: String? = nil) {
        self.id = id
        self.session = session
        self.frame = frame
    }
}
