import Foundation
import Security

/// Minimal Keychain wrapper for secrets (session tokens, the user's own OpenAI key, Sign in with ChatGPT tokens).
/// Items are device-only and available after first unlock (so background refresh works) — never synced to iCloud.
enum Keychain {
    static let service = "com.alejandronewport.triplune"

    enum Key: String {
        case accessToken, refreshToken, userID, openAIKey, siwcAccessToken, siwcRefreshToken, siwcIDToken, siwcClientID,
             siwcHostID, siwcExpiry
    }

    @discardableResult
    static func set(_ value: String?, for key: Key) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
        SecItemDelete(query as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return true }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ key: Key) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func wipe(_ keys: [Key]) {
        keys.forEach { set(nil, for: $0) }
    }
}
