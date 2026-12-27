#if DEBUG
import AgenaCore
import Foundation

/// Scripted pages for UI tests, used when `AGENA_DEMO` is set. Nothing touches the network
/// or the real library. The value names the data folder, so a relaunch can reuse it.
/// Unit tests run inside the app, so they get a demo library as well.
enum DemoContent {
    /// The browser behind the app's window, for tests that send it real events.
    static weak var running: BrowserModel?

    static func browser() -> BrowserModel? {
        let environment = ProcessInfo.processInfo.environment
        let isHostingTests = environment["XCTestConfigurationFilePath"] != nil
        guard let name = environment["AGENA_DEMO"] ?? (isHostingTests ? UUID().uuidString : nil)
        else { return nil }
        let directory = FileManager.default.temporaryDirectory.appending(path: "AgenaDemo-\(name)")
        // Simulators have a keychain of their own. A Mac's belongs to the user.
        #if os(iOS)
        let identities = Identities(storage: KeychainIdentityStorage(service: "AgenaDemo-\(name)"))
        #else
        let identities = Identities(storage: MemoryIdentityStorage())
        #endif
        let lookup = identities.lookup
        return BrowserModel(directory: directory, identities: identities) { url, _ in
            if case .gemini(let page) = url, page.path.hasPrefix("/account") {
                guard let identity = lookup.identity(for: page) else {
                    throw GeminiError.identity(page, status: 60, message: "Members only.")
                }
                return .content(LoadedContent(
                    url: url, type: .gemtext, body: .text(Data("# Welcome, \(identity.name)\n=> /one Leave".utf8))))
            }
            if !url.isEncrypted {
                if url.path == "/7/find", url.query == nil {
                    return .input(url: url, prompt: "Search the demo", isSensitive: false)
                }
                let title = url.query.map { "Results for \($0)" } ?? "Menu \(url.path)"
                let lines = ["i\(title)", "i", "i" + String(repeating: "=", count: 70),
                             "i  Name                     Size    Date          Type",
                             "1A folder\t/folder\t\(url.host)\t70", "0A text\t/text\t\(url.host)\t70",
                             "7Search\t/find\t\(url.host)\t70", "IA picture\t/a.png\t\(url.host)\t70",
                             "9A file\t/a.zip\t\(url.host)\t70", "hThe web\tURL:https://example.org\t\(url.host)\t70"]
                return .content(LoadedContent(
                    url: url, type: .gopherMenu, body: .text(Data(lines.joined(separator: "\n").utf8))))
            }
            if url.path == "/ask", url.query == nil {
                return .input(url: url, prompt: "What is your name?", isSensitive: false)
            }
            let answer = url.query?.removingPercentEncoding.map { "Hello, \($0).\n" } ?? ""
            let body = (1...60).map { "Paragraph \($0). " + String(repeating: "Lorem ipsum dolor sit amet. ", count: 8) }
            let page = "# Page \(url.path)\n\(answer)=> /ask Ask me\n=> /two Second page\n```Wide\n\(String(repeating: "wide ", count: 60))\n```\n"
                + body.joined(separator: "\n=> /two More\n")
            return .content(LoadedContent(url: url, type: .gemtext, body: .text(Data(page.utf8))))
        }
    }
}
#endif
