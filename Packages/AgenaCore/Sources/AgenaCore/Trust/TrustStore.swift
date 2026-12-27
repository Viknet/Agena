import CryptoKit
import Foundation
import Security
import Synchronization

public struct ServerCertificate: Codable, Hashable, Sendable {
    /// SHA-256 of the DER certificate, as lower-case hex.
    public let fingerprint: String
    public let expiry: Date

    public init(fingerprint: String, expiry: Date) {
        self.fingerprint = fingerprint
        self.expiry = expiry
    }

    init(_ certificate: SecCertificate) {
        let der = SecCertificateCopyData(certificate) as Data
        fingerprint = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        // Without a readable expiry the certificate stays pinned until the user replaces it.
        expiry = SecCertificateCopyNotValidAfterDate(certificate) as Date? ?? .distantFuture
    }
}

public struct CertificateChange: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let previousExpiry: Date
    public let presented: ServerCertificate
}

/// Trust on first use: remembers the certificate of every host and port.
public final class TrustStore: Sendable {
    private let file: JSONFile<[String: ServerCertificate]>?
    private let known: Mutex<[String: ServerCertificate]>

    /// Pass nil to keep trust in memory only.
    public init(file: JSONFile<[String: ServerCertificate]>?) {
        self.file = file
        known = Mutex(file?.load() ?? [:])
    }

    /// Returns nil when the certificate is trusted, or the change the user must review.
    public func check(
        _ certificate: ServerCertificate, host: String, port: UInt16, now: Date = .now
    ) -> CertificateChange? {
        known.withLock { known in
            let key = Self.key(host, port)
            if let previous = known[key], previous.fingerprint != certificate.fingerprint,
               previous.expiry > now {
                return CertificateChange(
                    host: host, port: port, previousExpiry: previous.expiry, presented: certificate)
            }
            if known[key] != certificate {
                known[key] = certificate
                file?.save(known)
            }
            return nil
        }
    }

    /// Records the user's decision to accept exactly the presented certificate.
    public func accept(_ change: CertificateChange) {
        known.withLock { known in
            known[Self.key(change.host, change.port)] = change.presented
            file?.save(known)
        }
    }

    private static func key(_ host: String, _ port: UInt16) -> String { "\(host):\(port)" }
}
