import Foundation
import Security

/// Stores the user's optional Gemini API key securely inside the device-only iOS Keychain
/// and maintains a stable per-install user ID for managed starter/StoreKit credits.
final class KeychainStore: Sendable {
    static let shared = KeychainStore()

    private let service = "com.themestudio.app.credentials"
    private let geminiKeyAccount = "user_gemini_api_key"
    private let userIDDefaultsKey = "com.themestudio.user_id"
    private let byokEnabledKey = "com.themestudio.byok_enabled"

    var userID: String {
        if let existing = UserDefaults.standard.string(forKey: userIDDefaultsKey), !existing.isEmpty {
            return existing
        }
        let created = "ios_\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(created, forKey: userIDDefaultsKey)
        return created
    }

    var isBYOKEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: byokEnabledKey) && (loadGeminiAPIKey() != nil) }
        set { UserDefaults.standard.set(newValue, forKey: byokEnabledKey) }
    }

    /// Returns the user's BYOK key only when BYOK mode is actively enabled.
    var activeBYOKKey: String? {
        guard isBYOKEnabled else { return nil }
        return loadGeminiAPIKey()
    }

    func saveGeminiAPIKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            deleteGeminiAPIKey()
            return
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: geminiKeyAccount,
        ]
        SecItemDelete(baseQuery as CFDictionary)

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "Could not store API key in iOS Keychain (status \(status))."]
            )
        }
        UserDefaults.standard.set(true, forKey: byokEnabledKey)
    }

    func loadGeminiAPIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: geminiKeyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8),
              !str.isEmpty else {
            return nil
        }
        return str
    }

    func deleteGeminiAPIKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: geminiKeyAccount,
        ]
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.set(false, forKey: byokEnabledKey)
    }
}
