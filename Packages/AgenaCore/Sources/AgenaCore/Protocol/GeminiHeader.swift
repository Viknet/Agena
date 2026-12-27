import Foundation

public struct GeminiHeader: Equatable, Sendable {
    public enum Kind: Sendable {
        case input, success, redirect, temporaryFailure, permanentFailure, certificateRequired
    }

    public static let maximumMetaLength = 1024
    /// Status, space, meta and CRLF.
    static let maximumLength = 2 + 1 + maximumMetaLength + 2

    public let status: Int
    public let meta: String

    /// Parses a header line without its CRLF.
    public init(line: Data) throws {
        let bytes = [UInt8](line)
        guard bytes.count >= 2, bytes[0...1].allSatisfy({ (0x30...0x39).contains($0) }) else {
            throw GeminiError.malformedHeader
        }
        status = Int(bytes[0] - 0x30) * 10 + Int(bytes[1] - 0x30)
        guard (10...69).contains(status) else { throw GeminiError.unsupportedStatus(status) }
        if bytes.count == 2 {
            meta = ""
        } else {
            guard bytes[2] == 0x20, bytes.count - 3 <= Self.maximumMetaLength,
                  let text = String(validating: bytes[3...], as: UTF8.self)
            else { throw GeminiError.malformedHeader }
            meta = text.trimmingCharacters(in: .whitespaces)
        }
    }

    /// Unknown codes behave like the first code of their group.
    public var kind: Kind {
        switch status / 10 {
        case 1: .input
        case 2: .success
        case 3: .redirect
        case 4: .temporaryFailure
        case 5: .permanentFailure
        default: .certificateRequired
        }
    }

    public var isSensitiveInput: Bool { status == 11 }
}

public struct MIMEType: Equatable, Sendable {
    public let type: String
    public let subtype: String
    public let parameters: [String: String]

    public static let gemtext = MIMEType(type: "text", subtype: "gemini", parameters: [:])
    public static let gopherMenu = MIMEType(type: "application", subtype: "gopher-menu", parameters: [:])

    init(type: String, subtype: String, parameters: [String: String]) {
        self.type = type
        self.subtype = subtype
        self.parameters = parameters
    }

    /// Parses the meta of a success response. Empty means gemtext.
    public init(meta: String) {
        guard !meta.isEmpty else { self = .gemtext; return }
        var fields = Self.splitUnquoted(meta)
        let essence = fields.removeFirst().trimmingCharacters(in: .whitespaces).lowercased()
            .split(separator: "/", maxSplits: 1).map(String.init)
        var parameters: [String: String] = [:]
        for field in fields {
            let pair = field.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let name = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = pair[1].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            parameters[name] = value
        }
        if essence.count == 2 {
            self.init(type: essence[0], subtype: essence[1], parameters: parameters)
        } else {
            self.init(type: "application", subtype: "octet-stream", parameters: parameters)
        }
    }

    public var essence: String { "\(type)/\(subtype)" }
    public var isText: Bool { type == "text" }
    public var isGopherMenu: Bool { self == .gopherMenu }
    public var isGemtext: Bool { essence == "text/gemini" }

    private static let imageSubtypes: Set<String> = [
        "png", "jpeg", "jpg", "gif", "webp", "heic", "heif", "avif", "bmp", "tiff", "x-icon",
    ]

    /// Image formats the system can decode. Others, such as SVG, are downloaded.
    public var isDisplayableImage: Bool { type == "image" && Self.imageSubtypes.contains(subtype) }

    /// Primary language of the document, when declared.
    public var language: String? {
        parameters["lang"]?.split(separator: ",").first?.trimmingCharacters(in: .whitespaces)
    }

    public func decode(_ data: Data) throws -> String {
        var data = data
        let charset = parameters["charset"]?.lowercased() ?? "utf-8"
        if ["utf-8", "utf8", "us-ascii", "ascii"].contains(charset) {
            if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
            return String(decoding: data, as: UTF8.self)
        }
        let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        guard encoding != kCFStringEncodingInvalidId,
              let text = String(
                data: data,
                encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)))
        else { throw GeminiError.unsupportedCharset(charset) }
        return text
    }

    private static func splitUnquoted(_ text: String) -> [String] {
        var fields = [""]
        var quoted = false
        for character in text {
            if character == "\"" { quoted.toggle() }
            if character == ";", !quoted { fields.append("") } else { fields[fields.count - 1].append(character) }
        }
        return fields
    }
}
