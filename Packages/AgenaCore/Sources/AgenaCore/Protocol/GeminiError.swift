import Foundation

public enum GeminiError: Error, Equatable, Sendable {
    case invalidURL(String)
    case userInfoInURL
    case urlTooLong
    case blockedPort(UInt16)
    case connection(String)
    case timedOut
    case malformedHeader
    case unsupportedStatus(Int)
    case tooManyRedirects
    case invalidRedirect(String)
    case tooLarge(limit: Int)
    case unsupportedCharset(String)
    case certificateChanged(CertificateChange)
    case server(status: Int, message: String)
    /// The page at this address wants a client certificate, or another one than it got.
    /// After redirects it isn't the address that the user opened.
    case identity(GeminiURL, status: Int, message: String)
    /// The server can only take the client certificate over TLS 1.2, where others can read it.
    case identityNeedsOldEncryption(GeminiURL)
    /// A Gopher server answered with an error item.
    case gopher(String)
}

extension GeminiError {
    public var title: String {
        switch self {
        case .invalidURL, .userInfoInURL, .urlTooLong: "Invalid Address"
        case .blockedPort: "Port Not Allowed"
        case .gopher: "Gopher Server Error"
        case .identityNeedsOldEncryption: "Your Certificate Would Be Visible"
        case .connection: "Can’t Connect"
        case .timedOut: "Connection Timed Out"
        case .malformedHeader, .unsupportedStatus: "Invalid Response"
        case .tooManyRedirects: "Too Many Redirects"
        case .invalidRedirect: "Invalid Redirect"
        case .tooLarge: "Page Too Large"
        case .unsupportedCharset: "Unsupported Text Encoding"
        case .certificateChanged: "Server Identity Changed"
        case .identity(_, let status, _):
            switch status {
            case 61: "Certificate Not Accepted"
            case 62: "Certificate Not Valid"
            default: "Sign In Needed"
            }
        case .server(let status, _):
            switch status {
            case 41: "Server Unavailable"
            case 42: "Server Script Failed"
            case 43, 53: "Proxy Request Refused"
            case 44: "Slow Down"
            case 51: "Page Not Found"
            case 52: "Page Removed"
            case 59: "Bad Request"
            case 40...49: "Temporary Failure"
            default: "Permanent Failure"
            }
        }
    }

    public var explanation: String {
        switch self {
        case .invalidURL(let text): "“\(text)” is not a valid Gemini or Gopher address."
        case .blockedPort(let port): "Port \(port) belongs to another kind of service, so Agena doesn’t open it."
        case .identityNeedsOldEncryption:
            """
            This server uses an older kind of encryption (TLS 1.2), which sends your certificate unencrypted. \
            Someone watching the connection could recognise you by it, but couldn’t sign in as you. \
            Nothing was sent.
            """
        case .gopher(let message): message.isEmpty ? "The server gave no further details." : message
        case .userInfoInURL: "Addresses can’t contain a user name or password."
        case .urlTooLong: "Addresses are limited to \(GeminiURL.maximumLength) bytes."
        case .connection(let reason): reason
        case .timedOut: "The server took too long to respond."
        case .malformedHeader: "The server sent a response that doesn’t follow the Gemini protocol."
        case .unsupportedStatus(let code): "The server sent an unknown status code (\(code))."
        case .tooManyRedirects: "The server redirected more than \(GeminiLoader.maximumRedirects) times."
        case .invalidRedirect(let target): "The server redirected to “\(target)”, which can’t be opened."
        case .tooLarge(let limit):
            "The response is larger than \(limit.formatted(.byteCount(style: .file)))."
        case .unsupportedCharset(let name): "The page uses the “\(name)” encoding, which isn’t supported."
        case .certificateChanged(let change):
            """
            \(change.host) presented a different certificate from the one seen before, and the old one \
            is valid until \(change.previousExpiry.formatted(date: .long, time: .omitted)). The server \
            may have been set up again, or someone may be intercepting the connection. Nothing was sent.
            """
        case .identity(let url, let status, let message):
            switch status {
            case 61: "\(url.host) doesn’t accept this certificate for this page. \(message)"
            case 62: "\(url.host) says that this certificate isn’t valid. \(message)"
            default: "\(url.host) uses certificates as accounts instead of passwords. \(message)"
            }
        case .server(let status, let message):
            switch status {
            case 44:
                if let seconds = Int(message) {
                    "The server asks you to wait \(seconds) seconds before trying again."
                } else {
                    "The server asks you to wait before trying again. \(message)"
                }
            default: message.isEmpty ? "The server gave no further details." : message
            }
        }
    }

    /// The numeric status, when the server reported the failure.
    public var status: Int? {
        switch self {
        case .server(let status, _), .identity(_, let status, _): status
        default: nil
        }
    }
}

extension GeminiError: LocalizedError {
    public var errorDescription: String? { title }
    public var failureReason: String? { explanation }
}
