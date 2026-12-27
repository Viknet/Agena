import AgenaCore
import Foundation
import Testing
@testable import Agena

/// Drives tabs with scripted replies instead of the network.
struct BrowserModelTests {
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "AgenaModelTests-\(UUID().uuidString)")

    private func browser() -> BrowserModel {
        BrowserModel(directory: directory) { url, _ in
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
        browser.saveAll()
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
        let browser = BrowserModel(directory: directory) { url, _ in
            .content(LoadedContent(url: url, type: .gopherMenu, body: .text(Data("iHello\n1Next\t/n\te.org\t70".utf8))))
        }
        browser.addressDraft = "gopher.e.org/1/dir/list"
        #expect(browser.openAddress())
        let tab = browser.selectedTab
        try await settle(tab)
        #expect(tab.title == "list" && tab.current?.url.string == "gopher://gopher.e.org/1/dir/list")
        guard case .gemtext(let document) = tab.current?.page?.body else { Issue.record("Not a menu"); return }
        #expect(document.blocks.count == 2)
        #expect(tab.current?.page?.preview == "Hello\nNext")
        browser.toggleBookmark()
        browser.saveAll()
        let next = BrowserModel(directory: directory) { _, _ in throw GeminiError.timedOut }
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
        first.saveAll()

        let second = browser()
        #expect(second.tabs.count == 2 && second.selectedIndex == 0)
        try await settle(second.selectedTab)
        #expect(second.selectedTab.title == "Page /a" && second.selectedTab.canGoForward)
        #expect(second.selectedTab.entries[1].scroll == ScrollAnchor(block: 7, fraction: 0.25))
        #expect(second.tabs[1].current?.page == nil)
        #expect(second.history.visits.count == 3)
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
