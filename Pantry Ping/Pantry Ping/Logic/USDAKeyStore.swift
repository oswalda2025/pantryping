//
//  USDAKeyStore.swift
//  Pantry Ping
//

import Foundation
import Security

// Keeps the user's own USDA key in the Keychain, iOS's encrypted storage for passwords and
// keys. "This device only" means it can't be read from a backup or copied to another phone.
nonisolated struct USDAKeyStore {
    static let shared = USDAKeyStore()
    // Where early versions kept the key, unencrypted.
    static let oldDefaultsKey = "usdaAPIKey"

    // Tests use their own name, so they never touch the real Keychain entry.
    var service = "USDA API key"
    // Only tests set this: a group the app may not use makes the Keychain refuse a save.
    var accessGroup: String? = nil

    private var item: [CFString: Any] {
        var item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "usda"]
        item[kSecAttrAccessGroup] = accessGroup
        return item
    }

    // The saved key, or "" when there isn't one.
    func read() -> String {
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // Replaces the saved key; an empty one deletes it. Returns whether that worked. Once it has,
    // an unencrypted copy left by an earlier version is removed, so it can't come back.
    @discardableResult
    func save(_ key: String, replacing defaults: UserDefaults = .standard) -> Bool {
        let saved = write(key)
        if saved { defaults.removeObject(forKey: Self.oldDefaultsKey) }
        return saved
    }

    private func write(_ key: String) -> Bool {
        guard !key.isEmpty else {
            let status = SecItemDelete(item as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let values: [CFString: Any] = [
            kSecValueData: Data(key.utf8),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    // Moves a key saved by an earlier version, unless a newer one has been entered since.
    // The old copy goes only once a key is safe.
    func moveFromDefaults(_ defaults: UserDefaults = .standard) {
        guard let old = defaults.string(forKey: Self.oldDefaultsKey) else { return }
        if !read().isEmpty || save(old, replacing: defaults) { defaults.removeObject(forKey: Self.oldDefaultsKey) }
    }
}
