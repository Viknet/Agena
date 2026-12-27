import Foundation

public enum GopherText {
    /// UTF-8 where it is valid. Older pages use Latin letters in one byte.
    public static func decode(_ data: Data) -> String {
        String(validating: data, as: UTF8.self)
            ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// Removes the full stop that ends a text on its own line, and the ones that protect
    /// lines starting with a full stop. Many servers send neither.
    static func removingTerminator(_ text: String) -> String {
        var lines = Gemtext.lines(text)
        while lines.last == "" { lines.removeLast() }
        guard lines.last == "." else { return Gemtext.lines(text).joined(separator: "\n") }
        lines.removeLast()
        return lines.map { $0.hasPrefix("..") ? String($0.dropFirst()) : $0 }.joined(separator: "\n")
    }
}

/// A Gopher directory (RFC 1436), turned into the blocks that pages are made of.
public enum GopherMenu {
    struct Item {
        let type: Character
        let label: String
        let selector: String
        let host: String
        let port: String

        init?(_ line: String) {
            guard let type = line.first else { return nil }
            let fields = line.dropFirst().split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            self.type = type
            label = fields[0]
            selector = fields.count > 1 ? fields[1] : ""
            host = fields.count > 2 ? fields[2].trimmingCharacters(in: .whitespaces) : ""
            port = fields.count > 3 ? fields[3].trimmingCharacters(in: .whitespaces) : ""
        }

        /// Nil for items that lead nowhere.
        var reference: String? {
            switch type {
            case "i", "3": return nil
            case "8", "T": return GopherMenu.telnet(host: host, port: port)?.absoluteString
            default: break
            }
            if type == "h", let url = GopherMenu.webURL(selector) { return url.absoluteString }
            // Selectors were decoded for reading. Those that aren't UTF-8 are rare in menus.
            return (try? GopherURL(host: host, port: UInt16(port) ?? 0, type: type, selector: Array(selector.utf8)))?.string
        }
    }

    /// Menus are drawn for terminals of this width.
    static let maximumColumns = 80

    public static func document(_ source: String) -> GemtextDocument {
        var entries: [(text: String, reference: String?)] = []
        for line in Gemtext.lines(source) {
            if line == "." { break }
            guard let item = Item(line) else {
                entries.append(("", nil))
                continue
            }
            entries.append((item.label, item.reference))
        }
        let columns = min(entries.filter { $0.reference == nil }.map(\.text.count).max() ?? 0, maximumColumns)

        var blocks: [GemtextBlock] = []
        var run: [String] = []
        func endRun() {
            // Links have space around them already, so blank lines next to them only add gaps.
            while run.first?.allSatisfy(\.isWhitespace) == true { run.removeFirst() }
            while run.last?.allSatisfy(\.isWhitespace) == true { run.removeLast() }
            if !run.isEmpty { blocks.append(.menuText(run.joined(separator: "\n"), columns: columns)) }
            run = []
        }
        for (text, reference) in entries {
            if let reference {
                endRun()
                let label = text.trimmingCharacters(in: .whitespaces)
                blocks.append(.link(reference: reference, label: label.isEmpty ? nil : label))
            } else {
                if run.count == Gemtext.maximumRun { endRun() }
                run.append(text)
            }
        }
        endRun()
        return GemtextDocument(source: source, blocks: blocks)
    }

    /// Servers answer a bad selector with a menu that holds an error, whatever was asked for.
    static func errorMessage(in data: Data) -> String? {
        guard data.count < 4096, data.first == UInt8(ascii: "3") else { return nil }
        let line = Gemtext.lines(GopherText.decode(data)).first ?? ""
        guard line.count(where: { $0 == "\t" }) >= 3 else { return nil }
        return Item(line)?.label.trimmingCharacters(in: .whitespaces)
    }

    /// Links to the web are items of type `h` with a selector like `URL:https://…`.
    static func webURL(_ selector: String) -> URL? {
        let text = selector.hasPrefix("/") ? selector.dropFirst() : selector[...]
        guard text.prefix(4).uppercased() == "URL:" else { return nil }
        return URL(string: String(text.dropFirst(4)))
    }

    static func telnet(host: String, port: String) -> URL? {
        guard let host = try? GeminiURL.asciiHost(host), !host.isEmpty else { return nil }
        return URL(string: "telnet://\(host):\(UInt16(port) ?? 23)")
    }
}
