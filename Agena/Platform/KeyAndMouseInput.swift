import SwiftUI
#if os(macOS)
import AppKit
#endif

/// ⇧⌘[ and ⇧⌘] switch tabs in addition to the menu's ⌃⇥, because a menu item
/// can only have one shortcut.
struct TabShortcuts: View {
    let browser: BrowserModel

    var body: some View {
        #if os(macOS)
        KeyMonitor { event in
            // ⌘+ without ⇧, as on keyboards where plus shares a key with the equals sign.
            if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
               event.charactersIgnoringModifiers == "=" {
                browser.app.style.zoomIn()
                return true
            }
            guard let offset = tabOffset(for: event) else { return false }
            browser.selectNeighbour(offset: offset)
            return true
        }
        .accessibilityHidden(true)
        #else
        Group {
            Button("") { browser.selectNeighbour(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Button("") { browser.selectNeighbour(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("") { browser.app.style.zoomIn() }.keyboardShortcut("=")
        }
        .opacity(0)
        .accessibilityHidden(true)
        #endif
    }

    #if os(macOS)
    /// Goes by the key's position as well as its character, so the shortcuts also work
    /// with keyboard layouts that have no brackets.
    private func tabOffset(for event: NSEvent) -> Int? {
        let tab: UInt16 = 48, leftBracket: UInt16 = 33, rightBracket: UInt16 = 30
        let characters = event.charactersIgnoringModifiers ?? ""
        switch event.modifierFlags.intersection([.command, .shift, .control, .option]) {
        case .control where event.keyCode == tab: return 1
        case [.control, .shift] where event.keyCode == tab: return -1
        case [.command, .shift] where event.keyCode == rightBracket || ["]", "}"].contains(characters): return 1
        case [.command, .shift] where event.keyCode == leftBracket || ["[", "{"].contains(characters): return -1
        default: return nil
        }
    }
    #endif
}

extension View {
    /// Handles Esc even while a search field has focus, which would otherwise swallow it.
    func onEscape(isEnabled: Bool, perform action: @escaping () -> Void) -> some View {
        #if os(macOS)
        background {
            KeyMonitor { event in
                guard isEnabled, event.keyCode == 53 else { return false }
                action()
                return true
            }
            .accessibilityHidden(true)
        }
        #else
        self
        #endif
    }

    /// Runs an action for a click with the middle mouse button. Only on the Mac.
    func onMiddleClick(perform action: @escaping () -> Void) -> some View {
        #if os(macOS)
        overlay { MiddleClickArea(action: action).accessibilityHidden(true) }
        #else
        self
        #endif
    }
}

#if os(macOS)
/// Offers the window's key presses to a handler before the menu and the focused view get them.
private struct KeyMonitor: NSViewRepresentable {
    /// Returns true when it used the event.
    let handler: (NSEvent) -> Bool

    final class MonitorView: NSView {
        var handler: (NSEvent) -> Bool = { _ in false }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window, event.window === window, window.attachedSheet == nil,
                      handler(event) else { return event }
                return nil
            }
        }

        private func removeMonitor() {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }

        isolated deinit { removeMonitor() }
    }

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.handler = handler }
}

/// Covers a view but takes only middle clicks. Everything else goes to the view below.
private struct MiddleClickArea: NSViewRepresentable {
    let action: () -> Void

    final class ClickView: NSView {
        var action: () -> Void = {}

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.buttonNumber == 2,
                  [.otherMouseDown, .otherMouseUp, .otherMouseDragged].contains(event.type)
            else { return nil }
            return super.hitTest(point)
        }

        override func otherMouseDown(with event: NSEvent) {
            if event.buttonNumber != 2 { super.otherMouseDown(with: event) }
        }

        override func otherMouseUp(with event: NSEvent) {
            guard event.buttonNumber == 2 else { return super.otherMouseUp(with: event) }
            // Moving away before letting go cancels, as with any button.
            if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
        }
    }

    func makeNSView(context: Context) -> ClickView { ClickView() }
    func updateNSView(_ view: ClickView, context: Context) { view.action = action }
}
#endif
