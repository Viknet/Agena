import Foundation
import Testing
@testable import AgenaCore

struct GopherTests {
    @Test(arguments: [
        ("gopher://Example.org", "gopher://example.org/", "1", ""),
        ("gopher://example.org:70/1", "gopher://example.org/", "1", ""),
        ("gopher://example.org:7070/0/a%20b.txt", "gopher://example.org:7070/0/a%20b.txt", "0", "/a b.txt"),
        ("gopher://example.org/1/dir?x=1", "gopher://example.org/1/dir%3Fx=1", "1", "/dir?x=1"),
        ("gopher://example.org/7/find%09two%20words", "gopher://example.org/7/find%09two%20words", "7", "/find\ttwo words"),
        ("gopher://example.org/0caf%E9", "gopher://example.org/0caf%E9", "0", nil),
    ] as [(String, String, Character, String?)])
    func parsesAddresses(input: String, string: String, type: Character, request: String?) throws {
        let url = try GopherURL(input)
        #expect(url.string == string && url.type == type)
        #expect(try GopherURL(url.string) == url)
        if let request { #expect(url.request == Data(request.utf8)) }
    }

    @Test(arguments: [
        "gopher://example.org/0a%0D%0AQUIT", "gopher://example.org/0a%00", "gopher://user@example.org/",
        "gopher://example.org/7a%09b%09c", "gopher:///1", "gopher://example.org:0/",
        "gopher://example.org:25/0HELO", "gopher://example.org:6379/1x",
    ]) func refusesUnsafeAddresses(input: String) {
        #expect(throws: GeminiError.self) { try GopherURL(input) }
    }

    @Test func addressesOfBothKinds() throws {
        #expect(try PageURL(userInput: "example.org").string == "gemini://example.org/")
        #expect(try PageURL(userInput: "gopher.example.org/0/a").string == "gopher://gopher.example.org/0/a")
        #expect(try PageURL(userInput: "gopher://example.org").isEncrypted == false)
        #expect(throws: GeminiError.self) { try PageURL("https://example.org") }

        let page = try PageURL("gopher://example.org/0/docs/read%20me.txt")
        #expect(page.lastComponent == "read me.txt")
        #expect(page.parent?.string == "gopher://example.org/1/docs")
        #expect(page.parent?.parent?.string == "gopher://example.org/")
        #expect(page.parent?.parent?.parent == nil)

        let search = try PageURL("gopher://example.org/7/find")
        let answer = try search.answering(input: "a\tb\nc")
        #expect(answer.query == "a b c" && answer.withoutQuery == search)
        #expect(search.remainingInputBytes(for: "") > 900)
    }

    @Test func linksBetweenProtocols() throws {
        let gemini = try PageURL("gemini://example.org/a")
        #expect(LinkTarget("gopher://example.org/0x", relativeTo: gemini) == .page(try PageURL("gopher://example.org/0x")))
        #expect(LinkTarget("gopher://example.org:25/0x", relativeTo: gemini) == nil)
    }

    @Test func menuBecomesBlocks() throws {
        let source = [
            "iWelcome\t\terror.host\t1", "i  to a menu\t\terror.host\t1", "1 Docs \t/docs\texample.org\t70",
            "0Read\t/read me.txt\texample.org\t7070\t+", "hWeb\tURL:https://example.org/x\texample.org\t70",
            "7Find\t/find\texample.org\t70", "8Login\t\tbbs.example.org\t23", "3Broken\t\terror.host\t1",
            "0Mail\tQUIT\texample.org\t25", "", ".", "iignored\t\t\t",
        ].joined(separator: "\r\n")
        let document = GopherMenu.document(source)
        #expect(document.blocks == [
            .menuText("Welcome\n  to a menu", columns: 11),
            .link(reference: "gopher://example.org/1/docs", label: "Docs"),
            .link(reference: "gopher://example.org:7070/0/read%20me.txt", label: "Read"),
            .link(reference: "https://example.org/x", label: "Web"),
            .link(reference: "gopher://example.org/7/find", label: "Find"),
            .link(reference: "telnet://bbs.example.org:23", label: "Login"),
            .menuText("Broken\nMail", columns: 11),
        ])
    }

    @Test func textEncodingAndTerminator() {
        #expect(GopherText.decode(Data("Привет".utf8)) == "Привет")
        #expect(GopherText.decode(Data([0x63, 0x61, 0x66, 0xE9])) == "café")
        #expect(GopherText.removingTerminator("a\r\n..b\r\n.\r\n") == "a\n.b")
        #expect(GopherText.removingTerminator("a\n..b\n") == "a\n..b")
    }

    @Test func typesOfItems() throws {
        func type(_ item: String) throws -> String {
            let url = try GopherURL("gopher://example.org/\(item)")
            return GopherLoader.type(url, selector: String(decoding: url.selector, as: UTF8.self)).essence
        }
        #expect(try type("1/a") == "application/gopher-menu")
        #expect(try type("I/a.png") == "image/png")
        #expect(try type("I/photo") == "image/jpeg")
        #expect(try type("9/a.zip") == "application/octet-stream")
    }
}

