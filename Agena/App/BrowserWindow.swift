import SwiftUI

extension FocusedValues {
    /// The browser of the window that has the keyboard, for windows side by side on an iPad.
    @Entry var browser: BrowserModel?
}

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
            .focusedSceneValue(\.browser, browser)
            #if os(macOS)
            .frame(minWidth: 520, minHeight: 360)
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
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { app.markAsUsed(browser) }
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
            // After SwiftUI has given the window its default place.
            DispatchQueue.main.async {
                browser.restoreFrame()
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
