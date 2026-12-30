import AgenaCore
import SwiftUI

/// One tab as shown by every tab container.
struct TabItemView: View {
    enum Style { case strip, card }

    let browser: BrowserModel
    let tab: Tab
    let style: Style
    var onSelect: () -> Void = {}

    @State private var isHovered = false
    @Environment(\.openWindow) private var openWindow
    @CanOpenWindows private var canOpenWindows

    private var isSelected: Bool { tab === browser.selectedTab }

    var body: some View {
        Button {
            browser.select(tab)
            onSelect()
        } label: {
            switch style {
            case .strip:
                Text(verbatim: tab.title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(Color.primary.opacity(isSelected ? 1 : 0.7))
                    .lineLimit(1)
                    .padding(.horizontal, 30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.capsule)
            case .card: card
            }
        }
        .buttonStyle(.plain)
        .background {
            switch style {
            case .strip:
                if isSelected {
                    Capsule().fill(.tint.opacity(0.22)).strokeBorder(.tint.opacity(0.55), lineWidth: 1)
                } else if isHovered {
                    Capsule().fill(.primary.opacity(0.07))
                }
            case .card: RoundedRectangle(cornerRadius: 16).fill(.background.secondary)
            }
        }
        .overlay {
            if style == .card {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                                  lineWidth: isSelected ? 3 : 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: style == .strip ? .leading : .topTrailing) {
            Button("Close Tab", systemImage: "xmark") { browser.close(tab) }
                .labelStyle(.iconOnly)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                .frame(width: style == .strip ? 28 : 40, height: style == .strip ? 28 : 40)
                .contentShape(.rect)
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(tab.title)")
        }
        .contextMenu {
            Button("Close Tab", systemImage: "xmark") { browser.close(tab) }
            Button("Close Other Tabs") {
                browser.select(tab)
                browser.tabs.filter { $0 !== tab }.forEach(browser.close)
            }
            .disabled(browser.tabs.count == 1)
            if canOpenWindows {
                Button("Move to New Window", systemImage: "macwindow.badge.plus") {
                    onSelect()
                    openWindow(browser: browser.moveToNewWindow(tab))
                }
                .disabled(browser.tabs.count == 1)
            }
        }
        #if os(iOS)
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 18))
        #endif
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: "Move Left") { browser.move(tab, by: -1) }
        .accessibilityAction(named: "Move Right") { browser.move(tab, by: 1) }
        .onMiddleClick { browser.close(tab) }
        .onHover { isHovered = $0 }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: tab.title).font(.headline).lineLimit(2).padding(.trailing, 28)
            Text(verbatim: tab.current?.url.host ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(verbatim: tab.current?.page?.preview ?? "")
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(height: 170)
        .clipped()
        .contentShape(.rect(cornerRadius: 16))
    }
}

/// Where a window's tab strip is, for tabs that come from other windows.
nonisolated struct StripPosition: Equatable, Sendable {
    /// In the window, from its top left corner.
    var frame: CGRect
    var fold: ClosedRange<CGFloat>?
    var scrollOffset: CGFloat = 0

    /// The place under a point, or nil away from the strip.
    @MainActor func index(at point: CGPoint, slots: Int) -> Int? {
        guard frame.insetBy(dx: -20, dy: -14).contains(point) else { return nil }
        return index(x: point.x - frame.minX, slots: slots)
    }

    @MainActor func index(x: CGFloat, slots: Int) -> Int {
        if let frames = TabStrip.frames(count: slots, width: frame.width, fold: fold) {
            return frames.indices.min { distance(x, to: frames[$0]) < distance(x, to: frames[$1]) } ?? 0
        }
        return min(max(Int((x + scrollOffset) / (TabStrip.minimumWidth + TabStrip.spacing)), 0), slots - 1)
    }

    private func distance(_ x: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        max(range.lowerBound - x, x - range.upperBound, 0)
    }
}

/// Tabs in a row on a glass bar. They share the width until they get too narrow, then the row scrolls.
struct TabStrip: View {
    let browser: BrowserModel

