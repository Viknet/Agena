#if DEBUG
import AgenaCore
import Foundation

/// Scripted pages for UI tests, used when `AGENA_DEMO` is set. Nothing touches the network
/// or the real library. The value names the data folder, so a relaunch can reuse it.
/// Unit tests run inside the app, so they get a demo library as well.
enum DemoContent {
    /// The model behind the app's windows, for tests that send them real events.
    static weak var running: AppModel?

    /// Invented sites for the App Store screenshots.
    private nonisolated static func storePage(_ url: PageURL) -> LoadedContent? {
        let text: String
        switch url.host {
        case "garden.example":
            text = """
            # The Slow Garden
            Notes from a small balcony, written when the kettle is on.

            ## This week
            => /beans.gmi The beans have reached the railing
            => /rain.gmi Catching rain in a city flat
            => /seeds.gmi Seeds to swap this spring

            > Whoever plants a tree is thinking of someone else.

            ## In the ground
            * Runner beans, sown in April
            * Two kinds of thyme
            * One stubborn fig

            ## Elsewhere
            => gopher://museum.example/ The Museum of Old Computers
            => gemini://library.example/ The Reading Room
            => https://example.org/ My old website
            """
        case "library.example":
            text = """
            # The Reading Room
            Short books, free to read and copy.

            => /sea.gmi A Year by the Sea
            => /letters.gmi Letters to a Lighthouse
            => /account Your reading list
            """
        case "museum.example":
            let lines = ["i  +--------------------------------------------+", "i  |        THE MUSEUM OF OLD COMPUTERS         |",
                         "i  |   Open day and night. Please touch things. |", "i  +--------------------------------------------+", "i",
                         "1The first floor: home computers\t/home\tmuseum.example\t70", "1The cellar: mainframes\t/big\tmuseum.example\t70",
                         "0A letter from the curator\t/letter\tmuseum.example\t70", "IThe reading terminal, 1978\t/terminal.jpg\tmuseum.example\t70",
                         "7Search the collection\t/find\tmuseum.example\t70", "i", "i  Item                      Year     Room", "i  ------------------------------------------",
                         "i  Paper tape reader         1964     C1", "i  Acoustic modem            1971     C2", "i  Portable, 11 kg           1981     H4"]
            return LoadedContent(url: url, type: .gopherMenu, body: .text(Data(lines.joined(separator: "\n").utf8)))
        default: return nil
        }
        return url.path.hasPrefix("/account") ? nil
            : LoadedContent(url: url, type: .gemtext, body: .text(Data(text.utf8)), connection: connection(url))
    }

    private nonisolated static func connection(_ url: PageURL) -> ConnectionInfo {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        return ConnectionInfo(
            certificate: ServerCertificate(
                fingerprint: String(repeating: "5f0c9a7be21d4836", count: 4), expiry: start + 10 * 365 * 86_400,
                trustedSince: start + 30 * 86_400),
            name: url.host, validFrom: start, tlsVersion: "TLS 1.3")
    }

    static func app() -> AppModel? {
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
        return AppModel(directory: directory, identities: identities) { url, _ in
            if let page = storePage(url) { return .content(page) }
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
            return .content(LoadedContent(url: url, type: .gemtext, body: .text(Data(page.utf8)), connection: connection(url)))
        }
    }
}
#endif
