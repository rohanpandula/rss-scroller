import Foundation
import Security

enum KeychainService {
    private static let service = "com.rohanpandula.rssscroller.auth"
    private static let rssAccount = "rss_secret"
    private static let aiAccount = "ai_token"

    static func saveSecret(_ secret: String) {
        save(secret, account: rssAccount)
    }

    static func loadSecret() -> String? {
        load(account: rssAccount)
    }

    static func deleteSecret() {
        delete(account: rssAccount)
    }

    static func saveAIToken(_ token: String) {
        save(token, account: aiAccount)
    }

    static func loadAIToken() -> String? {
        load(account: aiAccount)
    }

    static func deleteAIToken() {
        delete(account: aiAccount)
    }

    private static func save(_ secret: String, account: String) {
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        guard !secret.isEmpty else { return }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
