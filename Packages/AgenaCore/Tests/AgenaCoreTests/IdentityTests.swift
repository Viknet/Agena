#if os(macOS)
import CryptoKit
import Foundation
import Security
import Testing
@testable import AgenaCore

struct IdentityTests {
    private func openssl(_ arguments: String..., input: Data) throws -> String {
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/openssl")
        process.arguments = arguments
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stdout
        try process.run()
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        let output = try stdout.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return String(decoding: output, as: UTF8.self)
    }

    @Test func opensslAcceptsNewCertificate() throws {
        let identity = try ClientIdentity(name: "Анна 🐈")
        let text = try openssl("x509", "-inform", "DER", "-noout", "-text", input: identity.certificate)
        #expect(text.contains("Version: 3") && text.contains("ecdsa-with-SHA256") && text.contains("prime256v1"))
        #expect(text.contains("Dec 31 23:59:59 9999"))
        let pem = "-----BEGIN CERTIFICATE-----\n\(identity.certificate.base64EncodedString(options: .lineLength64Characters))\n-----END CERTIFICATE-----\n"
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).pem")
        try Data(pem.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        // A self-signed certificate verifies against itself, which checks the signature.
        #expect(try openssl("verify", "-CAfile", file.path, file.path, input: Data()).contains("OK"))
        #expect(identity.makeSecIdentity() != nil)
        let certificate = try #require(SecCertificateCreateWithData(nil, identity.certificate as CFData))
        #expect(SecCertificateCopySubjectSummary(certificate) as String? == "Анна 🐈")
    }

    @Test(arguments: [["rsa:2048"], ["ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-pkeyopt", "ec_param_enc:named_curve"],
                      ["ec", "-pkeyopt", "ec_paramgen_curve:secp384r1", "-pkeyopt", "ec_param_enc:named_curve"]])
    func importsAndExportsFiles(algorithm: [String]) throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = directory.appending(path: "key.pem"), certificate = directory.appending(path: "cert.pem")
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/openssl")
        process.arguments = ["req", "-x509", "-nodes", "-days", "30", "-subj", "/CN=other", "-keyout", key.path,
                             "-out", certificate.path, "-newkey"] + algorithm
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let secret = try String(contentsOf: key, encoding: .utf8), open = try String(contentsOf: certificate, encoding: .utf8)

        let identity = try ClientIdentity(pem: secret + open)
        #expect(identity.name == "other")
        #expect(try ClientIdentity(pem: identity.pem, name: "Copy").fingerprint == identity.fingerprint)
        #expect(throws: IdentityFileError.noKey) { try ClientIdentity(pem: open, name: "") }
        #expect(throws: IdentityFileError.noCertificate) { try ClientIdentity(pem: secret, name: "") }
        let stranger = try ClientIdentity(name: "Stranger").pem
        let strangersKey = String(stranger[stranger.range(of: "-----BEGIN PRIVATE")!.lowerBound...])
        #expect(throws: IdentityFileError.mismatch) { try ClientIdentity(pem: open + strangersKey, name: "") }
    }

    /// LibreSSL leaves out zeros at the beginning of a key, as here.
    @Test func importsKeysThatBeginWithZero() throws {
        var key = P256.Signing.PrivateKey()
        while key.rawRepresentation.first != 0 { key = P256.Signing.PrivateKey() }
        let number = DER.element(0x04, Data(key.rawRepresentation.drop { $0 == 0 }))
        let curve = DER.identifier(0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07)
        let version = DER.integer(Data([1]))
        let files = [
            "EC PRIVATE KEY": DER.sequence(version, number, DER.element(0xA0, curve)),
            "PRIVATE KEY": DER.sequence(
                DER.integer(Data([0])), DER.sequence(DER.identifier(0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01), curve),
                DER.element(0x04, DER.sequence(version, number))),
        ]
        let certificate = try CertificateBuilder.selfSigned(name: "Zero", key: key)
        for (label, data) in files {
            let pem = "-----BEGIN \(label)-----\n\(data.base64EncodedString())\n-----END \(label)-----\n"
                + "-----BEGIN CERTIFICATE-----\n\(certificate.base64EncodedString())\n-----END CERTIFICATE-----\n"
            #expect(try ClientIdentity(pem: pem).makeSecIdentity() != nil, "\(label)")
        }
    }

    @Test func refusesUnsupportedKeys() throws {
        let certificate = try ClientIdentity(name: "A").pem
        let start = certificate[..<certificate.range(of: "-----BEGIN PRIVATE")!.lowerBound]
        // An Ed25519 key.
        let key = "-----BEGIN PRIVATE KEY-----\nMC4CAQAwBQYDK2VwBCIEINTuctv5E1hK1bbY8fdp+K06/nwoy/HU++CXqI9EdVhC\n-----END PRIVATE KEY-----\n"
        #expect(throws: IdentityFileError.unsupportedKey) { try ClientIdentity(pem: start + key, name: "") }
        let locked = "-----BEGIN ENCRYPTED PRIVATE KEY-----\nMC4=\n-----END ENCRYPTED PRIVATE KEY-----\n"
        #expect(throws: IdentityFileError.encrypted) { try ClientIdentity(pem: start + locked, name: "") }
    }

    @Test(arguments: [0, 1, 127, 128, 255, 256, 65_535, 65_536])
    func lengthsAreEncodedCorrectly(count: Int) throws {
        let content = Data(repeating: 7, count: count)
        let element = try #require(DER.read(DER.element(0x04, content) + [1, 2]))
        #expect(element.tag == 0x04 && element.content == content && element.rest == Data([1, 2]))
    }

    @Test func scopes() throws {
        let scope = IdentityScope(try GeminiURL("gemini://example.org/a/b"))
        for inside in ["/a/b", "/a/b/", "/a/b/c?q"] {
            #expect(scope.contains(try GeminiURL("gemini://example.org\(inside)")))
        }
        for outside in ["gemini://example.org/a", "gemini://example.org/a/bc", "gemini://example.org/",
                        "gemini://example.org:1966/a/b", "gemini://www.example.org/a/b", "gemini://example.org/a/b/../c"] {
            #expect(!scope.contains(try GeminiURL(outside)))
        }
        #expect(IdentityScope(try GeminiURL("gemini://example.org/a/b"), wholeSite: true).path == "/")
    }

    @MainActor @Test func choosingCertificates() throws {
        let storage = MemoryIdentityStorage()
        let identities = Identities(storage: storage)
        let first = try #require(identities.create(name: "First")), second = try #require(identities.create(name: "Second"))
        let site = try GeminiURL("gemini://example.org/"), page = try GeminiURL("gemini://example.org/a/b")
        func current(_ url: GeminiURL) -> String? { identities.lookup.identity(for: url)?.name }
        #expect(current(page) == nil)
        identities.use(first.id, in: IdentityScope(site))
        identities.use(second.id, in: IdentityScope(page))
        #expect(current(page) == "Second" && current(site) == "First")
        // Choosing another one for the same place replaces the first.
        identities.use(second.id, in: IdentityScope(site))
        #expect(current(site) == "Second")
        #expect(Identities(storage: storage).items == identities.items)
        identities.allowOldEncryption(for: site)
        #expect(identities.identity(for: .gemini(site))?.scope(for: site)?.allowsOldEncryption == true)
        #expect(identities.identity(for: .gemini(page))?.scope(for: page)?.allowsOldEncryption == false)
        identities.stopUsing(for: page)
        #expect(current(page) == nil && current(site) == nil)
        identities.delete(first.id)
        #expect(identities.items.map(\.name) == ["Second"] && storage.load().count == 1)
    }
}

