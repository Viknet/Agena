import Foundation

/// The few parts of ASN.1 DER that certificates and key files need.
enum DER {
    static func element(_ tag: UInt8, _ content: Data) -> Data {
        var length = Data()
        if content.count < 0x80 {
            length.append(UInt8(content.count))
        } else {
            var bytes: [UInt8] = []
            var rest = content.count
            while rest > 0 {
                bytes.insert(UInt8(rest & 0xFF), at: 0)
                rest >>= 8
            }
            length.append(0x80 | UInt8(bytes.count))
            length.append(contentsOf: bytes)
        }
        return [tag] + length + content
    }

    static func sequence(_ parts: Data...) -> Data { element(0x30, parts.reduce(Data(), +)) }
    static func set(_ content: Data) -> Data { element(0x31, content) }
    static func bitString(_ content: Data) -> Data { element(0x03, [0] + content) }
    static func text(_ text: String) -> Data { element(0x0C, Data(text.utf8)) }

    /// A positive number from big-endian bytes.
    static func integer(_ bytes: Data) -> Data {
        var bytes = Data(bytes.drop { $0 == 0 })
        if bytes.isEmpty || bytes[bytes.startIndex] >= 0x80 { bytes.insert(0, at: bytes.startIndex) }
        return element(0x02, bytes)
    }

    static func identifier(_ encoded: UInt8...) -> Data { element(0x06, Data(encoded)) }

    static func date(_ date: Date) -> Data {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: date)
        let year = parts.year ?? 0
        let rest = [parts.month, parts.day, parts.hour, parts.minute, parts.second]
            .map { String(format: "%02d", $0 ?? 0) }.joined() + "Z"
        // RFC 5280: two-digit years until 2049.
        return year < 2050 ? element(0x17, Data((String(format: "%02d", year % 100) + rest).utf8))
            : element(0x18, Data((String(format: "%04d", year) + rest).utf8))
    }

    /// Reads one element and returns it with whatever follows. Nil when the data is damaged.
    static func read(_ data: Data) -> (tag: UInt8, content: Data, rest: Data)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        var length = Int(bytes[1]), start = 2
        if length >= 0x80 {
            let count = length & 0x7F
            guard (1...4).contains(count), bytes.count >= 2 + count else { return nil }
            length = bytes[2..<(2 + count)].reduce(0) { $0 << 8 | Int($1) }
            start += count
        }
        guard bytes.count - start >= length else { return nil }
        return (bytes[0], Data(bytes[start..<(start + length)]), Data(bytes[(start + length)...]))
    }
}
