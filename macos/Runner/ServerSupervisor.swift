import AppKit
import Darwin
import ServiceManagement

/// Runs the bundled gutter-server helper: comics folder bookmarks, config,
/// restarts, logs, status. Ported from gutter-server's macapp/GutterServer/Server.swift.
@MainActor
final class ServerSupervisor {
    static let shared = ServerSupervisor(
        support: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpinRack"),
        defaults: .standard,
        helperURL: Bundle.main.url(forAuxiliaryExecutable: "gutter-server"),
        // ponytail: dev runs set `keychainService` so a rebuilt (re-signed) app
        // doesn't hit the real item's access prompt at launch.
        keychainService: UserDefaults.standard.string(forKey: "keychainService") ?? Keychain.service)

    enum State: String { case stopped, starting, running, scanning, offline }

    /// Why comics can't be served.
    enum Problem: String { case offline, port, crash, other }

    private(set) var state = State.stopped
    /// nil when all is well, when the user stopped the server or has no folders yet.
    /// A crash stays until the restarted helper answers, so a crash loop doesn't
    /// switch the warning on and off.
    private(set) var problem: Problem?
    private(set) var detail = ""
    let support: URL
    var logURL: URL { support.appendingPathComponent("helper.log") }
    /// The helper this supervisor spawned, if running. Nothing else is ever signalled.
    var helperPID: pid_t? { proc?.processIdentifier }

    private let defaults: UserDefaults
    private let helperURL: URL?
    private let keychainService: String
    private static let bookmarksKey = "folderBookmarks"

    private var password: String?
    private var activePort: Int?
    private var urls: [String] = []
    private var folders: [(path: String, online: Bool)] = []
    private var scanned = 0, total = 0
    private var suggestedPort: Int?
    /// Background folder checks by path; cleared when the folder list changes.
    private var checks: [String: (writable: Bool, hasComics: Bool)] = [:]
    private var checking: Set<String> = []
    private var checkGeneration = 0

    private var proc: Process?
    private var wantRunning = false
    private var failures = 0
    private var startedAt = Date()
    private var scoped: [URL] = [] // security scope held while the helper runs
    private var poller: Timer?
    private var observers: [() -> Void] = []

    private let readPassword: (String) -> (password: String?, status: OSStatus)

    init(support: URL, defaults: UserDefaults, helperURL: URL?, keychainService: String = Keychain.service,
         readPassword: @escaping (String) -> (password: String?, status: OSStatus) = { Keychain.read(service: $0) }) {
        self.support = support
        self.defaults = defaults
        self.helperURL = helperURL
        self.keychainService = keychainService
        self.readPassword = readPassword
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        password = readPassword(keychainService).password
        _ = resolveFolders()
        // A share unmounting under a running helper: restart, which passes it as offline.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main
        ) { [weak self] n in
            let vol = (n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.resolvingSymlinksInPath().path
            MainActor.assumeIsolated { self?.volumeUnmounted(vol) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.volumeMounted() } }
    }

    private func volumeUnmounted(_ vol: String?) {
        guard let vol, wantRunning,
              folders.contains(where: { $0.online && ($0.path == vol || $0.path.hasPrefix(vol.hasSuffix("/") ? vol : vol + "/")) })
        else { return }
        note("volume unmounted: \(vol)")
        restart()
    }

    /// Restarts only if a folder came back: the helper keeps an `-offline` folder offline
    /// until it restarts. The volume's own path isn't compared, since a share can come
    /// back under another name (Comics-1).
    private func volumeMounted() {
        guard wantRunning, folders.contains(where: { !$0.online }) else { return }
        let before = folders
        _ = resolveFolders()
        guard !folders.elementsEqual(before, by: ==) else { return }
        note("a comics folder is back")
        restart()
    }

    /// The port saved in settings; takes effect on the next start.
    private var port: Int { let p = defaults.integer(forKey: "port"); return Self.validPort(p) ? p : 8081 }
    nonisolated static func validPort(_ p: Int) -> Bool { (1...65535).contains(p) }
    private var bookmarks: [Data] {
        get { defaults.array(forKey: Self.bookmarksKey) as? [Data] ?? [] }
        set { defaults.set(newValue, forKey: Self.bookmarksKey) }
    }

    // MARK: observing

