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

    private func url(_ path: String) -> PageURL { try! PageURL("gemini://e.org\(path)") }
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

    /// Two fingers on a trackpad, as a series of scroll events. The system takes the distance
    /// from the first one, because the rest normally comes from the trackpad itself.
    private func trackpadSwipe(dx: Double, steps: Int = 12) async throws {
        let content = try #require(window.contentView)
        // Below the block that scrolls sideways.
        let location = NSPoint(x: content.bounds.midX, y: content.bounds.height * 0.3)
        for step in 0...steps + 1 {
            let isEnd = step > steps
            // Scroll events made from scratch have no window, so turn a mouse event into one.
            let mouse = try #require(NSEvent.mouseEvent(
                with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            let event = try #require(mouse.cgEvent)
            event.type = .scrollWheel
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            let delta = isEnd ? 0 : dx
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: delta)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: delta / 10)
            // Began, changed, ended.
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: step == 0 ? 1 : isEnd ? 4 : 2)
            let scroll = try #require(NSEvent(cgEvent: event))
            try #require(scroll.window === window)
            NSApp.postEvent(scroll, atStart: false)
            try await pause(16)
        }
        try await pause(1200)
    }

    @Test func trackpadSwipesGoBackAndForward() async throws {
        // Turns on the system's "Swipe between pages" setting for this process only.
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleEnableSwipeNavigateWithScrolls"] = true
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        try #require(NSEvent.isSwipeTrackingFromScrollEventsEnabled)
        let tab = browser.selectedTab
        try await trackpadSwipe(dx: 700)
        #expect(tab.current?.url == url("/one"), "There is nowhere to go")
        try await open("/two")
        try await pause()
        try await trackpadSwipe(dx: 40)
        #expect(tab.current?.url == url("/two"), "A short swipe should spring back")
        try await trackpadSwipe(dx: 700)
        #expect(tab.current?.url == url("/one"))
        try await trackpadSwipe(dx: -700)
        #expect(tab.current?.url == url("/two"))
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

    /// The page areas of all live tabs, without blocks that scroll sideways.
    private var pageViews: [NSScrollView] {
        views(named: "ScrollView").compactMap { $0 as? NSScrollView }.filter { $0.frame.height > 200 }
    }

    @Test func switchingTabsKeepsPagesReady() async throws {
        let first = browser.selectedTab
        let page = try #require(pageViews.first)
        for step in 1...10 {
            page.contentView.scroll(to: NSPoint(x: 0, y: 234.5 * Double(step)))
            page.reflectScrolledClipView(page.contentView)
            try await pause(20)
        }
        try await pause()
        let saved = try #require(first.current?.scroll)
        browser.openInNewTab(url("/two"), select: false)
        try await pause(900)
        #expect(pageViews.count == 2, "The new neighbour should be ready before it is selected")
        let second = browser.tabs[1]
        let top = page.contentView.bounds.minY

        browser.select(second)
        try await pause()
        #expect(isTransparent(page) && first.current?.scroll == saved, "A hidden page should keep its position")
        browser.select(first)
        try await pause(100)
        #expect(!isTransparent(page) && abs(page.contentView.bounds.minY - top) < 1)

        // Only the visible page reacts to the mouse. The hidden one has links in other places.
        browser.select(second)
        try await pause()
        let shown = try #require(pageViews.first { !isTransparent($0) })
        let hidden = try #require(pageViews.first { isTransparent($0) })
        func links(in page: NSScrollView) -> [NSPoint] {
            views(named: "ClickView").filter { $0.isDescendant(of: page) }.map(center)
                .filter { page.convert(page.bounds, to: nil).insetBy(dx: 0, dy: 80).contains($0) }
        }
        let visible = links(in: shown)
        let point = try #require(links(in: hidden).first { point in visible.allSatisfy { abs($0.y - point.y) > 30 } })
        try await middleClick(point)
        #expect(browser.tabs.count == 2, "A link of a hidden page was clicked")
        try await middleClick(try #require(visible.first))
        #expect(browser.tabs.count == 3 && browser.selectedTab === second)
    }

    private func isTransparent(_ view: NSView) -> Bool {
        sequence(first: view, next: \.superview).contains { $0.alphaValue == 0 }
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
