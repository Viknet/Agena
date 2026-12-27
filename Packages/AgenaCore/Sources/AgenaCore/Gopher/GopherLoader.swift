import Foundation

/// Fetches Gopher items. The item's type in the address says what comes back.
public struct GopherLoader: Sendable {
    public var idleTimeout: Duration = .seconds(30)
    public var memoryLimit = 20_000_000

    public init() {}

    public func load(
        _ url: GopherURL, progress: @escaping @Sendable (Int) -> Void = { _ in }
    ) async throws -> LoadOutcome {
        let selector = String(decoding: url.selector, as: UTF8.self)
        switch url.type {
        case "7" where url.search == nil:
            return .input(url: .gopher(url), prompt: "Search \(url.host)", isSensitive: false)
        case "8", "T":
            guard let telnet = GopherMenu.telnet(host: url.host, port: String(url.port)) else { break }
            return .externalRedirect(telnet)
        case "h":
            guard let web = GopherMenu.webURL(selector) else { break }
            guard LinkTarget.isAllowedExternally(web) else { throw GeminiError.invalidURL(web.absoluteString) }
            return .externalRedirect(web)
        default: break
        }

        let exchange = Exchange(host: url.host, port: url.port, security: .none, idleTimeout: idleTimeout)
        defer { exchange.close() }
        try await exchange.open(sending: url.request + Data("\r\n".utf8))
        var start = Data()
        let content = try await exchange.readBody(
            url: .gopher(url), type: Self.type(url, selector: selector), start: &start,
            memoryLimit: memoryLimit, progress: progress)

        guard case .text(let data) = content.body else { return .content(content) }
        if let message = GopherMenu.errorMessage(in: data) { throw GeminiError.gopher(message) }
        let text = GopherText.decode(data)
        let readable = content.type == .gopherMenu ? text : GopherText.removingTerminator(text)
        return .content(LoadedContent(
            url: content.url, type: content.type, body: .text(Data(readable.utf8)),
            isPossiblyIncomplete: content.isPossiblyIncomplete))
    }

    static func type(_ url: GopherURL, selector: String) -> MIMEType {
        let fileExtension = selector.split(separator: "/").last.map(String.init)?
            .split(separator: ".").dropFirst().last?.lowercased() ?? ""
        switch url.type {
        case "1", "7": return .gopherMenu
        case "0", "3", "i": return MIMEType(type: "text", subtype: "plain", parameters: [:])
        case "h": return MIMEType(type: "text", subtype: "html", parameters: [:])
        case "g": return MIMEType(type: "image", subtype: "gif", parameters: [:])
        case "I", "p", ":":
            let known = MIMEType(type: "image", subtype: fileExtension, parameters: [:])
            // The system looks at the data anyway, so a wrong guess does no harm.
            return known.isDisplayableImage || fileExtension.hasPrefix("svg") ? known
                : MIMEType(type: "image", subtype: "jpeg", parameters: [:])
        default: return MIMEType(type: "application", subtype: "octet-stream", parameters: [:])
        }
    }
}

/// Fetches any address Agena can show.
public struct PageLoader: Sendable {
    public var gemini: GeminiLoader
    public var gopher = GopherLoader()

    public init(trust: TrustStore, identities: Identities.Lookup? = nil) {
        gemini = GeminiLoader(trust: trust)
        if let identities { gemini.identity = { identities.identity(for: $0) } }
    }

    public func load(
        _ url: PageURL, progress: @escaping @Sendable (Int) -> Void = { _ in }
    ) async throws -> LoadOutcome {
        switch url {
        case .gemini(let url): try await gemini.load(url, progress: progress)
        case .gopher(let url): try await gopher.load(url, progress: progress)
        }
    }
}
