import CoreGraphics
import Foundation
import Testing
@testable import AgenaCore

struct GeminiURLTests {
    @Test(arguments: [
        ("example.org", "gemini://example.org/"),
        ("  gemini://Example.ORG:1965 ", "gemini://example.org/"),
        ("GEMINI://example.org/a", "gemini://example.org/a"),
        ("example.org:1966/a/../b/./c", "gemini://example.org:1966/b/c"),
        ("gemini://example.org/a?q=1#part", "gemini://example.org/a?q=1"),
        ("gemini://example.org?x", "gemini://example.org/?x"),
        ("gemini://example.org/a//b/", "gemini://example.org/a//b/"),
        ("gemini://example.org/%2e%2e%2Fa", "gemini://example.org/%2e%2e%2Fa"),
        ("gemini://example.org/тест", "gemini://example.org/%D1%82%D0%B5%D1%81%D1%82"),
        ("gemini://bücher.example/", "gemini://xn--bcher-kva.example/"),
        ("gemini://[::1]:1966/", "gemini://[::1]:1966/"),
    ])
    func normalises(input: String, expected: String) throws {
        let url = try GeminiURL(userInput: input)
        #expect(url.string == expected)
        #expect(try GeminiURL(url.string) == url)
    }

    @Test(arguments: ["", "https://example.org", "gemini://", "gemini://user:pw@example.org/",
                      "gemini://user@example.org/", "gemini://example.org:99999/"])
    func rejects(input: String) {
        #expect(throws: GeminiError.self) { try GeminiURL(userInput: input) }
    }

    @Test func enforcesLength() throws {
        let prefix = "gemini://example.org/"
        let longest = prefix + String(repeating: "a", count: 1024 - prefix.count)
        #expect(try GeminiURL(longest).string.utf8.count == 1024)
        #expect(throws: GeminiError.urlTooLong) { try GeminiURL(longest + "a") }
    }

    @Test func inputReplacesQuery() throws {
        let url = try GeminiURL("gemini://example.org/s?old")
        #expect(try url.answering(input: "a b+c&d\né").string
            == "gemini://example.org/s?a%20b%2Bc%26d%0A%C3%A9")
        let free = url.remainingInputBytes(for: "")
        #expect(try url.answering(input: String(repeating: "x", count: free)).string.utf8.count == 1024)
        #expect(throws: GeminiError.urlTooLong) {
            try url.answering(input: String(repeating: "x", count: free + 1))
        }
    }

    @Test(arguments: [
        ("c", "gemini://example.org/a/c"), ("/c", "gemini://example.org/c"),
        ("../c", "gemini://example.org/c"), ("?q", "gemini://example.org/a/b?q"),
        ("//other.org", "gemini://other.org/"), ("..", "gemini://example.org/"),
        ("https://example.org/x", "https://example.org/x"),
        ("mailto:a@example.org", "mailto:a@example.org"),
    ])
    func resolvesLinks(reference: String, expected: String) throws {
        let base = try GeminiURL("gemini://example.org/a/b?old")
        #expect(LinkTarget(reference, relativeTo: .gemini(base))?.string == expected)
    }

    @Test func parent() throws {
        #expect(try GeminiURL("gemini://e.org/a/b").parent?.string == "gemini://e.org/a/")
        #expect(try GeminiURL("gemini://e.org/a/").parent?.string == "gemini://e.org/")
        #expect(try GeminiURL("gemini://e.org/").parent == nil)
    }

    @Test func externalPolicy() throws {
        #expect(!LinkTarget.isAllowedExternally(URL(string: "file:///Applications/Calculator.app")!))
        #expect(!LinkTarget.needsConfirmation(URL(string: "https://example.org")!))
        #expect(LinkTarget.needsConfirmation(URL(string: "ssh://example.org")!))
    }
}

struct HeaderTests {
    @Test func parses() throws {
        let header = try GeminiHeader(line: Data("20 text/gemini; lang=en".utf8))
        #expect(header.status == 20)
        #expect(header.meta == "text/gemini; lang=en")
        #expect(try GeminiHeader(line: Data("51".utf8)).meta == "")
        #expect(try GeminiHeader(line: Data("14 x".utf8)).kind == .input)
        #expect(try GeminiHeader(line: Data("29 x".utf8)).kind == .success)
    }

    @Test(arguments: ["", "2", "2x ok", "200 ok", "20\ttext/gemini", "HTTP/1.1 200 OK"])
    func rejectsMalformed(line: String) {
        #expect(throws: GeminiError.malformedHeader) { try GeminiHeader(line: Data(line.utf8)) }
    }