    /// The setting that shows the strip even for a single tab.
    static let alwaysShownKey = "alwaysShowsTabBar"
    fileprivate static let minimumWidth: CGFloat = 130
    fileprivate static let spacing: CGFloat = 6
    #if os(macOS)
    private static let height: CGFloat = 28
    #else
    private static let height: CGFloat = 36
    #endif

    fileprivate static func frames(count: Int, width: CGFloat, fold: ClosedRange<CGFloat>?) -> [ClosedRange<CGFloat>]? {
        TabStripLayout.frames(count: count, width: width, fold: fold, spacing: spacing, minimum: minimumWidth)
    }

    #if os(macOS)
    /// A tab that follows the pointer. The model already has it at the nearest place.
    private struct Drag {
        let tab: Tab
        let start: CGFloat
        var distance: CGFloat = 0
        /// Far enough from the strip to leave the window.
        var isOutside = false
        let session: TabDragSession
    }

    @State private var drag: Drag?
    @GestureState private var isDragging = false
    @Environment(\.openWindow) private var openWindow
    #endif

    /// A line before a tab, unless the selected tab's outline already separates the two.
    @ViewBuilder private func separator(before tab: Tab) -> some View {
        if let index = browser.tabs.firstIndex(where: { $0 === tab }), index > 0,
           ![index, index - 1].contains(browser.selectedIndex) {
            Rectangle().fill(.separator).frame(width: 1, height: 16).offset(x: -(Self.spacing + 1) / 2)
        }
    }

    /// The gap for a tab from another window.
    private var placeholder: some View {
        Capsule().fill(.tint.opacity(0.12))
            .strokeBorder(.tint.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .transition(.opacity)
            .accessibilityHidden(true)
    }

    var body: some View {
        GeometryReader { proxy in
            let gap = browser.dropIndex.map { min($0, browser.tabs.count) }
            let slots = browser.tabs.count + (gap == nil ? 0 : 1)
            if let frames = Self.frames(count: slots, width: proxy.size.width, fold: proxy.verticalFold) {
                ZStack(alignment: .topLeading) {
                    if let gap {
                        placeholder.frame(width: frames[gap].upperBound - frames[gap].lowerBound)
                            .offset(x: frames[gap].lowerBound)
                    }
                    ForEach(Array(browser.tabs.enumerated()), id: \.element.id) { index, tab in
                        let slot = index + (gap.map { $0 <= index } == true ? 1 : 0)
                        item(tab, slot: slot, frames: frames).offset(x: frames[slot].lowerBound)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                let frames = (0..<slots).map { index in
                    let start = CGFloat(index) * (Self.minimumWidth + Self.spacing)
                    return start...(start + Self.minimumWidth)
                }
                ScrollViewReader { scroll in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Self.spacing) {
                            ForEach(Array(browser.tabs.enumerated()), id: \.element.id) { index, tab in
                                if index == gap { placeholder.frame(width: Self.minimumWidth) }
                                item(tab, slot: index + (gap.map { $0 <= index } == true ? 1 : 0), frames: frames)
                            }
                            if gap == browser.tabs.count { placeholder.frame(width: Self.minimumWidth) }
                        }
                    }
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, offset in
                        browser.strip?.scrollOffset = offset
                    }
                    .onChange(of: browser.selectedTab.id, initial: true) { _, id in scroll.scrollTo(id) }
                }
            }
        }
        .onGeometryChange(for: StripPosition.self) {
            StripPosition(frame: $0.frame(in: .global), fold: $0.verticalFold)
        } action: {
            browser.strip = StripPosition(frame: $0.frame, fold: $0.fold, scrollOffset: browser.strip?.scrollOffset ?? 0)
        }
        .onDisappear { browser.strip = nil }
        #if os(iOS)
        .onDrop(of: [.agenaTab], delegate: TabDrop(browser: browser) { location, slots in
            browser.strip?.index(x: location.x, slots: slots)
        })
        #endif
        .frame(height: Self.height)
        .clipShape(.capsule)
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        #if os(macOS)
        // Also when the system cancels the drag.
        .onChange(of: isDragging) { _, isDragging in
            guard !isDragging, let drag else { return }
            drag.session.hide()
            withAnimation(.snappy(duration: 0.2)) { self.drag = nil }
        }
        #endif
    }

