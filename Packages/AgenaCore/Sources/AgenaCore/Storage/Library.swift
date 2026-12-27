import Foundation
import Observation

public struct Bookmark: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public let url: GeminiURL

    public init(id: UUID = UUID(), title: String, url: GeminiURL) {
        self.id = id
        self.title = title
        self.url = url
    }
}

@MainActor @Observable
public final class Bookmarks {
    public private(set) var items: [Bookmark]
    @ObservationIgnored private let file: JSONFile<[Bookmark]>

    public init(file: JSONFile<[Bookmark]>) {
        self.file = file
        items = file.load() ?? []
    }

    public func contains(_ url: GeminiURL) -> Bool { items.contains { $0.url == url } }

    public func add(title: String, url: GeminiURL) {
        guard !contains(url) else { return }
        items.append(Bookmark(title: title, url: url))
        file.save(items)
    }

    public func remove(_ url: GeminiURL) {
        items.removeAll { $0.url == url }
        file.save(items)
    }

    public func rename(_ id: Bookmark.ID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].title = title
        file.save(items)
    }
}

public struct Visit: Codable, Hashable, Identifiable, Sendable {
    public let url: GeminiURL
    public var title: String
    public var date: Date
    public var id: GeminiURL { url }
}

/// Visited pages, newest first, one entry per address.
@MainActor @Observable
public final class History {
    public private(set) var visits: [Visit]
    @ObservationIgnored private let file: JSONFile<[Visit]>
    @ObservationIgnored private let limit: Int
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    public init(file: JSONFile<[Visit]>, limit: Int = 2000) {
        self.file = file
        self.limit = limit
        visits = file.load() ?? []
    }

    public func record(_ url: GeminiURL, title: String, date: Date = .now) {
        visits.removeAll { $0.url == url }
        visits.insert(Visit(url: url, title: title, date: date), at: 0)
        if visits.count > limit { visits.removeLast(visits.count - limit) }
        scheduleSave()
    }

    public func remove(_ url: GeminiURL) {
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
        public var url: GeminiURL
        public var title: String
        public var scroll: ScrollAnchor?

        public init(url: GeminiURL, title: String, scroll: ScrollAnchor?) {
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
