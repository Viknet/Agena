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
        let app = try #require(DemoContent.running)
        browser = try #require(app.browsers.first)
        window = try #require(browser.window)
        app.browsers.dropFirst().forEach { $0.window?.close() }
        app.style = PageStyle()
        window.makeKeyAndOrderFront(nil)
        browser.showsOverview = false
        browser.showsLibrary = false
        browser.tabs.dropFirst().forEach(browser.close)
        try await open("/one")
        try await pause()
    }

    private func activate() async throws {
        // The system doesn't let a test come to the front, so tell only this process that it did.
        let activation = try #require(NSEvent.otherEvent(
            with: .appKitDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            subtype: NSEvent.EventSubtype.applicationActivated.rawValue, data1: 0, data2: 0))
        NSApp.sendEvent(activation)
        window.makeKeyAndOrderFront(nil)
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

    private func drag(
        from start: NSPoint, by distance: NSSize, beforeRelease: () async throws -> Void = {}
    ) async throws {
        func post(_ type: NSEvent.EventType, _ part: Double) throws {
            NSApp.postEvent(try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: start.x + distance.width * part, y: start.y + distance.height * part),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
        }
        try post(.leftMouseDown, 0)
        for step in 1...15 {
            try post(.leftMouseDragged, Double(step) / 15)
            try await pause(16)
        }
        try await beforeRelease()
        try post(.leftMouseUp, 1)
        try await pause(600)
    }

    /// The middle of each tab in the strip, from left to right.
    private var stripTabs: [NSPoint] {
        let points = views(named: "ClickView").map(center)
        let top = points.map(\.y).max() ?? 0
        return points.filter { top - $0.y < 2 }.sorted { $0.x < $1.x }
    }

    @Test func draggingReordersTabs() async throws {
        browser.openInNewTab(url("/two"), select: false)
        browser.openInNewTab(url("/three"), select: false)
        try await pause(900)
        let tabs = browser.tabs
        let points = stripTabs
        try #require(points.count == 3)
        try await drag(from: points[0], by: NSSize(width: points[2].x - points[0].x, height: 0))
        #expect(browser.tabs.map(\.id) == [1, 2, 0].map { tabs[$0].id })
        #expect(browser.selectedTab === tabs[0], "The dragged tab is selected")
        // Holding the close button while dragging doesn't close anything.
        let left = NSPoint(x: points[1].x - (points[1].x - points[0].x) / 2 + 17, y: points[1].y)
        try await drag(from: left, by: NSSize(width: points[0].x - points[1].x, height: 0))
        #expect(browser.tabs.map(\.id) == [2, 1, 0].map { tabs[$0].id })
        // A small movement springs back.
        try await drag(from: points[1], by: NSSize(width: 30, height: 0))
        #expect(browser.tabs.map(\.id) == [2, 1, 0].map { tabs[$0].id })
    }

    @Test func draggingOutOpensWindow() async throws {
        browser.openInNewTab(url("/two"), select: true)
        try await pause(900)
        let tab = browser.selectedTab
        try await drag(from: try #require(stripTabs.last), by: NSSize(width: 0, height: -200))
        try await pause(900)
        let app = browser.app
        #expect(browser.tabs.count == 1 && app.browsers.count == 2)
        let other = try #require(app.browser(containing: tab))
        let otherWindow = try #require(other.window)
        #expect(other !== browser && otherWindow.isVisible && otherWindow !== window)
        #expect(otherWindow.frame.size == window.frame.size)
        #expect(other.addressDraft == nil && !(otherWindow.firstResponder is NSTextView))

        // Closing it keeps the tab for Reopen Closed Tab.
        otherWindow.close()
        try await pause()
        #expect(app.browsers.count == 1 && browser.canReopenTab)
        browser.reopenTab()
        #expect(browser.selectedTab.current?.url == url("/two"))
    }

    /// Opens a second window beside the first one, above the windows of other apps.
    private func openSecondWindow() async throws -> BrowserModel {
        let item = try #require(NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == "New Window" })
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        try await pause(700)
        let second = try #require(browser.app.browsers.first { $0 !== browser })
        second.open(url("/other"))
        window.setFrame(NSRect(x: 40, y: 200, width: 620, height: 500), display: true)
        second.window?.setFrame(NSRect(x: 700, y: 240, width: 620, height: 500), display: true)
        for window in [window, second.window] { window?.level = .floating }
        try await pause()
        return second
    }

    private var tabPanel: NSWindow? { NSApp.windows.first { $0.isVisible && $0.level == .popUpMenu } }

    @Test func otherWindowMakesRoomForTab() async throws {
        try await activate()
        let second = try await openSecondWindow()
        defer { window.level = .normal }
        let other = try #require(second.window)
        browser.openInNewTab(url("/two"), select: true)
        try await pause(900)
        let tab = browser.selectedTab
        let start = try #require(stripTabs.last)
        func distance(to point: NSPoint) -> NSSize {
            let point = window.convertPoint(fromScreen: point)
            return NSSize(width: point.x - start.x, height: point.y - start.y)
        }
        // Over the page it would go to the end, and the strip appears for it.
        let page = NSPoint(x: other.frame.midX, y: other.frame.midY)
        try await drag(from: start, by: distance(to: page)) {
            #expect(second.dropIndex == 1 && tabPanel != nil)
            try await pause(500)
            #expect(second.strip != nil)
        }
        #expect(tabPanel == nil && second.dropIndex == nil)
        #expect(second.tabs.count == 2 && second.tabs[1] === tab && second.selectedTab === tab)

        // Now the only tab, onto the first place in the strip. Its window closes.
        let last = browser.selectedTab
        let strip = try #require(second.strip?.frame)
        let place = NSPoint(x: other.frame.minX + strip.minX + 40, y: other.frame.maxY - strip.midY)
        let address = try #require(views(named: "DragView").first)
        let from = center(address)
        let to = window.convertPoint(fromScreen: place)
        let app = browser.app
        try await drag(from: from, by: NSSize(width: to.x - from.x, height: to.y - from.y)) {
            #expect(second.dropIndex == 0)
        }
        #expect(second.tabs.count == 3 && second.tabs[0] === last)
        #expect(app.browsers.count == 1 && app.front === second)
        other.level = .normal
    }

    @Test(arguments: [640.0, 700, 980]) func addressFieldFitsAnyWidth(width: Double) async throws {
        let frame = window.frame
        window.setFrame(NSRect(x: 40, y: 200, width: 1100, height: 400), display: true)
        try await pause(500)
        window.setFrame(NSRect(x: 40, y: 200, width: width, height: 400), display: true)
        try await pause(700)
        #expect(window.toolbar?.showsAddressField == true)
        window.setFrame(frame, display: true)
        try await pause(500)
    }

    @Test func addressIsClickedOrDragged() async throws {
        try await activate()
        let address = try #require(views(named: "DragView").first)
        let tab = browser.selectedTab
        // Letting go over the same window changes nothing.
        try await drag(from: center(address), by: NSSize(width: 0, height: -150)) { #expect(tabPanel != nil) }
        #expect(browser.app.browsers.count == 1 && browser.tabs.count == 1 && browser.selectedTab === tab)
        #expect(browser.addressDraft == nil && tabPanel == nil)
        try await drag(from: center(address), by: .zero)
        #expect(browser.addressDraft == tab.displayedURL?.string)
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.selectedRange().length == editor.string.utf16.count)
        browser.addressDraft = nil
        try await pause()
    }

    @Test func menuCommandsApplyToTheFrontWindow() async throws {
        let app = browser.app
        try await activate()
        func menu(_ key: String, _ flags: NSEvent.ModifierFlags = .command, code: UInt16) async throws {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            #expect(NSApp.mainMenu?.performKeyEquivalent(with: event) == true, "⌘\(key) isn't available")
            try await pause(700)
        }
        try await menu("n", code: 45)
        try #require(app.browsers.count == 2)
        let second = try #require(app.browsers.first)
        #expect(second !== browser && second.window?.isKeyWindow == true)
        #expect(second.tabs.count == 1 && second.selectedTab.current == nil)
        try await menu("t", code: 17)
        #expect(second.tabs.count == 2 && browser.tabs.count == 1)
        window.makeKeyAndOrderFront(nil)
        try await pause()
        try await menu("t", code: 17)
        #expect(second.tabs.count == 2 && browser.tabs.count == 2)

        // An address from another app opens in the window used last.
        NSApp.delegate?.application?(NSApp, open: [URL(string: "gemini://e.org/three")!])
        try await pause(700)
        #expect(app.browsers.count == 2 && browser.selectedTab.current?.url == url("/three"))

        second.window?.makeKeyAndOrderFront(nil)
        try await pause()
        try await menu("w", code: 13)
        #expect(second.tabs.count == 1 && app.browsers.count == 2)
        try await menu("w", code: 13)
        #expect(app.browsers.count == 1, "Closing the only tab closes the window")
        #expect(browser.window === window && window.isVisible)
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

    @Test func siteInformationFollowsThePage() async throws {
        #expect(browser.certificateChange == nil)
        browser.showSiteInfo()
        let info = try #require(browser.siteInfo)
        #expect(info.connection?.tlsVersion == "TLS 1.3" && info.url == url("/one"))
        try await pause(900)
        let sheet = try #require(window.attachedSheet)
        try await press(53, "\u{1B}", in: sheet)
        try await pause(600)
        #expect(browser.siteInfo == nil)
        browser.open(try PageURL("gopher://e.org/"))
        for _ in 0..<200 where browser.selectedTab.isLoading { try await pause(5) }
        browser.showSiteInfo()
        #expect(browser.siteInfo?.connection == nil && browser.siteInfo?.url.isEncrypted == false)
        browser.siteInfo = nil
        try await pause(900)
    }

    /// Lets the page report where it really is, instead of what was saved.
    private func measuredPosition() async throws -> ScrollAnchor? {
        let entry = try #require(browser.selectedTab.current)
        let page = try #require(pageViews.first { !isTransparent($0) })
        let top = page.contentView.bounds.minY
        entry.scroll = nil
        for offset in [1.0, 0] {
            page.contentView.scroll(to: NSPoint(x: 0, y: top + offset))
            try await pause()
        }
        return entry.scroll
    }

    @Test func zoomKeepsPosition() async throws {
        let app = browser.app
        let entry = try #require(browser.selectedTab.current)
        let page = try #require(pageViews.first)
        for step in 1...10 {
            page.contentView.scroll(to: NSPoint(x: 0, y: 234.5 * Double(step)))
            page.reflectScrolledClipView(page.contentView)
            try await pause(20)
        }
        try await pause()
        let saved = try #require(entry.scroll)
        func expectSamePlace(_ step: String) async throws {
            try await pause(900)
            let measured = try #require(try await measuredPosition())
            #expect(measured.block == saved.block && abs(measured.fraction - saved.fraction) < 0.03, "\(step): \(measured) instead of \(saved)")
            entry.scroll = saved
        }
        try await press(24, "=", .command)
        try await press(24, "=", .command)
        #expect(app.style.zoom == 1.25)
        try await expectSamePlace("Larger")
        app.style.zoom = 0.75
        try await expectSamePlace("Smaller")
        app.style.apply(.paper)
        try await expectSamePlace("Justified, with other fonts")
        #expect(!views(named: "NSTextView").isEmpty)
        app.style = PageStyle()
        try await expectSamePlace("Back")
    }

    /// The system hands over a page from another device.
    @Test(arguments: ["page", nil]) func handoffOpensPageAtPosition(identifier: String?) async throws {
        let activity = NSUserActivity(activityType: Handoff.activityType)
        activity.userInfo = ["url": "gemini://e.org/two", "title": "Two", "block": 40, "fraction": 0.5]
        activity.targetContentIdentifier = identifier
        #expect(NSApp.delegate?.application?(NSApp, continue: activity) { _ in } == true)
        try await pause(1500)
        #expect(browser.app.browsers.count == 1 && browser.tabs.count == 2)
        let entry = try #require(browser.selectedTab.current)
        #expect(entry.url == url("/two"))
        // A nudge makes the page report where it really is.
        let page = try #require(pageViews.first { !isTransparent($0) })
        let top = page.contentView.bounds.minY
        entry.scroll = nil
        page.contentView.scroll(to: NSPoint(x: 0, y: top + 1))
        try await pause()
        page.contentView.scroll(to: NSPoint(x: 0, y: top))
        try await pause()
        let scroll = try #require(entry.scroll)
        #expect(scroll.block == 40 && abs(scroll.fraction - 0.5) < 0.05)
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
