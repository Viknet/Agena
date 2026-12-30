#if os(macOS)
import AppKit
import SwiftUI

/// A tab on its way out of its window. It follows the pointer in a small panel, and the window
/// under the pointer makes room for it.
final class TabDragSession {
    private let browser: BrowserModel
    private let tab: Tab
    private var panel: NSPanel?
    private var target: BrowserModel?

    init(tab: Tab, browser: BrowserModel) {
        self.tab = tab
        self.browser = browser
    }

    isolated deinit { hide() }

    /// The pointer on the screen, from the event being handled.
    private var pointer: NSPoint {
        guard let event = NSApp.currentEvent, let window = event.window,
              [.leftMouseDragged, .leftMouseUp].contains(event.type) else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    func update() {
        let point = pointer
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.setFrameOrigin(NSPoint(x: point.x - panel.frame.width / 2, y: point.y - panel.frame.height / 2))
        panel.orderFront(nil)

        let target = otherBrowser(at: point)
        let index = target.map { target in
            target.window?.contentView.flatMap { content in
                target.window.map { content.convert($0.convertPoint(fromScreen: point), from: nil) }
            }.flatMap { target.strip?.index(at: $0, slots: target.tabs.count + 1) } ?? target.tabs.count
        }
        guard target !== self.target || target?.dropIndex != index else { return }
        withAnimation(.snappy(duration: 0.2)) {
            if target !== self.target { self.target?.dropIndex = nil }
            target?.dropIndex = index
        }
        self.target = target
    }

    /// The tab is back in its own strip, or the drag was cancelled.
    func hide() {
        panel?.close()
        panel = nil
        if let target { withAnimation(.snappy(duration: 0.2)) { target.dropIndex = nil } }
        target = nil
    }

    /// Lets go of the tab.
    /// - Parameter staysOverOwnWindow: Whether nothing should happen over the window it came from.
    func finish(staysOverOwnWindow: Bool = false, openWindow: OpenWindowAction) {
        update()
        let point = pointer, target = target, index = target?.dropIndex
        panel?.close()
        panel = nil
        self.target = nil
        if let target {
            target.dropIndex = nil
            target.adopt(tab, at: index)
            target.window?.makeKeyAndOrderFront(nil)
            return
        }
        guard let window = browser.window, !(staysOverOwnWindow && window.frame.contains(point)) else { return }
        // The pointer ends up over the tab.
        let origin = NSPoint(x: point.x - 120, y: point.y + 20 - window.frame.height)
        if browser.tabs.count == 1 {
            window.setFrameOrigin(origin)
        } else {
            let frame = NSRect(origin: origin, size: window.frame.size)
            openWindow(browser: browser.moveToNewWindow(tab, frame: NSStringFromRect(frame)))
        }
    }

    /// Another browser window, if it's the topmost of all windows there.
    private func otherBrowser(at point: NSPoint) -> BrowserModel? {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: panel?.windowNumber ?? 0)
        return browser.app.browsers.first {
            $0 !== browser && $0.window?.windowNumber == number && $0.window?.attachedSheet == nil
        }
    }

    private func makePanel() -> NSPanel {
        let view = NSHostingView(rootView: TabPill(title: tab.title).frame(width: 190).padding(12))
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: view.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        return panel
    }
}

/// Lies over the address while it isn't edited: a click starts editing, and a drag takes the tab along.
struct AddressDragArea: NSViewRepresentable {
    let browser: BrowserModel
    let onClick: () -> Void
    @Environment(\.openWindow) private var openWindow

    final class DragView: NSView {
        var browser: BrowserModel?
        var onClick: () -> Void = {}
        var openWindow: OpenWindowAction?
        private var start: NSPoint?
        private var onlyActivates = false
        private var session: TabDragSession?

        override var mouseDownCanMoveWindow: Bool { false }
        /// The tab can be dragged from a window in the background. A click only brings it forward.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            onlyActivates = true
            return true
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }

        override func mouseDown(with event: NSEvent) { start = event.locationInWindow }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let browser, browser.selectedTab.current != nil else { return }
            if session == nil {
                guard hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 5 else { return }
                session = TabDragSession(tab: browser.selectedTab, browser: browser)
            }
            session?.update()
        }

        override func mouseUp(with event: NSEvent) {
            defer {
                start = nil
                session = nil
                onlyActivates = false
            }
            if let session, let openWindow {
                session.finish(staysOverOwnWindow: true, openWindow: openWindow)
            } else if start != nil, !onlyActivates {
                onClick()
            }
        }

        /// Stands in for the text field's own menu.
        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            menu.autoenablesItems = false
            func add(_ title: String, _ action: Selector, isEnabled: Bool) {
                let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.target = self
                item.isEnabled = isEnabled
            }
            add(String(localized: "Copy Address"), #selector(copyAddress), isEnabled: browser?.selectedTab.current != nil)
            add(String(localized: "Paste"), #selector(pasteAddress), isEnabled: pasteboardText != nil)
            return menu
        }

        private var pasteboardText: String? {
            NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        @objc private func copyAddress() {
            if let url = browser?.selectedTab.current?.displayURL { Pasteboard.copy(url.string) }
        }

        @objc private func pasteAddress() {
            if let text = pasteboardText { browser?.addressDraft = text }
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {
        view.browser = browser
        view.onClick = onClick
        view.openWindow = openWindow
    }
}
#endif
