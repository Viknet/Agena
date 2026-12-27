#if os(macOS)
import AgenaCore
import AppKit
import Testing
@testable import Agena

/// Sends real events to the app's own window, which shows demo pages while testing.
@Suite(.serialized)
struct MacInteractionTests {
    private let browser: BrowserModel
    private let window: NSWindow

    init() async throws {
        browser = try #require(DemoContent.running)
        window = try #require(NSApp.windows.first { $0.toolbar != nil })
        window.makeKeyAndOrderFront(nil)
        browser.showsOverview = false
        browser.showsLibrary = false
        browser.tabs.dropFirst().forEach(browser.close)
        try await open("/one")
        try await pause()
    }

    private func url(_ path: String) -> GeminiURL { try! GeminiURL("gemini://e.org\(path)") }
    private func pause(_ milliseconds: Int = 350) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    private func open(_ path: String) async throws {
        browser.open(url(path))
        for _ in 0..<200 where browser.selectedTab.isLoading { try await pause(5) }
    }

    private func press(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [],
                       in target: NSWindow? = nil) async throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: (target ?? window).windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        NSApp.postEvent(event, atStart: false)
        try await pause()
    }

    private func middleClick(_ point: NSPoint) async throws {
        for type in [NSEvent.EventType.otherMouseDown, .otherMouseUp] {
            let plain = try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            let cgEvent = try #require(plain.cgEvent)
            cgEvent.setIntegerValueField(.mouseEventButtonNumber, value: 2)
            let event = try #require(NSEvent(cgEvent: cgEvent))
            try #require(event.window === window && event.buttonNumber == 2)
            NSApp.postEvent(event, atStart: false)
        }
        try await pause()
    }

    private func views(named name: String) -> [NSView] {
        func search(_ view: NSView) -> [NSView] {
            (String(describing: type(of: view)).contains(name) ? [view] : []) + view.subviews.flatMap(search)
        }
        return window.contentView?.superview.map(search) ?? []
    }

    private func center(_ view: NSView) -> NSPoint {
        view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    @Test func tabKeys() async throws {
        browser.openInNewTab(url("/two"), select: false)
        browser.openInNewTab(url("/three"), select: false)
        let tabs = browser.tabs
        try #require(tabs.count == 3)
        browser.select(tabs[0])
        try await pause()
        try await press(48, "\t", .control)
        #expect(browser.selectedIndex == 1)
        try await press(30, "}", [.command, .shift])
        #expect(browser.selectedIndex == 2)
        try await press(33, "{", [.command, .shift])
        #expect(browser.selectedIndex == 1)
        try await press(48, "\u{19}", [.control, .shift])
        #expect(browser.selectedIndex == 0)
        // A Russian layout types letters with the bracket keys.
        try await press(30, "Ъ", [.command, .shift])
        #expect(browser.selectedIndex == 1)
    }

    @Test(arguments: [true, false]) func escapeClosesSheets(isOverview: Bool) async throws {
        if isOverview { browser.showsOverview = true } else { browser.showsLibrary = true }
        try await pause(900)
        let sheet = try #require(window.attachedSheet)
        try await press(53, "\u{1B}", in: sheet)
        try await pause(600)
        #expect(!browser.showsOverview && !browser.showsLibrary)
        #expect(browser.tabs.count == 1 && browser.addressDraft == nil)
    }

    @Test func middleClickOpensLinksAndClosesTabs() async throws {
        let selected = browser.selectedTab
        let link = try #require(views(named: "ClickView").first)
        try await middleClick(center(link))
        #expect(browser.tabs.count == 2 && browser.selectedTab === selected)
        #expect(selected.current?.url == url("/one"))
        // With two tabs the strip appears. Its areas are the highest in the window.
        let strip = views(named: "ClickView").sorted { center($0).y > center($1).y }.prefix(2)
            .sorted { center($0).x < center($1).x }
        try await middleClick(center(try #require(strip.last)))
        #expect(browser.tabs.count == 1 && browser.selectedTab === selected)
    }

    @Test func scrollPositionIsExact() async throws {
        func scrollView() throws -> NSScrollView {
            try #require(views(named: "ScrollView").compactMap { $0 as? NSScrollView }
                .max { $0.frame.height < $1.frame.height })
        }
        let entry = try #require(browser.selectedTab.current)
        for offset in [777.0, 2345.0] {
            // Step down, as a person would, so that the lazy page lays out what it passes.
            let view = try scrollView()
            for step in 1...10 {
                view.contentView.scroll(to: NSPoint(x: 0, y: offset * Double(step) / 10))
                view.reflectScrolledClipView(view.contentView)
                try await pause(20)
            }
            try await pause()
            let saved = try #require(entry.scroll)

            try await open("/two")
            try await pause()
            browser.selectedTab.goBack()
            try await pause(900)
            // The saved value says nothing about the page itself. A nudge makes it report again.
            entry.scroll = nil
            let content = try scrollView().contentView
            let top = content.bounds.minY
            content.scroll(to: NSPoint(x: 0, y: top + 1))
            try await pause()
            content.scroll(to: NSPoint(x: 0, y: top))
            try await pause()
            let restored = try #require(entry.scroll)
            #expect(restored.block == saved.block)
            #expect(abs(restored.fraction - saved.fraction) < 0.02, "\(restored) instead of \(saved)")
        }
    }

    /// The field sits in the window's toolbar, where focus is easy to break.
    @Test func newTabFocusesAddressField() async throws {
        #expect(!(window.firstResponder is NSTextView))
        browser.newTab()
        try await pause()
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("e.org/two", replacementRange: editor.selectedRange())
        #expect(browser.addressDraft == "e.org/two")
        editor.doCommand(by: #selector(NSResponder.insertNewline))
        try await pause()
        #expect(browser.selectedTab.current?.url == url("/two"))

        // As with ⌘L: the whole address is selected, so typing replaces it.
        browser.addressDraft = "gemini://e.org/two"
        try await pause()
        let second = try #require(window.firstResponder as? NSTextView)
        #expect(second.selectedRange().length == second.string.utf16.count)
    }
}
#endif
