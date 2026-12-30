import AgenaCore
import SwiftUI

/// Where the laid-out blocks are, relative to the visible area. Not observable, because it
/// changes with every scrolled frame.
private final class BlockTracker {
    var frames: [Int: CGRect] = [:]
    var offset: CGFloat = 0

    /// The block at the top edge. Nil at the top of the page.
    var anchor: ScrollAnchor? {
        guard let (block, frame) = frames.filter({ $0.value.minY <= 0 }).max(by: { $0.key < $1.key }),
              frame.height > 0 else { return nil }
        return ScrollAnchor(block: block, fraction: -frame.minY / frame.height)
    }
}

struct GemtextView: View {
    let browser: BrowserModel
    let tab: Tab
    let entry: Entry
    let document: GemtextDocument
    let language: String?

    @State private var position = ScrollPosition()
    @State private var tracker = BlockTracker()
    /// The page stays invisible until its old position is back, so that its top doesn't flash.
    @State private var isPositioned: Bool
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 17
    @Environment(\.openURL) private var openURL
    @Environment(\.layoutDirection) private var systemDirection

    init(browser: BrowserModel, tab: Tab, entry: Entry, document: GemtextDocument, language: String?) {
        self.browser = browser
        self.tab = tab
        self.entry = entry
        self.document = document
        self.language = language
        _isPositioned = State(initialValue: entry.scroll == nil)
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(document.blocks.enumerated()), id: \.offset) { index, block in
                        view(for: block)
                            .frame(maxWidth: 720, alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: {
                                tracker.frames[index] = $0
                                // A hidden tab keeps the position it was left at.
                                if isPositioned, browser.selectedTab === tab {
                                    entry.scroll = tracker.anchor
                                    browser.app.scrollChanged()
                                }
                            }
                            .onDisappear { tracker.frames[index] = nil }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
                tracker.offset = offset
            }
            .opacity(isPositioned ? 1 : 0)
            .task {
                if !isPositioned { await restorePosition(reader) }
                isPositioned = true
            }
        }
        .font(.system(size: textSize))
        .environment(\.layoutDirection, direction)
    }

    /// Brings the saved block into view, which gives it a real height, then corrects the offset.
    /// Requests made while the page is still being laid out can get lost, so each step is
    /// checked against the measured position.
    private func restorePosition(_ reader: ScrollViewProxy) async {
        guard let anchor = entry.scroll, document.blocks.indices.contains(anchor.block) else { return }
        var request: CGFloat?
        var lastError: CGFloat?
        var unchanged = 0
        for _ in 0..<40 {
            if let frame = tracker.frames[anchor.block] {
                let error = frame.minY + anchor.fraction * frame.height
                if abs(error) < 0.5 { return }
                unchanged = error == lastError ? unchanged + 1 : 0
                // After three frames without effect the page can't scroll any further.
                if request != nil, unchanged == 3 { return }
                if error != lastError {
                    request = (request ?? tracker.offset) + error
                    position.scrollTo(y: request!)
                }
                lastError = error
            } else {
                reader.scrollTo(anchor.block, anchor: .top)
            }
            try? await Task.sleep(for: .milliseconds(16))
            if Task.isCancelled { return }
        }
    }

    private var direction: LayoutDirection {
        guard let language else { return systemDirection }
        return Locale.Language(identifier: language).characterDirection == .rightToLeft
            ? .rightToLeft : .leftToRight
    }

    @ViewBuilder private func view(for block: GemtextBlock) -> some View {
        switch block {
        case .text(let text):
            Text(verbatim: text).lineSpacing(4).textSelection(.enabled)

        case .heading(let level, let text):
            Text(verbatim: text)
                .font(.system(size: textSize * [1.75, 1.4, 1.15][level - 1], weight: .bold))
                .padding(.top, level == 1 ? 8 : 12)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHeading([.h1, .h2, .h3][level - 1])

        case .list(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: "•").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(verbatim: item).textSelection(.enabled)
                    }
                }
            }

        case .quote(let text):
            Text(verbatim: text)
                .italic()
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.leading, 16)
                .overlay(alignment: .leading) { Capsule().fill(.tertiary).frame(width: 3) }

        case .link(let reference, let label):
            LinkRow(browser: browser, tab: tab, label: label ?? reference,
                    target: LinkTarget(reference, relativeTo: entry.url), openURL: openURL)

        case .menuText(let text, let columns):
            MenuText(text: text, columns: columns, size: textSize * 0.82)

        case .preformatted(let alt, let text):
            ScrollView(.horizontal) {
                Text(verbatim: text)
                    .font(.system(size: textSize * 0.82, design: .monospaced))
                    .fixedSize()
                    .textSelection(.enabled)
                    .padding(12)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .environment(\.layoutDirection, .leftToRight)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
            // Reading ASCII art aloud is useless when its author described it.
            .accessibilityElement(children: alt == nil ? .contain : .ignore)
            .accessibilityLabel(Text(verbatim: alt ?? "Preformatted text"))
        }
    }
}