#if os(macOS)
@Suite(.timeLimit(.minutes(1)))
struct GopherNetworkTests {
    private func server(ending: TestServer.Ending = .clean, _ respond: @escaping @Sendable (String) -> String) async throws -> TestServer {
        try await TestServer(isEncrypted: false) { .init(chunks: [respond($0)], ending: ending) }
    }

    private func load(_ server: TestServer, _ item: String) async throws -> LoadOutcome {
        try await PageLoader(trust: TrustStore(file: nil))
            .load(try PageURL("gopher://localhost:\(server.port)/\(item)"))
    }

    private func text(_ outcome: LoadOutcome) throws -> (String, LoadedContent) {
        guard case .content(let content) = outcome, case .text(let data) = content.body else {
            Issue.record("Unexpected outcome: \(outcome)")
            throw CancellationError()
        }
        return (String(decoding: data, as: UTF8.self), content)
    }

    @Test func loadsMenuTextAndSearch() async throws {
        let server = try await server { request in
            switch request {
            case "/a.txt": "Hello\r\n.\r\n"
            case "/find\ttwo words": "iFound\t\t\t\r\n.\r\n"
            default: "iMenu\t\t\t\r\n.\r\n"
            }
        }
        #expect(try text(try await load(server, "")).1.type.isGopherMenu)
        #expect(try text(try await load(server, "0/a.txt")).0 == "Hello")
        guard case .input(let url, _, false) = try await load(server, "7/find") else {
            Issue.record("Expected a prompt"); return
        }
        let answer = try await PageLoader(trust: TrustStore(file: nil)).load(try url.answering(input: "two words"))
        #expect(try text(answer).0.hasPrefix("iFound"))
        #expect(server.requests == ["\r\n", "/a.txt\r\n", "/find\ttwo words\r\n"])
    }

    @Test func downloadsFiles() async throws {
        let server = try await server { _ in "binary" }
        guard case .content(let content) = try await load(server, "9/a.zip"),
              case .file(let file, let size) = content.body else { Issue.record("Not a file"); return }
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try Data(contentsOf: file)
        #expect(size == 6 && data == Data("binary".utf8))
    }

    @Test func reportsErrorsAndTruncation() async throws {
        let failing = try await server { _ in "3'/x' doesn't exist\t\terror.host\t1\r\n.\r\n" }
        await #expect(throws: GeminiError.gopher("'/x' doesn't exist")) { try await load(failing, "0/x") }
        let abrupt = try await server(ending: .abrupt) { _ in "partial" }
        #expect(try text(try await load(abrupt, "0/x")).1.isPossiblyIncomplete)
    }

    @Test func otherAppsNeedConsent() async throws {
        let server = try await server { _ in "" }
        guard case .externalRedirect(let web) = try await load(server, "hURL:https://example.org/") else {
            Issue.record("Expected a web address"); return
        }
        #expect(web.absoluteString == "https://example.org/")
        await #expect(throws: GeminiError.self) { try await load(server, "hURL:file:///etc/hosts") }
        #expect(server.requests.isEmpty)
    }
}
#endif
