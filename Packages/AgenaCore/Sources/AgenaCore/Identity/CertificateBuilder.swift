import CryptoKit
import Foundation

/// Makes the self-signed certificates that Gemini sites use as accounts. Apple's frameworks
/// can read and use certificates, but have no public way to create one.
enum CertificateBuilder {
    static let maximumNameLength = 64

    /// RFC 5280's date for certificates that don't expire.
    static let noExpiry = Date(timeIntervalSince1970: 253_402_300_799)

    static func selfSigned(
        name: String, key: P256.Signing.PrivateKey, from start: Date = .now, until end: Date = noExpiry
    ) throws -> Data {
        let algorithm = DER.sequence(DER.identifier(0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02))
        let commonName = DER.sequence(DER.identifier(0x55, 0x04, 0x03), DER.text(name))
        let subject = DER.sequence(DER.set(commonName))
        let publicKey = DER.sequence(
            DER.sequence(DER.identifier(0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01),
                         DER.identifier(0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07)),
            DER.bitString(key.publicKey.x963Representation))
        let serial = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        let certificate = DER.sequence(
            DER.element(0xA0, DER.integer(Data([2]))),
            DER.integer(serial),
            algorithm,
            subject,
            // Clocks differ, so start a little earlier.
            DER.sequence(DER.date(start.addingTimeInterval(-86_400)), DER.date(end)),
            subject,
            publicKey)
        let signature = try key.signature(for: certificate).derRepresentation
        return DER.sequence(certificate, algorithm, DER.bitString(signature))
    }
}