/// Text of a Gopher menu. Its lines must not wrap, because they often form tables and drawings,
/// so narrow screens get smaller letters.
private struct MenuText: View {
    let text: String
    let columns: Int
    let size: CGFloat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach([1, 0.9, 0.8, 0.7, 0.65, 0.6, 0.55, 0.5, 0.45] as [CGFloat], id: \.self) { line(scale: $0) }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func line(scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // As wide as the widest line of the whole menu, so all its parts get the same size.
            Text(verbatim: String(repeating: "0", count: columns))
                .lineLimit(1)
                .fixedSize()
                .frame(height: 0)
                .hidden()
                .accessibilityHidden(true)
            Text(verbatim: text).textSelection(.enabled)
        }
        .font(.system(size: size * scale, design: .monospaced))
    }
}

private struct LinkRow: View {
    let browser: BrowserModel
    let tab: Tab
    let label: String
    let target: LinkTarget?
    let openURL: OpenURLAction

    @Environment(\.openWindow) private var openWindow
    @CanOpenWindows private var canOpenWindows

    private var isExternal: Bool { if case .external = target { true } else { false } }

    private var symbol: String {
        switch target {
        case .external: "arrow.up.right"
        // Gopher tells beforehand what a link leads to.
        case .page(.gopher(let url)):
            switch url.type {
            case "1": "folder"
            case "0": "doc.text"
            case "7": "magnifyingglass"
            case "g", "I", "p", ":": "photo"
            case "h": "globe"
            default: "arrow.down.circle"
            }
        default: "arrow.right"
        }
    }

    private var isUsable: Bool {
        switch target {
        case .page: true
        case .external(let url): LinkTarget.isAllowedExternally(url)
        case nil: false
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol)
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    // Symbols differ in width, but labels should line up.
                    .frame(minWidth: 16, alignment: .leading)
                    .accessibilityHidden(true)
                Text(verbatim: label)
                    .foregroundStyle(isUsable ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .multilineTextAlignment(.leading)
            }
            .padding(.vertical, 3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isUsable)
        .help(target?.string ?? "This link isn’t valid")
        .accessibilityAddTraits(.isLink)
        .accessibilityHint(isExternal ? "Opens in another app" : "")
        .onMiddleClick {
            if case .page(let url) = target { browser.openInNewTab(url, select: false) }
        }
        .contextMenu {
            if let target {
                if case .page(let url) = target {
                    Button("Open", systemImage: "arrow.right") { tab.open(url) }
                    Button("Open in New Tab", systemImage: "plus.square.on.square") {
                        browser.openInNewTab(url, select: false)
                    }
                    if canOpenWindows {
                        Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                            openWindow(browser: browser.app.newWindow(opening: url))
                        }
                    }
                } else if isUsable {
                    Button("Open in Another App", systemImage: "arrow.up.right", action: open)
                }
                Button("Copy Link", systemImage: "doc.on.doc") { Pasteboard.copy(target.string) }
                Section(target.string) {}
            }
        }
    }

    private func open() {
        guard let target else { return }
        if case .page(let url) = target, isCommandPressed {
            browser.openInNewTab(url, select: false)
        } else {
            tab.follow(target) { openURL($0) }
        }
    }
}
