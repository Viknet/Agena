import Foundation
import Security
import Synchronization

public protocol IdentityStorage: Sendable {
    func load() throws -> [ClientIdentity]
    func save(_ identity: ClientIdentity) throws
    func delete(_ id: ClientIdentity.ID) throws
    /// Whether other devices of the user get the same certificates.
    var isSynced: Bool { get }
}

public struct KeychainError: LocalizedError {
    let status: OSStatus
    public var errorDescription: String? {
        SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
    }
}

/// Keeps certificates in the keychain, one item each, which iCloud Keychain carries to the
/// user's other devices.
public final class KeychainIdentityStorage: IdentityStorage {
    private let service: String
    private let usesLocalKeychain = Mutex(false)
    private let hasLookedForLocalItems = Mutex(false)

    public init(service: String = "me.viknet.Agena.identity") { self.service = service }

    public var isSynced: Bool { !usesLocalKeychain.withLock { $0 } }

    public func load() throws -> [ClientIdentity] {
        let identities = try withKeychain(items)
        #if os(macOS)
        if isSynced, try adoptLocalItems(known: Set(identities.map(\.id))) { return try withKeychain(items) }
        #endif
        return identities
    }

    #if os(macOS)
    /// Moves certificates that a build without iCloud left in the Mac's own keychain.
    private func adoptLocalItems(known: Set<ClientIdentity.ID>) throws -> Bool {
        // The Mac may ask the user first, or refuse to show another build's items. They are safe
        // where they are, so one attempt per launch is enough.
        guard !hasLookedForLocalItems.withLock({ let old = $0; $0 = true; return old }) else { return false }
        guard case (errSecSuccess, let local) = items(isLocal: true), !local.isEmpty else { return false }
        for identity in local {
            if !known.contains(identity.id) { try save(identity) }
            var query = self.query(isLocal: true)
            query[kSecAttrAccount] = identity.id.uuidString
            SecItemDelete(query as CFDictionary)
        }
        return true
    }
    #endif

    private func items(isLocal: Bool) -> (OSStatus, [ClientIdentity]) {
        var query = self.query(isLocal: isLocal)
        query[kSecMatchLimit] = kSecMatchLimitAll
        query[kSecReturnAttributes] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return (errSecSuccess, []) }
        let accounts = (result as? [[CFString: Any]] ?? []).compactMap { $0[kSecAttrAccount] as? String }
        // The Mac's local keychain returns the contents of only one item at a time.
        let identities = accounts.compactMap { account -> ClientIdentity? in
            var query = self.query(isLocal: isLocal)
            query[kSecAttrAccount] = account
            query[kSecReturnData] = true
            var data: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess,
                  let data = data as? Data else { return nil }
            return try? JSONDecoder().decode(ClientIdentity.self, from: data)
        }
        return (status, identities.sorted { $0.created < $1.created })
    }

    public func save(_ identity: ClientIdentity) throws {
        let data = try JSONEncoder().encode(identity)
        try withKeychain { isLocal in
            var query = self.query(isLocal: isLocal)
            query[kSecAttrAccount] = identity.id.uuidString
            let changes = [kSecValueData: data, kSecAttrLabel: "Agena: \(identity.name)"] as [CFString: Any]
            let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
            guard status == errSecItemNotFound else { return (status, ()) }
            query.merge(changes) { $1 }
            query[kSecAttrSynchronizable] = !isLocal
            if !isLocal { query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock }
            return (SecItemAdd(query as CFDictionary, nil), ())
        }
    }

    public func delete(_ id: ClientIdentity.ID) throws {
        try withKeychain { isLocal in
            var query = self.query(isLocal: isLocal)
            query[kSecAttrAccount] = id.uuidString
            let status = SecItemDelete(query as CFDictionary)
            return (status == errSecItemNotFound ? errSecSuccess : status, ())
        }
    }

    private func query(isLocal: Bool) -> [CFString: Any] {
        var query = [kSecClass: kSecClassGenericPassword, kSecAttrService: service] as [CFString: Any]
        if !isLocal {
            query[kSecUseDataProtectionKeychain] = true
            query[kSecAttrSynchronizable] = kSecAttrSynchronizableAny
        }
        return query
    }

    /// Syncing needs an app signed with an Apple account. A Mac app built without one uses the
    /// Mac's own keychain instead.
    private func withKeychain<T>(_ work: (_ isLocal: Bool) throws -> (OSStatus, T)) throws -> T {
        let isLocal = usesLocalKeychain.withLock { $0 }
        var (status, value) = try work(isLocal)
        #if os(macOS)
        if status == errSecMissingEntitlement, !isLocal {
            usesLocalKeychain.withLock { $0 = true }
            (status, value) = try work(true)
        }
        #endif
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return value
    }
}

/// For tests and demo pages.
public final class MemoryIdentityStorage: IdentityStorage {
    private let items = Mutex<[ClientIdentity]>([])
    public init() {}
    public let isSynced = false
    public func load() -> [ClientIdentity] { items.withLock { $0 } }
    public func save(_ identity: ClientIdentity) {
        items.withLock { items in
            if let index = items.firstIndex(where: { $0.id == identity.id }) { items[index] = identity }
            else { items.append(identity) }
        }
    }
    public func delete(_ id: ClientIdentity.ID) { items.withLock { $0.removeAll { $0.id == id } } }
}
