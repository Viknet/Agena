import Foundation
import Network
import Security
import Synchronization

/// One request and its response. The connection can't be reused.
///
/// Reads are pulled by the caller, so a slow consumer slows the server down
/// instead of filling memory.
final class Exchange: Sendable {
    enum Security {
        case tls(TrustStore, identity: Credential?)
        /// Gopher sends everything in the clear.
        case none
    }

    private struct State {
        var failure: GeminiError?
        var opening: CheckedContinuation<Void, any Error>?
        var isFinished = false
    }

    /// A client certificate to present during the handshake.
    struct Credential {
        let identity: SecIdentity
        /// TLS 1.2 sends certificates in the clear, so it needs the user's consent.
        let allowsOldEncryption: Bool
        /// Where the certificate is going, for the question to the user.
        let url: GeminiURL
    }

    /// Set when the certificate must not travel over TLS 1.2.
    private let strictURL: GeminiURL?
    private let host: String
    private let port: UInt16
    private let connection: NWConnection
    private let idleTimeout: Duration
    private let queue = DispatchQueue(label: "me.viknet.Agena.exchange")
    private let state: Mutex<State>

    init(host: String, port: UInt16, security: Security, idleTimeout: Duration) {
        self.host = host
        self.port = port
        self.idleTimeout = idleTimeout
        let handshake = Handshake()
        self.handshake = handshake
        strictURL = if case .tls(_, let credential?) = security, !credential.allowsOldEncryption {
            credential.url
        } else {
            nil
        }
        let parameters = switch security {
        case .tls(let trust, let credential):
            NWParameters(tls: Self.tls(host: host, port: port, trust: trust, credential: credential,
                                       handshake: handshake, queue: queue))
        case .none:
            NWParameters.tcp
        }
        connection = NWConnection(
            host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: parameters)
        state = Mutex(State())
    }

    private static func tls(
        host: String, port: UInt16, trust: TrustStore, credential: Credential?,
        handshake: Handshake, queue: DispatchQueue
    ) -> NWProtocolTLS.Options {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let needsTLS13 = credential.map { !$0.allowsOldEncryption } ?? false
        sec_protocol_options_set_min_tls_protocol_version(options, needsTLS13 ? .TLSv13 : .TLSv12)
        if let credential, let identity = sec_identity_create(credential.identity) {
            sec_protocol_options_set_local_identity(options, identity)
        }
        // A resumed session would skip the certificate check.
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_verify_block(options, { _, secTrust, complete in
            let secTrust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
                  let leaf = chain.first else { return complete(false) }
            var info = ConnectionInfo(leaf)
            if let change = trust.check(info.certificate, host: host, port: port) {
                handshake.change.withLock { $0 = change }
                complete(false)
            } else {
                info.certificate = trust.certificate(host: host, port: port) ?? info.certificate
                handshake.info.withLock { $0 = info }
                complete(true)
            }
        }, queue)
        return tls
    }

    /// What the certificate check found out.
    private final class Handshake: Sendable {
        let change = Mutex<CertificateChange?>(nil)
        let info = Mutex<ConnectionInfo?>(nil)
    }
    private let handshake: Handshake

    /// Nil without encryption, or before the connection is open.
    var info: ConnectionInfo? {
        guard var info = handshake.info.withLock({ $0 }) else { return nil }
        if let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata {
            switch sec_protocol_metadata_get_negotiated_tls_protocol_version(metadata.securityProtocolMetadata) {
            case .TLSv12: info.tlsVersion = "TLS 1.2"
            case .TLSv13: info.tlsVersion = "TLS 1.3"
            default: break
            }
        }
        return info
    }

