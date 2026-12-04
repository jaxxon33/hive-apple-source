#if HIVE2 && !os(tvOS)
import Foundation
import Security

/// Public preferences/drafts shared with the extension in the app's existing
/// keychain access group. The protected signing key is never copied here.
enum ShareStorage {
    struct Preferences: Codable { var server: String; var lastProject: String? }
    struct Draft: Codable {
        var url: String
        var note: String
        var project: String
        var recipients: [String]
        var pending: SignedNostrEvent?
    }
    private static func query(_ name: String) -> [String: Any] {
        var item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: HiveCredentialScope.service("au.net.x.hive2.share"), kSecAttrAccount as String: name]
        if let group = Bundle.main.object(forInfoDictionaryKey: "HiveSharedKeychainGroup") as? String {
            item[kSecAttrAccessGroup as String] = group
        }
        #if os(macOS)
        item[kSecUseDataProtectionKeychain as String] = true
        #endif
        return item
    }
    static func read<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        var item = query(name)
        item[kSecReturnData as String] = true; item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    static func write<T: Encodable>(_ name: String, _ value: T) throws {
        let data = try JSONEncoder().encode(value)
        var item = query(name)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let changed = SecItemUpdate(query(name) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard changed == errSecSuccess else { throw SigningError.keychain(changed) }
        } else if status != errSecSuccess { throw SigningError.keychain(status) }
    }
    static func clear(_ name: String) throws {
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SigningError.keychain(status) }
    }
    static func publishServer(_ server: String) {
        let existing = read("preferences", as: Preferences.self)
        guard existing?.server != server else { return }
        try? write("preferences", Preferences(server: server, lastProject: existing?.server == server ? existing?.lastProject : nil))
    }
}
#endif
