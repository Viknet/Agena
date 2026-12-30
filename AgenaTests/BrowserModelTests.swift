import AgenaCore
import Foundation
import Testing
@testable import Agena

/// Drives tabs with scripted replies instead of the network.
struct BrowserModelTests {
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "AgenaModelTests-\(UUID().uuidString)")

    private func browser() -> BrowserModel { app().browser(for: UUID()) }

    private func app() -> AppModel {
        AppModel(directory: directory) { url, _ in
            switch url.path {
            case "/missing": throw GeminiError.server(status: 51, message: "")
            case "/ask": if url.query == nil { return .input(url: url, prompt: "Name", isSensitive: false) }
            case "/secret": if url.query == nil { return .input(url: url, prompt: "Key", isSensitive: true) }
            case "/web": return .externalRedirect(URL(string: "https://example.org/")!)
            case "/slow": try await Task.sleep(for: .seconds(30))
            default: break
            }
            return .content(LoadedContent(
                url: url, type: .gemtext, body: .text(Data("# Page \(url.path)".utf8))))
        }
    }

    private func url(_ path: String) -> PageURL { try! PageURL("gemini://e.org\(path)") }

    private func settle(_ tab: Agena.Tab) async throws {
        for _ in 0..<500 where tab.isLoading { try await Task.sleep(for: .milliseconds(5)) }
        try #require(!tab.isLoading)
    }

    private func visit(_ browser: BrowserModel, _ paths: String...) async throws {
        for path in paths {
            browser.open(url(path))
            try await settle(browser.selectedTab)
        }
    }

    @Test func backAndForward() async throws {
        let browser = browser()
        let tab = browser.selectedTab
        try await visit(browser, "/a", "/b", "/c")
        #expect(tab.title == "Page /c")
        tab.goBack()
        tab.goBack()
        #expect(tab.current?.url == url("/a") && !tab.canGoBack)
        tab.goForward()
        #expect(tab.current?.url == url("/b"))
        try await visit(browser, "/d")
        #expect(tab.entries.map(\.url) == [url("/a"), url("/b"), url("/d")])
        #expect(!tab.canGoForward)
    }

    @Test func goingUp() async throws {
        let browser = browser()
        let tab = browser.selectedTab
        #expect(!tab.canGoUp)
        try await visit(browser, "/a/b/page.gmi?x")
        for path in ["/a/b/", "/a/", "/"] {
            #expect(tab.canGoUp)
            tab.goUp()
            try await settle(tab)
            #expect(tab.current?.url == url(path))
        }
        #expect(!tab.canGoUp && tab.entries.count == 4, "Back leads down again")
        tab.goUp()
        #expect(!tab.isLoading)
    }

    @Test func distantPagesLeaveMemoryAndReload() async throws {
        let browser = browser()
        let tab = browser.selectedTab
        for number in 0..<8 { try await visit(browser, "/\(number)") }
        #expect(tab.entries[0].page == nil && tab.entries[7].page != nil)
        while tab.canGoBack { tab.goBack() }
        try await settle(tab)
        #expect(tab.current?.page != nil && tab.entries.count == 8)
    }

    @Test func failuresStayOutOfHistory() async throws {
        let browser = browser()
        try await visit(browser, "/a", "/missing")
        #expect(browser.selectedTab.current?.page?.isFailure == true)
        #expect(browser.history.visits.map(\.url) == [url("/a")])
    }

    @Test func inputOpensAnswer() async throws {
        let browser = browser()
        try await visit(browser, "/a", "/ask")
        let tab = browser.selectedTab
        let prompt = try #require(tab.prompt)
        #expect(tab.current?.url == url("/a"))
        prompt.answer = "x y"
        tab.submit(prompt)
        try await settle(tab)
        #expect(tab.prompt == nil && tab.current?.url == url("/ask?x%20y"))
        #expect(browser.history.visits.first?.url == url("/ask?x%20y"))
    }

    @Test func sensitiveAnswersAreNeverStored() async throws {
        let browser = browser()
        try await visit(browser, "/secret")
        let tab = browser.selectedTab
        let prompt = try #require(tab.prompt)
        prompt.answer = "hunter2"
        tab.submit(prompt)
        try await settle(tab)
        #expect(tab.current?.url.query == "hunter2")
        #expect(tab.current?.displayURL == url("/secret"))
        tab.reload()
        try await settle(tab)
        browser.open(url("/secret?hunter2"))
        try await settle(tab)
        browser.toggleBookmark()
        browser.app.saveAll()
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("hunter2"))
        }
    }

    @Test func externalTargets() async throws {
        let browser = browser()
        let tab = browser.selectedTab
        try await visit(browser, "/web")
        #expect(tab.externalURL?.host() == "example.org" && tab.current == nil)
        tab.externalURL = nil

        var opened: [String] = []
        for link in ["https://example.org/", "ssh://example.org/", "file:///etc/hosts"] {
            tab.follow(.external(URL(string: link)!)) { opened.append($0.absoluteString) }
        }
        #expect(opened == ["https://example.org/"])
        #expect(tab.externalURL?.scheme == "ssh")
    }

    @Test func addressOfLoadingPageIsShown() async throws {
        let browser = browser()
        let tab = browser.selectedTab
        browser.open(url("/slow"))
        #expect(tab.displayedURL == url("/slow") && tab.title == "e.org")
        try await visit(browser, "/a")
        browser.open(url("/slow"))
        #expect(tab.displayedURL == url("/slow") && tab.current?.url == url("/a"))
        tab.stop()
        #expect(tab.displayedURL == url("/a"))
        tab.open(url("/slow?hunter2"), isSensitive: true)
        #expect(tab.displayedURL == url("/slow"))
        tab.stop()
    }

    @Test func gopherPages() async throws {
        let browser = AppModel(directory: directory) { url, _ in
            .content(LoadedContent(url: url, type: .gopherMenu, body: .text(Data("iHello\n1Next\t/n\te.org\t70".utf8))))
        }.browser(for: UUID())
        browser.addressDraft = "gopher.e.org/1/dir/list"
        #expect(browser.openAddress())
        let tab = browser.selectedTab
        try await settle(tab)
        #expect(tab.title == "list" && tab.current?.url.string == "gopher://gopher.e.org/1/dir/list")
        guard case .gemtext(let document) = tab.current?.page?.body else { Issue.record("Not a menu"); return }
        #expect(document.blocks.count == 2)
        #expect(tab.current?.page?.preview == "Hello\nNext")
        browser.toggleBookmark()
        browser.app.saveAll()
        let next = AppModel(directory: directory) { _, _ in throw GeminiError.timedOut }.browser(for: UUID())
        #expect(next.isBookmarked && next.history.visits.count == 1)
    }

    @Test func newerLoadReplacesOlder() async throws {
        let browser = browser()
        browser.open(url("/slow"))
        try await visit(browser, "/a")
        #expect(browser.selectedTab.entries.map(\.url) == [url("/a")])
        browser.open(url("/slow"))
        browser.selectedTab.stop()
        #expect(!browser.selectedTab.isLoading)
    }

    @Test func tabsCloseAndReopen() async throws {
        let browser = browser()
        try await visit(browser, "/a")
        let first = browser.selectedTab
        browser.openInNewTab(url("/b"), select: false)
        #expect(browser.tabs.count == 2 && browser.selectedTab === first)
        try await settle(browser.tabs[1])
        browser.selectNeighbour(offset: -1)
        #expect(browser.selectedTab === browser.tabs[1])
        browser.close(browser.selectedTab)
        #expect(browser.selectedTab === first)
        browser.reopenTab()
        try await settle(browser.selectedTab)
        #expect(browser.selectedTab.title == "Page /b")
        browser.tabs.forEach(browser.close)
        #expect(browser.tabs.count == 1 && browser.selectedTab.current == nil)
    }

    @Test func recentAndNeighbouringTabsStayLive() async throws {
        let browser = browser()
        try await visit(browser, "/0")
        for number in 1..<12 { browser.openInNewTab(url("/\(number)"), select: false) }
        let tabs = browser.tabs
        #expect(browser.liveTabs.map(\.id) == [tabs[0].id])
        await browser.prepareTabs()
        #expect(Set(browser.liveTabs.map(\.id)) == Set([0, 1, 11].map { tabs[$0].id }))
        for index in [3, 4, 5, 6, 7, 8] { browser.select(tabs[index]) }
        await browser.prepareTabs()
        #expect(browser.liveTabs.map(\.id) == (4...9).map { tabs[$0].id })
        browser.close(tabs[6])
        #expect(!browser.liveTabs.contains { $0 === tabs[6] })
        browser.releaseHiddenTabs()
        #expect(browser.liveTabs.map(\.id) == [browser.selectedTab.id])
    }

    @Test func sessionIsRestored() async throws {
        let first = browser()
        try await visit(first, "/a", "/b")
        first.selectedTab.current?.scroll = ScrollAnchor(block: 7, fraction: 0.25)
        first.openInNewTab(url("/c"), select: true)
        try await settle(first.selectedTab)
        first.selectTab(number: 1)
        first.selectedTab.goBack()
        first.newTab()
        first.selectTab(number: 1)
        first.app.saveAll()

        let second = browser()
        #expect(second.tabs.count == 2 && second.selectedIndex == 0)
        try await settle(second.selectedTab)
        #expect(second.selectedTab.title == "Page /a" && second.selectedTab.canGoForward)
        #expect(second.selectedTab.entries[1].scroll == ScrollAnchor(block: 7, fraction: 0.25))
        #expect(second.tabs[1].current?.page == nil)
        #expect(second.history.visits.count == 3)
    }

    @Test func anyClosedTabCanBeReopened() async throws {
        let browser = browser()
        try await visit(browser, "/0")
        for number in 1..<4 {
            browser.openInNewTab(url("/\(number)"), select: true)
            try await settle(browser.selectedTab)
        }
        browser.tabs.dropFirst().forEach(browser.close)
        #expect(browser.app.closedTabs.count == 3)
        browser.reopenTab(at: 1)
        #expect(browser.selectedTab.current?.url == url("/2"))
        browser.reopenTab(at: 7)
        #expect(browser.app.closedTabs.count == 2 && browser.tabs.count == 2)
        browser.reopenTab()
        #expect(browser.selectedTab.current?.url == url("/3"))
    }

    @Test func tabsMove() async throws {
        let browser = browser()
        try await visit(browser, "/0")
        for number in 1..<4 { browser.openInNewTab(url("/\(number)"), select: false) }
        let tabs = browser.tabs
        browser.move(tabs[0], to: 3)
        #expect(browser.tabs.map(\.id) == [1, 2, 3, 0].map { tabs[$0].id })
        #expect(browser.selectedTab === tabs[0] && browser.selectedIndex == 3)
        browser.move(tabs[0], by: 1)
        browser.move(tabs[3], by: -2)
        #expect(browser.tabs.map(\.id) == [3, 1, 2, 0].map { tabs[$0].id })
    }

    @Test func tabsMoveBetweenWindows() async throws {
        let app = app()
        let first = app.browser(for: UUID()), second = app.browser(for: UUID())
        try await visit(first, "/a", "/b")
        let moved = first.selectedTab
        first.openInNewTab(url("/c"), select: false)
        // Otherwise it could enter the history later than the pages below.
        try await settle(first.tabs[1])
        let page = moved.current
        second.adopt(moved)
        #expect(second.tabs.count == 1 && second.selectedTab === moved, "The empty tab should give way")
        #expect(moved.current === page && moved.canGoBack, "Nothing should load again")
        #expect(first.tabs.count == 1 && first.selectedTab !== moved)
        // The new window records and saves what happens in the tab.
        try await visit(second, "/d")
        #expect(app.history.visits.first?.url == url("/d"))

        let third = app.browser(for: second.moveToNewWindow(moved))
        #expect(third.selectedTab === moved && third.tabs.count == 1)
        #expect(second.tabs.count == 1 && second.selectedTab.current == nil)
        #expect(app.closedTabs.isEmpty)
    }

    @Test func windowsAreRestored() async throws {
        let app = app()
        let ids = [UUID(), UUID(), UUID()]
        let windows = ids.map { app.browser(for: $0) }
        for (window, path) in zip(windows, ["/a", "/b", "/c"]) { try await visit(window, path) }
        app.markAsUsed(windows[1])
        app.close(windows[2])
        #expect(app.closedTabs.count == 1, "A closed window's tabs can be reopened")
        app.terminate()
        windows[0...1].forEach(app.close)

        // The system asks for a window it doesn't know, so the one used last comes first.
        let later = self.app()
        let front = later.browser(for: UUID())
        #expect(front.selectedTab.current?.url == url("/b"))
        #expect(later.windowsToReopen() == [ids[0]] && later.windowsToReopen().isEmpty)
        #expect(later.browser(for: ids[0]).selectedTab.current?.url == url("/a"))
        #expect(later.browser(for: UUID()).selectedTab.current == nil, "A further window is new")

        // Or it brings them back itself.
        let system = self.app()
        #expect(system.browser(for: ids[0]).selectedTab.current?.url == url("/a"))
        // An iPad's other windows wait in the app switcher.
        #expect(self.app().browser(for: UUID(), isOnlyWindow: false).selectedTab.current == nil)
    }

    @Test func lastWindowComesBack() async throws {
        let app = app()
        let first = app.browser(for: UUID())
        try await visit(first, "/a")
        app.close(first)
        #expect(app.closedTabs.isEmpty)
        let second = app.browser(for: UUID())
        #expect(second !== first && second.selectedTab.current?.url == url("/a"))
    }

    @Test func oldSessionIsTakenOver() throws {
        let entry = SessionSnapshot.Entry(url: url("/old"), title: "Old", scroll: nil)
        JSONFile<SessionSnapshot>(directory: directory, name: "session")
            .save(SessionSnapshot(tabs: [.init(entries: [entry], index: 0)], selected: 0))
        #expect(browser().selectedTab.current?.url == url("/old"))
    }

    @Test func styleIsKept() throws {
        let app = app()
        #expect(app.style == PageStyle())
        app.style.apply(.paper)
        app.style.textFont = .family("Georgia")
        app.style.zoomIn()
        #expect(self.app().style == app.style && app.style.zoom == 1.1)
        // A file from an older version lacks newer settings, and may hold nonsense.
        let old = try PageStyle(data: Data(#"{"zoom":99,"hasBoldLinks":true,"unknown":1}"#.utf8))
        #expect(old.zoom == 3 && old.hasBoldLinks && old.hasLinkIcons)
        #expect(throws: (any Error).self) { try PageStyle(data: Data("not json".utf8)) }
    }

    @Test func zoomSteps() {
        var style = PageStyle()
        for _ in 0..<20 { style.zoomIn() }
        #expect(style.zoom == 3)
        for _ in 0..<20 { style.zoomOut() }
        #expect(style.zoom == 0.5)
        style.zoom = 1
        style.zoom(by: 1.234)
        #expect(abs(style.zoom - 1.25) < 0.001)
        style.zoomOut()
        #expect(style.zoom == 1.1)
        style.apply(.lagrange)
        #expect(style.zoom == 1.1 && style.matches(.lagrange) && !style.matches(.standard))
    }

    @Test func textIsTidiedAndEmojiSplit() {
        typealias Block = GemtextBlockView<LinkLabel>
        #expect(Block.tidy("    Welcome  to\n\n  you\t all ") == "Welcome to\n\nyou all")
        #expect(LinkLabel.split("🌒 Subspaces") == ("🌒", "Subspaces"))
        #expect(LinkLabel.split("❤️ Code of conduct") == ("❤️", "Code of conduct"))
        #expect(LinkLabel.split("1 comment") == (nil, "1 comment"))
        #expect(LinkLabel.split("# tag") == (nil, "# tag"))
        #expect(LinkLabel.split("🚀") == (nil, "🚀"))
    }

    @Test func visitedPagesAreKnown() async throws {
        let browser = browser()
        try await visit(browser, "/a")
        #expect(browser.history.contains(url("/a")) && !browser.history.contains(url("/b")))
        browser.history.clear()
        #expect(!browser.history.contains(url("/a")))
    }

    @Test func pageInFrontIsOffered() async throws {
        let app = app()
        let first = app.browser(for: UUID()), second = app.browser(for: UUID())
        app.markAsUsed(first)
        #expect(app.handoff.place == nil)
        try await visit(first, "/a")
        #expect(app.handoff.place?.url == url("/a") && app.handoff.place?.title == "Page /a")
        try await visit(second, "/b")
        #expect(app.handoff.place?.url == url("/a"), "Only the front window counts")
        app.markAsUsed(second)
        #expect(app.handoff.place?.url == url("/b"))
        second.selectedTab.current?.scroll = ScrollAnchor(block: 3, fraction: 0.5)
        app.scrollChanged()
        try await Task.sleep(for: .milliseconds(800))
        #expect(app.handoff.place?.scroll == ScrollAnchor(block: 3, fraction: 0.5))
        second.newTab()
        #expect(app.handoff.place == nil)

        first.open(url("/secret?hunter2"))
        try await settle(first.selectedTab)
        app.markAsUsed(first)
        let secret = try #require(app.handoff.place)
        #expect(app.handoff.place?.url == first.selectedTab.current?.displayURL && !secret.userInfo.isEmpty)
    }

    @Test func privateAnswersAreNotOffered() async throws {
        let browser = browser()
        browser.app.markAsUsed(browser)
        browser.open(url("/secret"))
        for _ in 0..<500 where browser.selectedTab.prompt == nil { try await Task.sleep(for: .milliseconds(5)) }
        let prompt = try #require(browser.selectedTab.prompt)
        prompt.answer = "hunter2"
        browser.selectedTab.submit(prompt)
        try await settle(browser.selectedTab)
        let place = try #require(browser.app.handoff.place)
        #expect(!"\(place.userInfo)".contains("hunter2"))
    }

    @Test func readingContinues() async throws {
        let browser = browser()
        let activity = NSUserActivity(activityType: Handoff.activityType)
        activity.userInfo = ["url": "gemini://e.org/a", "title": "A", "block": 4, "fraction": 0.25]
        browser.continueReading(activity)
        try await settle(browser.selectedTab)
        #expect(browser.tabs.count == 1, "An empty tab is used first")
        #expect(browser.selectedTab.current?.scroll == ScrollAnchor(block: 4, fraction: 0.25))
        activity.userInfo = ["url": "gemini://e.org/b", "block": -1, "fraction": 7.0]
        browser.continueReading(activity)
        try await settle(browser.selectedTab)
        #expect(browser.tabs.count == 2 && browser.selectedTab.current?.url == url("/b"))
        #expect(browser.selectedTab.current?.scroll == nil)
        activity.userInfo = ["url": "file:///etc/passwd"]
        browser.continueReading(activity)
        #expect(browser.tabs.count == 2)
    }

    @Test func suggestions() async throws {
        let browser = browser()
        try await visit(browser, "/apple", "/banana")
        browser.toggleBookmark()
        browser.addressDraft = "an"
        #expect(browser.suggestions.map(\.isBookmark) == [true])
        browser.addressDraft = "not a url"
        #expect(!browser.openAddress())
        #expect(browser.addressDraft != nil)
    }
}
