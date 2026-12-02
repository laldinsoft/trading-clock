import Foundation
import Security

/// Where the Polygon key lives: one string under a name.
protocol SecretStore {
    func read() -> String?
    /// Saves `value`, or removes the entry when it is empty. True when it took.
    @discardableResult func write(_ value: String) -> Bool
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

    @discardableResult
    func write(_ value: String) -> Bool {
        if value.isEmpty {
            let s = SecItemDelete(query as CFDictionary)
            return s == errSecSuccess || s == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "Trading Clock: Polygon.io API key"
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// For tests.
final class MemorySecret: SecretStore {
    var value: String?
    var fails = false
    init(_ value: String? = nil) { self.value = value }
    func read() -> String? { value }
    func write(_ v: String) -> Bool {
        guard !fails else { return false }
        value = v.isEmpty ? nil : v
        return true
    }
}

enum PolygonKey {
    static let legacyDefaultsKey = "polygonAPIKey"

    /// 0.3.0 kept the key as plain text in the preferences. Moves it into `store` and
    /// removes it from the preferences only once the store has it. Returns the key.
    static func migrate(defaults: UserDefaults, store: SecretStore) -> String {
        let old = defaults.string(forKey: legacyDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !old.isEmpty, store.read() == nil, store.write(old) {
            defaults.removeObject(forKey: legacyDefaultsKey)
        } else if !old.isEmpty, store.read() == old {
            defaults.removeObject(forKey: legacyDefaultsKey)
        }
        return store.read() ?? old
    }
}
