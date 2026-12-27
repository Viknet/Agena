import AgenaCore
import Foundation
import Observation

/// How the open tabs are shown. A vertical sidebar would be another case here
/// and another container view; all tab actions already live in `BrowserModel`.
enum TabPresentation {
    /// A row above the page, for wide layouts.
    case strip
    /// A grid on a separate screen, for narrow layouts.
    case overview
}

/// Owns the open tabs and everything that can be done with them.
@Observable
final class BrowserModel {
    private(set) var tabs: [Tab] = []
    private(set) var selectedTab: Tab
    let bookmarks: Bookmarks
    let history: History
    let identities: Identities

    /// Text being typed in the address field. Nil when it isn't being edited.
    var addressDraft: String?
    var showsOverview = false
    var showsLibrary = false
    var showsAbout = false
    /// The page that the user is choosing a certificate for.
    var identityRequest: IdentityChooser.Request?

    /// Tabs whose pages are laid out, whether visible or not.
    private var liveIDs: Set<Tab.ID> = []
    /// The tabs used last, the selected one first.
    @ObservationIgnored private var recentTabs: [Tab] = []
    private static let recentTabLimit = 5

    @ObservationIgnored private let trustStore: TrustStore
    @ObservationIgnored private let fetch: PageLoad
    @ObservationIgnored private let sessionFile: JSONFile<SessionSnapshot>
    @ObservationIgnored private var closedTabs: [SessionSnapshot.Tab] = []

    /// - Parameters:
    ///   - identities: The keychain's by default. Tests leave the keychain alone.
    ///   - fetch: Replaces the network in tests.
    init(directory: URL = .applicationSupportDirectory.appending(path: "Agena"),
         identities: Identities? = nil, fetch: PageLoad? = nil) {
        let identities = identities
            ?? Identities(storage: fetch == nil ? KeychainIdentityStorage() : MemoryIdentityStorage())
        self.identities = identities
        let cloud = fetch == nil ? ICloudStore() : nil
        bookmarks = Bookmarks(
            file: JSONFile(directory: directory, name: "bookmarks"),
            sync: cloud.map { BookmarkSync(cloud: $0, file: JSONFile(directory: directory, name: "bookmarks-sync")) })
        history = History(file: JSONFile(directory: directory, name: "history"))
        sessionFile = JSONFile(directory: directory, name: "session")
        let trustStore = TrustStore(file: JSONFile(directory: directory, name: "trust"))
        self.trustStore = trustStore
        let lookup = identities.lookup
        let fetch = fetch ?? { try await PageLoader(trust: trustStore, identities: lookup).load($0, progress: $1) }
        self.fetch = fetch

        let session = sessionFile.load()
        let restored = session?.tabs.map { Tab(fetch: fetch, snapshot: $0) } ?? []
        let tabs = restored.isEmpty ? [Tab(fetch: fetch)] : restored
        self.tabs = tabs
        selectedTab = tabs[min(max(session?.selected ?? 0, 0), tabs.count - 1)]
        tabs.forEach(observe)
        markAsUsed(selectedTab)
        selectedTab.loadIfNeeded()
    }

    // MARK: Tabs

    var selectedIndex: Int { tabs.firstIndex { $0 === selectedTab } ?? 0 }
    var canReopenTab: Bool { !closedTabs.isEmpty }

    func select(_ tab: Tab) {
        addressDraft = nil
        markAsUsed(tab)
        selectedTab = tab
        tab.loadIfNeeded()
        saveSession()
    }

    /// Selects by position. Nine means the last tab, as in other browsers.
    func selectTab(number: Int) {
        let index = number == 9 ? tabs.count - 1 : number - 1
        if tabs.indices.contains(index) { select(tabs[index]) }
    }

    func selectNeighbour(offset: Int) {
        select(tabs[(selectedIndex + offset + tabs.count) % tabs.count])
    }

    func newTab() {
        insert(Tab(fetch: fetch), after: tabs.last, select: true)
        addressDraft = ""
    }

    func openInNewTab(_ url: PageURL, select: Bool) {
        let tab = Tab(fetch: fetch)
        insert(tab, after: selectedTab, select: select)
        tab.open(url)
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.stop()
        if tab.current != nil {
            closedTabs.append(tab.snapshot)
            if closedTabs.count > 20 { closedTabs.removeFirst() }
        }
        tabs.remove(at: index)
        recentTabs.removeAll { $0 === tab }
        liveIDs.remove(tab.id)
        if tabs.isEmpty { insert(Tab(fetch: fetch), after: nil, select: true) }
        if tab === selectedTab { select(tabs[min(index, tabs.count - 1)]) }
        saveSession()
    }

    func reopenTab() {
        guard let snapshot = closedTabs.popLast() else { return }
        insert(Tab(fetch: fetch, snapshot: snapshot), after: selectedTab, select: true)
    }

