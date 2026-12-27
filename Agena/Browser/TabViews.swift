import AgenaCore
import SwiftUI

/// One tab as shown by every tab container.
struct TabItemView: View {
    enum Style { case strip, card }

    let browser: BrowserModel
    let tab: Tab
    let style: Style
    var onSelect: () -> Void = {}

    private var isSelected: Bool { tab === browser.selectedTab }

    var body: some View {
        Button {
            browser.select(tab)
            onSelect()
        } label: {
            switch style {
            case .strip:
                Text(verbatim: tab.title)
                    .font(.callout)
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
            case .strip: Capsule().fill(.primary.opacity(isSelected ? 0.12 : 0.04))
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
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onMiddleClick { browser.close(tab) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: tab.title).font(.headline).lineLimit(2).padding(.trailing, 28)
            Text(verbatim: tab.current?.url.host ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(verbatim: String(tab.current?.page?.source?.prefix(400) ?? ""))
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

/// Tabs in a row. They share the width until they get too narrow, then the row scrolls.
struct TabStrip: View {
    let browser: BrowserModel

    private static let minimumWidth: CGFloat = 130
    private static let spacing: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let frames = TabStripLayout.frames(
                count: browser.tabs.count, width: proxy.size.width, fold: proxy.verticalFold,
                spacing: Self.spacing, minimum: Self.minimumWidth)
            if let frames {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(zip(browser.tabs, frames)), id: \.0.id) { tab, frame in
                        TabItemView(browser: browser, tab: tab, style: .strip)
                            .frame(width: frame.upperBound - frame.lowerBound)
                            .offset(x: frame.lowerBound)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Self.spacing) {
                            ForEach(browser.tabs) { tab in
                                TabItemView(browser: browser, tab: tab, style: .strip)
                                    .frame(width: Self.minimumWidth)
                            }
                        }
                    }
                    .onChange(of: browser.selectedTab.id, initial: true) { _, id in scroll.scrollTo(id) }
                }
            }
        }
        .frame(height: 32)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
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
