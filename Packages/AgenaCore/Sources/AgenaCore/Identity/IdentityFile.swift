import CryptoKit
import Foundation
import Security

public enum IdentityFileError: LocalizedError, Equatable {
    case noCertificate, noKey, encrypted, unsupportedKey, mismatch, alreadyExists, creationFailed

    public var errorDescription: String? {
        switch self {
        case .noCertificate: "There is no certificate in the file."
        case .noKey: "There is no private key in the file. If it is in a separate file, choose both files together."
        case .encrypted: "The private key is protected with a password. Remove the password first."
        case .unsupportedKey: "Apple devices don’t support this kind of key. They support RSA and the common (NIST) elliptic curves, given by name."
        case .mismatch: "The private key doesn’t belong to the certificate."
        case .creationFailed: "The certificate couldn’t be created."
        case .alreadyExists: "You already have this certificate."
        }
    }
}

/// PEM files, which other Gemini browsers use as well.
extension ClientIdentity {
    /// - Parameter name: Defaults to the name in the certificate.
    public init(pem: String, name: String? = nil) throws {
        let sections = Self.sections(pem)
        guard let certificate = sections.first(where: { $0.label == "CERTIFICATE" })?.data else {
            throw IdentityFileError.noCertificate
        }
        guard !sections.contains(where: { $0.label == "ENCRYPTED PRIVATE KEY" }),
              !pem.contains("Proc-Type: 4,ENCRYPTED") else { throw IdentityFileError.encrypted }
        guard let section = sections.first(where: { $0.label.hasSuffix("PRIVATE KEY") }) else {
            throw IdentityFileError.noKey
        }
        let (key, kind) = try Self.key(section.data, label: section.label)
        let summary = SecCertificateCreateWithData(nil, certificate as CFData).flatMap(SecCertificateCopySubjectSummary)
        self.init(name: name ?? summary as String? ?? "Imported", certificate: certificate, key: key, keyKind: kind)
        // Some old tools describe the curve in full instead of naming it, which Apple can't read.
        guard let readable = SecCertificateCreateWithData(nil, certificate as CFData),
              SecCertificateCopyKey(readable) != nil else { throw IdentityFileError.unsupportedKey }
        guard makeSecIdentity() != nil else { throw IdentityFileError.mismatch }
    }

    /// The certificate and its private key. Whoever has this file can sign in as the user.
    public var pem: String {
        let secret = switch keyKind {
        case .ec:
            (try? P256.Signing.PrivateKey(x963Representation: key).pemRepresentation)
                ?? (try? P384.Signing.PrivateKey(x963Representation: key).pemRepresentation)
                ?? (try? P521.Signing.PrivateKey(x963Representation: key).pemRepresentation) ?? ""
        case .rsa: Self.section("RSA PRIVATE KEY", key)
        }
        return Self.section("CERTIFICATE", certificate) + secret + "\n"
    }

    private static func section(_ label: String, _ data: Data) -> String {
        """
        -----BEGIN \(label)-----
        \(data.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]))
        -----END \(label)-----

        """
    }

    private static func sections(_ pem: String) -> [(label: String, data: Data)] {
        var result: [(String, Data)] = []
        var label: String?
        var body = ""
        for line in pem.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("-----BEGIN "), line.hasSuffix("-----") {
                label = String(line.dropFirst(11).dropLast(5))
                body = ""
            } else if line.hasPrefix("-----END ") {
                if let label, let data = Data(base64Encoded: body) { result.append((label, data)) }
                label = nil
            } else if label != nil, !line.contains(":") {
                body += line
            }
        }
        return result
    }

    static func key(_ data: Data, label: String) throws -> (Data, KeyKind) {
        if label == "RSA PRIVATE KEY" { return (data, .rsa) }
        let pem = section(label, data)
        if let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) { return (key.x963Representation, .ec) }
        if let key = try? P384.Signing.PrivateKey(pemRepresentation: pem) { return (key.x963Representation, .ec) }
        if let key = try? P521.Signing.PrivateKey(pemRepresentation: pem) { return (key.x963Representation, .ec) }
        if let key = shortKey(data, label: label) { return (key, .ec) }
        // PKCS #8: a version, the algorithm, and the key itself.
        let rsa = DER.identifier(0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01)
        guard let info = DER.read(data), let version = DER.read(info.content),
              let algorithm = DER.read(version.rest), algorithm.content.starts(with: rsa),
              let key = DER.read(algorithm.rest), key.tag == 0x04 else { throw IdentityFileError.unsupportedKey }
        return (key.content, .rsa)
    }

    /// Reads an elliptic curve key whose number begins with zeros. LibreSSL leaves those out,
    /// which affects one key in 256, and CryptoKit then refuses the key.
    private static func shortKey(_ data: Data, label: String) -> Data? {
        var data = data
        var curve: Data?
        if label != "EC PRIVATE KEY" {
            let ec = DER.identifier(0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01)
            guard let info = DER.read(data), let version = DER.read(info.content),
                  let algorithm = DER.read(version.rest), algorithm.content.starts(with: ec),
                  let key = DER.read(algorithm.rest), key.tag == 0x04 else { return nil }
            curve = Data(algorithm.content.dropFirst(ec.count))
            data = key.content
        }
        // SEC 1: a version, the number, and optionally the curve.
        guard let info = DER.read(data), let version = DER.read(info.content),
              let number = DER.read(version.rest), number.tag == 0x04 else { return nil }
        if curve == nil, let parameters = DER.read(number.rest), parameters.tag == 0xA0 { curve = parameters.content }
        func padded(_ size: Int) -> Data { Data(count: max(0, size - number.content.count)) + number.content }
        return switch curve {
        case DER.identifier(0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07):
            try? P256.Signing.PrivateKey(rawRepresentation: padded(32)).x963Representation
        case DER.identifier(0x2B, 0x81, 0x04, 0x00, 0x22):
            try? P384.Signing.PrivateKey(rawRepresentation: padded(48)).x963Representation
        case DER.identifier(0x2B, 0x81, 0x04, 0x00, 0x23):
            try? P521.Signing.PrivateKey(rawRepresentation: padded(66)).x963Representation
        default: nil
        }
    }
}
