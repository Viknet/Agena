import AgenaCore
import SwiftUI

/// The page of one tab, in whatever form it takes.
struct TabContentView: View {
    let browser: BrowserModel
    let tab: Tab

    var body: some View {
        Group {
            if tab.current != nil {
                HistoryPages(browser: browser, tab: tab)
            } else if tab.isLoading {
                LoadingPage(tab: tab)
            } else {
                StartView(browser: browser)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { LoadingBar(isLoading: tab.isLoading) }
    }
}

private struct LoadingPage: View {
    let tab: Tab

    var body: some View {
        // The loading bar shows progress. A size appears only for something large.
        Text(verbatim: tab.bytesReceived > 100_000
             ? tab.bytesReceived.formatted(.byteCount(style: .file)) : "")
            .monospacedDigit().foregroundStyle(.secondary)
    }
}

/// One page of a tab's history: the current one, or its neighbour during a swipe.
struct EntryPage: View {
    let browser: BrowserModel
    let tab: Tab
    let entry: Entry

    var body: some View {
        Group {
            if let page = entry.page {
                content(page)
            } else if entry !== tab.current {
                Text(verbatim: entry.title).foregroundStyle(.secondary)
            } else if tab.isLoading {
                LoadingPage(tab: tab)
            } else {
                // A restored page whose load was stopped or whose prompt was cancelled.
                ContentUnavailableView {
                    Label("Page Not Loaded", systemImage: "doc")
                } actions: {
                    Button("Load Page") { tab.reload() }.buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            if entry.page?.isPossiblyIncomplete == true {
                Label("The connection ended early. Part of this page may be missing.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(.yellow.opacity(0.25))
            }
        }
        .modifier(PageAppearance(style: browser.app.style))
    }

    private func plainText(_ text: String) -> some View {
        PlainTextView(text: text, style: browser.app.style).pageZoom(browser.app)
    }

    @ViewBuilder private func content(_ page: Page) -> some View {
        if tab.showsSource, entry === tab.current, let source = page.source {
            plainText(source)
        } else {
            switch page.body {
            case .gemtext(let document):
                GemtextView(browser: browser, tab: tab, entry: entry, document: document,
                            language: page.type.language)
            case .plain(let text): plainText(text)
            case .image(let data): ImagePage(data: data, type: page.type, name: entry.fileName)
            case .file(let file, let size): FilePage(file: file, size: size, type: page.type)
            case .failure(let error): FailurePage(browser: browser, tab: tab, error: error)
            }
        }
    }
}

/// A thin line that runs along the top of the page while it loads. Gemini doesn't announce
/// sizes, so the line slows down towards the end instead of showing a real percentage.
private struct LoadingBar: View {
    let isLoading: Bool
    @State private var progress: CGFloat = 0
    @State private var opacity = 0.0

    var body: some View {
        Rectangle()
            .fill(.tint)
            .frame(height: 2)
            .scaleEffect(x: progress, anchor: .leading)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(!isLoading)
            .accessibilityLabel("Loading")
            .task(id: isLoading) { await animate() }
    }

    private func animate() async {
        do {
            if isLoading {
                opacity = 0
                progress = 0
                // Most pages arrive so fast that a bar would only flicker.
                try await Task.sleep(for: .milliseconds(150))
                opacity = 1
                withAnimation(.timingCurve(0.1, 0.7, 0.3, 1, duration: 12)) { progress = 0.92 }
            } else if opacity > 0 {
                withAnimation(.easeOut(duration: 0.2)) { progress = 1 }
                try await Task.sleep(for: .milliseconds(200))
                withAnimation(.easeOut(duration: 0.25)) { opacity = 0 }
            }
        } catch {
            // Loading started or stopped meanwhile, and the next task takes over.
        }
    }
}

struct StartView: View {
    let browser: BrowserModel

    private static let places: [(String, PageURL)] = [
        ("Project Gemini", "gemini://geminiprotocol.net/"),
        ("Search with Kennedy", "gemini://kennedy.gemi.dev/"),
        ("Geminispace BBS", "gemini://bbs.geminispace.org/"),
        ("Floodgap, a Gopher Hub", "gopher://gopher.floodgap.com/"),
    ].compactMap { name, address in (try? PageURL(address)).map { (name, $0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Agena").font(.largeTitle.bold())
                if !browser.bookmarks.items.isEmpty {
                    section("Bookmarks", browser.bookmarks.items.prefix(12).map { ($0.title, $0.url) })
                }
                section("Places to Start", Self.places)
                Button("About Agena") { browser.showsAbout = true }
                    .font(.callout)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private func section(_ title: LocalizedStringKey, _ items: [(String, PageURL)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            ForEach(items, id: \.1) { name, url in
                Button { browser.open(url) } label: {
                    VStack(alignment: .leading) {
                        Text(verbatim: name).foregroundStyle(.tint)
                        Text(verbatim: url.string).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct FailurePage: View {
    let browser: BrowserModel
    let tab: Tab
    let error: GeminiError

    private var change: CertificateChange? {
        if case .certificateChanged(let change) = error { change } else { nil }
    }

    private var symbol: String {
        switch error {
        case .certificateChanged: "lock.trianglebadge.exclamationmark"
        case .identity, .identityNeedsOldEncryption: "person.crop.circle.badge.questionmark"
        default: "exclamationmark.circle"
        }
    }

    var body: some View {
        ContentUnavailableView {
            Label(error.title, systemImage: symbol)
        } description: {
            Text(verbatim: error.explanation).textSelection(.enabled)
            if let change {
                Text("New fingerprint: \(change.presented.fingerprint)")
                    .font(.caption.monospaced()).textSelection(.enabled)
            }
            if let status = error.status { Text("Status \(status)").font(.caption) }
        } actions: {
            if let change {
                if tab.canGoBack { Button("Go Back") { tab.goBack() }.buttonStyle(.borderedProminent) }
                Button("Trust New Certificate", role: .destructive) { browser.trust(change) }
            } else if case .identity(let url, _, _) = error {
                Button("Choose Certificate…") { browser.chooseIdentity(for: url) }.buttonStyle(.borderedProminent)
                Button("Try Again") { tab.reload() }.buttonStyle(.bordered)
            } else if case .identityNeedsOldEncryption(let url) = error {
                Button("Send Anyway") {
                    browser.identities.allowOldEncryption(for: url)
                    tab.reload()
                }
                .buttonStyle(.bordered)
                Button("Choose Certificate…") { browser.chooseIdentity(for: url) }.buttonStyle(.bordered)
            } else {
                Button("Try Again") { tab.reload() }.buttonStyle(.bordered)
            }
        }
    }
}
