import SwiftUI

enum HistoryDirection { case back, forward }

/// The current page of a tab. During a Back or Forward swipe the neighbouring page is there as
/// well, and it stays in place when the swipe ends, so nothing has to be laid out again.
struct HistoryPages: View {
    let browser: BrowserModel
    let tab: Tab

    struct Swipe {
        let direction: HistoryDirection
        let start: Entry.ID?
        /// From 0 at rest to 1 when the other page has taken over.
        var progress: CGFloat = 0
    }

    @State private var swipe: Swipe?
    @State private var width: CGFloat = 1

    /// Oldest first, so newer pages lie on top of older ones.
    private var visible: [Entry] {
        let neighbour = swipe.flatMap { tab.neighbour($0.direction) }
        return [swipe?.direction == .back ? neighbour : nil, tab.current,
                swipe?.direction == .forward ? neighbour : nil].compactMap(\.self)
    }

    private func offset(of entry: Entry) -> CGFloat {
        guard let swipe else { return 0 }
        let isCurrent = entry === tab.current
        // The upper page moves with the finger, the lower one more slowly.
        return switch (swipe.direction, isCurrent) {
        case (.back, true): swipe.progress * width
        case (.back, false): (swipe.progress - 1) * width * 0.3
        case (.forward, true): -swipe.progress * width * 0.3
        case (.forward, false): (1 - swipe.progress) * width
        }
    }

    @Environment(\.colorScheme) private var scheme
    private var pageColor: Color { browser.app.style.colors(for: scheme).background?.color ?? .page }

    var body: some View {
        ZStack {
            ForEach(visible) { entry in
                EntryPage(browser: browser, tab: tab, entry: entry)
                    .background {
                        if swipe != nil {
                            pageColor.shadow(color: .black.opacity(0.2), radius: 8).ignoresSafeArea()
                        }
                    }
                    .offset(x: offset(of: entry))
                    .allowsHitTesting(entry === tab.current)
                    .accessibilityHidden(entry !== tab.current)
            }
        }
        .onGeometryChange(for: CGFloat.self) { max($0.size.width, 1) } action: { width = $0 }
        .historySwipe(HistorySwipeHandler(
            canSwipe: { browser.selectedTab === tab && browser.addressDraft == nil && tab.neighbour($0) != nil },
            update: update, settle: settle))
    }

    private func update(_ direction: HistoryDirection, _ progress: CGFloat) {
        if swipe == nil { swipe = Swipe(direction: direction, start: tab.current?.id) }
        guard swipe?.direction == direction else { return }
        swipe?.progress = min(max(progress, 0), 1)
    }

    /// Slides to the other page, or back to the current one.
    private func settle(_ commits: Bool) {
        guard swipe != nil else { return }
        withAnimation(.snappy(duration: 0.25), completionCriteria: .logicallyComplete) {
            swipe?.progress = commits ? 1 : 0
        } completion: {
            guard let swipe else { return }
            self.swipe = nil
            // The page may have changed meanwhile, for example because a load finished.
            guard commits, tab.current?.id == swipe.start else { return }
            switch swipe.direction {
            case .back: tab.goBack()
            case .forward: tab.goForward()
            }
        }
    }
}

private extension Color {
    #if os(macOS)
    static let page = Color(nsColor: .windowBackgroundColor)
    #else
    static let page = Color(uiColor: .systemBackground)
    #endif
}
