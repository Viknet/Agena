import AgenaCore
import SwiftUI

#if os(macOS)
/// Takes over pages from other devices that SwiftUI doesn't pass on to a window.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var app: AppModel?
    /// Arrived before the first window.
    private var pending: NSUserActivity?

    func windowAppeared(in app: AppModel) {
        self.app = app
        if let pending { open(pending) }
        pending = nil
    }

    private func open(_ activity: NSUserActivity) {
        guard let browser = app?.front ?? app?.browsers.first else {
            pending = activity
            return
        }
        browser.window?.makeKeyAndOrderFront(nil)
        browser.continueReading(activity)
    }

    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == Handoff.activityType else { return false }
        open(userActivity)
        return true
    }
}
#endif

@main
struct AgenaApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif
    @State private var app = Self.makeModel()
    @Environment(\.scenePhase) private var scenePhase

    private static func makeModel() -> AppModel {
        #if os(macOS)
        // Agena has its own tabs.
        NSWindow.allowsAutomaticWindowTabbing = false
        #endif
        #if DEBUG
        if let demo = DemoContent.app() {
            DemoContent.running = demo
            return demo
        }
        #endif
        return AppModel()
    }

    var body: some Scene {
        WindowGroup(id: OpenWindowAction.browserID, for: UUID.self) { $id in
            BrowserWindow(app: app, id: id)
                #if os(macOS)
                .onAppear { delegate.windowAppeared(in: app) }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    app.terminate()
                }
                #endif
        } defaultValue: {
            UUID()
        }
        #if os(macOS)
        .defaultSize(width: 980, height: 760)
        #endif
        .commands { BrowserCommands(app: app) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { app.identities.refresh() } else { app.saveAll() }
        }

        #if os(macOS)
        Settings { SettingsView(app: app) }
        #endif
    }
}

/// The window that menu commands apply to. Commands ask for it when they are used, because
/// menus can be older than the latest change of windows.
private struct FrontWindow {
    let app: AppModel
    var browser: BrowserModel? { app.front }
    var tab: Tab? { browser?.selectedTab }
}

/// A view, because views notice changes that menus themselves don't.
private struct FrontWindowItems<Content: View>: View {
    let app: AppModel
    @ViewBuilder let content: (FrontWindow) -> Content

    var body: some View { content(FrontWindow(app: app)) }
}

struct BrowserCommands: Commands {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @AppStorage(TabStrip.alwaysShownKey) private var alwaysShowsTabBar = false

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            FrontWindowItems(app: app) { front in
                Button("New Tab", systemImage: "plus") {
                    if let browser = front.browser { browser.newTab() } else { openWindow(browser: UUID()) }
                }
                .keyboardShortcut("t")
                if supportsMultipleWindows {
                    Button("New Window", systemImage: "macwindow.badge.plus") { openWindow(browser: UUID()) }
                        .keyboardShortcut("n")
                }
                Button("Reopen Closed Tab") { front.browser?.reopenTab() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(front.browser?.canReopenTab != true)
                Button("Open Address…") { front.browser?.addressDraft = front.tab?.displayedURL?.string ?? "" }
                    .keyboardShortcut("l")
                Divider()
                Button("Close Tab") { closeTab(front.browser) }
                    .keyboardShortcut("w")
                #if os(macOS)
                Button("Close Window") { front.browser?.window?.performClose(nil) }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                #endif
            }
        }
        #if os(iOS)
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { app.front?.showsSettings = true }
                .keyboardShortcut(",")
        }
        #endif
        // The system’s Close item would take ⌘W.
        CommandGroup(replacing: .saveItem) {}

        CommandGroup(before: .toolbar) {
            FrontWindowItems(app: app) { front in
                Button("Reload Page") { front.tab?.reload() }
                    .keyboardShortcut("r")
                    .disabled(front.tab?.current == nil)
                Button("Stop Loading") { front.tab?.stop() }
                    .keyboardShortcut(".")
                    .disabled(front.tab?.isLoading != true)
                Button(front.tab?.showsSource == true ? "Hide Source" : "View Source") { front.tab?.showsSource.toggle() }
                    .keyboardShortcut("u")
                    .disabled(front.tab?.current?.page?.source == nil)
                Divider()
                Button("Zoom In") { app.style.zoomIn() }
                    .keyboardShortcut("+")
                Button("Zoom Out") { app.style.zoomOut() }
                    .keyboardShortcut("-")
                Button("Actual Size") { app.style.zoom = 1 }
                    .keyboardShortcut("0")
                Divider()
                Button("Show All Tabs") { front.browser?.showsOverview.toggle() }
                    .keyboardShortcut("\\", modifiers: [.command, .shift])
                Toggle("Always Show Tab Bar", isOn: $alwaysShowsTabBar)
                Divider()
            }
        }

        CommandMenu("Go") {
            FrontWindowItems(app: app) { front in
                Button("Back") { front.tab?.goBack() }
                    .keyboardShortcut("[")
                    .disabled(front.tab?.canGoBack != true)
                Button("Forward") { front.tab?.goForward() }
                    .keyboardShortcut("]")
                    .disabled(front.tab?.canGoForward != true)
                Button("Enclosing Folder") {
                    if let parent = front.tab?.current?.url.parent { front.tab?.open(parent) }
                }
                .keyboardShortcut(.upArrow)
                .disabled(front.tab?.current?.url.parent == nil)
                Divider()
                Button("Next Tab") { front.browser?.selectNeighbour(offset: 1) }
                    .keyboardShortcut(.tab, modifiers: .control)
                Button("Previous Tab") { front.browser?.selectNeighbour(offset: -1) }
                    .keyboardShortcut(.tab, modifiers: [.control, .shift])
                ForEach(1..<10) { number in
                    Button(number == 9 ? "Last Tab" : "Tab \(number)") { front.browser?.selectTab(number: number) }
                        .keyboardShortcut(KeyEquivalent(Character(String(number))))
                        .disabled(front.browser.map { number != 9 && number > $0.tabs.count } ?? true)
                }
            }
        }

        CommandMenu("Bookmarks") {
            FrontWindowItems(app: app) { front in
                Button(front.browser?.isBookmarked == true ? "Remove Bookmark" : "Add Bookmark") { front.browser?.toggleBookmark() }
                    .keyboardShortcut("d")
                    .disabled(front.tab?.current == nil)
                Button("Library…") { front.browser?.showsLibrary = true }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                Divider()
                ForEach(app.bookmarks.items.prefix(30)) { bookmark in
                    Button(bookmark.title) {
                        if let browser = front.browser { browser.open(bookmark.url) } else {
                            openWindow(browser: app.newWindow(opening: bookmark.url))
                        }
                    }
                }
            }
        }
    }

    /// Closing the only tab closes its window as well, where windows can be closed.
    private func closeTab(_ browser: BrowserModel?) {
        guard let browser else { return }
        let isLast = browser.tabs.count == 1
        browser.close(browser.selectedTab)
        #if os(macOS)
        if isLast, browser.window?.attachedSheet == nil { browser.window?.close() }
        #endif
    }
}
