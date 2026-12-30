#if os(macOS)
import Foundation
import Network
import Security
import Synchronization
import Testing
@testable import AgenaCore

/// A Gemini server on the loopback interface with a throwaway self-signed certificate.
final class TestServer: Sendable {
    enum Ending { case clean, abrupt, never }
    struct Reply { var chunks: [String]; var ending = Ending.clean }

    let port: UInt16
    private let listener: NWListener
    private let log: LogBox
    final class LogBox: Sendable {
        let requests = Mutex<[String]>([])
        /// Fingerprints of the client certificates that were presented.
        let certificates = Mutex<[String]>([])
        /// A released connection closes itself, so keep them all.
        let connections = Mutex<[NWConnection]>([])
    }
    var certificates: [String] { log.certificates.withLock { $0 } }
    var requests: [String] { log.requests.withLock { $0 } }

    init(port: UInt16 = 0, isEncrypted: Bool = true, asksForIdentity: Bool = false,
         maximumVersion: tls_protocol_version_t? = nil, respond: @escaping @Sendable (String) -> Reply) async throws {
        let log = LogBox()
        self.log = log
        let parameters: NWParameters
        if isEncrypted {
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(
                options.securityProtocolOptions, sec_identity_create(try Self.makeIdentity())!)
            if let maximumVersion {
                sec_protocol_options_set_max_tls_protocol_version(options.securityProtocolOptions, maximumVersion)
            }
            if asksForIdentity {
                sec_protocol_options_set_peer_authentication_required(options.securityProtocolOptions, true)
                sec_protocol_options_set_verify_block(options.securityProtocolOptions, { _, trust, complete in
                    let trust = sec_trust_copy_ref(trust).takeRetainedValue()
                    let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
                    if let leaf { log.certificates.withLock { $0.append(ServerCertificate(leaf).fingerprint) } }
                    complete(true)
                }, DispatchQueue(label: "test-server-trust"))
            }
            parameters = NWParameters(tls: options)
        } else {
            parameters = .tcp
        }
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!)
        listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "test-server")
        listener.newConnectionHandler = { connection in
            log.connections.withLock { $0.append(connection) }
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 2048) { data, _, _, _ in
                guard let data, !data.isEmpty else { return }
                let request = String(decoding: data, as: UTF8.self)
                log.requests.withLock { $0.append(request) }
                let reply = respond(request.trimmingCharacters(in: .whitespacesAndNewlines))
                Self.send(reply.chunks[...], ending: reply.ending, on: connection, queue: queue)
            }
        }
        let listener = listener
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error), .waiting(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        self.port = listener.port!.rawValue
    }

    deinit {
        listener.cancel()
        log.connections.withLock { $0.forEach { $0.cancel() } }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { if case .cancelled = $0 { continuation.resume() } }
            listener.cancel()
        }
    }

    private static func send(
        _ chunks: ArraySlice<String>, ending: Ending, on connection: NWConnection, queue: DispatchQueue
    ) {
        guard let chunk = chunks.first else {
            switch ending {
            case .clean:
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                                completion: .contentProcessed { _ in connection.cancel() })
            case .abrupt: connection.forceCancel()
            case .never: break
            }
            return
        }
        connection.send(content: Data(chunk.utf8), completion: .contentProcessed { _ in
            queue.asyncAfter(deadline: .now() + 0.05) {
                send(chunks.dropFirst(), ending: ending, on: connection, queue: queue)
            }
        })
    }

    private static func makeIdentity() throws -> SecIdentity {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func openssl(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/openssl")
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        try openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "30",
                    "-subj", "/CN=localhost", "-keyout", "key.pem", "-out", "cert.pem")
        try openssl("pkcs12", "-export", "-inkey", "key.pem", "-in", "cert.pem",
                    "-passout", "pass:test", "-out", "id.p12")
        let data = try Data(contentsOf: directory.appending(path: "id.p12"))
        var items: CFArray?
        let options = [kSecImportExportPassphrase: "test", kSecImportToMemoryOnly: true] as [CFString: Any]
        try #require(SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess)
        let first = try #require((items as? [[String: Any]])?.first)
        return first[kSecImportItemIdentity as String] as! SecIdentity
    }
}

@Suite(.timeLimit(.minutes(1)))
struct NetworkTests {
    func loader() -> GeminiLoader {
        var loader = GeminiLoader(trust: TrustStore(file: nil))
        loader.idleTimeout = .seconds(5)
        return loader
    }

    func url(_ server: TestServer, _ path: String = "/") throws -> GeminiURL {
        try GeminiURL("gemini://localhost:\(server.port)\(path)")
    }

    func content(_ outcome: LoadOutcome) throws -> LoadedContent {
        guard case .content(let content) = outcome else {
            Issue.record("Unexpected outcome: \(outcome)")
            throw CancellationError()
        }
        return content
    }

    @Test func loadsPageInChunks() async throws {
        let server = try await TestServer { _ in
            .init(chunks: ["2", "0 text/gemini\r", "\n# He", "llo\n", "world"])
        }
        let page = try content(try await loader().load(try url(server, "/a?b")))
        guard case .text(let data) = page.body else { Issue.record("Not text"); return }
        #expect(String(decoding: data, as: UTF8.self) == "# Hello\nworld")
        #expect(!page.isPossiblyIncomplete)
        #expect(server.requests == ["gemini://localhost:\(server.port)/a?b\r\n"])
    }

