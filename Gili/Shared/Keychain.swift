import Foundation
import Security

/// Reads and writes generic passwords in the login Keychain.
/// Gili's own secrets use the service `Gili`. Other apps' items are only ever read.
nonisolated enum Keychain {
    /// The service for Gili's own secrets, like API keys.
    static let giliService = "Gili"

    /// The password data of a generic password item, or nil when there is none or access was denied.
    static func read(service: String, account: String? = nil) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    /// One of Gili's own secrets, as text.
    static func giliSecret(_ account: String) -> String? {
        read(service: giliService, account: account).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Reads one of Gili's own secrets off the main actor.
    @concurrent
    static func loadGiliSecret(_ account: String) async -> String? {
        giliSecret(account)
    }

    /// Saves or replaces one of Gili's own secrets. An empty value deletes it.
    @discardableResult
    static func setGiliSecret(_ value: String, for account: String) -> Bool {
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: giliService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(match as CFDictionary)
        guard !value.isEmpty else { return true }
        var item = match
        item[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
