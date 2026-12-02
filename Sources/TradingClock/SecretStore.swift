import Foundation
import Security

/// Where the Polygon key lives: one string under a name.
protocol SecretStore {
    func read() -> String?
    /// Saves `value`, or removes the entry when it is empty. Throws when that didn't take.
    func write(_ value: String) throws
}

/// A Keychain call that failed, in the system's own words.
struct SecretError: LocalizedError, Equatable {
    let status: OSStatus
    var errorDescription: String? {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)"
    }
}

/// A generic password in the login keychain, readable only by this app.
struct KeychainSecret: SecretStore {
    let service: String
    let account: String

    static let polygonKey = KeychainSecret(service: "com.laldinsoft.trading-clock", account: "polygon-api-key")

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ value: String) throws {
        if value.isEmpty {
            let s = SecItemDelete(query as CFDictionary)
            guard s == errSecSuccess || s == errSecItemNotFound else { throw SecretError(status: s) }
            return
        }
        let data = Data(value.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw SecretError(status: update) }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "Trading Clock: Polygon.io API key"
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let s = SecItemAdd(add as CFDictionary, nil)
        guard s == errSecSuccess else { throw SecretError(status: s) }
    }
}

/// For tests.
final class MemorySecret: SecretStore {
    var value: String?
    var fails = false
    init(_ value: String? = nil) { self.value = value }
    func read() -> String? { value }
    func write(_ v: String) throws {
        guard !fails else { throw SecretError(status: errSecInteractionNotAllowed) }
        value = v.isEmpty ? nil : v
    }
}

enum PolygonKey {
    static let legacyDefaultsKey = "polygonAPIKey"

    /// 0.3.0 kept the key as plain text in the preferences. Moves it into `store` and
    /// removes it from the preferences only once the store has it; if storing fails it
    /// stays, to be tried again next launch. Returns the key. (Once the user saves or
    /// clears a key, `AppSettings` removes the old preference, so it can't come back.)
    static func migrate(defaults: UserDefaults, store: SecretStore) -> String {
        let old = defaults.string(forKey: legacyDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !old.isEmpty, store.read() == nil, (try? store.write(old)) != nil {
            defaults.removeObject(forKey: legacyDefaultsKey)
        } else if !old.isEmpty, store.read() == old {
            defaults.removeObject(forKey: legacyDefaultsKey)
        }
        return store.read() ?? old
    }
}
