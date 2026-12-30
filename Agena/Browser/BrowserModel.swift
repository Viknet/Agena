import AgenaCore
import Foundation
import Observation
#if os(macOS)
import AppKit
#endif

/// How the open tabs are shown. A vertical sidebar would be another case here
/// and another container view; all tab actions already live in `BrowserModel`.
enum TabPresentation {
    /// A row above the page, for wide layouts.
    case strip
    /// A grid on a separate screen, for narrow layouts.
    case overview
}

/// Owns the open tabs of one window and everything that can be done with them.
@Observable
final class BrowserModel: Identifiable {
    let app: AppModel
    let id: UUID
    private(set) var tabs: [Tab] = []
    private(set) var selectedTab: Tab
    var bookmarks: Bookmarks { app.bookmarks }
    var history: History { app.history }
    var identities: Identities { app.identities }

    #if os(macOS)
    @ObservationIgnored weak var window: NSWindow?
    #endif
    /// The window's place on the screen when it isn't known otherwise.
    @ObservationIgnored private var savedFrame: String?

    /// Where a tab from another window would land if it was dropped now. The strip leaves a gap there.
    var dropIndex: Int?
    /// Counts the movements of such a tab, to tell a pause from its departure.
    @ObservationIgnored var dropUpdates = 0
    /// Where the strip is, if there is one.
    @ObservationIgnored var strip: StripPosition?
    /// Closes the window after its only tab has moved away.
    @ObservationIgnored var closeWindow: () -> Void = {}

    /// Text being typed in the address field. Nil when it isn't being edited.
    var addressDraft: String?
    var showsOverview = false
    var showsLibrary = false
    var showsAbout = false
    /// On the Mac, settings have a window of their own.
    var showsSettings = false
    /// The page that the user is choosing a certificate for.
    var identityRequest: IdentityChooser.Request?
    /// The site whose connection the user is looking at.
    var siteInfo: SiteInfoView.Request?

    /// Tabs whose pages are laid out, whether visible or not.
    private var liveIDs: Set<Tab.ID> = []
    /// The tabs used last, the selected one first.
    @ObservationIgnored private var recentTabs: [Tab] = []
    private static let recentTabLimit = 5

    /// `AppModel` creates these, one for each window.
    init(app: AppModel, id: UUID, tabs: [Tab], selected: Int = 0, frame: String? = nil) {
        self.app = app
        self.id = id
        savedFrame = frame
        let tabs = tabs.isEmpty ? [Tab(fetch: app.fetch)] : tabs
        self.tabs = tabs
        selectedTab = tabs[min(max(selected, 0), tabs.count - 1)]
        tabs.forEach(observe)
        markAsUsed(selectedTab)
        selectedTab.loadIfNeeded()
    }

    // MARK: Tabs