    func observe(_ f: @escaping () -> Void) { observers.append(f) }
    private func changed() { observers.forEach { $0() } }

    func status() -> [String: Any] {
        [
            "state": state.rawValue,
            "detail": detail,
            "port": port,
            "activePort": activePort ?? port,
            "password": password ?? "",
            "urls": urls,
            "folders": folders.map { f -> [String: Any] in
                let c = checks[f.path]
                return ["path": f.path, "online": f.online,
                        // Unknown until the background check is done: never stat a share here.
                        "writable": c?.writable ?? true,
                        "hasComics": c.map { $0.hasComics as Any } ?? NSNull()]
            },
            "scanned": scanned,
            "total": total,
            "launchAtLogin": SMAppService.mainApp.status == .enabled,
            "suggestedPort": suggestedPort.map { $0 as Any } ?? NSNull(),
            "problem": problem.map { $0.rawValue as Any } ?? NSNull(),
            "matchingData": matchingData.map { $0 as Any } ?? NSNull(),
        ]
    }

    // MARK: lifecycle

    /// Starts unless the helper is already running (so a stray start never interrupts a scan).
    func boot() { if proc == nil { restart() } }

    func restart() {
        killHelper()
        wantRunning = true
        failures = 0
        problem = nil
        launch()
    }

    func stop() {
        wantRunning = false
        killHelper()
        state = .stopped
        detail = ""
        problem = nil
        changed()
    }

    func addFolder(_ url: URL) throws {
        let key = url.resolvingSymlinksInPath().path
        guard !folders.contains(where: { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == key }) else { return }
        let bm = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        bookmarks.append(bm)
        note("comics folder added: \(url.path)")
        folderListChanged()
    }

    func removeFolder(path: String) {
        guard let i = folders.firstIndex(where: { $0.path == path }) else { return }
        var bms = bookmarks
        bms.remove(at: i)
        bookmarks = bms
        note("comics folder removed: \(path)")
        folderListChanged()
    }

    func setPort(_ p: Int) {
        guard Self.validPort(p) else { return }
        defaults.set(p, forKey: "port")
        settingChanged()
    }

    func setPassword(_ s: String) {
        guard !s.isEmpty else { return }
        savePassword(s)
        settingChanged()
    }

    func setLaunchAtLogin(_ on: Bool) throws {
        defer { changed() }
        try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
    }

    /// The helper still gets the password this session; a failed save is logged so a
    /// password that changes on the next launch can be traced.
    private func savePassword(_ s: String) {
        password = s
        if !Keychain.setPassword(s, service: keychainService) {
            note("could not save the server password to the keychain")
        }
    }

    /// False if the keychain refused the write; the helper isn't restarted then.
    @discardableResult
    func setComicVineKey(_ key: String) -> Bool {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Keychain.setPassword(k, service: keychainService, account: Keychain.comicVineAccount) else {
            note("could not save the ComicVine key to the keychain")
            return false
        }
        settingChanged()
        return true
    }

    func hasComicVineKey() -> Bool { comicVineKey() != nil }

