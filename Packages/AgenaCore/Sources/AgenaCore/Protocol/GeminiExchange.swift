import Foundation
import Network
import Security
import Synchronization

/// One request and its response. The connection can't be reused.
///
/// Reads are pulled by the caller, so a slow consumer slows the server down
/// instead of filling memory.
final class GeminiExchange: Sendable {
    private struct State {
        var failure: GeminiError?
        var opening: CheckedContinuation<Void, any Error>?
        var isFinished = false
    }

    private let url: GeminiURL
    private let connection: NWConnection
    private let idleTimeout: Duration
    private let queue = DispatchQueue(label: "me.viknet.Agena.exchange")
    private let state: Mutex<State>

    init(url: GeminiURL, trust: TrustStore, idleTimeout: Duration) {
        self.url = url
        self.idleTimeout = idleTimeout

        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        // A resumed session would skip the certificate check.
        sec_protocol_options_set_tls_resumption_enabled(options, false)

        let rejection = Rejection()
        sec_protocol_options_set_verify_block(options, { _, secTrust, complete in
            let secTrust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
                  let leaf = chain.first else { return complete(false) }
            if let change = trust.check(ServerCertificate(leaf), host: url.host, port: url.port) {
                rejection.change.withLock { $0 = change }
                complete(false)
            } else {
                complete(true)
            }
        }, queue)

        connection = NWConnection(
            host: NWEndpoint.Host(url.host), port: NWEndpoint.Port(rawValue: url.port)!,
            using: NWParameters(tls: tls))
        state = Mutex(State())
        self.rejection = rejection
    }

    private final class Rejection: Sendable {
        let change = Mutex<CertificateChange?>(nil)
    }
    private let rejection: Rejection

    /// Connects, checks the certificate, then sends the request.
    func open() async throws {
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
                    content: Data((self.url.string + "\r\n").utf8),
                    completion: .contentProcessed { error in
                        if let error { continuation.resume(throwing: self.translate(error)) }
                        else { continuation.resume() }
                    })
            }
        }
    }

    enum Chunk: Sendable {
        case data(Data)
        /// `clean` is false when the server didn't end the TLS session properly.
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
        if let change = rejection.change.withLock({ $0 }) { return .certificateChanged(change) }
        switch error {
        case .dns:
            return .connection("The server “\(url.host)” can’t be found.")
        case .posix(.ECONNREFUSED):
            return .connection("“\(url.authority)” refused the connection.")
        case .posix(.ETIMEDOUT):
            return .timedOut
        case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EHOSTUNREACH):
            return .connection("“\(url.host)” can’t be reached. Check your network connection.")
        case .tls(errSSLPeerHandshakeFail):
            // Apple's TLS has no Ed25519 or ML-DSA support, and no setting to add it.
            return .connection("""
                “\(url.host)” and this device have no security method in common. The server may use a \
                certificate type that Apple devices don’t support, such as Ed25519.
                """)
        case .tls:
            return .connection("A secure connection to “\(url.host)” couldn’t be set up. (\(error.localizedDescription))")
        default:
            return .connection(error.localizedDescription)
        }
    }
}
