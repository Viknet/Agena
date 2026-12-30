import XCTest

@MainActor
final class AgenaUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchEnvironment["AGENA_DEMO"] = UUID().uuidString
        XCUIDevice.shared.hinge?.angle = 0
    }

    override func tearDown() async throws {
        XCUIDevice.shared.hinge?.angle = 0
    }

    private var address: XCUIElement { app.textFields["address"] }

    private func heading(_ text: String) -> XCUIElement { app.staticTexts[text].firstMatch }

    private func type(address text: String) {
        address.tap()
        address.typeText(text)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testBrowsing() {
        app.launch()
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)

        app.buttons["Second page"].firstMatch.tap()
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        app.buttons["Back"].firstMatch.tap()
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))

        app.swipeUp()
        app.swipeUp()
        let visible = paragraphOnScreen()
        XCTAssertGreaterThan(visible, 2)
        app.buttons.matching(NSPredicate(format: "label == 'More'")).allElementsBoundByIndex
            // Links near the edges can be partly covered by a bar, which would take the tap.
            .first { (0.3...0.7).contains($0.frame.midY / app.frame.height) }?.tap()
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        app.buttons["Back"].firstMatch.tap()
        XCTAssert(heading("Page /two").waitForNonExistence(timeout: 5))
        XCTAssertLessThanOrEqual(abs(paragraphOnScreen() - visible), 1, "Back should restore the position")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)

        app.buttons["Ask me"].firstMatch.tap()
        let answer = app.descendants(matching: .any)["answer"].firstMatch
        XCTAssert(answer.waitForExistence(timeout: 5))
        answer.tap()
        answer.typeText("Ada L")
        capture("prompt")
        app.buttons["Send"].tap()
        XCTAssert(heading("Hello, Ada L.").waitForExistence(timeout: 5))

        // Typing part of a visited address offers it again.
        type(address: "two")
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS 'demo.example/two'")).firstMatch
        XCTAssert(suggestion.waitForExistence(timeout: 5))
        capture("suggestions")
        suggestion.tap()
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
    }

    func testTabsAndRestore() {
        app.launch()
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        openNewTab()
        // A new tab is ready for typing.
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        address.typeText("demo.example/two\n")
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        capture("tabs")
        app.buttons["All Tabs"].firstMatch.tap()
        XCTAssert(app.staticTexts["2 Tabs"].waitForExistence(timeout: 5))
        capture("overview")
        app.buttons["Done"].tap()

        app.terminate()
        app.launch()
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        app.buttons["All Tabs"].firstMatch.tap()
        XCTAssert(app.staticTexts["2 Tabs"].waitForExistence(timeout: 5))
    }

    /// Dragging a tab onto another one takes its place, in the strip and in the overview.
    func testTabsReorder() {
        app.launch()
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        for path in ["two", "three"] {
            openNewTab()
            address.typeText("demo.example/\(path)\n")
            XCTAssert(heading("Page /\(path)").waitForExistence(timeout: 5))
        }
        let isCompact = isNarrow
        if isCompact {
            app.buttons["All Tabs"].firstMatch.tap()
            XCTAssert(app.staticTexts["3 Tabs"].waitForExistence(timeout: 5))
        }
        func tab(_ path: String) -> XCUIElement { app.buttons["Close Page /\(path)"].firstMatch }
        func isBefore(_ a: String, _ b: String) -> Bool {
            let a = tab(a).frame, b = tab(b).frame
            return abs(a.minY - b.minY) < 20 ? a.minX < b.minX : a.minY < b.minY
        }
        XCTAssert(isBefore("one", "two") && isBefore("two", "three"))
        func body(_ path: String) -> XCUICoordinate {
            tab(path).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: isCompact ? -60 : 90, dy: isCompact ? 60 : 0))
        }
        body("one").press(forDuration: 0.6, thenDragTo: body("three"), withVelocity: .slow, thenHoldForDuration: 1)
        sleep(2)
        capture("reordered")
        XCTAssert(isBefore("two", "three") && isBefore("three", "one"), "The first tab should be the last now")
    }

    /// Holding New Tab lists closed tabs, and the tab bar can stay for a single tab.
    func testClosedTabsAndTabBar() {
        app.launch()
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        openNewTab()
        address.typeText("demo.example/two\n")
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        capture("toolbar")
        if isNarrow { app.buttons["All Tabs"].firstMatch.tap() }
        app.buttons["Close Page /two"].firstMatch.tap()
        if isNarrow { app.buttons["Done"].firstMatch.tap() }
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        app.buttons["New Tab"].firstMatch.press(forDuration: 1)
        let closed = app.buttons["Page /two"].firstMatch
        XCTAssert(closed.waitForExistence(timeout: 5))
        capture("closed-tabs")
        closed.tap()
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        guard !isNarrow else { return }

        app.buttons["Close Page /two"].firstMatch.tap()
        XCTAssert(app.buttons["Close Page /one"].firstMatch.waitForNonExistence(timeout: 5))
        func toggle() {
            app.buttons["Page"].firstMatch.tap()
            app.buttons["Always Show Tab Bar"].firstMatch.tap()
        }
        toggle()
        XCTAssert(app.buttons["Close Page /one"].firstMatch.waitForExistence(timeout: 5))
        capture("single-tab")
        toggle()
        XCTAssert(app.buttons["Close Page /one"].firstMatch.waitForNonExistence(timeout: 5))
        type(address: "demo.example/three\n")
        XCTAssert(heading("Page /three").waitForExistence(timeout: 5), "A tap on the address should start typing")
    }

    func testUp() {
        app.launch()
        type(address: "demo.example/docs/one\n")
        XCTAssert(heading("Page /docs/one").waitForExistence(timeout: 5))
        for name in ["Back", "Forward", "Up", "Bookmarks and History", "Page", "All Tabs", "New Tab"] {
            XCTAssert(app.buttons[name].firstMatch.isHittable, "\(name) should fit in the toolbar")
        }
        capture("up")
        app.buttons["Up"].firstMatch.tap()
        XCTAssert(heading("Page /docs/").waitForExistence(timeout: 5))
        app.buttons["Up"].firstMatch.tap()
        XCTAssert(heading("Page /").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Up"].firstMatch.isEnabled)
        app.buttons["Back"].firstMatch.tap()
        XCTAssert(heading("Page /docs/").waitForExistence(timeout: 5))
    }

    func testZoomAndSettings() {
        app.launch()
        type(address: "demo.example/one\n")
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Paragraph 1.'")).firstMatch
        XCTAssert(paragraph.waitForExistence(timeout: 5))
        let height = paragraph.frame.height
        app.pinch(withScale: 1.8, velocity: 1.5)
        sleep(2)
        XCTAssertGreaterThan(paragraph.frame.height, height * 1.2, "Pinching should enlarge the text")
        capture("zoomed")

        func openSettings() {
            app.buttons["Page"].firstMatch.tap()
            app.buttons["Settings…"].firstMatch.tap()
            XCTAssert(app.buttons["Lagrange"].waitForExistence(timeout: 5) || app.buttons["Certificates"].exists)
        }
        openSettings()
        capture("settings")
        app.buttons["Certificates"].firstMatch.tap()
        XCTAssert(app.staticTexts["No Certificates"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Add Certificate"].firstMatch.exists)
        app.buttons.matching(NSPredicate(format: "label IN {'Settings', 'Back'} AND identifier != 'chevron.backward'"))
            .allElementsBoundByIndex.last { $0.isHittable }?.tap()
        while !app.buttons["Lagrange"].isHittable { app.swipeUp(velocity: .slow) }
        app.buttons["Lagrange"].tap()
        app.buttons["Done"].firstMatch.tap()
        type(address: "garden.example\n")
        XCTAssert(heading("The Slow Garden").waitForExistence(timeout: 5))
        capture("lagrange")
        openSettings()
        while !app.buttons["Paper"].isHittable { app.swipeUp(velocity: .slow) }
        app.buttons["Paper"].tap()
        for _ in 0..<2 { app.swipeUp() }
        capture("settings-more")
        // A folded iPhone Duo hides the bar while scrolling down.
        if !app.buttons["Done"].exists { app.swipeDown() }
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
        capture("paper")
    }

    /// The icon before the address tells how a site is protected, and never moves the address.
    func testSiteInformation() {
        app.launch()
        let start = address.frame.minX
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        let button = app.buttons["Site Information"].firstMatch
        XCTAssertEqual(button.value as? String, "Encrypted")
        XCTAssertEqual(address.frame.minX, start, accuracy: 0.5)
        button.tap()
        XCTAssert(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'TLS 1.3' OR value CONTAINS 'TLS 1.3'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        capture("site-info")
        func showOwnCertificate() {
            // Short screens show it only after scrolling.
            if !app.buttons["own-certificate"].firstMatch.exists { app.swipeUp() }
        }
        showOwnCertificate()
        app.buttons["own-certificate"].firstMatch.tap()
        let name = app.textFields["certificate-name"]
        XCTAssert(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Ada")
        app.buttons["Create and Use"].tap()
        let signedIn = app.buttons["Certificate: Ada"].firstMatch
        XCTAssert(signedIn.waitForExistence(timeout: 5), "Both sheets should close")
        XCTAssertEqual(address.frame.minX, start, accuracy: 0.5)
        signedIn.tap()
        XCTAssert(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'TLS 1.3' OR value CONTAINS 'TLS 1.3'")).firstMatch.waitForExistence(timeout: 5))
        showOwnCertificate()
        XCTAssert(app.buttons["own-certificate"].firstMatch.waitForExistence(timeout: 5))
        capture("site-info-signed-in")
        if !app.buttons["Done"].exists { app.swipeDown() }
        app.buttons["Done"].firstMatch.tap()

        type(address: "gopher.example\n")
        XCTAssert(button.waitForExistence(timeout: 5))
        XCTAssertEqual(button.value as? String, "Not encrypted")
        XCTAssertEqual(address.frame.minX, start, accuracy: 0.5)
        button.tap()
        XCTAssert(app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Not Encrypted'")).firstMatch.waitForExistence(timeout: 5))
        capture("site-info-gopher")
    }

    /// The address field shows whether the page is bookmarked.
    func testBookmarkButton() {
        app.launch()
        XCTAssertFalse(app.buttons["Add Bookmark"].exists, "There is nothing to bookmark yet")
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        app.buttons["Add Bookmark"].firstMatch.tap()
        XCTAssert(app.buttons["Remove Bookmark"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "The button should not start typing")
        capture("bookmarked")
        type(address: "demo.example/two\n")
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Add Bookmark"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Remove Bookmark"].firstMatch.tap()
        XCTAssert(app.buttons["Add Bookmark"].firstMatch.waitForExistence(timeout: 5))
    }

    /// A second window on an iPad has tabs of its own.
    func testWindows() throws {
        app.launch()
        XCUIDevice.shared.hinge?.angle = 180
        sleep(2)
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        app.buttons["Page"].firstMatch.tap()
        let item = app.buttons["New Window"].firstMatch
        guard item.waitForExistence(timeout: 3) else { throw XCTSkip("One window at a time") }
        item.tap()
        sleep(3)
        capture("second-window")
        XCTAssert(app.staticTexts["Places to Start"].firstMatch.waitForExistence(timeout: 5))
        // Keyboard commands go to the new window.
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        app.typeKey("t", modifierFlags: .command)
        sleep(2)
        capture("second-tab")
        XCTAssertEqual(app.buttons.matching(identifier: "Close New Tab").count, 2)
    }

    func testCertificates() {
        app.launch()
        type(address: "demo.example/account\n")
        XCTAssert(app.buttons["Choose Certificate…"].waitForExistence(timeout: 5))
        capture("sign-in")
        app.buttons["Choose Certificate…"].tap()
        let name = app.textFields["certificate-name"]
        XCTAssert(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Ada")
        capture("certificate")
        app.buttons["Create and Use"].tap()
        XCTAssert(heading("Welcome, Ada").waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Certificate: Ada"].exists)
        capture("signed-in")

        // Outside its path the certificate isn't used.
        app.buttons["Leave"].firstMatch.tap()
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Certificate: Ada"].exists)

        // It comes from the keychain after a relaunch.
        XCUIDevice.shared.press(.home)
        app.terminate()
        app.launch()
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        type(address: "demo.example/account\n")
        XCTAssert(heading("Welcome, Ada").waitForExistence(timeout: 5))

        app.buttons["Bookmarks and History"].firstMatch.tap()
        app.buttons["Certificates"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'demo.example/account'")).firstMatch
        XCTAssert(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssert(app.buttons["Delete Certificate"].waitForExistence(timeout: 5))
        capture("certificate-detail")
        app.buttons["Delete Certificate"].tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssert(app.staticTexts["No Certificates"].waitForExistence(timeout: 5))
    }

    func testAbout() {
        app.launch()
        app.buttons["About Agena"].firstMatch.tap()
        XCTAssert(app.buttons["Privacy Policy"].firstMatch.waitForExistence(timeout: 5)
                  || app.links["Privacy Policy"].firstMatch.exists)
        app.buttons["Done"].firstMatch.tap()
    }

    /// Makes the App Store pictures. Run with `TEST_RUNNER_STORE=1`.
    func testStoreScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STORE"] != nil)
        app.launch()
        type(address: "library.example\n")
        XCTAssert(heading("The Reading Room").waitForExistence(timeout: 5))
        app.buttons["Add Bookmark"].firstMatch.tap()
        openNewTab()
        type(address: "gopher://museum.example\n")
        XCTAssert(app.buttons["The cellar: mainframes"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Add Bookmark"].firstMatch.tap()
        capture("store-2-gopher")
        openNewTab()
        type(address: "garden.example\n")
        XCTAssert(heading("The Slow Garden").waitForExistence(timeout: 5))
        app.buttons["Add Bookmark"].firstMatch.tap()
        sleep(1)
        capture("store-1-page")
        app.buttons["All Tabs"].firstMatch.tap()
        sleep(1)
        capture("store-3-tabs")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Bookmarks and History"].firstMatch.tap()
        sleep(1)
        capture("store-4-library")
        app.buttons["Done"].firstMatch.tap()
        type(address: "library.example/account\n")
        XCTAssert(app.buttons["Choose Certificate…"].waitForExistence(timeout: 5))
        app.buttons["Choose Certificate…"].tap()
        XCTAssert(app.textFields["certificate-name"].waitForExistence(timeout: 5))
        sleep(1)
        capture("store-5-certificate")
    }

    func testGopher() {
        app.launch()
        type(address: "gopher.example\n")
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Menu /'")).firstMatch
        XCTAssert(title.waitForExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, "gopher://gopher.example/")
        XCTAssertEqual(app.buttons["Site Information"].firstMatch.value as? String, "Not encrypted")
        XCTAssertLessThanOrEqual(title.frame.maxX, app.frame.maxX, "The menu should fit the screen")
        capture("gopher")
        app.buttons["Search"].firstMatch.tap()
        let answer = app.descendants(matching: .any)["answer"].firstMatch
        XCTAssert(answer.waitForExistence(timeout: 5))
        answer.tap()
        answer.typeText("cats")
        app.buttons["Send"].tap()
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Results for cats'")).firstMatch
            .waitForExistence(timeout: 5))
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        XCTAssertFalse(app.images["Not encrypted"].exists)
    }

    /// Back and Forward by swiping from the edges of the screen.
    func testHistorySwipes() {
        app.launch()
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        edgeSwipe(fromLeft: true)
        edgeSwipe(fromLeft: false)
        XCTAssert(heading("Page /one").isHittable, "There is nowhere to go")

        app.buttons["Second page"].firstMatch.tap()
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        edgeSwipe(fromLeft: true, distance: 0.2, hold: 0.5)
        XCTAssert(heading("Page /two").isHittable, "A short swipe should spring back")
        XCTAssertFalse(app.buttons["Forward"].firstMatch.isEnabled)

        // Over the block that scrolls sideways, the edge still belongs to Back.
        let block = app.descendants(matching: .any)["Wide"].firstMatch
        edgeSwipe(fromLeft: true, height: block.frame.midY / app.frame.height, hold: 3)
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Forward"].firstMatch.isEnabled)
        edgeSwipe(fromLeft: false)
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Back"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Forward"].firstMatch.isEnabled)
    }

    private func edgeSwipe(fromLeft: Bool, height: CGFloat = 0.5, distance: CGFloat = 0.7, hold: TimeInterval = 0) {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: fromLeft ? 0 : 1, dy: height))
            .withOffset(CGVector(dx: fromLeft ? 1 : -1, dy: 0))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: fromLeft ? distance : 1 - distance, dy: height))
        edge.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: hold)
        sleep(1)
    }

    /// The bottom address bar of narrow screens: ways to cancel typing, and swiping between tabs.
    func testCompactAddressBar() throws {
        app.launch()
        guard isNarrow else { throw XCTSkip("Needs a narrow screen") }
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        let first = "gemini://demo.example/one", second = "gemini://demo.example/two"

        func expectCancelled(_ way: String) {
            XCTAssert(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "\(way) should hide the keyboard")
            XCTAssertEqual(address.value as? String, first, "\(way) should bring the address back")
            XCTAssertFalse(app.buttons["Cancel"].exists)
        }
        type(address: "draft")
        capture("editing")
        app.buttons["Cancel"].tap()
        expectCancelled("Cancel")
        type(address: "draft")
        drag(dx: 0, dy: 120)
        expectCancelled("Swiping down")
        type(address: "draft")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
        expectCancelled("Scrolling the page")

        openNewTab()
        address.typeText("demo.example/two\n")
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        capture("before-swipe")
        drag(dx: 150, dy: 0, hold: 3)
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, first)
        drag(dx: 150, dy: 0)
        sleep(1)
        XCTAssertEqual(address.value as? String, first, "There is no tab before the first")
        drag(dx: -40, dy: 0, hold: 0.5)
        sleep(1)
        XCTAssertEqual(address.value as? String, first, "A short drag should not switch")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "A short drag should not start typing")
        drag(app.buttons["Reload"].firstMatch, dx: -200, dy: 0)
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        XCTAssertEqual(address.value as? String, second)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Swiping should not start typing")
        type(address: "demo.example/three\n")
        XCTAssert(heading("Page /three").waitForExistence(timeout: 5))
    }

    /// Switching between tabs brings back the exact position, and only the visible page reacts.
    func testTabsKeepPosition() throws {
        app.launch()
        guard isNarrow else { throw XCTSkip("Needs a narrow screen") }
        func scroll() { app.swipeUp(velocity: .slow); app.swipeUp(velocity: .slow); sleep(1) }
        func toTop(_ title: String) {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width / 2, dy: 8)).tap()
            sleep(2)
            XCTAssert(heading(title).isHittable, "Tapping the status bar should scroll to the top of \(title)")
        }
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        scroll()
        toTop("Page /one")
        scroll()
        let text = app.staticTexts.allElementsBoundByIndex.first {
            $0.label.hasPrefix("Paragraph") && $0.isHittable && $0.frame.minY > 200 }
        let frame = try XCTUnwrap(text).frame
        // The whole paragraph is too long for a query.
        let start = try XCTUnwrap(text).label.prefix(while: { $0 != "." }) + "."
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", String(start))).firstMatch
        openNewTab()
        address.typeText("demo.example/two\n")
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        XCTAssertFalse(paragraph.exists && paragraph.isHittable && paragraph.frame == frame)
        drag(dx: 200, dy: 0)
        XCTAssert(paragraph.waitForExistence(timeout: 5))
        capture("back")
        XCTAssertEqual(paragraph.frame.minY, frame.minY, accuracy: 1)
        drag(dx: -200, dy: 0)
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        scroll()
        toTop("Page /two")
        drag(dx: 200, dy: 0)
        XCTAssert(paragraph.waitForExistence(timeout: 5))
        XCTAssertEqual(paragraph.frame.minY, frame.minY, accuracy: 1)
    }

    private func drag(_ element: XCUIElement? = nil, dx: CGFloat, dy: CGFloat, hold: TimeInterval = 0) {
        let start = (element ?? address).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)),
                    withVelocity: .default, thenHoldForDuration: hold)
    }

    /// Folding must keep the scroll position, the typed address and the open tabs.
    func testFolding() throws {
        guard let hinge = XCUIDevice.shared.hinge else { throw XCTSkip("Needs an iPhone Duo") }
        hinge.angle = 0
        app.launch()
        type(address: "demo.example/one\n")
        XCTAssert(heading("Page /one").waitForExistence(timeout: 5))
        openNewTab()
        address.typeText("demo.example/two\n")
        XCTAssert(heading("Page /two").waitForExistence(timeout: 5))
        app.swipeUp()
        app.swipeUp()
        capture("closed")
        let visible = paragraphOnScreen()
        XCTAssertNotEqual(visible, 1)

        hinge.angle = .pi
        XCTAssert(app.buttons["Close Page /one"].waitForExistence(timeout: 10), "The tab strip should appear")
        XCTAssert(address.waitForExistence(timeout: 5), "The address field should stay visible")
        capture("open")
        XCTAssertLessThanOrEqual(abs(paragraphOnScreen() - visible), 2)

        openNewTab()
        address.typeText("demo.example/three\n")
        XCTAssert(heading("Page /three").waitForExistence(timeout: 5))

        hinge.angle = 0.6 * .pi
        sleep(2)
        // Tabs are normally 6 points apart. Half-open, one gap must be as wide as the fold.
        let tabs = ["one", "two", "three"].map { app.buttons["Page /\($0)"].firstMatch.frame }
        let gaps = zip(tabs, tabs.dropFirst()).map { $1.minX - $0.maxX }
        XCTAssertEqual(gaps.filter { $0 >= 38 }.count, 1, "No gap at the fold: \(tabs)")
        capture("half-open")

        address.tap()
        address.typeText("draft")
        hinge.angle = 0
        XCTAssert(app.buttons["Close Page /one"].waitForNonExistence(timeout: 10))
        XCTAssertEqual(address.value as? String, "draft")
        capture("closed-typing")
        app.typeText("ed")
        XCTAssertEqual(address.value as? String, "drafted", "Typing should continue after folding")
    }

    /// Whether the address bar is at the bottom.
    private var isNarrow: Bool { app.frame.width < 600 }

    private func openNewTab() {
        app.buttons["New Tab"].firstMatch.tap()
    }

    /// Number of the first paragraph whose top is on screen.
    private func paragraphOnScreen() -> Int {
        let frame = app.frame
        let labels = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Paragraph'"))
            .allElementsBoundByIndex.filter { $0.frame.minY >= frame.minY && $0.frame.minY < frame.maxY }
            .compactMap { Int($0.label.dropFirst(10).prefix { $0.isNumber }) }
        return labels.min() ?? -1
    }
}
