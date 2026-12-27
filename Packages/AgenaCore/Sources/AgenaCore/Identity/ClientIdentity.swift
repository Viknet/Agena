import CryptoKit
import Foundation
import Security

/// Where a certificate may be sent: one server, from a path downwards.
public struct IdentityScope: Codable, Hashable, Sendable {
    public let host: String
    public let port: UInt16
    public let path: String
    /// The user agreed to send the certificate over TLS 1.2, where others can read it.
    public var allowsOldEncryption: Bool

    public init(_ url: GeminiURL, wholeSite: Bool = false, allowsOldEncryption: Bool = false) {
        host = url.host
        port = url.port
        path = wholeSite ? "/" : url.path
        self.allowsOldEncryption = allowsOldEncryption
    }

    public func contains(_ url: GeminiURL) -> Bool {
        guard url.host == host, url.port == port else { return false }
        return url.path == path || url.path.hasPrefix(path.hasSuffix("/") ? path : path + "/")
    }

    public var description: String {
        (host.contains(":") ? "[\(host)]" : host) + (port == GeminiURL.defaultPort ? "" : ":\(port)") + path
    }

    func isSamePlace(as other: IdentityScope) -> Bool {
        host == other.host && port == other.port && path == other.path
    }
}

/// A certificate with its private key, which is what logs a user in to a Gemini site.
public struct ClientIdentity: Codable, Hashable, Identifiable, Sendable {
    enum KeyKind: String, Codable { case ec, rsa }

    public let id: UUID
    public var name: String
    public let created: Date
    public var scopes: [IdentityScope]
    let certificate: Data
    let key: Data
    let keyKind: KeyKind

    init(name: String, certificate: Data, key: Data, keyKind: KeyKind, scopes: [IdentityScope] = []) {
        id = UUID()
        self.name = name
        created = .now
        self.scopes = scopes
        self.certificate = certificate
        self.key = key
        self.keyKind = keyKind
    }

    /// Creates a new certificate. Sites can see its name.
    public init(name: String) throws {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(CertificateBuilder.maximumNameLength))
        let key = P256.Signing.PrivateKey()
        self.init(name: name, certificate: try CertificateBuilder.selfSigned(name: name, key: key),
                  key: key.x963Representation, keyKind: .ec)
        // Better no certificate than one that fails later, when a site already knows it.
        guard makeSecIdentity() != nil else { throw IdentityFileError.creationFailed }
    }

    /// The narrowest of its places that covers the address.
    public func scope(for url: GeminiURL) -> IdentityScope? {
        scopes.filter { $0.contains(url) }.max { $0.path.utf8.count < $1.path.utf8.count }
    }

    /// SHA-256 of the certificate, which is how sites recognise it.
    public var fingerprint: String {
        SHA256.hash(data: certificate).map { String(format: "%02x", $0) }.joined()
    }

    /// Nil when the certificate and the key don't belong together, or aren't supported.
    func makeSecIdentity() -> SecIdentity? {
        let attributes = [
            kSecAttrKeyType: keyKind == .ec ? kSecAttrKeyTypeECSECPrimeRandom : kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
        ] as [CFString: Any]
        guard let certificate = SecCertificateCreateWithData(nil, certificate as CFData),
              let key = SecKeyCreateWithData(key as CFData, attributes as CFDictionary, nil),
              let own = SecKeyCopyPublicKey(key), let certified = SecCertificateCopyKey(certificate),
              CFEqual(own, certified) else { return nil }
        return SecIdentityCreate(nil, certificate, key)
    }
}
