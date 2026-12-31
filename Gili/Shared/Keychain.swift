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

    /// The password of another app's generic password item, read through `/usr/bin/security`.
    ///
    /// Apps that save their item with the `security` tool, like Claude Code, put that tool on the
    /// item's access list. Reading through it never shows a macOS prompt. Reading with
    /// `SecItemCopyMatching` asks again each time the app rewrites the item, which wipes "Always Allow".
    /// Nil when there is no item or the tool fails. Blocks until the tool exits, so call it off the main actor.
    static func readWithSecurityTool(service: String) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", service, "-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        // `-w` prints the password and a newline.
        var trimmed = data
        while let last = trimmed.last, last == 0x0A || last == 0x0D { trimmed.removeLast() }
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The service names of every generic password item, read as attributes only. Reading
    /// attributes never shows a prompt and never touches a password.
    static func genericPasswordServices() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrService as String] as? String }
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
