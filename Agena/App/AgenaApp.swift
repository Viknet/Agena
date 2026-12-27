import AgenaCore
import SwiftUI

@main
struct AgenaApp: App {
    @State private var browser = Self.makeBrowser()
    @Environment(\.scenePhase) private var scenePhase

    private static func makeBrowser() -> BrowserModel {
        #if DEBUG
        if let demo = DemoContent.browser() {
            DemoContent.running = demo
            return demo
        }
        #endif
        return BrowserModel()
    }

    var body: some Scene {
        scene
            .commands { BrowserCommands(browser: browser) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { browser.identities.refresh() } else { browser.saveAll() }
            }
    }

    #if os(macOS)
    private var scene: some Scene {
        Window("Agena", id: "browser") {
            BrowserView(browser: browser)
                .frame(minWidth: 520, minHeight: 360)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    browser.saveAll()
                }
        }
        .defaultSize(width: 980, height: 760)
    }
    #else
    private var scene: some Scene {
        WindowGroup { BrowserView(browser: browser) }
    }
    #endif
}

struct BrowserCommands: Commands {
    let browser: BrowserModel

    var body: some Commands {
        let tab = browser.selectedTab

        CommandGroup(replacing: .newItem) {
            Button("New Tab", systemImage: "plus") { browser.newTab() }
                .keyboardShortcut("t")
            Button("Reopen Closed Tab") { browser.reopenTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!browser.canReopenTab)
            Button("Open Address…") { browser.addressDraft = tab.displayedURL?.string ?? "" }
                .keyboardShortcut("l")
            Divider()
            Button("Close Tab") { browser.close(tab) }
                .keyboardShortcut("w")
        }
        // The system’s Close item would take ⌘W.
        CommandGroup(replacing: .saveItem) {}

        CommandGroup(before: .toolbar) {
            Button("Reload Page") { tab.reload() }
                .keyboardShortcut("r")
                .disabled(tab.current == nil)
            Button("Stop Loading") { tab.stop() }
                .keyboardShortcut(".")
                .disabled(!tab.isLoading)
            Button(tab.showsSource ? "Hide Source" : "View Source") { tab.showsSource.toggle() }
                .keyboardShortcut("u")
                .disabled(tab.current?.page?.source == nil)
            Button("Show All Tabs") { browser.showsOverview.toggle() }
                .keyboardShortcut("\\", modifiers: [.command, .shift])
            Divider()
        }

        CommandMenu("Go") {
            Button("Back") { tab.goBack() }
                .keyboardShortcut("[")
                .disabled(!tab.canGoBack)
            Button("Forward") { tab.goForward() }
                .keyboardShortcut("]")
                .disabled(!tab.canGoForward)
            Button("Enclosing Folder") {
                if let parent = tab.current?.url.parent { tab.open(parent) }
            }
            .keyboardShortcut(.upArrow)
            .disabled(tab.current?.url.parent == nil)
            Divider()
            Button("Next Tab") { browser.selectNeighbour(offset: 1) }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Previous Tab") { browser.selectNeighbour(offset: -1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            ForEach(1..<10) { number in
                Button(number == 9 ? "Last Tab" : "Tab \(number)") { browser.selectTab(number: number) }
                    .keyboardShortcut(KeyEquivalent(Character(String(number))))
                    .disabled(number != 9 && number > browser.tabs.count)
            }
        }

        CommandMenu("Bookmarks") {
            Button(browser.isBookmarked ? "Remove Bookmark" : "Add Bookmark") { browser.toggleBookmark() }
                .keyboardShortcut("d")
                .disabled(tab.current == nil)
            Button("Library…") { browser.showsLibrary = true }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Divider()
            ForEach(browser.bookmarks.items.prefix(30)) { bookmark in
                Button(bookmark.title) { browser.open(bookmark.url) }
            }
        }
    }
}
