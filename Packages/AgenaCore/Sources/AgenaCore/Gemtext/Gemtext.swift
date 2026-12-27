import Foundation

public enum GemtextLine: Equatable, Sendable {
    case text(String)
    case link(reference: String, label: String?)
    case heading(level: Int, String)
    case listItem(String)
    case quote(String)
    /// A complete preformatted section with its optional alt text.
    case preformatted(alt: String?, String)
}

/// Lines grouped the way they are displayed. Neighbouring lines of one kind form one block.
public enum GemtextBlock: Equatable, Sendable {
    case text(String)
    case link(reference: String, label: String?)
    case heading(level: Int, String)
    case list([String])
    case quote(String)
    case preformatted(alt: String?, String)
    /// Text of a Gopher menu, drawn for a terminal. The width in characters is that of the whole
    /// menu, so that all its parts get the same size.
    case menuText(String, columns: Int)
}

public struct GemtextDocument: Equatable, Sendable {
    public let source: String
    public let blocks: [GemtextBlock]

    public init(_ source: String) {
        self.source = source
        blocks = Gemtext.group(Gemtext.parse(source))
    }

    init(source: String, blocks: [GemtextBlock]) {
        self.source = source
        self.blocks = blocks
    }

    /// The first heading, used as the page title.
    public var title: String? {
        for case .heading(_, let text) in blocks where !text.isEmpty { return text }
        return nil
    }
}

public enum Gemtext {
    /// Splits on LF or CRLF. Works on bytes because Swift treats CRLF as one character.
    static func lines(_ source: String) -> [String] {
        var lines = source.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { line in
            String(decoding: line.last == 0x0D ? line.dropLast() : line, as: UTF8.self)
        }
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    public static func parse(_ source: String) -> [GemtextLine] {
        var result: [GemtextLine] = []
        var preformatted: (alt: String?, lines: [String])?

        for line in lines(source) {
            if line.hasPrefix("```") {
                if let block = preformatted {
                    result.append(.preformatted(alt: block.alt, block.lines.joined(separator: "\n")))
                    preformatted = nil
                } else {
                    let alt = trim(line.dropFirst(3))
                    preformatted = (alt.isEmpty ? nil : alt, [])
                }
            } else if preformatted != nil {
                preformatted?.lines.append(line)
            } else {
                result.append(parseLine(line))
            }
        }
        if let block = preformatted, !block.lines.isEmpty {
            result.append(.preformatted(alt: block.alt, block.lines.joined(separator: "\n")))
        }
        return result
    }

    private static func parseLine(_ line: String) -> GemtextLine {
        if line.hasPrefix("=>") {
            let content = trim(line.dropFirst(2))
            guard !content.isEmpty else { return .text(line) }
            guard let space = content.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
                return .link(reference: content, label: nil)
            }
            return .link(reference: String(content[..<space]), label: trim(content[space...]))
        }
        if line.hasPrefix("#") {
            let level = min(line.prefix { $0 == "#" }.count, 3)
            return .heading(level: level, trim(line.dropFirst(level)))
        }
        if line.hasPrefix("* ") { return .listItem(trim(line.dropFirst(2))) }
        if line.hasPrefix(">") { return .quote(trim(line.dropFirst())) }
        return .text(line)
    }

    private static func trim(_ text: Substring) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
    }

    /// Longer runs are split so that long pages can still be laid out lazily.
    static let maximumRun = 40

    public static func group(_ lines: [GemtextLine]) -> [GemtextBlock] {
        enum Run { case text, quote, list }
        var blocks: [GemtextBlock] = []
        var run: (kind: Run, lines: [String])?

        func endRun() {
            guard let current = run else { return }
            switch current.kind {
            case .text: blocks.append(.text(current.lines.joined(separator: "\n")))
            case .quote: blocks.append(.quote(current.lines.joined(separator: "\n")))
            case .list: blocks.append(.list(current.lines))
            }
            run = nil
        }
        func extend(_ kind: Run, _ line: String) {
            if run?.kind != kind || run?.lines.count == maximumRun { endRun() }
            if run == nil { run = (kind, []) }
            run?.lines.append(line)
        }

        for line in lines {
            switch line {
            case .text(let text): extend(.text, text)
            case .quote(let text): extend(.quote, text)
            case .listItem(let text): extend(.list, text)
            case .heading(let level, let text):
                endRun()
                blocks.append(.heading(level: level, text))
            case .link(let reference, let label):
                endRun()
                blocks.append(.link(reference: reference, label: label))
            case .preformatted(let alt, let text):
                endRun()
                blocks.append(.preformatted(alt: alt, text))
            }
        }
        endRun()
        return blocks
    }
}
