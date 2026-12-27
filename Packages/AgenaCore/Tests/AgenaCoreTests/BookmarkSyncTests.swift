import Foundation
import Testing
@testable import AgenaCore

/// One device's copy of an account's storage. Changes travel only when `exchange` is called.
@MainActor
private final class FakeCloud: CloudStore {
    /// What a server would keep: each key with the time it was written.
    final class Server { var values: [String: (value: Data?, order: Int)] = [:]; var order = 0 }

    var server: Server
    private(set) var values: [String: Data] = [:]
    private var pending: [String: Data?] = [:]
    var didChange: (() -> Void)?

    init(_ server: Server) { self.server = server }

    func set(_ value: Data?, for key: String) {
        values[key] = value
        pending[key] = .some(value)
    }

    func exchange() {
        for (key, value) in pending {
            server.order += 1
            server.values[key] = (value, server.order)
        }
        pending = [:]
        let new = server.values.compactMapValues(\.value)
        guard new != values else { return }
        values = new
        didChange?()
    }

    /// Signs out, or in to another account.
    func switchAccount(to server: Server) {
        self.server = server
        pending = [:]
        values = server.values.compactMapValues(\.value)
        didChange?()
    }
}

@MainActor
struct BookmarkSyncTests {
    @MainActor
    private final class Device {
        let cloud: FakeCloud
        let directory = temporaryDirectory()
        private(set) var bookmarks: Bookmarks

        init(_ server: FakeCloud.Server, old: String? = nil, limits: BookmarkSync.Limits = .init()) throws {
            cloud = FakeCloud(server)
            if let old {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data(old.utf8).write(to: directory.appending(path: "bookmarks.json"))
            }
            bookmarks = Self.open(directory, cloud, limits)
        }

        private static func open(_ directory: URL, _ cloud: FakeCloud, _ limits: BookmarkSync.Limits) -> Bookmarks {
            Bookmarks(file: JSONFile(directory: directory, name: "bookmarks"),
                      sync: BookmarkSync(cloud: cloud, file: JSONFile(directory: directory, name: "sync"), limits: limits))
        }

        func relaunch() { bookmarks = Self.open(directory, cloud, .init()) }
        func add(_ name: String) throws { bookmarks.add(title: name, url: try url(name)) }
        func remove(_ name: String) throws { bookmarks.remove(try url(name)) }
        func rename(_ name: String, to title: String) throws {
            let url = try url(name)
            bookmarks.rename(try #require(bookmarks.items.first { $0.url == url }).id, to: title)
        }
        private func url(_ name: String) throws -> PageURL { try PageURL("gemini://example.org/\(name)") }
        var titles: [String] { bookmarks.items.map(\.title) }
    }

    private func settle(_ devices: Device...) {
        for _ in 0..<3 { devices.forEach { $0.cloud.exchange() } }
    }

    @Test func changesTravel() throws {
        let server = FakeCloud.Server()
        let mac = try Device(server), phone = try Device(server)
        settle(mac, phone)
        try mac.add("a"); try mac.add("b"); try phone.add("c")
        settle(mac, phone)
        #expect(Set(mac.titles) == ["a", "b", "c"] && mac.titles == phone.titles)
        try phone.rename("a", to: "A")
        try mac.remove("b")
        settle(mac, phone)
        #expect(Set(mac.titles) == ["A", "c"] && mac.titles == phone.titles)
        mac.relaunch(); phone.relaunch()
        settle(mac, phone)
        #expect(Set(phone.titles) == ["A", "c"] && mac.titles == phone.titles)
        // Adding it again after the deletion works.
        try phone.add("b")
        settle(mac, phone)
        #expect(mac.titles.contains("b"))
    }

    @Test func firstSyncCombinesOldBookmarks() throws {
        func old(_ names: String...) -> String {
            "[" + names.map { #"{"id":"\#(UUID())","title":"\#($0)","url":"gemini://example.org/\#($0)"}"# }.joined(separator: ",") + "]"
        }
        let server = FakeCloud.Server()
        let mac = try Device(server, old: old("z", "a", "m")), phone = try Device(server, old: old("a", "q"))
        #expect(mac.titles == ["z", "a", "m"])
        settle(mac, phone)
        #expect(Set(mac.titles) == ["z", "a", "m", "q"] && mac.titles.count == 4)
        #expect(mac.titles == phone.titles)
    }

    @Test func offlineChangesMeet() throws {
        let server = FakeCloud.Server()
        let mac = try Device(server), phone = try Device(server)
        try mac.add("a"); try mac.add("b")
        settle(mac, phone)
        // Both change the same bookmark offline, the phone later.
        try mac.rename("a", to: "Mac")
        try phone.rename("a", to: "Phone")
        try phone.rename("a", to: "Phone 2")
        try mac.remove("b")
        try phone.add("c")
        settle(phone, mac)
        settle(phone, mac)
        #expect(mac.titles == phone.titles && Set(mac.titles) == ["Phone 2", "c"])
    }

    @Test func nothingIsLostWithTheAccount() throws {
        let server = FakeCloud.Server(), other = FakeCloud.Server()
        let mac = try Device(server), friend = try Device(other)
        try mac.add("a"); try mac.add("b")
        // The other account once had the same page and deleted it.
        try friend.add("a"); try friend.remove("a"); try friend.add("f")
        settle(mac, friend)

        mac.cloud.switchAccount(to: FakeCloud.Server())
        #expect(mac.titles == ["a", "b"], "Signing out keeps bookmarks")
        mac.relaunch()
        #expect(mac.titles == ["a", "b"])
        mac.cloud.switchAccount(to: other)
        #expect(Set(mac.titles) == ["a", "b", "f"], "Another account only adds")
        mac.cloud.switchAccount(to: server)
        #expect(Set(mac.titles).isSuperset(of: ["a", "b"]))
    }

    @Test func fullStorageKeepsBookmarksLocal() throws {
        let server = FakeCloud.Server()
        let mac = try Device(server, limits: .init(records: 5, bytes: 900_000)), phone = try Device(server)
        settle(mac, phone)
        try mac.add("gone"); try mac.remove("gone")
        for name in ["a", "b", "c", "d"] { try mac.add(name) }
        #expect(mac.bookmarks.sync?.isFull == false, "Old deletions make room")
        try mac.add("e")
        #expect(mac.bookmarks.sync?.isFull == true)
        settle(mac, phone)
        #expect(mac.titles == ["a", "b", "c", "d", "e"])
        #expect(phone.titles == ["a", "b", "c", "d"])
    }
}
