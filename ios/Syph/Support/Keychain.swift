import Foundation
import Security

/// Stores each paired computer's device token in the iOS Keychain (this device only).
enum Keychain {
    private static let service = "app.syph.ios.device-token"

    static func token(for server: URL) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: server.absoluteString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func setToken(_ token: String?, for server: URL) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: server.absoluteString,
        ]
        SecItemDelete(base as CFDictionary)
        guard let token else { return }
        var add = base
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    /// The token for a computer by its stable id, so it still works after the computer's address changes.
    static func token(forServerId id: String) -> String? { URL(string: "syph-server:\(id)").flatMap { token(for: $0) } }
    static func setToken(_ token: String?, forServerId id: String) {
        if let u = URL(string: "syph-server:\(id)") { setToken(token, for: u) }
    }

    /// The token for a paired computer: by its id first, then by any address it was paired on (saved under the id once found).
    static func resolveToken(serverId: String?, urls: [URL]) -> String? {
        if let serverId, let t = token(forServerId: serverId) { return t }
        for u in urls {
            if let t = token(for: u) {
                if let serverId { setToken(t, forServerId: serverId) }
                return t
            }
        }
        return nil
    }

    // Other secrets kept on this phone (model provider keys for standalone chats).
    private static let secrets = "app.syph.ios.secret"

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: secrets,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: secrets,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