    @Test(arguments: ["09 x", "70 x", "99 x"])
    func rejectsUnknownGroups(line: String) {
        #expect(throws: GeminiError.self) { try GeminiHeader(line: Data(line.utf8)) }
    }

    @Test func metaLimit() throws {
        let meta = String(repeating: "m", count: 1024)
        #expect(try GeminiHeader(line: Data("40 \(meta)".utf8)).meta == meta)
        #expect(throws: GeminiError.malformedHeader) { try GeminiHeader(line: Data("40 \(meta)m".utf8)) }
    }

    @Test func mimeTypes() throws {
        #expect(MIMEType(meta: "").isGemtext)
        let type = MIMEType(meta: "Text/Gemini; charset=UTF-8;lang=\"en,fr\"; junk")
        #expect(type.isGemtext)
        #expect(type.language == "en")
        #expect(MIMEType(meta: "nonsense").essence == "application/octet-stream")
        #expect(!MIMEType(meta: "image/svg+xml").isDisplayableImage)
        let latin = MIMEType(meta: "text/plain; charset=iso-8859-1")
        #expect(try latin.decode(Data([0xE9])) == "é")
        #expect(try MIMEType.gemtext.decode(Data([0xEF, 0xBB, 0xBF, 0x61])) == "a")
        #expect(throws: GeminiError.unsupportedCharset("klingon")) {
            try MIMEType(meta: "text/plain; charset=klingon").decode(Data())
        }
    }
}

struct GemtextTests {
    @Test func lineTypes() {
        let source = "# One\n##Two\n### Three\n#### Four\n=> /a  Label here\n=>\tb\n=>\n* item\n*not\n>quote\n text \n\nend"
        #expect(Gemtext.parse(source) == [
            .heading(level: 1, "One"), .heading(level: 2, "Two"), .heading(level: 3, "Three"),
            .heading(level: 3, "# Four"), .link(reference: "/a", label: "Label here"),
            .link(reference: "b", label: nil), .text("=>"), .listItem("item"), .text("*not"),
            .quote("quote"), .text(" text "), .text(""), .text("end"),
        ])
    }

    @Test func preformatted() {
        let source = "```  art \r\n# raw\r\n  => x\r\n ```\r\n``` ignored\r\nafter\r\n```\r\nopen"
        #expect(Gemtext.parse(source) == [
            .preformatted(alt: "art", "# raw\n  => x\n ```"), .text("after"),
            .preformatted(alt: nil, "open"),
        ])
    }

    @Test func grouping() {
        let document = GemtextDocument("a\n\nb\n* 1\n* 2\n> x\n> y\n## Title")
        #expect(document.blocks == [
            .text("a\n\nb"), .list(["1", "2"]), .quote("x\ny"), .heading(level: 2, "Title"),
        ])
        #expect(document.title == "Title")
    }

    @Test func longRunsAreSplit() {
        let document = GemtextDocument((0..<100).map(String.init).joined(separator: "\n"))
        #expect(document.blocks.count == 3)
    }
}

struct TrustTests {
    let old = ServerCertificate(fingerprint: "aa", expiry: .now + 1000)
    let new = ServerCertificate(fingerprint: "bb", expiry: .now + 2000)

    @Test func firstUseThenChange() throws {
        let store = TrustStore(file: nil)
        #expect(store.check(old, host: "h", port: 1965) == nil)
        #expect(store.check(old, host: "h", port: 1965) == nil)
        #expect(store.check(new, host: "h", port: 1966) == nil)
        let change = try #require(store.check(new, host: "h", port: 1965))
        #expect(store.check(old, host: "h", port: 1965) == nil)
        store.accept(change)
        #expect(store.check(new, host: "h", port: 1965) == nil)
        #expect(store.check(old, host: "h", port: 1965) != nil)
    }

    @Test func expiredCertificateIsReplaced() {
        let store = TrustStore(file: nil)
        _ = store.check(old, host: "h", port: 1965)
        #expect(store.check(new, host: "h", port: 1965, now: .now + 1500) == nil)
    }

    @Test func remembersSinceWhen() throws {
        let file = JSONFile<[String: ServerCertificate]>(directory: temporaryDirectory(), name: "trust")
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let old = ServerCertificate(fingerprint: "aa", expiry: start + 1000)
        let store = TrustStore(file: file)
        _ = store.check(old, host: "h", port: 1965, now: start)
        _ = store.check(old, host: "h", port: 1965, now: start + 500)
        #expect(TrustStore(file: file).certificate(host: "h", port: 1965)?.trustedSince == start)
        let change = try #require(store.check(new, host: "h", port: 1965, now: start + 600))
        store.accept(change, now: start + 700)
        #expect(store.certificate(host: "h", port: 1965)?.trustedSince == start + 700)
        #expect(store.certificate(host: "h", port: 1966) == nil)
    }

