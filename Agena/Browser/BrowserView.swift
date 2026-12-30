import AgenaCore
import SwiftUI

struct BrowserView: View {
    @Bindable var browser: BrowserModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL

    /// Depends on the width only, so it also follows an iPhone Duo as it folds.
    private var presentation: TabPresentation { sizeClass == .compact ? .overview : .strip }

    var body: some View {
        @Bindable var tab = browser.selectedTab

        NavigationStack {
            TabPages(browser: browser)
                #if os(iOS)
                // A window with a single tab has no strip to drop another window's tab on.
                .onDrop(of: [.agenaTab], delegate: TabDrop(browser: browser))
                #endif
                .safeAreaBar(edge: .top, spacing: 0) {
                    if presentation == .strip, browser.tabs.count > 1 { TabStrip(browser: browser) }
                }
                .overlay { SuggestionList(browser: browser, isCompact: presentation == .overview) }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if presentation == .overview {
                        CompactAddressBar(browser: browser)
                    }
                }
                .toolbar { toolbar }
                #if os(macOS)
                // The address field takes the title’s place.
                .toolbar(removing: .title)
                #endif
                .navigationTitle(tab.title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarVisibility(presentation == .overview ? .hidden : .visible, for: .navigationBar)
                #endif
        }
        // After an iPhone Duo unfolds, the reappearing top bar leaves out the address field unless
        // it is built anew. Nothing is lost: tabs, scroll position and draft live in the model.
        .id(presentation)
        .background { TabShortcuts(browser: browser) }
        .onOpenURL { url in
            #if os(macOS)
            // The system picks any window, but people expect the one they used last.
            let browser = browser.app.front ?? browser
            browser.window?.makeKeyAndOrderFront(nil)
            #endif
            browser.openFromSystem(url)
        }
        .sheet(isPresented: $browser.showsOverview) { TabOverview(browser: browser) }
        .sheet(isPresented: $browser.showsLibrary) { LibraryView(browser: browser) }
        .sheet(isPresented: $browser.showsAbout) { AboutView() }
        .sheet(item: $browser.identityRequest) { IdentityChooser(browser: browser, request: $0) }
        .sheet(item: $tab.prompt) { PromptView(tab: tab, prompt: $0) }
        .alert(leavesApp ? "Open in Another App?" : "Leave This Site?", isPresented: .init(
            get: { tab.externalURL != nil }, set: { if !$0 { tab.externalURL = nil } }
        ), presenting: tab.externalURL) { url in
            Button("Open") {
                if let page = try? PageURL(url) { tab.open(page) } else { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { url in
            Text(verbatim: url.absoluteString)
        }
    }

    /// A server can also redirect to a page that Agena shows itself, but without encryption.
    private var leavesApp: Bool {
        browser.selectedTab.externalURL.map { (try? PageURL($0)) == nil } ?? true
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        #if os(macOS)
        ToolbarItemGroup(placement: .navigation) { NavigationButtons(tab: browser.selectedTab) }
        ToolbarItem(placement: .principal) {
            AddressField(browser: browser)
                .padding(.horizontal, 10)
                .frame(minWidth: 180, idealWidth: 480, maxWidth: 680)
        }
        ToolbarItemGroup(placement: .primaryAction) { actionButtons }
        #else
        if presentation == .strip {
            ToolbarItemGroup(placement: .topBarLeading) { NavigationButtons(tab: browser.selectedTab) }
            ToolbarItem(placement: .principal) {
                AddressField(browser: browser)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 160, idealWidth: 560, maxWidth: 640, minHeight: 40)
                    .background(.quaternary.opacity(0.6), in: .capsule)
            }
            .staysHorizontal()
            ToolbarItemGroup(placement: .topBarTrailing) { actionButtons }
        } else {
            ToolbarItemGroup(placement: .bottomBar) {
                NavigationButtons(tab: browser.selectedTab)
                Spacer()
                libraryButton
                PageMenu(browser: browser)
                Spacer()
                overviewButton
            }
        }
        #endif
    }

    @ViewBuilder private var actionButtons: some View {
        libraryButton
        PageMenu(browser: browser)
        overviewButton
        Button("New Tab", systemImage: "plus") { browser.newTab() }
            .help("New Tab")
    }

    private var libraryButton: some View {
        Button("Bookmarks and History", systemImage: "book") { browser.showsLibrary = true }
            .help("Bookmarks and History")
    }

    private var overviewButton: some View {
        Button("All Tabs", systemImage: "square.on.square") { browser.showsOverview = true }
            .help("All Tabs")
            .accessibilityValue("\(browser.tabs.count) open")
    }
}

struct NavigationButtons: View {
    let tab: Tab

    var body: some View {
        Button("Back", systemImage: "chevron.backward") { tab.goBack() }
            .disabled(!tab.canGoBack)
            .help("Back")
        Button("Forward", systemImage: "chevron.forward") { tab.goForward() }
            .disabled(!tab.canGoForward)
            .help("Forward")
    }
}

/// Actions for the current page.
struct PageMenu: View {
    @Bindable var browser: BrowserModel
    @Environment(\.openWindow) private var openWindow
    @CanOpenWindows private var canOpenWindows

    var body: some View {
        let tab = browser.selectedTab
        Menu("Page", systemImage: "ellipsis") {
            Button(browser.isBookmarked ? "Remove Bookmark" : "Add Bookmark",
                   systemImage: browser.isBookmarked ? "bookmark.fill" : "bookmark") {
                browser.toggleBookmark()
            }
            .disabled(tab.current == nil)
            if let entry = tab.current {
                ShareLink(item: entry.displayURL.url)
                Button("Copy Address", systemImage: "doc.on.doc") {
                    Pasteboard.copy(entry.displayURL.string)
                }
            }
            if let url = browser.identityURL {
                Button("Certificate…", systemImage: "person.crop.circle") { browser.chooseIdentity(for: url) }
            }
            Divider()
            if let parent = tab.current?.url.parent {
                Button("Enclosing Folder", systemImage: "arrow.up") { tab.open(parent) }
            }
            Button(tab.showsSource ? "Hide Source" : "View Source",
                   systemImage: "chevron.left.forwardslash.chevron.right") {
                tab.showsSource.toggle()
            }
            .disabled(tab.current?.page?.source == nil)
            Divider()
            if canOpenWindows {
                Button("New Window", systemImage: "macwindow.badge.plus") { openWindow(browser: UUID()) }
            }
            Button("About Agena", systemImage: "info.circle") { browser.showsAbout = true }
        }
        .help("Page Actions")
    }
}
