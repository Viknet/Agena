import Foundation
import Observation
import Synchronization

/// The user's certificates, and where each one is used.
@MainActor @Observable
public final class Identities {
    public private(set) var items: [ClientIdentity] = []
    /// The latest problem with the keychain, to show to the user.
    public var failure: String?
    @ObservationIgnored private let storage: any IdentityStorage

    /// A copy of the items that loads can ask from any thread.
    public final class Lookup: Sendable {
        fileprivate let items = Mutex<[ClientIdentity]>([])

        public func identity(for url: GeminiURL) -> ClientIdentity? {
            items.withLock { items in
                items.compactMap { item in item.scope(for: url).map { (item, $0.path.utf8.count) } }
                    .max { $0.1 < $1.1 }?.0
            }
        }
    }
    @ObservationIgnored public let lookup = Lookup()

    public init(storage: any IdentityStorage) {
        self.storage = storage
        refresh()
    }

    public var isSynced: Bool { storage.isSynced }

    /// Reads the keychain again, because iCloud doesn't announce changes from other devices.
    public func refresh() {
        attempt { publish(try storage.load()) }
    }

    public func identity(for url: PageURL?) -> ClientIdentity? {
        guard case .gemini(let url) = url else { return nil }
        return items.compactMap { item in item.scope(for: url).map { (item, $0.path.utf8.count) } }
            .max { $0.1 < $1.1 }?.0
    }

    @discardableResult
    public func create(name: String) -> ClientIdentity? {
        attempt {
            let identity = try ClientIdentity(name: name)
            try storage.save(identity)
            publish(items + [identity])
            return identity
        }
    }

    public func add(pem: String) throws {
        let identity = try ClientIdentity(pem: pem)
        guard !items.contains(where: { $0.fingerprint == identity.fingerprint }) else { throw IdentityFileError.alreadyExists }
        try storage.save(identity)
        publish(items + [identity])
    }

    /// Uses a certificate in one place, instead of any other certificate used there.
    public func use(_ id: ClientIdentity.ID, in scope: IdentityScope) {
        change { item in
            item.scopes.removeAll { $0.isSamePlace(as: scope) }
            if item.id == id { item.scopes.append(scope) }
        }
    }

    /// Stops sending any certificate to an address.
    public func stopUsing(for url: GeminiURL) {
        change { item in item.scopes.removeAll { $0.contains(url) } }
    }

    public func stopUsing(_ id: ClientIdentity.ID, in scope: IdentityScope) {
        change { item in if item.id == id { item.scopes.removeAll { $0 == scope } } }
    }

    /// Lets a server have its certificate over TLS 1.2, after the user agreed.
    public func allowOldEncryption(for url: GeminiURL) {
        guard let identity = identity(for: .gemini(url)), let used = identity.scope(for: url) else { return }
        change { item in
            guard item.id == identity.id, let index = item.scopes.firstIndex(of: used) else { return }
            item.scopes[index].allowsOldEncryption = true
        }
    }

    public func rename(_ id: ClientIdentity.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change { item in if item.id == id { item.name = name } }
    }

    public func delete(_ id: ClientIdentity.ID) {
        attempt {
            try storage.delete(id)
            publish(items.filter { $0.id != id })
        }
    }

    private func change(_ edit: (inout ClientIdentity) -> Void) {
        attempt {
            var changed = items
            for index in changed.indices {
                edit(&changed[index])
                if changed[index] != items[index] { try storage.save(changed[index]) }
            }
            publish(changed)
        }
    }

    private func publish(_ new: [ClientIdentity]) {
        if items != new { items = new }
        lookup.items.withLock { $0 = new }
    }

    @discardableResult
    private func attempt<T>(_ work: () throws -> T) -> T? {
        do {
            return try work()
        } catch {
            failure = error.localizedDescription
            return nil
        }
    }
}
