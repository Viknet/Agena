import SwiftUI

/// The address bar at the bottom of narrow screens. Swiping it sideways switches tabs,
/// and swiping it down cancels typing.
struct CompactAddressBar: View {
    let browser: BrowserModel

    private struct Drag {
        var isHorizontal: Bool
        var distance: CGFloat
    }

    @GestureState(resetTransaction: Transaction(animation: .snappy(duration: 0.25)))
    private var drag: Drag?
    /// Where the bar slides to after a swipe, before the other tab takes its place.
    @State private var settledOffset: CGFloat = 0
    @State private var width: CGFloat = 0

    private let gap: CGFloat = 16
    private var isEditing: Bool { browser.addressDraft != nil }

    private var offset: CGFloat {
        guard let drag, drag.isHorizontal else { return settledOffset }
        // Without a tab on that side the bar resists.
        return neighbour(for: drag.distance) == nil ? drag.distance / 4 : drag.distance
    }

    var body: some View {
        HStack(spacing: 8) {
            AddressField(browser: browser, isCompact: true)
                .padding(.horizontal, 12)
                .frame(height: 48)
                .glassEffect(.regular.interactive(), in: .capsule)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .overlay { if offset != 0 { neighbours } }
                .offset(x: offset)
                // The bar follows the finger, so to the text field a swipe looks like a tap.
                // This area stays in place and can tell the difference.
                .contentShape(.rect)
                .gesture(TapGesture().onEnded {
                    browser.addressDraft = browser.selectedTab.displayedURL?.string ?? ""
                }, isEnabled: !isEditing)

            if isEditing {
                Button { browser.addressDraft = nil } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 48, height: 48)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Cancel")
                .transition(.scale.combined(with: .opacity))
            } else {
                NewTabButton(browser: browser)
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 48, height: 48)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: isEditing)
        .padding(.horizontal, gap)
        .padding(.vertical, 8)
        .contentShape(.rect)
        // Before other gestures, so that a swipe that starts on Reload doesn't also reload.
        .highPriorityGesture(tabSwipe, isEnabled: !isEditing)
        // Together with others, because sideways movement belongs to the text cursor.
        .simultaneousGesture(cancelSwipe, isEnabled: isEditing)
    }

    private var tabSwipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($drag) { value, drag, _ in
                let size = value.translation
                // The first movement decides the direction for the whole swipe.
                let isHorizontal = drag?.isHorizontal ?? (abs(size.width) > abs(size.height))
                drag = Drag(isHorizontal: isHorizontal, distance: size.width)
            }
            .onChanged { value in
                // Its page gets built during the swipe, unless it already is.
                if let tab = neighbour(for: value.translation.width) { browser.prepare(tab) }
            }
            .onEnded { value in
                let size = value.translation
                guard abs(size.width) > abs(size.height),
                      abs(size.width) > width / 3 || abs(value.predictedEndTranslation.width) > width / 2,
                      let tab = neighbour(for: size.width) else { return }
                slide(to: tab, direction: size.width < 0 ? -1 : 1)
            }
    }

    private var cancelSwipe: some Gesture {
        DragGesture(minimumDistance: 12).onEnded { value in
            let size = value.translation
            if size.height > 24, size.height > 2 * abs(size.width) { browser.addressDraft = nil }
        }
    }

    private func slide(to tab: Tab, direction: CGFloat) {
        withAnimation(.snappy(duration: 0.2), completionCriteria: .logicallyComplete) {
            settledOffset = direction * (width + gap)
        } completion: {
            settledOffset = 0
            if browser.tabs.contains(where: { $0 === tab }) { browser.select(tab) }
        }
    }

    /// The tab that a swipe brings in: the next one from the right, the previous from the left.
    private func neighbour(for distance: CGFloat) -> Tab? {
        let index = browser.selectedIndex + (distance < 0 ? 1 : -1)
        return browser.tabs.indices.contains(index) ? browser.tabs[index] : nil
    }

    private var neighbours: some View {
        ZStack {
            ForEach([-1, 1] as [CGFloat], id: \.self) { side in
                if let tab = neighbour(for: -side) {
                    Text(verbatim: tab.displayedURL?.string ?? tab.title)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .frame(height: 48)
                        .glassEffect(.regular, in: .capsule)
                        .offset(x: side * (width + gap))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
