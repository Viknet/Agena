import CryptoKit
import Foundation
import Security
import Synchronization

public struct ServerCertificate: Codable, Hashable, Sendable {
    /// SHA-256 of the DER certificate, as lower-case hex.
    public let fingerprint: String
    public let expiry: Date
    /// When it was first accepted. Versions up to 1.2 didn't store this.
    public internal(set) var trustedSince: Date?

    public init(fingerprint: String, expiry: Date, trustedSince: Date? = nil) {
        self.fingerprint = fingerprint
        self.expiry = expiry
        self.trustedSince = trustedSince
    }

    init(_ certificate: SecCertificate) {
        let der = SecCertificateCopyData(certificate) as Data
        fingerprint = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        // Without a readable expiry the certificate stays pinned until the user replaces it.
        expiry = SecCertificateCopyNotValidAfterDate(certificate) as Date? ?? .distantFuture
    }
}

/// What is known about the encrypted connection that a page came through.
public struct ConnectionInfo: Equatable, Sendable {
    public var certificate: ServerCertificate
    /// The name in the server's certificate. Nothing guarantees that it's true.
    public let name: String?
    public let validFrom: Date?
    public var tlsVersion: String?

    public init(certificate: ServerCertificate, name: String?, validFrom: Date?, tlsVersion: String? = nil) {
        self.certificate = certificate
        self.name = name
        self.validFrom = validFrom
        self.tlsVersion = tlsVersion
    }

    init(_ certificate: SecCertificate) {
        self.init(certificate: ServerCertificate(certificate),
                  name: SecCertificateCopySubjectSummary(certificate) as String?,
                  validFrom: SecCertificateCopyNotValidBeforeDate(certificate) as Date?)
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
            if known[key]?.fingerprint != certificate.fingerprint {
                known[key] = certificate
                known[key]?.trustedSince = now
                file?.save(known)
            }
            return nil
        }
    }

    /// Records the user's decision to accept exactly the presented certificate.
    public func accept(_ change: CertificateChange, now: Date = .now) {
        known.withLock { known in
            let key = Self.key(change.host, change.port)
            known[key] = change.presented
            known[key]?.trustedSince = now
            file?.save(known)
        }
    }

    /// The certificate that is remembered for a server.
    public func certificate(host: String, port: UInt16) -> ServerCertificate? {
        known.withLock { $0[Self.key(host, port)] }
    }

    private static func key(_ host: String, _ port: UInt16) -> String { "\(host):\(port)" }
}