@Suite(.timeLimit(.minutes(1)))
struct IdentityNetworkTests {
    @Test func signsInWithTLS13() async throws {
        let server = try await TestServer(asksForIdentity: true) { _ in .init(chunks: ["20 text/gemini\r\nhi"]) }
        let url = try GeminiURL("gemini://localhost:\(server.port)/account")
        var identity = try ClientIdentity(name: "Test")
        identity.scopes = [IdentityScope(url)]
        let chosen = identity
        var loader = GeminiLoader(trust: TrustStore(file: nil))
        loader.idleTimeout = .seconds(5)
        loader.identity = { chosen.scope(for: $0) == nil ? nil : chosen }
        _ = try await loader.load(url)
        #expect(server.certificates == [identity.fingerprint])
    }

    @Test func certificateStaysInItsPlace() async throws {
        let other = try await TestServer(asksForIdentity: true) { _ in .init(chunks: ["20 text/gemini\r\nhi"]) }
        let server = try await TestServer { [port = other.port] request in
            .init(chunks: ["30 gemini://localhost:\(port)\(request.hasSuffix("/in") ? "/account" : "/elsewhere")\r\n"])
        }
        let account = try GeminiURL("gemini://localhost:\(other.port)/account")
        let start = try GeminiURL("gemini://localhost:\(server.port)/in"), away = try GeminiURL("gemini://localhost:\(server.port)/out")
        let (loader, fingerprint) = try await MainActor.run {
            let identities = Identities(storage: MemoryIdentityStorage())
            let identity = try #require(identities.create(name: "Test"))
            identities.use(identity.id, in: IdentityScope(account))
            // Also used where the redirect starts, which must not carry over.
            identities.use(identity.id, in: IdentityScope(away))
            var loader = PageLoader(trust: TrustStore(file: nil), identities: identities.lookup)
            loader.gemini.idleTimeout = .seconds(5)
            return (loader, identity.fingerprint)
        }
        _ = try await loader.load(.gemini(start))
        #expect(other.certificates == [fingerprint])
        _ = try? await loader.load(.gemini(away))
        #expect(other.certificates == [fingerprint], "Nothing may be sent outside its path")
    }

    @Test func errorNamesThePageThatAsked() async throws {
        let server = try await TestServer { request in
            .init(chunks: [request.hasSuffix("/in") ? "30 /account\r\n" : "60 Log in\r\n"])
        }
        let start = try GeminiURL("gemini://localhost:\(server.port)/in")
        let account = try GeminiURL("gemini://localhost:\(server.port)/account")
        await #expect(throws: GeminiError.identity(account, status: 60, message: "Log in")) {
            try await GeminiLoader(trust: TrustStore(file: nil)).load(start)
        }
    }

    @Test func oldEncryptionNeedsConsent() async throws {
        let server = try await TestServer(asksForIdentity: true, maximumVersion: .TLSv12) { _ in
            .init(chunks: ["20 text/gemini\r\nhi"])
        }
        let url = try GeminiURL("gemini://localhost:\(server.port)/")
        let identity = Box(try ClientIdentity(name: "Test"))
        var loader = GeminiLoader(trust: TrustStore(file: nil))
        loader.idleTimeout = .seconds(5)
        loader.identity = { _ in identity.value }
        identity.value.scopes = [IdentityScope(url)]
        let strict = loader
        await #expect(throws: GeminiError.identityNeedsOldEncryption(url)) { try await strict.load(url) }
        #expect(server.certificates.isEmpty && server.requests.isEmpty)
        identity.value.scopes = [IdentityScope(url, allowsOldEncryption: true)]
        _ = try await loader.load(url)
        #expect(server.certificates == [identity.value.fingerprint])
    }
}

private final class Box: @unchecked Sendable {
    var value: ClientIdentity
    init(_ value: ClientIdentity) { self.value = value }
}
#endif
