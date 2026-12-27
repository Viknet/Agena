import Foundation
import os

/// A Codable value in a file, written atomically.
public struct JSONFile<Value: Codable & Sendable>: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public init(directory: URL, name: String) {
        url = directory.appending(path: name + ".json")
    }

    /// Returns nil when there is no file. An unreadable file is set aside, not overwritten.
    public func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            storageLog.error("Unreadable \(url.lastPathComponent): \(error)")
            let stamp = Int(Date.now.timeIntervalSince1970)
            let aside = url.appendingPathExtension("unreadable-\(stamp)")
            try? FileManager.default.moveItem(at: url, to: aside)
            return nil
        }
    }

    public func save(_ value: Value) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            storageLog.error("Can’t save \(url.lastPathComponent): \(error)")
        }
    }
}

private let storageLog = Logger(subsystem: "me.viknet.Agena", category: "storage")
