// SPDX-License-Identifier: MPL-2.0
import Foundation
import InfraTransport
import Security
import Synchronization

public protocol SecretStore: Sendable {
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, for account: String) throws
    func delete(_ account: String) throws
}

public struct KeychainError: Error, Sendable, Equatable {
    public let status: OSStatus
}

/// Device-only Keychain items: never synced, never restored to another device.
public struct KeychainStore: SecretStore {
    private let service: String

    public init(service: String) { self.service = service }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    public func read(_ account: String) throws -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return result as? Data
    }

    public func write(_ data: Data, for account: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

public final class MemoryStore: SecretStore {
    private let items = Mutex<[String: Data]>([:])
    public init() {}
    public func read(_ account: String) throws -> Data? { items.withLock { $0[account] } }
    public func write(_ data: Data, for account: String) throws { items.withLock { $0[account] = data } }
    public func delete(_ account: String) throws { items.withLock { $0[account] = nil } }
}

/// Approved host keys. Kept with the secrets because tampering would defeat pinning.
public struct HostKeyPins: Sendable {
    private let store: any SecretStore
    public init(store: any SecretStore) { self.store = store }

    public func pinned(for endpoint: SSHEndpoint) throws -> HostKey? {
        try store.read("hostkey." + endpoint.pinID).map { HostKey(openSSH: String(decoding: $0, as: UTF8.self)) }
    }

    public func pin(_ key: HostKey, for endpoint: SSHEndpoint) throws {
        try store.write(Data(key.openSSH.utf8), for: "hostkey." + endpoint.pinID)
    }

    public func forget(_ endpoint: SSHEndpoint) throws {
        try store.delete("hostkey." + endpoint.pinID)
    }
}
