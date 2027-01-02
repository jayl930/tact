import Foundation
import os
import Security
import Synchronization

/// Where a plugin's header values are kept: its keys. Not in the library, a file or a log.
public protocol PluginSecrets: Sendable {
    /// The values by header name; empty when there are none. Throws `.keysUnreadable` when that can't be told: a
    /// plugin asked without its key would say that the key is wrong.
    func values(of plugin: UUID) throws(PluginFailure) -> [String: String]
    /// Replaces them all. Empty values are dropped, and with none left nothing is kept. False when
    /// they could not be saved.
    @discardableResult func set(_ values: [String: String], of plugin: UUID) -> Bool
}

/// What became of a change to a plugin's keys.
public enum KeyChange: Sendable {
    /// There was nothing to change.
    case unchanged
    case saved
    /// They couldn't be read or not be saved, and are what they were.
    case refused
}

extension PluginSecrets {
    /// What `plugin` is asked with. One without keys gets none, and a Keychain that can't be read is not in its way.
    public func keys(of plugin: Plugin) throws(PluginFailure) -> [String: String] {
        guard plugin.hasKeys else {
            return [:]
        }
        return try values(of: plugin.id)
    }

    /// Changes what is kept for a plugin. Nothing is written where it can't be read: whatever else is there would be lost.
    public func change(_ plugin: UUID, _ edit: (inout [String: String]) -> Void) -> KeyChange {
        guard let old = try? values(of: plugin) else {
            return .refused
        }
        var new = old
        edit(&new)
        new = new.filter { !$0.value.isEmpty }
        guard new != old else {
            return .unchanged
        }
        return set(new, of: plugin) ? .saved : .refused
    }
}

/// The Mac's Keychain: one item for each plugin, holding all its header values.
public struct KeychainPluginSecrets: PluginSecrets {
    private let service: String
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "PluginSecrets")

    /// `service` is what the items are filed under, such as the app's bundle id with ".plugins".
    public init(service: String) {
        self.service = service
    }

    public func values(of plugin: UUID) throws(PluginFailure) -> [String: String] {
        var query = item(plugin)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        guard status != errSecItemNotFound else {
            return [:]
        }
        guard status == errSecSuccess, let data = found as? Data else {
            logger.error("Could not read a plugin's keys: \(status, privacy: .public)")
            throw .keysUnreadable
        }
        // What was never written by Tact holds no key, and must not keep new ones from being saved.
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