    /// Connects, checks the certificate if there is one, then sends the request.
    func open(sending request: Data) async throws {
        try await guarded {
            try await withCheckedThrowingContinuation { continuation in
                self.state.withLock { $0.opening = continuation }
                self.connection.stateUpdateHandler = { [weak self] in self?.handle($0) }
                self.connection.start(queue: self.queue)
            }
        }
        try await guarded {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                self.connection.send(
                    content: request,
                    completion: .contentProcessed { error in
                        if let error { continuation.resume(throwing: self.translate(error)) }
                        else { continuation.resume() }
                    })
            }
        }
    }

    enum Chunk: Sendable {
        case data(Data)
        /// `clean` is false when the server didn't end the connection properly.
        case end(clean: Bool)
    }

    func next() async throws -> Chunk {
        if state.withLock({ $0.isFinished }) { return .end(clean: true) }
        return try await guarded {
            try await withCheckedThrowingContinuation { continuation in
                self.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
                    data, _, isComplete, error in
                    if isComplete { self.state.withLock { $0.isFinished = true } }
                    if let data, !data.isEmpty {
                        continuation.resume(returning: .data(data))
                    } else if let error {
                        // Cancelling also ends the read with an error; `guarded` tells them apart.
                        self.state.withLock { $0.isFinished = true }
                        if self.state.withLock({ $0.failure }) != nil || Self.isCancellation(error) {
                            continuation.resume(throwing: self.translate(error))
                        } else {
                            continuation.resume(returning: .end(clean: false))
                        }
                    } else {
                        continuation.resume(returning: .end(clean: true))
                    }
                }
            }
        }
    }

    func close() { connection.cancel() }

    // MARK: Private

    private func handle(_ newState: NWConnection.State) {
        switch newState {
        case .ready:
            finishOpening(nil)
        case .waiting(let error), .failed(let error):
            // `waiting` means no route or a refused connection. Report it now rather than hang.
            finishOpening(translate(error))
            connection.cancel()
        case .cancelled:
            finishOpening(CancellationError())
        default:
            break
        }
    }

    private func finishOpening(_ error: (any Error)?) {
        let opening = state.withLock { state in
            defer { state.opening = nil }
            return state.opening
        }
        if let error { opening?.resume(throwing: error) } else { opening?.resume() }
    }

    /// Adds task cancellation and the idle timeout to one network step.
    private func guarded<T: Sendable>(_ step: () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let timer = Task { [weak self, idleTimeout] in
            try await Task.sleep(for: idleTimeout)
            self?.state.withLock { $0.failure = .timedOut }
            self?.connection.cancel()
        }
        defer { timer.cancel() }
        do {
            let result = try await withTaskCancellationHandler(operation: step) { connection.cancel() }
            // Closing the connection can look like a normal end of the response.
            try Task.checkCancellation()
            if let failure = state.withLock({ $0.failure }) { throw failure }
            return result
        } catch {
            try Task.checkCancellation()
            throw state.withLock { $0.failure } ?? error
        }
    }

    private static func isCancellation(_ error: NWError) -> Bool {
        if case .posix(.ECANCELED) = error { true } else { false }
    }

    private func translate(_ error: NWError) -> GeminiError {
        if let change = handshake.change.withLock({ $0 }) { return .certificateChanged(change) }
        switch error {
        case .dns:
            return .connection("The server “\(host)” can’t be found.")
        case .posix(.ECONNREFUSED):
            return .connection("“\(host)” refused the connection.")
        case .posix(.ETIMEDOUT):
            return .timedOut
        case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EHOSTUNREACH):
            return .connection("“\(host)” can’t be reached. Check your network connection.")
        case .tls(errSSLPeerProtocolVersion) where strictURL != nil, .tls(errSSLNegotiation) where strictURL != nil:
            return .identityNeedsOldEncryption(strictURL!)
        case .tls(errSSLPeerHandshakeFail):
            // Apple's TLS has no Ed25519 or ML-DSA support, and no setting to add it.
            return .connection("""
                “\(host)” and this device have no security method in common. The server may use a \
                certificate type that Apple devices don’t support, such as Ed25519.
                """)
        case .tls:
            return .connection("A secure connection to “\(host)” couldn’t be set up. (\(error.localizedDescription))")
        default:
            return .connection(error.localizedDescription)
        }
    }
}