    private func insert(_ tab: Tab, after neighbour: Tab?, select: Bool) {
        observe(tab)
        let index = tabs.firstIndex { $0 === neighbour }.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: index)
        if select { self.select(tab) } else { saveSession() }
    }

    private func observe(_ tab: Tab) {
        tab.didChange = { [weak self] entry in
            if let entry { self?.history.record(entry.url, title: entry.title) }
            self?.saveSession()
        }
    }

    // MARK: Live tabs

    var liveTabs: [Tab] { tabs.filter { liveIDs.contains($0.id) } }

    private func markAsUsed(_ tab: Tab) {
        recentTabs.removeAll { $0 === tab }
        recentTabs.insert(tab, at: 0)
        recentTabs = Array(recentTabs.prefix(Self.recentTabLimit))
        prepare(tab)
    }

    /// Has the tab's page laid out before it is needed. Doesn't load anything from the network.
    func prepare(_ tab: Tab) {
        if !liveIDs.contains(tab.id) { liveIDs.insert(tab.id) }
    }

    /// Prepares the tabs on both sides and the recent ones, and lets go of all others.
    /// Works in steps with pauses, so that it doesn't get in the way of scrolling.
    func prepareTabs() async {
        let sides = [1, tabs.count - 1].map { tabs[(selectedIndex + $0) % tabs.count] }
        let wanted = sides + recentTabs
        let unwanted = liveIDs.subtracting(wanted.map(\.id))
        if !unwanted.isEmpty { liveIDs.subtract(unwanted) }
        for tab in wanted where !liveIDs.contains(tab.id) {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
            if tabs.contains(where: { $0 === tab }) { prepare(tab) }
        }
    }

    func releaseHiddenTabs() {
        if liveIDs != [selectedTab.id] { liveIDs = [selectedTab.id] }
    }

    // MARK: Addresses

    /// Opens a page in the current tab and ends address editing.
    func open(_ url: PageURL) {
        addressDraft = nil
        selectedTab.open(url)
    }

    /// Opens what the user typed. Returns false when it isn't a valid address.
    func openAddress() -> Bool {
        guard let url = try? PageURL(userInput: addressDraft ?? "") else { return false }
        open(url)
        return true
    }

    /// A `gemini://` or `gopher://` link from another app. Reuses the tab only when it is empty.
    func openFromSystem(_ url: URL) {
        guard let url = try? PageURL(url) else { return }
        showsOverview = false
        showsLibrary = false
        if selectedTab.current == nil { open(url) } else { openInNewTab(url, select: true) }
    }

    func toggleBookmark() {
        guard let entry = selectedTab.current else { return }
        if bookmarks.contains(entry.displayURL) {
            bookmarks.remove(entry.displayURL)
        } else {
            bookmarks.add(title: entry.title, url: entry.displayURL)
        }
    }

    var isBookmarked: Bool {
        selectedTab.current.map { bookmarks.contains($0.displayURL) } ?? false
    }

    struct Suggestion: Identifiable {
        let title: String
        let url: PageURL
        let isBookmark: Bool
        var id: PageURL { url }
    }

    /// Bookmarks and visited pages that match the address being typed.
    var suggestions: [Suggestion] {
        guard let text = addressDraft?.trimmingCharacters(in: .whitespaces), !text.isEmpty,
              text != selectedTab.displayedURL?.string else { return [] }
        var result = bookmarks.items
            .filter { $0.title.localizedStandardContains(text) || $0.url.string.localizedStandardContains(text) }
            .prefix(4).map { Suggestion(title: $0.title, url: $0.url, isBookmark: true) }
        let known = Set(result.map(\.url))
        result += history.matching(text).lazy.filter { !known.contains($0.url) }
            .prefix(8 - result.count).map { Suggestion(title: $0.title, url: $0.url, isBookmark: false) }
        return result
    }

    // MARK: Certificates

    func trust(_ change: CertificateChange) {
        trustStore.accept(change)
        selectedTab.reload()
    }

    /// The Gemini page that a certificate can be chosen for.
    var identityURL: GeminiURL? {
        if case .gemini(let url) = selectedTab.displayedURL { url } else { nil }
    }

    func chooseIdentity(for url: GeminiURL) {
        identityRequest = IdentityChooser.Request(url: url, tab: selectedTab)
    }

    // MARK: Session

    func saveSession() {
        // Empty tabs aren't worth restoring.
        let saved = tabs.filter { $0.current != nil }
        let selected = saved.firstIndex { $0 === selectedTab } ?? 0
        sessionFile.save(SessionSnapshot(tabs: saved.map(\.snapshot), selected: selected))
    }

    func saveAll() {
        saveSession()
        history.flush()
    }
}
