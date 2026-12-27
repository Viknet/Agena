import Foundation

/// The address of anything Agena can show. Stored as a plain string.
public enum PageURL: Hashable, Sendable, CustomStringConvertible {
    case gemini(GeminiURL)
    case gopher(GopherURL)

    public init(_ url: URL) throws {
        switch url.scheme?.lowercased() {
        case "gopher": self = .gopher(try GopherURL(url))
        default: self = .gemini(try GeminiURL(url))
        }
    }

    public init(_ string: String) throws {
        guard let url = URL(string: string) else { throw GeminiError.invalidURL(string) }
        try self.init(url)
    }

    /// Interprets text typed in the address field. Without a scheme it means Gemini,
    /// unless the host's name says otherwise.
    public init(userInput: String) throws {
        let text = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("://") {
            try self.init(text)
        } else if text.lowercased().hasPrefix("gopher.") {
            self = .gopher(try GopherURL("gopher://" + text))
        } else {
            self = .gemini(try GeminiURL(userInput: text))
        }
    }

    public var string: String {
        switch self {
        case .gemini(let url): url.string
        case .gopher(let url): url.string
        }
    }

    public var description: String { string }
    public var url: URL { URL(string: string)! }

    public var host: String {
        switch self {
        case .gemini(let url): url.host
        case .gopher(let url): url.host
        }
    }

    public var path: String {
        switch self {
        case .gemini(let url): url.path
        case .gopher(let url): url.path
        }
    }

    /// The last part of the path in readable form, or nil at the root.
    public var lastComponent: String? {
        let last = switch self {
        case .gemini(let url): url.path.split(separator: "/").last.map { String($0).removingPercentEncoding ?? String($0) }
        case .gopher(let url): url.selector.split(separator: 0x2F).last.map { GopherText.decode(Data($0)) }
        }
        return last
    }

    /// The answer to a prompt that is part of this address, still encoded.
    public var query: String? {
        switch self {
        case .gemini(let url): url.query
        case .gopher(let url): url.search.map { String(decoding: $0, as: UTF8.self) }
        }
    }

    public var withoutQuery: PageURL {
        switch self {
        case .gemini(let url): .gemini(url.withoutQuery)
        case .gopher(let url): .gopher(url.withoutSearch)
        }
    }

    public var parent: PageURL? {
        switch self {
        case .gemini(let url): url.parent.map(PageURL.gemini)
        case .gopher(let url): url.parent.map(PageURL.gopher)
        }
    }

    /// Anyone on the way can read and change what Gopher sends.
    public var isEncrypted: Bool { if case .gemini = self { true } else { false } }

    public func answering(input: String) throws -> PageURL {
        switch self {
        case .gemini(let url): .gemini(try url.answering(input: input))
        case .gopher(let url): .gopher(try url.searching(for: input))
        }
    }

    /// Bytes still available for the encoded answer. Negative when the answer is too long.
    public func remainingInputBytes(for input: String) -> Int {
        switch self {
        case .gemini(let url): return url.remainingInputBytes(for: input)
        case .gopher(let url):
            let encoded = input.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            return GopherURL.maximumLength - url.withoutSearch.string.utf8.count - 3 - encoded.utf8.count
        }
    }
}

extension PageURL: Codable {
    public init(from decoder: any Decoder) throws {
        try self.init(try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }
}

/// Where a link leads.
public enum LinkTarget: Hashable, Sendable {
    case page(PageURL)
    case external(URL)

    /// Resolves a URI reference found in a page. Returns nil when it cannot be followed.
    public init?(_ reference: String, relativeTo base: PageURL) {
        // RFC 3986: a query-only reference keeps the base path, an empty one is the base itself.
        guard let url = URL(string: reference, relativeTo: base.url)?.absoluteURL,
              let scheme = url.scheme?.lowercased() else { return nil }
        if ["gemini", "gopher"].contains(scheme) {
            guard let target = try? PageURL(url) else { return nil }
            self = .page(target)
        } else {
            self = .external(url)
        }
    }

    public var string: String {
        switch self {
        case .page(let url): url.string
        case .external(let url): url.absoluteString
        }
    }

    /// Local files are never opened from a remote page: the system would launch them.
    public static func isAllowedExternally(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return !["file", "javascript", "data"].contains(scheme)
    }

    /// Common schemes open directly. Anything else can trigger an action in another app, so ask.
    public static func needsConfirmation(_ url: URL) -> Bool {
        !["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
    }
}