    var selectedIndex: Int { tabs.firstIndex { $0 === selectedTab } ?? 0 }
    var canReopenTab: Bool { !app.closedTabs.isEmpty }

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
        insert(Tab(fetch: app.fetch), after: tabs.last, select: true)
        addressDraft = ""
    }

    func openInNewTab(_ url: PageURL, select: Bool) {
        let tab = Tab(fetch: app.fetch)
        insert(tab, after: selectedTab, select: select)
        tab.open(url)
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.stop()
        app.rememberClosed(tab)
        remove(tab, at: index)
    }

    private func remove(_ tab: Tab, at index: Int) {
        tabs.remove(at: index)
        recentTabs.removeAll { $0 === tab }
        liveIDs.remove(tab.id)
        if tabs.isEmpty { insert(Tab(fetch: app.fetch), after: nil, select: true) }
        if tab === selectedTab { select(tabs[min(index, tabs.count - 1)]) }
        saveSession()
    }

    /// Changes the order of the tabs.
    func move(_ tab: Tab, to index: Int) {
        guard let current = tabs.firstIndex(where: { $0 === tab }), tabs.indices.contains(index),
              index != current else { return }
        tabs.insert(tabs.remove(at: current), at: index)
        saveSession()
    }

    func move(_ tab: Tab, by offset: Int) {
        if let index = tabs.firstIndex(where: { $0 === tab }) { move(tab, to: index + offset) }
    }

    /// Takes over a tab from another window, with its history and loaded pages.
    func adopt(_ tab: Tab, at index: Int? = nil) {
        guard let source = app.browser(containing: tab), source !== self else { return }
        source.release(tab)
        take(tab, at: index)
    }

    /// Adds a tab that no window has.
    func take(_ tab: Tab, at index: Int? = nil) {
        observe(tab)
        // An empty tab is only a placeholder.
        let placeholder = tabs.count == 1 && tabs[0].current == nil && !tabs[0].isLoading ? tabs[0] : nil
        tabs.insert(tab, at: min(index ?? tabs.count, tabs.count))
        select(tab)
        if let placeholder { close(placeholder) }
    }

    /// Prepares a new window for a tab. The caller opens the window.
    func moveToNewWindow(_ tab: Tab, frame: String? = nil) -> UUID {
        let id = app.newWindow(moving: tab, from: self, frame: frame)
        release(tab)
        return id
    }

    /// Lets go of a tab that continues in another window.
    private func release(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        let isLast = tabs.count == 1
        remove(tab, at: index)
        if isLast { closeWindow() }
    }

    /// - Parameter index: Nil for the tab closed last.
    func reopenTab(at index: Int? = nil) {
        guard let snapshot = app.takeClosedTab(at: index) else { return }
        insert(Tab(fetch: app.fetch, snapshot: snapshot), after: selectedTab, select: true)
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
        if let url = try? PageURL(url) { openFromSystem(url, scroll: nil) }
    }

    /// Continues reading a page from another device.
    func continueReading(_ activity: NSUserActivity) {
        if let place = Handoff.Place(userInfo: activity.userInfo) { openFromSystem(place.url, scroll: place.scroll) }
    }

    private func openFromSystem(_ url: PageURL, scroll: ScrollAnchor?) {
        showsOverview = false
        showsLibrary = false
        showsSettings = false
        if selectedTab.current != nil { insert(Tab(fetch: app.fetch), after: selectedTab, select: true) }
        addressDraft = nil
        selectedTab.open(url, scroll: scroll)
    }

    func toggleBookmark() {
        guard let entry = selectedTab.current else { return }
        if bookmarks.contains(entry.displayURL) {
            bookmarks.remove(entry.displayURL)
        } else {
            bookmarks.add(title: entry.title, url: entry.displayURL)
        }
    }

    /// Whether the address in the address field is a bookmark, also while its page is still loading.
    var isAddressBookmarked: Bool {
        selectedTab.displayedURL.map(bookmarks.contains) ?? false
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
        app.trustStore.accept(change)
        selectedTab.reload()
    }

    /// The certificate change that stopped the current page.
    var certificateChange: CertificateChange? {
        guard !selectedTab.isLoading, case .failure(.certificateChanged(let change)) = selectedTab.current?.page?.body
        else { return nil }
        return change
    }

    func showSiteInfo() {
        guard let url = selectedTab.displayedURL else { return }
        var trusted: ServerCertificate?
        if case .gemini(let url) = url { trusted = app.trustStore.certificate(host: url.host, port: url.port) }
        // While another page loads, the current one says nothing about it.
        let connection = selectedTab.isLoading ? nil : selectedTab.current?.page?.connection
        siteInfo = SiteInfoView.Request(
            url: url, tab: selectedTab, connection: connection, trusted: trusted, change: certificateChange)
    }

    /// The Gemini page that a certificate can be chosen for.
    var identityURL: GeminiURL? {
        if case .gemini(let url) = selectedTab.displayedURL { url } else { nil }
    }

    func chooseIdentity(for url: GeminiURL) {
        identityRequest = IdentityChooser.Request(url: url, tab: selectedTab)
    }

    // MARK: Session

    var windowSession: WindowSession {
        // Empty tabs aren't worth restoring.
        let saved = tabs.filter { $0.current != nil }
        let selected = saved.firstIndex { $0 === selectedTab } ?? 0
        return WindowSession(
            id: id, session: SessionSnapshot(tabs: saved.map(\.snapshot), selected: selected), frame: frame)
    }

    private var frame: String? {
        #if os(macOS)
        if let window, !window.styleMask.contains(.fullScreen) { savedFrame = NSStringFromRect(window.frame) }
        #endif
        return savedFrame
    }

    #if os(macOS)
    /// Puts the window where it was, unless that screen is gone.
    func restoreFrame() {
        guard let window, let savedFrame else { return }
        let frame = NSRectFromString(savedFrame)
        // The top of the window must be reachable.
        let bar = NSRect(x: frame.minX, y: frame.maxY - 40, width: frame.width, height: 40)
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersection(bar).width > 100 }) {
            window.setFrame(frame, display: true)
        }
    }
    #endif

    func saveSession() { app.saveSession() }
}
