import AgenaCore
import SwiftUI

/// Where the laid-out blocks are, relative to the visible area. Not observable, because it
/// changes with every scrolled frame.
private final class BlockTracker {
    var frames: [Int: CGRect] = [:]
    var offset: CGFloat = 0
    /// The style that the current position belongs to.
    var style: PageStyle?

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
    @State private var adjustment: Task<Void, Never>?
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

    private var style: PageStyle { browser.app.style }
    private var size: CGFloat { textSize * style.zoom }

    var body: some View {
        let style = style
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(document.blocks.enumerated()), id: \.offset) { index, block in
                        GemtextBlockView(block: block, style: style, size: size, link: link)
                            .frame(maxWidth: 720 * max(style.zoom, 1), alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: {
                                tracker.frames[index] = $0
                                // A hidden tab keeps the position it was left at.
                                // Nor does the position count while a new style is being laid out.
                                if isPositioned, tracker.style == style, browser.selectedTab === tab {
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
                tracker.style = style
                if !isPositioned { await restorePosition(reader) }
                isPositioned = true
            }
            .onChange(of: style) {
                adjustment?.cancel()
                // The same words stay at the top when their size changes.
                if entry.scroll != nil { isPositioned = false }
                adjustment = Task {
                    await restorePosition(reader)
                    guard !Task.isCancelled else { return }
                    tracker.style = style
                    isPositioned = true
                }
            }
        }
        .font(style.textFont.font(size: size))
        .pageZoom(browser.app)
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

    private func link(_ reference: String, _ label: String?) -> some View {
        LinkRow(browser: browser, tab: tab, label: label ?? reference,
                target: LinkTarget(reference, relativeTo: entry.url), page: entry.url, size: size, openURL: openURL)
    }
}

private struct LinkRow: View {
    let browser: BrowserModel
    let tab: Tab
    let label: String
    let target: LinkTarget?
    let page: PageURL
    let size: CGFloat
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

    private var destination: LinkLabel.Destination {
        switch target {
        case .page(.gopher): .gopher
        case .page(let url): url.host == page.host ? .sameSite : .otherSite
        case .external(let url):
            switch url.scheme?.lowercased() {
            case "http", "https": .web
            case "mailto": .mail
            default: .other
            }
        case nil: .other
        }
    }

    private var isVisited: Bool {
        guard browser.app.style.dimsVisitedLinks, case .page(let url) = target else { return false }
        return browser.history.contains(url)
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
            LinkLabel(label: label, symbol: symbol, destination: destination, style: browser.app.style,
                      size: size, isUsable: isUsable, isVisited: isVisited)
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