    @Test func describesConnection() async throws {
        let server = try await TestServer { _ in .init(chunks: ["20 text/gemini\r\nHi"]) }
        let loader = loader()
        let first = try #require(try content(try await loader.load(try url(server))).connection)
        #expect(first.name == "localhost" && first.tlsVersion == "TLS 1.3")
        #expect(first.certificate.fingerprint.count == 64)
        #expect(abs(try #require(first.validFrom).timeIntervalSinceNow) < 86_400)
        #expect(first.certificate.expiry > .now + 28 * 86_400)
        #expect(abs(try #require(first.certificate.trustedSince).timeIntervalSinceNow) < 60)
        let second = try content(try await loader.load(try url(server))).connection
        #expect(second == first, "The date of the first visit should stay")
    }

    @Test func reportsTruncation() async throws {
        let server = try await TestServer { _ in
            .init(chunks: ["20 text/plain\r\npartial"], ending: .abrupt)
        }
        let page = try content(try await loader().load(try url(server)))
        #expect(page.isPossiblyIncomplete)
    }

    @Test func downloadsToFile() async throws {
        let server = try await TestServer { _ in
            .init(chunks: ["20 application/zip\r\n", "abc", "def"])
        }
        let page = try content(try await loader().load(try url(server)))
        guard case .file(let file, let size) = page.body else { Issue.record("Not a file"); return }
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(size == 6)
        #expect(try Data(contentsOf: file) == Data("abcdef".utf8))
    }

    @Test func followsRedirects() async throws {
        let server = try await TestServer { request in
            request.hasSuffix("/new") ? .init(chunks: ["20 text/plain\r\nok"])
                : .init(chunks: ["30 /new\r\n"])
        }
        let page = try content(try await loader().load(try url(server, "/old?secret")))
        #expect(page.url == .gemini(try url(server, "/new")))
    }

    @Test func limitsRedirects() async throws {
        let server = try await TestServer { _ in .init(chunks: ["31 /again\r\n"]) }
        let target = try url(server)
        await #expect(throws: GeminiError.tooManyRedirects) { try await loader().load(target) }
        #expect(server.requests.count == 6)
    }

    @Test func externalRedirectIsNotFollowed() async throws {
        let server = try await TestServer { request in
            .init(chunks: [request.hasSuffix("/file") ? "30 file:///etc\r\n" : "30 https://example.org/\r\n"])
        }
        guard case .externalRedirect(let target) = try await loader().load(try url(server)) else {
            Issue.record("Expected an external redirect"); return
        }
        #expect(target.absoluteString == "https://example.org/")
        let file = try url(server, "/file")
        await #expect(throws: GeminiError.self) { try await loader().load(file) }
    }

    @Test func input() async throws {
        let server = try await TestServer { _ in .init(chunks: ["11 Password\r\n"]) }
        guard case .input(_, let prompt, let isSensitive) = try await loader().load(try url(server)) else {
            Issue.record("Expected input"); return
        }
        #expect(prompt == "Password" && isSensitive)
    }

    @Test func serverErrors() async throws {
        let server = try await TestServer { _ in .init(chunks: ["51 Nope\r\n"]) }
        let target = try url(server)
        await #expect(throws: GeminiError.server(status: 51, message: "Nope")) {
            try await loader().load(target)
        }
    }

    @Test func endlessHeaderIsRejected() async throws {
        let server = try await TestServer { _ in
            .init(chunks: ["20 " + String(repeating: "x", count: 3000)], ending: .never)
        }
        let target = try url(server)
        await #expect(throws: GeminiError.malformedHeader) { try await loader().load(target) }
    }

    @Test func memoryLimit() async throws {
        let server = try await TestServer { _ in .init(chunks: ["20 text/plain\r\n0123456789"]) }
        var small = loader()
        small.memoryLimit = 5
        let target = try url(server)
        let limited = small
        await #expect(throws: GeminiError.tooLarge(limit: 5)) { try await limited.load(target) }
    }

    @Test func changedCertificateStopsBeforeRequest() async throws {
        let loader = loader()
        let first = try await TestServer { _ in .init(chunks: ["20 text/plain\r\nold"]) }
        let target = try url(first)
        _ = try await loader.load(target)
        await first.stop()

        let second = try await TestServer(port: first.port) { _ in .init(chunks: ["20 text/plain\r\nnew"]) }
        var change: CertificateChange?
        do {
            _ = try await loader.load(target)
            Issue.record("The changed certificate was accepted")
        } catch GeminiError.certificateChanged(let found) {
            change = found
        }
        #expect(second.requests.isEmpty)

        loader.trust.accept(try #require(change))
        _ = try await loader.load(target)
        #expect(second.requests.count == 1)
    }

    @Test func timesOut() async throws {
        let server = try await TestServer { _ in .init(chunks: ["20 text/plain\r\n"], ending: .never) }
        var hasty = loader()
        hasty.idleTimeout = .milliseconds(500)
        let target = try url(server)
        let impatient = hasty
        await #expect(throws: GeminiError.timedOut) { try await impatient.load(target) }
    }

    @Test func refusedConnection() async throws {
        let server = try await TestServer { _ in .init(chunks: []) }
        let target = try url(server)
        await server.stop()
        await #expect(throws: GeminiError.self) { try await loader().load(target) }
    }

    /// Cancels at many different moments, including before the connection starts.
    @Test func cancellation() async throws {
        let server = try await TestServer { _ in .init(chunks: ["20 text/plain\r\n"], ending: .never) }
        let target = try url(server)
        let loader = loader()
        for step in 0..<40 {
            let task = Task { try await loader.load(target) }
            try await Task.sleep(for: .microseconds(step * step * 60))
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }
}
#endif
