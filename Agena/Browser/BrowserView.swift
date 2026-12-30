import AgenaCore
import SwiftUI

struct BrowserView: View {
    @Bindable var browser: BrowserModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @AppStorage(TabStrip.alwaysShownKey) private var alwaysShowsTabBar = false

    #if os(iOS)
    /// Like an iPhone mini.
    @State private var isVeryNarrow = false
    #endif
    #if os(macOS)
    @State private var windowWidth: CGFloat = 980
    @State private var hasAddressItem = true
    #endif

    /// Depends on the width only, so it also follows an iPhone Duo as it folds.
    private var presentation: TabPresentation { sizeClass == .compact ? .overview : .strip }

    var body: some View {
        @Bindable var tab = browser.selectedTab

        NavigationStack {
            TabPages(browser: browser)
                #if os(iOS)
                // A window with a single tab has no strip to drop another window's tab on.
                .onDrop(of: [.agenaTab], delegate: TabDrop(browser: browser, reordering: .never))
                #endif
                .safeAreaBar(edge: .top, spacing: 0) {
                    if presentation == .strip, alwaysShowsTabBar || browser.tabs.count > 1 || browser.dropIndex != nil { TabStrip(browser: browser) }
                }
                .overlay { SuggestionList(browser: browser, isCompact: presentation == .overview) }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if presentation == .overview {
                        CompactAddressBar(browser: browser)
                    }
                }
                .toolbar { toolbar }
                #if os(macOS)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
                .task(id: windowWidth) {
                    // After a sudden change of size the toolbar may have dropped the field before it
                    // became narrower, and doesn't try again until the item is new.
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, let toolbar = browser.window?.toolbar, toolbar.isVisible,
                          !toolbar.showsAddressField else { return }
                    hasAddressItem = false
                    try? await Task.sleep(for: .milliseconds(20))
                    hasAddressItem = true
                }
                // The address field takes the title’s place.
                .toolbar(removing: .title)
                #endif
                .navigationTitle(tab.title)
                #if os(iOS)
                .onGeometryChange(for: Bool.self) { $0.size.width < 390 } action: { isVeryNarrow = $0 }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarVisibility(presentation == .overview ? .hidden : .visible, for: .navigationBar)
                #endif
        }
        // After an iPhone Duo unfolds, the reappearing top bar leaves out the address field unless
        // it is built anew. Nothing is lost: tabs, scroll position and draft live in the model.
        .id(presentation)
        .background { TabShortcuts(browser: browser) }
        .onOpenURL { receiver.openFromSystem($0) }
        .onContinueUserActivity(Handoff.activityType) { receiver.continueReading($0) }
        .sheet(isPresented: $browser.showsOverview) { TabOverview(browser: browser) }
        .sheet(isPresented: $browser.showsLibrary) { LibraryView(browser: browser) }
        #if os(iOS)
        .sheet(isPresented: $browser.showsSettings) { SettingsView(app: browser.app) }
        #endif
        .sheet(isPresented: $browser.showsAbout) { AboutView() }
        .sheet(item: $browser.identityRequest) { IdentityChooser(browser: browser, request: $0) }
        .sheet(item: $browser.siteInfo) { SiteInfoView(browser: browser, request: $0) }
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

    /// The window for pages from other apps and devices.
    private var receiver: BrowserModel {
        #if os(macOS)
        // The system picks any window, but people expect the one they used last.
        let browser = browser.app.front ?? browser
        browser.window?.makeKeyAndOrderFront(nil)
        #endif
        return browser
    }

    /// A server can also redirect to a page that Agena shows itself, but without encryption.
    private var leavesApp: Bool {
        browser.selectedTab.externalURL.map { (try? PageURL($0)) == nil } ?? true
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        #if os(macOS)
        ToolbarItemGroup(placement: .navigation) { NavigationButtons(tab: browser.selectedTab) }
        if hasAddressItem {
            ToolbarItem(placement: .principal) {
                AddressField(browser: browser)
                    .padding(.horizontal, 10)
                    // The toolbar would leave out a flexible field instead of shrinking it.
                    .frame(width: min(max(windowWidth - 430, 160), 640))
            }
            .staysVisible()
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
            // Two groups, because every further gap would push buttons off small iPhones.
            ToolbarItemGroup(placement: .bottomBar) { NavigationButtons(tab: browser.selectedTab) }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            if isVeryNarrow {
                // As separate items they would each get a circle, and the last ones an overflow menu.
                ToolbarItem(placement: .bottomBar) {
                    HStack(spacing: 0) {
                        Group {
                            libraryButton
                            PageMenu(browser: browser)
                            overviewButton
                        }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                    }
                }
            } else {
                ToolbarItemGroup(placement: .bottomBar) {
                    libraryButton
                    PageMenu(browser: browser)
                    overviewButton
                }
            }
        }
        #endif
    }

    @ViewBuilder private var actionButtons: some View {
        libraryButton
        PageMenu(browser: browser)
        overviewButton
        NewTabButton(browser: browser)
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
        Button("Up", systemImage: "chevron.up") { tab.goUp() }
            .disabled(!tab.canGoUp)
            .help("Up to the Enclosing Folder")
    }
}

/// Opens a tab. A long press offers the tabs that were closed.
struct NewTabButton: View {
    let browser: BrowserModel

    var body: some View {
        Menu("New Tab", systemImage: "plus") {
            Section("Recently Closed") {
                let tabs = browser.app.closedTabs
                if tabs.isEmpty { Text("No Closed Tabs") }
                ForEach(tabs.indices.suffix(10).reversed(), id: \.self) { index in
                    let entry = tabs[index].entries[min(max(tabs[index].index, 0), tabs[index].entries.count - 1)]
                    Button(entry.title) { browser.reopenTab(at: index) }
                }
            }
        } primaryAction: {
            browser.newTab()
        }
        .menuIndicator(.hidden)
        .help("New Tab. Hold for closed tabs.")
    }
}

/// Actions for the current page.
struct PageMenu: View {
    @Bindable var browser: BrowserModel
    @Environment(\.openWindow) private var openWindow
    @CanOpenWindows private var canOpenWindows
    #if os(iOS)
    /// Whether the window has room for the tab bar.
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage(TabStrip.alwaysShownKey) private var alwaysShowsTabBar = false
    #endif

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
            if tab.displayedURL != nil {
                Button("Site Information…", systemImage: "lock") { browser.showSiteInfo() }
            }
            Divider()
            Button(tab.showsSource ? "Hide Source" : "View Source",
                   systemImage: "chevron.left.forwardslash.chevron.right") {
                tab.showsSource.toggle()
            }
            .disabled(tab.current?.page?.source == nil)
            Divider()
            if canOpenWindows {
                Button("New Window", systemImage: "macwindow.badge.plus") { openWindow(browser: UUID()) }
            }
            #if os(iOS)
            if sizeClass != .compact { Toggle("Always Show Tab Bar", isOn: $alwaysShowsTabBar) }
            Button("Settings…", systemImage: "gearshape") { browser.showsSettings = true }
            #else
            SettingsLink { Label("Settings…", systemImage: "gearshape") }
            #endif
            Button("About Agena", systemImage: "info.circle") { browser.showsAbout = true }
        }
        .help("Page Actions")
    }
}
