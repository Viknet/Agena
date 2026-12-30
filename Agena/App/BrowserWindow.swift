import SwiftUI

extension OpenWindowAction {
    static let browserID = "browser"

    func callAsFunction(browser id: UUID) { callAsFunction(id: Self.browserID, value: id) }
}

/// Whether the system lets the app open another window now.
@propertyWrapper
struct CanOpenWindows: DynamicProperty {
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var wrappedValue: Bool {
        #if os(iOS)
        // A folded iPhone Duo claims to support windows but refuses to open them.
        supportsMultipleWindows && (UIDevice.current.userInterfaceIdiom == .pad || sizeClass == .regular)
        #else
        supportsMultipleWindows
        #endif
    }
}

/// One window with its own tabs.
struct BrowserWindow: View {
    /// Asks for the window's model once, when the window first appears.
    private final class Holder { var browser: BrowserModel? }

    let app: AppModel
    let id: UUID
    @State private var holder = Holder()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismissWindow) private var dismissWindow
    #if os(iOS)
    @Environment(\.appearsActive) private var appearsActive
    #endif

    private var browser: BrowserModel {
        if let browser = holder.browser { return browser }
        #if os(macOS)
        let browser = app.browser(for: id)
        #else
        // On an iPad, windows can wait in the app switcher without being open.
        let isOnlyWindow = UIApplication.shared.openSessions.count <= 1
        let browser = app.browser(for: id, isOnlyWindow: isOnlyWindow)
        if isOnlyWindow { app.forgetWaitingWindows() }
        #endif
        holder.browser = browser
        return browser
    }

    var body: some View {
        let browser = browser
        BrowserView(browser: browser)
            #if os(macOS)
            .frame(minWidth: 600, minHeight: 360)
            .background { WindowObserver(browser: browser).accessibilityHidden(true) }
            // Addresses from other apps go to an open window instead of a new one.
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .task {
                // The system may be bringing back windows itself.
                try? await Task.sleep(for: .milliseconds(300))
                let windows = app.windowsToReopen()
                for id in windows { openWindow(browser: id) }
                if !windows.isEmpty { browser.window?.makeKeyAndOrderFront(nil) }
            }
            #else
            .onAppear {
                browser.closeWindow = { dismissWindow(id: OpenWindowAction.browserID, value: id) }
            }
            // Of windows side by side, only the one being used appears active.
            .onChange(of: scenePhase == .active && appearsActive, initial: true) { _, isActive in
                if isActive { app.markAsUsed(browser) }
            }
            #endif
    }
}

#if os(macOS)
import AppKit

/// Tells the model which window it is in, and when that window comes to the front or closes.
private struct WindowObserver: NSViewRepresentable {
    let browser: BrowserModel

    final class ObserverView: NSView {
        var browser: BrowserModel?
        private var observers: [any NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeObservers()
            guard let window, let browser else { return }
            browser.window = window
            browser.closeWindow = { [weak window] in window?.close() }
            // After SwiftUI has given the window its default place.
            DispatchQueue.main.async {
                browser.restoreFrame()
                // A new window starts in the address field, which only suits an empty one.
                if browser.selectedTab.displayedURL != nil { window.makeFirstResponder(nil) }
                // It may have come to the front before this view was in it.
                if window.isKeyWindow { browser.app.markAsUsed(browser) }
            }
            observe(NSWindow.didBecomeKeyNotification, of: window) { browser.app.markAsUsed(browser) }
            observe(NSWindow.willCloseNotification, of: window) { browser.app.close(browser) }
        }

        private func observe(_ name: Notification.Name, of window: NSWindow, action: @escaping @MainActor () -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { _ in
                MainActor.assumeIsolated { action() }
            })
        }

        private func removeObservers() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }

        isolated deinit { removeObservers() }
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.browser = browser
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {}
}
#endif
