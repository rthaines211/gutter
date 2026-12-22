import Foundation
import Security

/// The comic server Claude reads suggestions from: address and issue count in
/// UserDefaults, password in the keychain, and `dir`, which the helper shares.
struct ReadingServer {
    /// The running app's own. `LCS --claude` reads the same one.
    static var standard: ReadingServer {
        ReadingServer(defaults: .standard, keychainService: Keychain.appService,
                      dir: ServerSupervisor.appSupport.appendingPathComponent("claude"))
    }

    let defaults: UserDefaults
    let keychainService: String
    let dir: URL
    var readPassword = Keychain.readSilently
    var writePassword = Keychain.setPassword

    private static let urlKey = "readingServerURL"
    private static let issuesReadKey = "readingServerIssuesRead"
    /// New on every save: a helper Claude already started compares it with the one it was given.
    private var stampURL: URL { dir.appendingPathComponent("reading-server.stamp") }

    /// The keychain first: if it refuses, the old server stays. The stamp last, so a
    /// helper that starts midway sees "changed" instead of keeping the old login.
    func save(url: String, password: String, issuesRead: Int) -> Bool {
        if password.isEmpty { return false } // the keychain call would delete the old one
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard writePassword(password, keychainService, Keychain.readingAccount) else { return false }
            defaults.set(url, forKey: Self.urlKey)
            defaults.set(issuesRead, forKey: Self.issuesReadKey)
            try UUID().uuidString.write(to: stampURL, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    /// False, with the server still saved, if the keychain refused.
    func remove() -> Bool {
        guard writePassword(nil, keychainService, Keychain.readingAccount) else { return false }
        defaults.removeObject(forKey: Self.urlKey)
        defaults.removeObject(forKey: Self.issuesReadKey)
        try? FileManager.default.removeItem(at: stampURL)
        return true
    }

    func status() -> [String: Any] {
        var out: [String: Any] = [:]
        out["url"] = defaults.string(forKey: Self.urlKey)
        out["issuesRead"] = defaults.object(forKey: Self.issuesReadKey) as? Int
        if let s = try? String(contentsOf: dir.appendingPathComponent("claude-last-used"), encoding: .utf8),
           let date = ISO8601DateFormatter().date(from: s) {
            out["lastUsed"] = Int(date.timeIntervalSince1970 * 1000)
        }
        return out
    }

    /// What the helper is told; it reads these in mcpserver's ConfigFromEnv.
    func environment() -> [String: String] {
        // The stamp before the login: see `save`.
        var env = ["LCS_CLAUDE_DIR": dir.path,
                   "LCS_READING_STAMP": (try? String(contentsOf: stampURL, encoding: .utf8)) ?? ""]
        guard let url = defaults.string(forKey: Self.urlKey) else { return env }
        env["LCS_READING_URL"] = url
        let read = readPassword(keychainService, Keychain.readingAccount)
        if read.status == errSecSuccess, let password = read.password {
            env["LCS_READING_PASSWORD"] = password
        } else {
            env["LCS_READING_ERROR"] = "keychain"
        }
        return env
    }
}