    @Test func readsOldFiles() throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = JSONFile<[String: ServerCertificate]>(directory: directory, name: "trust")
        try Data(#"{"h:1965":{"fingerprint":"aa","expiry":99999999999}}"#.utf8).write(to: file.url)
        let store = TrustStore(file: file)
        #expect(store.check(new, host: "h", port: 1965) != nil, "Trust from before must still count")
        #expect(store.certificate(host: "h", port: 1965)?.trustedSince == nil)
    }

    @Test func persists() {
        let file = JSONFile<[String: ServerCertificate]>(directory: temporaryDirectory(), name: "trust")
        _ = TrustStore(file: file).check(old, host: "h", port: 1965)
        #expect(TrustStore(file: file).check(new, host: "h", port: 1965) != nil)
    }
}

@MainActor struct StorageTests {
    @Test func unreadableFileIsSetAside() throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = JSONFile<[Bookmark]>(directory: directory, name: "bookmarks")
        try Data("not json".utf8).write(to: file.url)
        #expect(file.load() == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names.count == 1 && names[0].contains("unreadable"))
    }

    @Test func bookmarks() throws {
        let file = JSONFile<[Bookmark]>(directory: temporaryDirectory(), name: "bookmarks")
        let url = try PageURL("gemini://e.org/")
        let bookmarks = Bookmarks(file: file)
        bookmarks.add(title: "E", url: url)
        bookmarks.add(title: "Again", url: url)
        bookmarks.rename(bookmarks.items[0].id, to: " Renamed ")
        #expect(Bookmarks(file: file).items.map(\.title) == ["Renamed"])
        bookmarks.remove(url)
        #expect(Bookmarks(file: file).items.isEmpty)
    }

    @Test func history() throws {
        let file = JSONFile<[Visit]>(directory: temporaryDirectory(), name: "history")
        let history = History(file: file, limit: 2)
        for name in ["a", "b", "a", "c"] {
            history.record(try PageURL("gemini://e.org/\(name)"), title: name.uppercased())
        }
        #expect(history.visits.map(\.title) == ["C", "A"])
        #expect(history.matching("/a").count == 1)
        history.flush()
        #expect(History(file: file).visits == history.visits)
        history.clear()
        #expect(History(file: file).visits.isEmpty)
    }

    /// Exactly what version 1.0 wrote.
    @Test func filesFromFirstVersionStillLoad() throws {
        let bookmarks = #"[{"id":"0B0E9C3B-6B7C-4B52-8B8A-3D8C4C1D2E3F","title":"A","url":"gemini:\/\/example.org\/a?b"}]"#
        #expect(try JSONDecoder().decode([Bookmark].self, from: Data(bookmarks.utf8)).first?.url.string == "gemini://example.org/a?b")
        let visits = #"[{"date":788000000.5,"title":"A","url":"gemini:\/\/example.org\/"}]"#
        #expect(try JSONDecoder().decode([Visit].self, from: Data(visits.utf8)).count == 1)
        let session = #"{"selected":0,"tabs":[{"entries":[{"title":"A","url":"gemini:\/\/example.org\/","scroll":{"block":3,"fraction":0.5}}],"index":0}]}"#
        #expect(try JSONDecoder().decode(SessionSnapshot.self, from: Data(session.utf8)).tabs[0].entries[0].scroll?.block == 3)
    }
}

struct TabStripLayoutTests {
    @Test func withoutFold() throws {
        let frames = try #require(TabStripLayout.frames(
            count: 2, width: 210, fold: nil, spacing: 10, minimum: 50))
        #expect(frames == [0...100, 110...210])
        #expect(TabStripLayout.frames(count: 5, width: 210, fold: nil, spacing: 10, minimum: 50) == nil)
    }

    @Test(arguments: 1...6) func avoidsFold(count: Int) throws {
        let fold: ClosedRange<CGFloat> = 390...410
        let frames = try #require(TabStripLayout.frames(
            count: count, width: 800, fold: fold, spacing: 6, minimum: 90))
        #expect(frames.count == count)
        for frame in frames {
            #expect(frame.upperBound <= fold.lowerBound || frame.lowerBound >= fold.upperBound)
        }
    }
}

func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "AgenaTests-\(UUID().uuidString)")
}
