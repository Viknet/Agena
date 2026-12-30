import AgenaCore
import SwiftUI

@main
struct AgenaApp: App {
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
    }
}

/// The window that menu commands apply to. Commands ask for it when they are used, because
/// menus can be older than the latest change of windows.
private struct FrontWindow {
    let app: AppModel
    let focused: BrowserModel?

    var browser: BrowserModel? {
        #if os(macOS)
        app.front
        #else
        // Tells windows side by side apart.
        focused ?? app.front
        #endif
    }

    var tab: Tab? { browser?.selectedTab }
}

private struct FrontWindowItems<Content: View>: View {
    let app: AppModel
    @FocusedValue(\.browser) private var focused
    @ViewBuilder let content: (FrontWindow) -> Content

    var body: some View { content(FrontWindow(app: app, focused: focused)) }
}

struct BrowserCommands: Commands {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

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
                Button("Show All Tabs") { front.browser?.showsOverview.toggle() }
                    .keyboardShortcut("\\", modifiers: [.command, .shift])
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
