import Foundation
import Security

/// The server password, kept in the login keychain under account GUTTER_PASSWORD.
enum Keychain {
    static let service = "com.ryanhaines.spinrack.server"
    private static let account = "GUTTER_PASSWORD"

    private static func base(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func password(service: String) -> String? {
        var q = base(service)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// nil or empty deletes the item.
    static func setPassword(_ value: String?, service: String) {
        SecItemDelete(base(service) as CFDictionary)
        guard let v = value, !v.isEmpty else { return }
        var q = base(service)
        q[kSecValueData as String] = Data(v.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }

    static func newPassword() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
    }
}
