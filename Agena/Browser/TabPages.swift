import SwiftUI

/// The pages of all live tabs on top of each other. Only the selected one is visible. The others
/// stay laid out at their scroll positions, so switching to them has nothing left to build.
struct TabPages: View {
    let browser: BrowserModel
    @State private var width: CGFloat = 0

    /// Whatever changes the tabs that should be ready.
    private struct Situation: Equatable {
        let selected: Tab.ID
        let tabs: [Tab.ID]
        let width: CGFloat
        let style: PageStyle
    }

    var body: some View {
        ZStack {
            ForEach(browser.liveTabs) { tab in
                let isSelected = tab === browser.selectedTab
                TabContentView(browser: browser, tab: tab)
                    #if os(iOS)
                    // Scrolling the page ends typing. The system's own way, `.immediately`, cuts off the
                    // keyboard's animation, and sometimes brings the keyboard back afterwards.
                    // This belongs to each tab, because it follows only one scroll view.
                    .scrollDismissesKeyboard(.never)
                    .onScrollPhaseChange { _, phase in
                        if phase == .interacting, browser.addressDraft != nil { browser.addressDraft = nil }
                    }
                    #endif
                    .opacity(isSelected ? 1 : 0)
                    .animation(nil, value: isSelected)
                    .zIndex(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
            }
        }
        // Laying out every hidden page for each step of a resize would make it stutter.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
            width = $0
            browser.releaseHiddenTabs()
        }
        .task(id: Situation(selected: browser.selectedTab.id, tabs: browser.tabs.map(\.id), width: width,
                            style: browser.app.style)) {
            await browser.prepareTabs()
        }
        .overlay(alignment: .top) { ZoomIndicator(zoom: browser.app.style.zoom) }
        #if os(macOS)
        // Otherwise keys and Copy would still go to the page that was just hidden.
        .onChange(of: browser.selectedTab.id) {
            guard let window = NSApp.keyWindow, let view = window.firstResponder as? NSView,
                  (view as? NSText)?.isFieldEditor != true else { return }
            window.makeFirstResponder(nil)
        }
        #else
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didReceiveMemoryWarningNotification)) { _ in browser.releaseHiddenTabs() }
        #endif
    }
}
