import CryptoKit
import Foundation
import Observation

/// A small key-value store that the system copies between the user's devices.
@MainActor
public protocol CloudStore: AnyObject {
    var values: [String: Data] { get }
    func set(_ value: Data?, for key: String)
    /// Called when values arrived from another device, or the account changed.
    var didChange: (() -> Void)? { get set }
}

/// iCloud's key-value storage. Works offline, and sends changes when it can.
public final class ICloudStore: CloudStore {
    private lazy var store = NSUbiquitousKeyValueStore.default
    private var observer: (any NSObjectProtocol)?
    public var didChange: (() -> Void)?

    /// Nil when the app was built without an Apple developer account, which iCloud needs.
    public init?() {
        // Without the entitlement the system logs an error as soon as the store is touched.
        guard Bundle.main.object(forInfoDictionaryKey: "AgenaUsesICloud") as? String == "YES",
              store.synchronize() else { return nil }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didChange?() }
        }
    }

    isolated deinit { observer.map(NotificationCenter.default.removeObserver) }

    public var values: [String: Data] { store.dictionaryRepresentation.compactMapValues { $0 as? Data } }

    public func set(_ value: Data?, for key: String) {
        if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
    }
}

/// Keeps bookmarks equal on all devices. The bookmarks file stays the local truth: without
/// iCloud everything works, only on one device.
///
/// Each address has its own record, and the latest change wins. Deleting leaves a record too,
/// so a bookmark that is merely missing from iCloud is never taken for a deleted one.
@MainActor @Observable
public final class BookmarkSync {
    struct Record: Codable, Equatable {
        var url: PageURL
        /// Nil when the bookmark was deleted.
        var title: String?
        var added: Date
        var changed: Date
    }

    /// Which iCloud storage this device has merged with. Another account has another one.
    public struct State: Codable, Sendable { var store: String }

    /// iCloud allows 1,024 keys and 1 MB. Some room is left for other devices' changes.
    struct Limits {
        var records = 1000
        var bytes = 900_000
    }

    static let storeKey = "store"
    private static let prefix = "bookmark."
    /// Devices that were offline for longer may bring a deleted bookmark back.
    private static let deletionLifetime: TimeInterval = 365 * 86_400

    /// Some bookmarks don't fit in iCloud and stay on this device.
    public private(set) var isFull = false
    @ObservationIgnored let cloud: any CloudStore
    @ObservationIgnored private let file: JSONFile<State>
    @ObservationIgnored private let limits: Limits

    public convenience init(cloud: any CloudStore, file: JSONFile<State>) {
        self.init(cloud: cloud, file: file, limits: Limits())
    }

    init(cloud: any CloudStore, file: JSONFile<State>, limits: Limits) {
        self.cloud = cloud
        self.file = file
        self.limits = limits
    }

    static func key(_ url: PageURL) -> String {
        prefix + SHA256.hash(data: Data(url.string.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Combines the bookmarks with those in iCloud, and returns the result.
    func merge(_ local: [Bookmark], now: Date = .now) -> [Bookmark] {
        let values = cloud.values
        let store = values[Self.storeKey].map { String(decoding: $0, as: UTF8.self) }
        // After signing out or in, or switching accounts, bookmarks are only ever added.
        let isKnownStore = store != nil && store == file.load()?.store

        var result: [Bookmark] = []
        var remote = values.filter { $0.key.hasPrefix(Self.prefix) }
            .compactMapValues { try? JSONDecoder().decode(Record.self, from: $0) }
        var outgoing: [Bookmark] = []
        for var bookmark in local {
            guard let record = remote.removeValue(forKey: Self.key(bookmark.url)) else {
                outgoing.append(bookmark)
                result.append(bookmark)
                continue
            }
            let changed = bookmark.changed ?? .distantPast
            if let title = record.title {
                if record.changed >= changed {
                    bookmark.title = title
                    bookmark.added = record.added
                    bookmark.changed = record.changed
                } else {
                    outgoing.append(bookmark)
                }
            } else if isKnownStore, record.changed >= changed {
                continue
            } else {
                bookmark.changed = max(now, record.changed.addingTimeInterval(1))
                outgoing.append(bookmark)
            }
            result.append(bookmark)
        }
        for record in remote.values {
            guard let title = record.title else { continue }
            result.append(Bookmark(title: title, url: record.url, added: record.added, changed: record.changed))
        }

        let current: String
        if let store {
            current = store
        } else {
            current = UUID().uuidString
            cloud.set(Data(current.utf8), for: Self.storeKey)
        }
        if !isKnownStore { file.save(State(store: current)) }
        isFull = false
        for bookmark in outgoing { upload(bookmark) }
        removeOldDeletions(now: now)
        return Bookmark.sorted(result)
    }

    func upload(_ bookmark: Bookmark) {
        write(Record(url: bookmark.url, title: bookmark.title, added: bookmark.added ?? .now,
                     changed: bookmark.changed ?? .now))
    }

    func delete(_ bookmark: Bookmark, now: Date = .now) {
        // Not earlier than the last change, even if another device's clock is ahead.
        let date = max(now, (bookmark.changed ?? .distantPast).addingTimeInterval(1))
        write(Record(url: bookmark.url, title: nil, added: bookmark.added ?? date, changed: date))
    }

    private func write(_ record: Record) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        let key = Self.key(record.url)
        if !fits(data, for: key) {
            makeRoom()
            guard fits(data, for: key) else {
                isFull = true
                return
            }
        }
        if cloud.values[key] != data { cloud.set(data, for: key) }
    }

    private func fits(_ data: Data, for key: String) -> Bool {
        var values = cloud.values
        values[key] = data
        return values.count <= limits.records
            && values.reduce(0) { $0 + $1.key.utf8.count + $1.value.count } <= limits.bytes
    }

    private func deletions() -> [(key: String, changed: Date)] {
        cloud.values.filter { $0.key.hasPrefix(Self.prefix) }.compactMap { key, value in
            guard let record = try? JSONDecoder().decode(Record.self, from: value), record.title == nil else { return nil }
            return (key, record.changed)
        }
    }

    private func removeOldDeletions(now: Date) {
        for (key, changed) in deletions() where now.timeIntervalSince(changed) > Self.deletionLifetime {
            cloud.set(nil, for: key)
        }
    }

    /// Forgets the older half of the deletions, which matter less than bookmarks.
    private func makeRoom() {
        let deletions = deletions().sorted { $0.changed < $1.changed }
        for (key, _) in deletions.prefix((deletions.count + 1) / 2) { cloud.set(nil, for: key) }
    }
}