    private func item(_ tab: Tab, slot: Int, frames: [ClosedRange<CGFloat>]) -> some View {
        let frame = frames[slot]
        return TabItemView(browser: browser, tab: tab, style: .strip)
            .frame(width: frame.upperBound - frame.lowerBound)
            #if os(macOS)
            .opacity(isDragged(tab) && drag?.isOutside == true ? 0.3 : 1)
            // Before the buttons, so that letting go over one doesn't press it.
            .highPriorityGesture(reordering(tab, frames: frames))
            .offset(x: isDragged(tab) ? dragPosition(frames) - frame.lowerBound : 0)
            .overlay(alignment: .leading) { if drag == nil { separator(before: tab) } }
            .zIndex(isDragged(tab) ? 1 : 0)
            #else
            .overlay(alignment: .leading) { separator(before: tab) }
            .tabDrag(tab, in: browser)
            #endif
    }

    #if os(macOS)
    private func isDragged(_ tab: Tab) -> Bool { drag?.tab === tab }

    /// The left edge of the dragged tab, which can't leave the row.
    private func dragPosition(_ frames: [ClosedRange<CGFloat>]) -> CGFloat {
        guard let drag, let last = frames.last else { return 0 }
        return min(max(drag.start + drag.distance, 0), last.lowerBound)
    }

    private func reordering(_ tab: Tab, frames: [ClosedRange<CGFloat>]) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                guard let index = browser.tabs.firstIndex(where: { $0 === tab }), frames.indices.contains(index)
                else { return }
                if drag == nil {
                    browser.select(tab)
                    drag = Drag(tab: tab, start: frames[index].lowerBound,
                                session: TabDragSession(tab: tab, browser: browser))
                }
                drag?.distance = value.translation.width
                let isOutside = abs(value.translation.height) > 40
                if isOutside { drag?.session.update() } else if drag?.isOutside == true { drag?.session.hide() }
                drag?.isOutside = isOutside
                guard !isOutside else { return }
                let position = dragPosition(frames)
                let nearest = frames.indices.min {
                    abs(frames[$0].lowerBound - position) < abs(frames[$1].lowerBound - position)
                }
                if let nearest, nearest != index {
                    withAnimation(.snappy(duration: 0.2)) { browser.move(tab, to: nearest) }
                }
            }
            .onEnded { _ in
                if let drag, drag.isOutside { drag.session.finish(openWindow: openWindow) }
            }
    }
    #endif
}

/// All tabs in a grid.
struct TabOverview: View {
    let browser: BrowserModel
    @Environment(\.dismiss) private var dismiss

    /// A cancellation item would be triggered by Esc on the Mac.
    private var newTabPlacement: ToolbarItemPlacement {
        #if os(macOS)
        .automatic
        #else
        .cancellationAction
        #endif
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    LazyVGrid(columns: FoldLayout.columns(
                        width: proxy.size.width - 32, fold: proxy.verticalFold, inset: 16), spacing: 16) {
                        ForEach(browser.tabs) { tab in
                            TabItemView(browser: browser, tab: tab, style: .card) { dismiss() }
                                #if os(iOS)
                                .tabDrag(tab, in: browser)
                                .onDrop(of: [.agenaTab], delegate: TabDrop(
                                    browser: browser, index: { _, _ in browser.tabs.firstIndex { $0 === tab } },
                                    reordering: .onEntry))
                                #endif
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle(browser.tabs.count == 1 ? "1 Tab" : "\(browser.tabs.count) Tabs")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: newTabPlacement) {
                    Button("New Tab", systemImage: "plus") {
                        dismiss()
                        browser.newTab()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        #if os(macOS)
        .frame(width: 640, height: 480)
        #endif
    }
}
