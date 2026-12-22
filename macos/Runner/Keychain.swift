import Foundation
import Security

/// Server secrets in the login keychain: the password under account
/// GUTTER_PASSWORD, the ComicVine key under GUTTER_COMICVINE_KEY, the reading
/// server's password under LCS_READING_PASSWORD.
enum Keychain {
    static let service = "com.ryanhaines.spinrack.server"
    static let passwordAccount = "GUTTER_PASSWORD"
    static let comicVineAccount = "GUTTER_COMICVINE_KEY"
    static let readingAccount = "LCS_READING_PASSWORD"

    /// The service this copy of the app uses.
    // ponytail: dev runs set `keychainService` so a rebuilt (re-signed) app
    // doesn't hit the real item's access prompt at launch.
    static var appService: String { UserDefaults.standard.string(forKey: "keychainService") ?? service }

    private static func base(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// Any failure is nil. Use `read` where "missing" and "couldn't read" differ.
    static func password(service: String, account: String = passwordAccount) -> String? {
        read(service: service, account: account).password
    }

    /// The value and the keychain's status: errSecItemNotFound = no item.
    static func read(service: String, account: String = passwordAccount) -> (password: String?, status: OSStatus) {
        var q = base(service, account)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        return ((out as? Data).flatMap { String(data: $0, encoding: .utf8) }, status)
    }

    /// `read` that fails instead of showing a prompt: an item another build made, a locked keychain.
    /// Prompts are off for the whole process while it reads. The call is deprecated, but nothing
    /// replaces it for the legacy keychain, where these items are.
    static func readSilently(service: String, account: String) -> (password: String?, status: OSStatus) {
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return read(service: service, account: account)
    }

    /// nil or empty deletes the item. Returns false if the keychain refused the write.
    @discardableResult
    static func setPassword(_ value: String?, service: String, account: String = passwordAccount) -> Bool {
        guard let v = value, !v.isEmpty else {
            let status = SecItemDelete(base(service, account) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        // Update in place: delete-then-add would lose the old item if the add failed.
        let data = [kSecValueData as String: Data(v.utf8)]
        let status = SecItemUpdate(base(service, account) as CFDictionary, data as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var q = base(service, account)
        q[kSecValueData as String] = Data(v.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func newPassword() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
    }
}