    private func comicVineKey() -> String? {
        Keychain.password(service: keychainService, account: Keychain.comicVineAccount).flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: matching data

    private var configURL: URL { support.appendingPathComponent("config.yaml") }
    private static let matchingKey = "localcv_db_path"

    /// The server's own setting in config.yaml, so a path added by hand counts too.
    var matchingData: String? {
        (try? String(contentsOf: configURL, encoding: .utf8)).flatMap { Self.configValue($0, key: Self.matchingKey) }
    }

    /// nil turns matching off. Throws, changing nothing, if config.yaml can't be read.
    func setMatchingData(_ url: URL?) throws {
        let existing = FileManager.default.fileExists(atPath: configURL.path)
            ? try String(contentsOf: configURL, encoding: .utf8) : ""
        let text: String
        if let url {
            text = Self.mergeConfig(existing, setting: [(Self.matchingKey, try Self.yamlQuoted(url.path))])
        } else {
            text = existing.components(separatedBy: "\n")
                .filter { !$0.hasPrefix("\(Self.matchingKey):") }.joined(separator: "\n")
        }
        try text.write(to: configURL, atomically: true, encoding: .utf8)
        note(url.map { "matching data: \($0.path)" } ?? "matching data removed")
        settingChanged()
    }

    // MARK: diagnostics

    /// A report to paste into a bug report. Secrets the app or config.yaml holds,
    /// and anything that looks like one in a URL, are blanked out.
    func diagnostics() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let log = (try? Data(contentsOf: logURL)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        var lines = [
            "LCS \(version) (\(build))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "State: \(state.rawValue)",
            "Problem: \(problem?.rawValue ?? "none")",
            "Detail: \(detail)",
            "Port: \(activePort ?? port)",
            "Comics folders:",
        ]
        for f in folders {
            var flags = [f.online ? "online" : "offline"]
            if let c = checks[f.path] {
                flags.append(c.writable ? "writable" : "read-only")
                flags.append(c.hasComics ? "has comics" : "no comics")
            }
            lines.append("  \(f.path) (\(flags.joined(separator: ", ")))")
        }
        lines.append("Log:")
        lines += log.split(separator: "\n").suffix(200).map(String.init)
        let config = (try? String(contentsOf: configURL, encoding: .utf8)) ?? ""
        let secrets = [password, comicVineKey()].compactMap { $0 } + Self.configSecrets(config)
        return Self.redact(lines.joined(separator: "\n"), secrets: secrets)
    }

    /// Values of every key that names a secret (metron_pass, push.register_secret, …), at any depth.
    nonisolated static func configSecrets(_ yaml: String) -> [String] {
        yaml.components(separatedBy: .newlines).compactMap { line in
            let l = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t-"))
            guard let colon = l.firstIndex(of: ":") else { return nil }
            let key = String(l[..<colon])
            guard key.range(of: "(?i)(pass|password|secret|key|token)$", options: .regularExpression) != nil else { return nil }
            return configValue(l, key: key)
        }
    }

    nonisolated static func redact(_ text: String, secrets: [String]) -> String {
        var out = text
        let encoded = secrets.compactMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }
        // Longest first: one secret can contain another.
        for s in (secrets + encoded).filter({ !$0.isEmpty }).sorted(by: { $0.count > $1.count }) {
            out = out.replacingOccurrences(of: s, with: "•••")
        }
        // A login inside a URL: http://user:pass@host
        out = out.replacingOccurrences(
            of: #"([A-Za-z][A-Za-z0-9+.-]*://)[^/\s"]*@"#, with: "$1•••@", options: .regularExpression)
        return out.replacingOccurrences(
            of: #"(?i)((?:api_?key|token|password|secret)=)[^&\s"]+"#, with: "$1•••", options: .regularExpression)
    }

    private func folderListChanged() {
        checks = [:]
        checking = []
        checkGeneration += 1
        if wantRunning { restart() } else { _ = resolveFolders(); changed() }
    }

    /// Starts a background check for every online folder not checked yet.
    private func checkFolders() {
        let gen = checkGeneration
        for f in folders where f.online && checks[f.path] == nil && !checking.contains(f.path) {
            checking.insert(f.path)
            let path = f.path
            Task.detached(priority: .utility) { [weak self] in
                let r = ServerSupervisor.checkFolder(URL(fileURLWithPath: path))
                await self?.checked(path, r, gen)
            }
        }
    }

    private func checked(_ path: String, _ r: (writable: Bool, hasComics: Bool), _ gen: Int) {
        guard gen == checkGeneration else { return }
        checking.remove(path)
        checks[path] = r
        changed()
    }

    nonisolated static func checkFolder(_ url: URL) -> (writable: Bool, hasComics: Bool) {
        let readOnly = (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        return (FileManager.default.isWritableFile(atPath: url.path) && !readOnly, folderHasComics(url))
    }

    /// True at the first comic file at any depth; hidden files and packages are skipped.
    nonisolated static func folderHasComics(_ url: URL) -> Bool {
        let exts: Set<String> = ["cbz", "cbr", "cb7", "pdf"]
        guard let e = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return false }
        for case let f as URL in e where exts.contains(f.pathExtension.lowercased())
            && (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { return true }
        return false
    }

    private func settingChanged() {
        if wantRunning { restart() } else { changed() }
    }

    private func launch() {
        defer { changed() }
        guard proc == nil, wantRunning else { return }
        suggestedPort = nil
        if problem != .crash { problem = nil }
        let resolved = resolveFolders()
        guard !resolved.isEmpty else {
            state = .stopped; detail = "Add a comics folder to start the server."; problem = nil; return
        }
        // The helper keeps an offline folder's series only if it is told the folder's path;
        // one it isn't told about counts as removed and its series are deleted. So a folder
        // whose path isn't known holds the start, as does having nothing to serve.
        let offline = folders.filter { !$0.online }.map(\.path)
        let unknown = offline.filter { !$0.hasPrefix("/") }
        let folderURLs = resolved.compactMap { $0 }
        guard unknown.isEmpty, !folderURLs.isEmpty else {
            let waiting = (unknown.isEmpty ? offline : unknown).joined(separator: ", ")
            state = .offline
            problem = .offline
            detail = "Waiting for \(waiting). Connect it, then retry."
            note("not starting: offline \(waiting)")
            return
        }
        let p = port
        if Self.portInUse(p) {
            state = .stopped
            problem = .port
            suggestedPort = Self.nextFreePort(after: p)
            detail = "Port \(p) is in use by another app."
            note("not starting: port \(p) in use")
            return
        }
        guard let exe = helperURL else {
            state = .stopped; detail = "Helper missing from the app bundle."; problem = .other; return
        }
        if password == nil {
            // Only a missing item gets a new password: replacing one we merely couldn't
            // read (denied, locked, ACL) would lock every paired device out.
            let r = readPassword(keychainService)
            if r.status == errSecItemNotFound {
                savePassword(Keychain.newPassword())
            } else if r.status == errSecSuccess, let p = r.password {
                password = p
            } else {
                state = .stopped; detail = "Can't read the server password from the keychain."
                problem = .other
                note("not starting: keychain read failed (\(r.status))")
                return
            }
        }
        do {
            for u in folderURLs { if u.startAccessingSecurityScopedResource() { scoped.append(u) } }
            // The helper can't use our app-scoped bookmarks; plain bookmarks made
            // while we hold access carry the grant.
            var files: [URL] = []
            for (i, u) in folderURLs.enumerated() {
                let f = support.appendingPathComponent("folder-\(i).bookmark")
                try u.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil).write(to: f)
                files.append(f)
            }
            // Only the keys the app owns are set; anything the status page saved stays.
            let cfg = configURL
            let existing = try? String(contentsOf: cfg, encoding: .utf8)
            try Self.mergeConfig(existing, setting: [
                ("port", "\(p)"),
                ("db_path", "\"\(support.appendingPathComponent("gutter.db").path)\""),
                ("writeback_disabled", "true"),
            ]).write(to: cfg, atomically: true, encoding: .utf8)

            let pr = Process()
            pr.executableURL = exe
            pr.arguments = Self.helperArguments(config: cfg, bookmarkFiles: files, offline: offline)
            pr.currentDirectoryURL = support
            pr.environment = helperEnvironment()
            rotateLog()
            let log = try openLog()
            pr.standardOutput = log
            pr.standardError = log
            pr.terminationHandler = { [weak self] done in Task { @MainActor in self?.exited(done) } }
            try pr.run()
            proc = pr
            activePort = p
            startedAt = Date()
            urls = Self.lanURLs(port: p)
            scanned = 0; total = 0
            note("helper pid \(pr.processIdentifier) on port \(p); addresses: \(urls.joined(separator: " "))")
            if !offline.isEmpty { note("serving without offline \(offline.joined(separator: ", "))") }
            state = .starting
            if problem == nil { problem = folderProblem } // a crash stays until it answers
            detail = ""
            startPolling()
        } catch {
            releaseScope()
            detail = "Could not start: \(error.localizedDescription)"
            state = .stopped
            problem = .other
        }
    }

    /// What stays wrong while the server is up.
    private var folderProblem: Problem? { folders.contains { !$0.online } ? .offline : nil }

    /// No inherited GUTTER_* (auth, writeback): only the app's settings apply.
    func helperEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GUTTER_") }
        env["GUTTER_PASSWORD"] = password ?? ""
        if let k = comicVineKey() { env["GUTTER_COMICVINE_KEY"] = k }
        return env
    }

    private func exited(_ p: Process) {
        guard p === proc else { return } // killHelper already handled it
        proc = nil
        poller?.invalidate()
        releaseScope()
        note("helper exited with status \(p.terminationStatus)")
        state = .stopped
        defer { changed() }
        guard wantRunning else { return }
        if Date().timeIntervalSince(startedAt) > 60 { failures = 0 }
        failures += 1
        problem = .crash
        let delay = Self.backoff(failures: failures)
        detail = "Server exited (\(p.terminationStatus)); restarting in \(Int(delay))s. See logs."
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.launch() }
    }

