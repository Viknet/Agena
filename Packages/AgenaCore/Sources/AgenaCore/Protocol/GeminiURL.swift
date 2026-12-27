import Foundation

/// An absolute, normalised `gemini://` URL that is always valid to send as a request.
public struct GeminiURL: Hashable, Sendable, CustomStringConvertible {
    public static let defaultPort: UInt16 = 1965
    public static let maximumLength = 1024

    /// Lower-case ASCII host. IPv6 literals have no brackets.
    public let host: String
    public let port: UInt16
    /// Percent-encoded path, always starting with `/`.
    public let path: String
    /// Percent-encoded query without the `?`.
    public let query: String?

    public init(_ url: URL) throws {
        guard let parts = URLComponents(url: url.absoluteURL, resolvingAgainstBaseURL: true),
              parts.scheme?.lowercased() == "gemini",
              let rawHost = parts.percentEncodedHost, !rawHost.isEmpty
        else { throw GeminiError.invalidURL(url.absoluteString) }
        guard parts.user == nil, parts.password == nil else { throw GeminiError.userInfoInURL }

        self.host = try Self.asciiHost(rawHost)
        if let port = parts.port {
            guard let valid = UInt16(exactly: port), valid > 0 else {
                throw GeminiError.invalidURL(url.absoluteString)
            }
            self.port = valid
        } else {
            self.port = Self.defaultPort
        }
        self.path = Self.removingDotSegments(parts.percentEncodedPath)
        self.query = parts.percentEncodedQuery
        guard string.utf8.count <= Self.maximumLength else { throw GeminiError.urlTooLong }
    }

    public init(_ string: String) throws {
        guard let url = URL(string: string) else { throw GeminiError.invalidURL(string) }
        try self.init(url)
    }

    private init(host: String, port: UInt16, path: String, query: String?) {
        self.host = host
        self.port = port
        self.path = path
        self.query = query
    }

    /// Interprets text typed in the address field, where the scheme is optional.
    public init(userInput: String) throws {
        let text = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw GeminiError.invalidURL(text) }
        try self.init(text.contains("://") ? text : "gemini://" + text)
    }

    public var string: String {
        var result = "gemini://" + authority + path
        if let query { result += "?" + query }
        return result
    }

    public var description: String { string }

    public var url: URL { URL(string: string)! }

    public var authority: String {
        let name = host.contains(":") ? "[\(host)]" : host
        return port == Self.defaultPort ? name : "\(name):\(port)"
    }

    public var withoutQuery: GeminiURL {
        GeminiURL(host: host, port: port, path: path, query: nil)
    }

    public var root: GeminiURL { GeminiURL(host: host, port: port, path: "/", query: nil) }

    /// The parent directory, or nil at the root.
    public var parent: GeminiURL? {
        guard path != "/" else { return nil }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        let end = trimmed.lastIndex(of: "/") ?? trimmed.startIndex
        return GeminiURL(host: host, port: port, path: String(trimmed[..<end]) + "/", query: nil)
    }

    // MARK: User input

    private static let inputCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// The URL that answers an input request: the query is replaced, never appended to.
    public func answering(input: String) throws -> GeminiURL {
        let result = Self(host: host, port: port, path: path, query: Self.encode(input))
        guard result.string.utf8.count <= Self.maximumLength else { throw GeminiError.urlTooLong }
        return result
    }

    /// Bytes still available for the encoded answer. Negative when the answer is too long.
    public func remainingInputBytes(for input: String) -> Int {
        Self.maximumLength - withoutQuery.string.utf8.count - 1 - Self.encode(input).utf8.count
    }

    private static func encode(_ input: String) -> String {
        input.replacingOccurrences(of: "\r\n", with: "\n")
            .addingPercentEncoding(withAllowedCharacters: inputCharacters) ?? ""
    }

    // MARK: Normalisation

    static func asciiHost(_ encoded: String) throws -> String {
        let host = (encoded.removingPercentEncoding ?? encoded)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.contains(":") { return host.lowercased() }
        if host.utf8.allSatisfy({ $0 < 0x80 }) {
            guard !host.contains(where: { $0.isWhitespace }) else { throw GeminiError.invalidURL(host) }
            return host.lowercased()
        }
        // Foundation applies IDNA only to schemes it knows, so borrow https.
        guard let ascii = URLComponents(string: "https://\(host)/")?.encodedHost,
              ascii.utf8.allSatisfy({ $0 < 0x80 }), !ascii.contains("%")
        else { throw GeminiError.invalidURL(host) }
        return ascii.lowercased()
    }

    /// RFC 3986 section 5.2.4. An empty path becomes `/`.
    static func removingDotSegments(_ path: String) -> String {
        guard !path.isEmpty else { return "/" }
        var output: [Substring] = []
        let segments = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        for (offset, segment) in segments.enumerated() {
            let isLast = offset == segments.count - 1
            switch segment {
            case ".":
                if isLast { output.append("") }
            case "..":
                _ = output.popLast()
                if isLast { output.append("") }
            default:
                output.append(segment)
            }
        }
        return "/" + output.joined(separator: "/")
    }
}

extension GeminiURL: Codable {
    public init(from decoder: any Decoder) throws {
        try self.init(try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }
}
