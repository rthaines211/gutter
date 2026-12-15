import AppKit

/// One-time import of folder, port and password from the old LCS Mac app
/// (gutter-server's macapp). The database isn't copied: the new server rescans.
struct LCSMigration {
    static let flagKey = "migratedFromLCS"
    static let oldKeychainService = "com.ryanhaines.gutter.server"
    static let oldBundleID = "com.ryanhaines.gutter.server"

    /// Sandboxed LCS kept its files in its container; Developer ID builds in Application Support.
    static let oldSupportDirs: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Library/Containers/com.ryanhaines.gutter.server/Data/Library/Application Support/Gutter"),
            home.appendingPathComponent("Library/Application Support/Gutter"),
        ]
    }()

    /// The first dir holding `folder.bookmark` or `config.yaml`.
    static func findOldInstall(in dirs: [URL]) -> URL? {
        let fm = FileManager.default
        return dirs.first { d in
            ["folder.bookmark", "config.yaml"].contains { fm.fileExists(atPath: d.appendingPathComponent($0).path) }
        }
    }

    /// The top-level `port:` line (indented keys belong to nested maps).
    static func port(fromConfig text: String) -> Int? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("port:") {
            let value = line.dropFirst("port:".count).split(separator: "#").first ?? ""
            return Int(value.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'"))))
        }
        return nil
    }

    /// `confirmQuitLCS` returns false for "Not Now": the flag stays unset so the next launch asks again.
    @MainActor
    static func run(supervisor: ServerSupervisor, defaults: UserDefaults, dirs: [URL],
                    oldPassword: () -> String?, confirmQuitLCS: () -> Bool) {
        guard !defaults.bool(forKey: flagKey) else { return }
        let hasFolders = !(supervisor.status()["folders"] as? [Any] ?? []).isEmpty
        guard !hasFolders, let old = findOldInstall(in: dirs) else {
            defaults.set(true, forKey: flagKey)
            return
        }
        guard confirmQuitLCS() else { return }

        // An unresolvable bookmark (moved folder, foreign format) imports port and password only.
        if let bm = try? Data(contentsOf: old.appendingPathComponent("folder.bookmark")) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bm, options: .withoutUI, bookmarkDataIsStale: &stale) {
                try? supervisor.addFolder(url)
            }
        }
        if let cfg = try? String(contentsOf: old.appendingPathComponent("config.yaml"), encoding: .utf8),
           let p = port(fromConfig: cfg) {
            supervisor.setPort(p)
        }
        if let pw = oldPassword(), !pw.isEmpty { supervisor.setPassword(pw) }
        defaults.set(true, forKey: flagKey)
    }

    /// True when LCS isn't running or the user quit it; false for "Not Now".
    @MainActor
    static func askToQuitLCS() -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: oldBundleID)
        guard !apps.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "LCS is still running. Quit it so SpinRack can serve your comics?"
        alert.addButton(withTitle: "Quit LCS")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        apps.forEach { $0.terminate() }
        // ponytail: if it hasn't quit in 5 s we go on; the supervisor reports the port in use.
        let deadline = Date().addingTimeInterval(5)
        while apps.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }
}
