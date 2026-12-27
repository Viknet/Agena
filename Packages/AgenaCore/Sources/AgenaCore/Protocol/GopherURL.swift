import Foundation

/// An absolute `gopher://` URL (RFC 4266): a host, the type of the item, and the selector
/// that is sent to the server.
public struct GopherURL: Hashable, Sendable, CustomStringConvertible {
    public static let defaultPort: UInt16 = 70
    public static let maximumLength = 1024

    public let host: String
    public let port: UInt16
    /// One ASCII character, such as `0` for text or `1` for a menu.
    public let type: Character
    /// Selectors are bytes, because old servers don't use UTF-8.
    let selector: [UInt8]
    /// What the user searches for. Only for items of type 7.
    let search: [UInt8]?

    init(host: String, port: UInt16, type: Character, selector: [UInt8], search: [UInt8]? = nil) throws {
        self.host = try GeminiURL.asciiHost(host)
        self.port = port
        self.type = type
        self.selector = selector
        self.search = search
        // Control characters could smuggle a second line into the request.
        guard !self.host.isEmpty, port > 0, let ascii = type.asciiValue, (0x21...0x7E).contains(ascii),
              (selector + (search ?? [])).allSatisfy({ $0 >= 0x20 && $0 != 0x7F })
        else { throw GeminiError.invalidURL(string) }
        guard !Self.blockedPorts.contains(port) else { throw GeminiError.blockedPort(port) }
        guard string.utf8.count <= Self.maximumLength else { throw GeminiError.urlTooLong }
    }

    public init(_ url: URL) throws {
        guard let parts = URLComponents(url: url.absoluteURL, resolvingAgainstBaseURL: true),
              parts.scheme?.lowercased() == "gopher",
              let host = parts.percentEncodedHost, !host.isEmpty,
              let port = UInt16(exactly: parts.port ?? Int(Self.defaultPort))
        else { throw GeminiError.invalidURL(url.absoluteString) }
        guard parts.user == nil, parts.password == nil else { throw GeminiError.userInfoInURL }

        // Gopher has no queries, so a question mark is part of the selector.
        let item = parts.percentEncodedPath.dropFirst() + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        let bytes = Self.decode(item)
        guard let type = bytes.first else {
            try self.init(host: host, port: port, type: "1", selector: [])
            return
        }
        let fields = bytes.dropFirst().split(separator: 0x09, omittingEmptySubsequences: false).map(Array.init)
        guard fields.count <= 2 else { throw GeminiError.invalidURL(url.absoluteString) }
        try self.init(host: host, port: port, type: Character(UnicodeScalar(type)),
                      selector: fields[0], search: fields.count == 2 ? fields[1] : nil)
    }

    public init(_ string: String) throws {
        guard let url = URL(string: string) else { throw GeminiError.invalidURL(string) }
        try self.init(url)
    }

    /// The type and the encoded selector, as they appear in the URL.
    public var path: String {
        if type == "1", selector.isEmpty, search == nil { return "/" }
        return "/\(Self.encode([type.asciiValue ?? 0x31] + selector))"
            + (search.map { "%09" + Self.encode($0) } ?? "")
    }

    public var string: String { "gopher://" + authority + path }
    public var description: String { string }
    public var url: URL { URL(string: string)! }

    public var authority: String {
        let name = host.contains(":") ? "[\(host)]" : host
        return port == Self.defaultPort ? name : "\(name):\(port)"
    }

    /// The line sent to the server, without its line break.
    var request: Data { Data(selector + (search.map { [0x09] + $0 } ?? [])) }

    var withoutSearch: GopherURL {
        // Leaving something out of a valid address can't make it invalid.
        search == nil ? self : try! GopherURL(host: host, port: port, type: type, selector: selector)
    }

    func searching(for text: String) throws -> GopherURL {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").replacing("\t", with: " ")
        return try GopherURL(host: host, port: port, type: type, selector: selector, search: Array(line.utf8))
    }

    /// The menu above, assuming that the selector is a path. That is a convention, not a rule.
    var parent: GopherURL? {
        guard !selector.isEmpty, selector != [0x2F] else {
            return type == "1" || type == "7" ? nil : try? GopherURL(host: host, port: port, type: "1", selector: [])
        }
        let trimmed = selector.last == 0x2F ? selector.dropLast() : selector[...]
        let end = trimmed.lastIndex(of: 0x2F) ?? 0
        return try? GopherURL(host: host, port: port, type: "1", selector: Array(trimmed[..<end]))
    }

    // MARK: Private

    /// Ports of other services. Selectors are free text, so a link could otherwise send them
    /// commands. Finger (79) and whois (43) stay open, because menus link to them.
    private static let blockedPorts: Set<UInt16> = [
        1, 7, 9, 11, 13, 15, 17, 19, 20, 21, 22, 23, 25, 37, 42, 53, 69, 77, 87, 95, 101, 102, 103, 104,
        109, 110, 111, 113, 115, 117, 119, 123, 135, 137, 139, 143, 161, 179, 389, 427, 465, 512, 513,
        514, 515, 526, 530, 531, 532, 540, 548, 554, 556, 563, 587, 601, 636, 989, 990, 993, 995, 1719,
        1720, 1723, 2049, 3659, 4045, 4190, 5060, 5061, 6000, 6379, 6566, 6665, 6666, 6667, 6668, 6669,
        6679, 6697, 9100, 10080, 11211,
    ]

    private static let plainBytes = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/!$&'()*+,;=:@".utf8)

    private static func encode(_ bytes: [UInt8]) -> String {
        bytes.map { plainBytes.contains($0) ? String(UnicodeScalar($0)) : String(format: "%%%02X", $0) }.joined()
    }

    private static func decode(_ text: some StringProtocol) -> [UInt8] {
        let input = Array(text.utf8)
        var output: [UInt8] = []
        var index = 0
        while index < input.count {
            if input[index] == 0x25, index + 2 < input.count,
               let byte = UInt8(String(decoding: input[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                output.append(byte)
                index += 3
            } else {
                output.append(input[index])
                index += 1
            }
        }
        return output
    }
}
