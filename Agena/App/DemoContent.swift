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
        return BrowserModel(directory: directory) { url, _ in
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
