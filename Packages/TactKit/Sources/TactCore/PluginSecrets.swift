import Foundation
import Security
import Synchronization

/// Where a plugin's header values are kept: its keys. Not in the library, a file or a log.
public protocol PluginSecrets: Sendable {
    /// The values by header name; empty when there are none or they can't be read.
    func values(of plugin: UUID) -> [String: String]
    /// Replaces them all. Empty values are dropped, and with none left nothing is kept. False when
    /// they could not be saved.
    @discardableResult func set(_ values: [String: String], of plugin: UUID) -> Bool
}

/// The Mac's Keychain: one item for each plugin, holding all its header values.
public struct KeychainPluginSecrets: PluginSecrets {
    private let service: String

    /// `service` is what the items are filed under, such as the app's bundle id with ".plugins".
    public init(service: String) {
        self.service = service
    }

    public func values(of plugin: UUID) -> [String: String] {
        var query = item(plugin)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else {
            return [:]
        }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    @discardableResult
    public func set(_ values: [String: String], of plugin: UUID) -> Bool {
        let kept = values.filter { !$0.value.isEmpty }
        guard !kept.isEmpty else {
            let status = SecItemDelete(item(plugin) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(kept) else {
            return false
        }
        let status = SecItemUpdate(item(plugin) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else {
            return status == errSecSuccess
        }
        var new = item(plugin)
        new[kSecValueData as String] = data
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }

    private func item(_ plugin: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: plugin.uuidString,
        ]
    }
}

/// Keeps them only while the app runs: for tests.
public final class MemoryPluginSecrets: PluginSecrets {
    private let kept = Mutex<[UUID: [String: String]]>([:])

    public init() {}

    public func values(of plugin: UUID) -> [String: String] {
        kept.withLock { $0[plugin] ?? [:] }
    }

    @discardableResult
    public func set(_ values: [String: String], of plugin: UUID) -> Bool {
        let values = values.filter { !$0.value.isEmpty }
        kept.withLock { $0[plugin] = values.isEmpty ? nil : values }
        return true
    }
}