    /// SIGTERM, then SIGKILL after 3s. Synchronous so quit never leaves an orphan.
    private func killHelper() {
        poller?.invalidate()
        defer { releaseScope() }
        guard let p = proc else { return }
        proc = nil
        p.terminationHandler = nil
        p.terminate()
        let deadline = Date().addingTimeInterval(3)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning {
            // isRunning is still true, so Foundation hasn't reaped it and the pid should still be ours.
            kill(p.processIdentifier, SIGKILL)
            // Not waitUntilExit: it spins the run loop and channel calls could re-enter here.
            while p.isRunning { usleep(10_000) }
        }
        note("helper stopped")
    }

    private func releaseScope() {
        scoped.forEach { $0.stopAccessingSecurityScopedResource() }
        scoped = []
    }

    /// Resolves every bookmark without UI or mounting; nil = offline. Refreshes stale ones.
    private func resolveFolders() -> [URL?] {
        var bms = bookmarks
        var out: [URL?] = []
        var list: [(path: String, online: Bool)] = []
        for (i, bm) in bms.enumerated() {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: bm, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: u.path) {
                let recorded = URL.resourceValues(forKeys: [.volumeURLKey], fromBookmarkData: bm)?.volume
                let current = try? u.resourceValues(forKeys: [.volumeURLKey]).volume
                // An unmounted share can leave its empty mount point behind: same path, other volume.
                if Self.leftoverMountPoint(recorded: recorded, current: current, path: u) {
                    out.append(nil)
                    list.append((u.path, false))
                    continue
                }
                // A share that remounted elsewhere (Comics-1) gets a fresh bookmark, so the
                // recorded volume follows it.
                let moved = recorded != nil && current != nil
                    && recorded?.resolvingSymlinksInPath().path != current?.resolvingSymlinksInPath().path
                if stale || moved, let fresh = try? u.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    bms[i] = fresh
                    note("refreshed bookmark for \(u.path)")
                }
                out.append(u)
                list.append((u.path, true))
            } else {
                let path = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bm)?.path ?? "a comics folder"
                out.append(nil)
                list.append((path, false))
            }
        }
        if bms != bookmarks { bookmarks = bms }
        folders = list
        checkFolders()
        return out
    }

    // MARK: pure helpers

    /// Sets top-level `key: value` lines in a flat YAML file, replacing a key's
    /// line if present and appending it otherwise. Every other line is kept.
    nonisolated static func mergeConfig(_ existing: String?, setting pairs: [(String, String)]) -> String {
        var lines = (existing ?? "").components(separatedBy: "\n")
        while lines.last == "" { lines.removeLast() }
        for (key, value) in pairs {
            let line = "\(key): \(value)"
            if let i = lines.firstIndex(where: { $0.hasPrefix("\(key):") }) {
                lines[i] = line
            } else {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A top-level scalar from a flat YAML file: plain, 'single' or "double" quoted,
    /// with or without a trailing comment. nil when missing or empty.
    nonisolated static func configValue(_ yaml: String, key: String) -> String? {
        guard let line = yaml.components(separatedBy: .newlines).first(where: { $0.hasPrefix("\(key):") }) else { return nil }
        let raw = line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
        var value = raw
        if let r = raw.range(of: #"^"(?:[^"\\]|\\.)*""#, options: .regularExpression) {
            // A JSON string is also a YAML double-quoted one.
            value = (try? JSONDecoder().decode(String.self, from: Data(raw[r].utf8))) ?? String(raw[r].dropFirst().dropLast())
        } else if let r = raw.range(of: #"^'(?:[^']|'')*'"#, options: .regularExpression) {
            value = raw[r].dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
        } else if let r = raw.range(of: #"(^|\s)#.*$"#, options: .regularExpression) {
            value = raw[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        }
        return value.isEmpty ? nil : value
    }

    nonisolated static func yamlQuoted(_ s: String) throws -> String {
        let e = JSONEncoder()
        e.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try e.encode(s), as: UTF8.self)
    }

    /// True when `path` sits inside the bookmark's recorded mount point but that path is
    /// now on another volume: the share is gone and only its empty directory is left.
    /// No recorded volume, or the boot volume (it can't unmount), is never a leftover.
    nonisolated static func leftoverMountPoint(recorded: URL?, current: URL?, path: URL) -> Bool {
        guard let r = recorded?.resolvingSymlinksInPath().path, r != "/",
              r != current?.resolvingSymlinksInPath().path else { return false }
        let p = path.resolvingSymlinksInPath().path
        return p == r || p.hasPrefix(r + "/")
    }

    static func backoff(failures: Int) -> TimeInterval { min(pow(2, Double(failures)), 60) }

    static func helperArguments(config: URL, bookmarkFiles: [URL], offline: [String]) -> [String] {
        ["-config", config.path] + bookmarkFiles.flatMap { ["-bookmark", $0.path] }
            + offline.flatMap { ["-offline", $0] }
    }

    /// The first port above `after` that binds on 127.0.0.1.
    static func nextFreePort(after: Int) -> Int {
        var p = after + 1
        while p < 65535 && !canBind(p) { p += 1 }
        return p
    }

    /// In use = can't bind and something answers. A bind that fails only because of
    /// TIME_WAIT sockets left by our own last helper doesn't count.
    private static func portInUse(_ p: Int) -> Bool { !canBind(p) && accepts(p) }

    private static func loopback(_ port: Int) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = in_port_t(UInt16(port).bigEndian)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return a
    }

    private static func withSocket(_ port: Int, _ op: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var a = loopback(port)
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { op(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    private static func canBind(_ p: Int) -> Bool { withSocket(p) { bind($0, $1, $2) } }
    private static func accepts(_ p: Int) -> Bool { withSocket(p) { connect($0, $1, $2) } }

    // MARK: status

    private struct ScanStatus: Decodable { let is_scanning: Bool; let scanned: Int; let total: Int }

    private func startPolling() {
        poller?.invalidate()
        poller = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.poll() }
        }
        Task { await poll() }
    }

    private func poll() async {
        guard proc != nil, let p = activePort else { return }
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(p)/library/refresh/status")!, timeoutInterval: 2)
        req.setValue("Basic " + Data("spinrack:\(password ?? "")".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let s = try? JSONDecoder().decode(ScanStatus.self, from: data), proc != nil else { return }
        let next: State = s.is_scanning ? .scanning : .running
        let recovered = problem != folderProblem
        problem = folderProblem // it answers
        guard recovered || next != state || s.scanned != scanned || s.total != total else { return }
        state = next
        scanned = s.scanned
        total = s.total
        detail = s.is_scanning && s.total > 0 ? "\(s.scanned) of \(s.total) files" : ""
        changed()
    }

    /// Addresses phones and iPads on the LAN (or Tailscale) can use.
    private static func lanURLs(port: Int) -> [String] {
        var out: [String] = []
        var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0 else { return [] }
        defer { freeifaddrs(ifa) }
        var cur = ifa
        while let i = cur?.pointee {
            defer { cur = i.ifa_next }
            let flags = Int32(i.ifa_flags)
            guard let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if !ip.hasPrefix("169.254."), !out.contains(ip) { out.append(ip) }
        }
        return out.map { "http://\($0):\(port)" }
    }

    // MARK: log

    /// helper.log at 5 MB becomes helper.log.1. Only called in launch() before spawning,
    /// never while a helper holds the file open.
    private func rotateLog() {
        let fm = FileManager.default
        guard let size = try? fm.attributesOfItem(atPath: logURL.path)[.size] as? Int, size > 5_000_000 else { return }
        let old = support.appendingPathComponent("helper.log.1")
        try? fm.removeItem(at: old)
        try? fm.moveItem(at: logURL, to: old)
    }

    /// helper.log gets the helper's stdout/stderr plus "[app]" lifecycle lines.
    private func openLog() throws -> FileHandle {
        // O_APPEND: the helper and the app both write here; plain offsets would clobber each other.
        let fd = open(logURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private func note(_ s: String) {
        guard let h = try? openLog() else { return }
        h.write(Data("\(Date().ISO8601Format()) [app] \(s)\n".utf8))
        try? h.close()
    }
}
