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
    /// There while Claude may make that change. Files, so a helper that is already running sees them.
    private var allowQueuesURL: URL { dir.appendingPathComponent("allow-queues") }
    private var allowMatchesURL: URL { dir.appendingPathComponent("allow-matches") }

    /// `url` is already normalised by the caller (no trailing slash).
    /// False if a step failed. The keychain before the address: if it refuses, the old
    /// address stays. The stamp last, so a helper that starts midway sees "changed"
    /// instead of keeping the old login.
    func save(url: String, password: String, issuesRead: Int) -> Bool {
        if password.isEmpty { return false } // the keychain call would delete the old one
        // Written before anything changes: a full disk or read-only folder must not leave
        // a new server under the old stamp.
        let newStamp = dir.appendingPathComponent("reading-server.stamp.new")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try UUID().uuidString.write(to: newStamp, atomically: false, encoding: .utf8)
        } catch {
            unlink(newStamp.path)
            return false
        }
        // A yes to changes was for the old address only.
        let sameServer = defaults.string(forKey: Self.urlKey) == url
        guard sameServer || turnSwitchesOff(), storePassword(password) else {
            unlink(newStamp.path)
            return false
        }
        defaults.set(url, forKey: Self.urlKey)
        defaults.set(issuesRead, forKey: Self.issuesReadKey)
        // Can hardly fail: the file was just made in this folder.
        return rename(newStamp.path, stampURL.path) == 0
    }

    /// An item another build made can take an update and still refuse to be read;
    /// a new one belongs to this build.
    private func storePassword(_ password: String) -> Bool {
        let write = { writePassword($0, keychainService, Keychain.readingAccount) }
        let readable = { readPassword(keychainService, Keychain.readingAccount).password == password }
        guard write(password) else { return false }
        if readable() || (write(nil) && write(password) && readable()) { return true }
        _ = write(nil) // an unreadable password helps nobody
        return false
    }

    /// False if it couldn't be changed, or if there's no server to turn it on for.
    func setQueuesAllowed(_ on: Bool) -> Bool { setSwitch(allowQueuesURL, on) }
    func setMatchesAllowed(_ on: Bool) -> Bool { setSwitch(allowMatchesURL, on) }

    private func setSwitch(_ file: URL, _ on: Bool) -> Bool {
        if !on { return unlink(file.path) == 0 || errno == ENOENT }
        guard defaults.string(forKey: Self.urlKey) != nil else { return false }
        return (try? Data().write(to: file)) != nil
    }

    private func turnSwitchesOff() -> Bool { setQueuesAllowed(false) && setMatchesAllowed(false) }

    /// The switches, password, then stamp, then address and count, stopping at the first failure: the
    /// server stays listed until all is gone, so Remove can be pressed again.
    func remove() -> Bool {
        guard turnSwitchesOff() else { return false }
        guard writePassword(nil, keychainService, Keychain.readingAccount) else { return false }
        guard unlink(stampURL.path) == 0 || errno == ENOENT else { return false }
        defaults.removeObject(forKey: Self.urlKey)
        defaults.removeObject(forKey: Self.issuesReadKey)
        return true
    }

    /// Call it on the main thread, where every keychain call in the app runs: the silent
    /// read turns prompts off for the whole process.
    func status() -> [String: Any] {
        var out: [String: Any] = [:]
        if let url = defaults.string(forKey: Self.urlKey) {
            out["url"] = url
            out["passwordReadable"] = readPassword(keychainService, Keychain.readingAccount).password != nil
        }
        if FileManager.default.fileExists(atPath: allowQueuesURL.path) { out["queuesAllowed"] = true }
        if FileManager.default.fileExists(atPath: allowMatchesURL.path) { out["matchesAllowed"] = true }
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
