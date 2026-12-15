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

    /// Any failure is nil. Use `read` where "missing" and "couldn't read" differ.
    static func password(service: String) -> String? { read(service: service).password }

    /// The password and the keychain's status: errSecItemNotFound = no item.
    static func read(service: String) -> (password: String?, status: OSStatus) {
        var q = base(service)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        return ((out as? Data).flatMap { String(data: $0, encoding: .utf8) }, status)
    }

    /// nil or empty deletes the item. Returns false if the keychain refused the write.
    @discardableResult
    static func setPassword(_ value: String?, service: String) -> Bool {
        guard let v = value, !v.isEmpty else {
            SecItemDelete(base(service) as CFDictionary)
            return true
        }
        // Update in place: delete-then-add would lose the old item if the add failed.
        let data = [kSecValueData as String: Data(v.utf8)]
        let status = SecItemUpdate(base(service) as CFDictionary, data as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var q = base(service)
        q[kSecValueData as String] = Data(v.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func newPassword() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
    }
}
