import Darwin
import XCTest
@testable import SpinRack

@MainActor
final class ServerSupervisorTests: XCTestCase {
    // Never the real service: tests write a password here and delete it in tearDown.
    private let service = "com.ryanhaines.spinrack.server.tests"
    private var tmp: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private var helper: URL!
    private var sup: ServerSupervisor?
    private var listener: Int32 = -1

    override func setUp() async throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        suite = "spinrack.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        // A free port well away from 8081, so no test ever binds the real one.
        defaults.set(ServerSupervisor.nextFreePort(after: 18200), forKey: "port")
        helper = tmp.appendingPathComponent("fake-helper")
        try "#!/bin/sh\nexec sleep 600\n".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
    }

    override func tearDown() async throws {
        sup?.stop()
        sup = nil
        if listener >= 0 { close(listener) }
        Keychain.setPassword(nil, service: service)
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func make() -> ServerSupervisor {
        let s = ServerSupervisor(support: tmp.appendingPathComponent("support"), defaults: defaults,
                                 helperURL: helper, keychainService: service)
        sup = s
        return s
    }

    private func folder(_ name: String) throws -> URL {
        let u = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func folders(_ s: ServerSupervisor) -> [[String: Any]] {
        s.status()["folders"] as? [[String: Any]] ?? []
    }

    func testMergeConfigReplacesAndAppends() {
        XCTAssertEqual(ServerSupervisor.mergeConfig("a: 1\nb: 2\n", setting: [("b", "3"), ("c", "4")]),
                       "a: 1\nb: 3\nc: 4\n")
    }

    func testSetPortIgnoresOutOfRange() {
        let s = make()
        let before = s.status()["port"] as? Int
        s.setPort(70000)
        s.setPort(0)
        XCTAssertEqual(s.status()["port"] as? Int, before)
    }

    func testOutOfRangeStoredPortFallsBack() {
        defaults.set(70000, forKey: "port")
        XCTAssertEqual(make().status()["port"] as? Int, 8081)
    }

    func testLeftoverMountPoint() {
        let u = { URL(fileURLWithPath: $0) }
        let share = u("/Volumes/Comics")
        // Mounted.
        XCTAssertFalse(ServerSupervisor.leftoverMountPoint(recorded: share, current: u("/Volumes/Comics/"), path: u("/Volumes/Comics/DC")))
        // Unmounted: the leftover mount point sits on the boot volume.
        XCTAssertTrue(ServerSupervisor.leftoverMountPoint(recorded: share, current: u("/"), path: u("/Volumes/Comics/DC")))
        // Remounted elsewhere: the bookmark followed the volume.
        XCTAssertFalse(ServerSupervisor.leftoverMountPoint(recorded: share, current: u("/Volumes/Comics-1"), path: u("/Volumes/Comics-1/DC")))
        XCTAssertFalse(ServerSupervisor.leftoverMountPoint(recorded: nil, current: u("/"), path: u("/Volumes/Comics/DC")))
        XCTAssertFalse(ServerSupervisor.leftoverMountPoint(recorded: u("/"), current: u("/Volumes/X"), path: u("/Volumes/X/a")))
    }

    func testPasswordUpdateKeepsOneItem() {
        XCTAssertTrue(Keychain.setPassword("first", service: service))
        XCTAssertTrue(Keychain.setPassword("second", service: service))
        XCTAssertEqual(Keychain.password(service: service), "second")
    }

    func testHelperArgumentsOneBookmarkPerFolder() {
        let cfg = URL(fileURLWithPath: "/s/config.yaml")
        let f0 = URL(fileURLWithPath: "/s/folder-0.bookmark"), f1 = URL(fileURLWithPath: "/s/folder-1.bookmark")
        XCTAssertEqual(ServerSupervisor.helperArguments(config: cfg, bookmarkFiles: [f0, f1]),
                       ["-config", cfg.path, "-bookmark", f0.path, "-bookmark", f1.path])
    }

    func testBackoffCapsAtSixty() {
        XCTAssertEqual(ServerSupervisor.backoff(failures: 1), 2)
        XCTAssertEqual(ServerSupervisor.backoff(failures: 3), 8)
        XCTAssertEqual(ServerSupervisor.backoff(failures: 10), 60)
    }

    func testAddFolderDedupesAndPersists() throws {
        let dir = try folder("comics")
        let s = make()
        try s.addFolder(dir)
        try s.addFolder(dir)
        XCTAssertEqual(folders(s).count, 1)
        XCTAssertNil(s.helperPID, "addFolder before boot must not start the helper")

        let again = ServerSupervisor(support: tmp.appendingPathComponent("support"), defaults: defaults,
                                     helperURL: helper, keychainService: service)
        let listed = folders(again)
        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual((listed.first?["path"] as? String).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                       dir.resolvingSymlinksInPath().path)
        XCTAssertEqual(listed.first?["online"] as? Bool, true)
    }

    func testOfflineFolderHoldsStart() throws {
        let dir = try folder("share")
        let s = make()
        try s.addFolder(dir)
        try FileManager.default.removeItem(at: dir)
        s.boot()
        XCTAssertEqual(s.status()["state"] as? String, ServerSupervisor.State.offline.rawValue)
        XCTAssertEqual(folders(s).first?["online"] as? Bool, false)
        XCTAssertNil(s.helperPID)
    }

    func testPortInUseReportsNextFree() throws {
        let port = ServerSupervisor.nextFreePort(after: 18300)
        listener = try listen(port)
        let s = make()
        try s.addFolder(try folder("comics"))
        s.setPort(port)
        s.boot()
        let st = s.status()
        XCTAssertEqual(st["state"] as? String, ServerSupervisor.State.stopped.rawValue)
        XCTAssertTrue((st["detail"] as? String ?? "").contains("\(port)"), "detail: \(st["detail"] ?? "")")
        XCTAssertNil(s.helperPID)
        let suggested = try XCTUnwrap(st["suggestedPort"] as? Int)
        XCTAssertNotEqual(suggested, port)
        close(try listen(suggested))
    }

    func testStopKillsHelper() throws {
        let s = make()
        try s.addFolder(try folder("comics"))
        s.boot()
        let pid = try XCTUnwrap(s.helperPID)
        XCTAssertEqual(kill(pid, 0), 0, "helper should be running")
        s.stop()
        XCTAssertNotEqual(kill(pid, 0), 0, "helper should be gone")
        XCTAssertEqual(s.status()["state"] as? String, ServerSupervisor.State.stopped.rawValue)
    }

    func testFailedKeychainReadNeverReplacesPassword() throws {
        Keychain.setPassword(nil, service: service)
        let s = ServerSupervisor(support: tmp.appendingPathComponent("support"), defaults: defaults,
                                 helperURL: helper, keychainService: service,
                                 readPassword: { _ in (nil, errSecInteractionNotAllowed) })
        sup = s
        try s.addFolder(try folder("comics"))
        s.boot()
        let st = s.status()
        XCTAssertEqual(st["state"] as? String, ServerSupervisor.State.stopped.rawValue)
        XCTAssertEqual(st["detail"] as? String, "Can't read the server password from the keychain.")
        XCTAssertNil(s.helperPID)
        XCTAssertEqual(Keychain.read(service: service).status, errSecItemNotFound, "no new password written")
    }

    func testHasComicsFindsNestedFile() throws {
        let dir = try folder("lib")
        let deep = dir.appendingPathComponent("a/b/c")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try Data().write(to: deep.appendingPathComponent("x.CBZ"))
        XCTAssertTrue(ServerSupervisor.folderHasComics(dir))
    }

    func testHasComicsFalseForEmptyTree() throws {
        let dir = try folder("empty")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("notes.txt"))
        try Data().write(to: dir.appendingPathComponent("sub/cover.jpg"))
        XCTAssertFalse(ServerSupervisor.folderHasComics(dir))
    }

    func testHasComicsRunsOffMainAndReportsNilWhileChecking() async throws {
        let dir = try folder("comics")
        try Data().write(to: dir.appendingPathComponent("Saga 001.cbz"))
        let s = make()
        let done = expectation(description: "check finished")
        done.assertForOverFulfill = false // later changes (stop in tearDown) report it again
        s.observe { [weak self] in
            guard let self else { return }
            if self.folders(s).first?["hasComics"] as? Bool == true { done.fulfill() }
        }
        try s.addFolder(dir)
        XCTAssertTrue(folders(s).first?["hasComics"] is NSNull, "unknown while checking")
        XCTAssertEqual(folders(s).first?["writable"] as? Bool, true)
        await fulfillment(of: [done], timeout: 5)
    }

    func testComicVineKeyPassedAsEnv() {
        XCTAssertTrue(Keychain.setPassword("cv-key", service: service, account: Keychain.comicVineAccount))
        defer { Keychain.setPassword(nil, service: service, account: Keychain.comicVineAccount) }
        let s = make()
        XCTAssertTrue(s.hasComicVineKey())
        XCTAssertEqual(s.helperEnvironment()["GUTTER_COMICVINE_KEY"], "cv-key")
        Keychain.setPassword(nil, service: service, account: Keychain.comicVineAccount)
        XCTAssertNil(s.helperEnvironment()["GUTTER_COMICVINE_KEY"])
    }

    // MARK: problem

    private func problem(_ s: ServerSupervisor) -> String? { s.status()["problem"] as? String }

    func testProblemOffline() throws {
        let dir = try folder("share")
        let s = make()
        try s.addFolder(dir)
        XCTAssertTrue(s.status()["problem"] is NSNull)
        try FileManager.default.removeItem(at: dir)
        s.boot()
        XCTAssertEqual(problem(s), "offline")
        s.stop()
        XCTAssertNil(problem(s), "the user stopped it")
    }

    func testProblemPortClearsOnceStarted() throws {
        let port = ServerSupervisor.nextFreePort(after: 18400)
        listener = try listen(port)
        let s = make()
        try s.addFolder(try folder("comics"))
        s.setPort(port)
        s.boot()
        XCTAssertEqual(problem(s), "port")
        s.setPort(try XCTUnwrap(s.status()["suggestedPort"] as? Int))
        XCTAssertNotNil(s.helperPID)
        XCTAssertNil(problem(s))
    }

    func testProblemCrashSurvivesTheAutomaticRestart() async throws {
        let s = make()
        try s.addFolder(try folder("comics"))
        s.boot()
        let first = try XCTUnwrap(s.helperPID)
        XCTAssertNil(problem(s))
        let crashed = expectation(description: "crash reported")
        let restarted = expectation(description: "restarted by itself")
        crashed.assertForOverFulfill = false
        restarted.assertForOverFulfill = false
        s.observe { [weak s] in
            guard let s else { return }
            if s.helperPID == nil, s.status()["problem"] as? String == "crash" { crashed.fulfill() }
            if let pid = s.helperPID, pid != first { restarted.fulfill() }
        }
        kill(first, SIGKILL)
        await fulfillment(of: [crashed, restarted], timeout: 10, enforceOrder: true)
        // Not healthy yet: a crash loop must not blink the warning on and off.
        XCTAssertEqual(problem(s), "crash")
        s.restart()
        XCTAssertNil(problem(s), "a restart by the user starts clean")
    }

    func testProblemOtherForAnyOtherFailedStart() throws {
        let s = ServerSupervisor(support: tmp.appendingPathComponent("support"), defaults: defaults,
                                 helperURL: nil, keychainService: service)
        sup = s
        try s.addFolder(try folder("comics"))
        s.boot()
        XCTAssertEqual(problem(s), "other")
    }

    func testProblemNilWithoutFolders() {
        let s = make()
        s.boot()
        XCTAssertNil(problem(s))
    }

    // MARK: matching data

    private var config: URL { tmp.appendingPathComponent("support/config.yaml") }
    private func matching(_ s: ServerSupervisor) -> String? { s.status()["matchingData"] as? String }

    func testMatchingDataReadsAHandWrittenPath() throws {
        let s = make()
        XCTAssertTrue(s.status()["matchingData"] is NSNull)
        for (line, want) in [
            ("localcv_db_path: /data/localcv.db", "/data/localcv.db"),
            ("localcv_db_path: /data/local cv.db  # mine", "/data/local cv.db"),
            ("localcv_db_path: \"/data/a \\\"b\\\".db\" # mine", "/data/a \"b\".db"),
            ("localcv_db_path: '/data/it''s.db'", "/data/it's.db"),
            ("localcv_db_path: \"\"", nil),
            ("localcv_db_path:", nil),
            ("# localcv_db_path: /data/off.db", nil),
        ] as [(String, String?)] {
            try "port: 1\n\(line)\n".write(to: config, atomically: true, encoding: .utf8)
            XCTAssertEqual(matching(s), want, line)
        }
    }

    func testSetMatchingDataChangesOnlyItsLine() throws {
        let s = make()
        let before = "# my notes\ncache_max_items: 50\nmylar_url: http://x\n"
        try before.write(to: config, atomically: true, encoding: .utf8)
        for path in ["/data/local cv.db", "/data/a \"b\" \\ it's # é.db"] {
            try s.setMatchingData(URL(fileURLWithPath: path))
            XCTAssertEqual(matching(s), path)
            XCTAssertTrue(try String(contentsOf: config, encoding: .utf8).hasPrefix(before))
        }
        try s.setMatchingData(nil)
        XCTAssertNil(matching(s))
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), before)
    }

    func testMatchingDataSurvivesAStart() throws {
        let s = make()
        try s.setMatchingData(URL(fileURLWithPath: "/data/localcv.db"))
        try s.addFolder(try folder("comics"))
        s.boot()
        XCTAssertNotNil(s.helperPID)
        XCTAssertEqual(matching(s), "/data/localcv.db")
    }

    func testMatchingDataNeverOverwritesAnUnreadableConfig() throws {
        let s = make()
        let bytes = Data([0x61, 0x3A, 0x20, 0xFF, 0xFE, 0x0A]) // not UTF-8
        try bytes.write(to: config)
        XCTAssertThrowsError(try s.setMatchingData(URL(fileURLWithPath: "/data/localcv.db")))
        XCTAssertEqual(try Data(contentsOf: config), bytes)
    }

    func testMatchingDataPanel() throws {
        let s = make()
        try s.addFolder(try folder("comics"))
        s.boot()
        let pid = try XCTUnwrap(s.helperPID)
        try ServerChannel.useMatchingData(nil, supervisor: s) // cancelled
        XCTAssertEqual(s.helperPID, pid, "cancel must not restart the server")
        XCTAssertNil(matching(s))

        let wrong = tmp.appendingPathComponent("notes.txt")
        try "hello".write(to: wrong, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try ServerChannel.useMatchingData(wrong, supervisor: s))
        XCTAssertEqual(s.helperPID, pid)
        XCTAssertNil(matching(s))

        let db = tmp.appendingPathComponent("localcv.db")
        try Data("SQLite format 3\0rest".utf8).write(to: db)
        try ServerChannel.useMatchingData(db, supervisor: s)
        XCTAssertEqual(matching(s), db.path)
        XCTAssertNotEqual(s.helperPID, pid, "the server reads the path at start")
    }

    // MARK: diagnostics

    func testDiagnosticsHoldsNoSecrets() throws {
        let account = Keychain.comicVineAccount
        XCTAssertTrue(Keychain.setPassword("p&w secret", service: service))
        XCTAssertTrue(Keychain.setPassword("cv-key-123", service: service, account: account))
        defer { Keychain.setPassword(nil, service: service, account: account) }
        let s = make()
        try "metron_pass: metron-pw\napi_key: \"app-key\"\npush:\n  register_secret: nested-secret\n".write(to: config, atomically: true, encoding: .utf8)
        var log = (1...300).map { "line \($0)." }
        log += ["pw p&w secret", "GET /x?apiKey=p%26w%20secret", "url api_key=cv-key-123", "metron-pw app-key nested-secret",
                "arcsync: http://ryan:myl@r-pw@nas:8090/api refused",
                "GET /y?token=unknown-token&a=1"]
        try log.joined(separator: "\n").write(to: s.logURL, atomically: true, encoding: .utf8)
        try s.addFolder(try folder("comics"))

        let d = s.diagnostics()
        for secret in ["p&w secret", "p%26w%20secret", "cv-key-123", "metron-pw", "app-key", "unknown-token",
                       "nested-secret", "ryan:", "r-pw"] {
            XCTAssertFalse(d.contains(secret), secret)
        }
        XCTAssertTrue(d.contains("http://•••@nas:8090/api refused"))
        XCTAssertTrue(d.contains("State: stopped"))
        XCTAssertTrue(d.contains("Port: \(s.status()["port"] as? Int ?? 0)"))
        XCTAssertTrue(d.contains("comics (online"))
        XCTAssertTrue(d.contains("line 300."))
        XCTAssertFalse(d.contains("line 100."), "only the last 200 lines")
    }

    // MARK: menu bar

    func testMenuBarWarnsOnlyWhenComicsCantBeServed() {
        for p in ["offline", "port", "crash", "other"] { XCTAssertTrue(StatusMenu.warns(p), p) }
        XCTAssertFalse(StatusMenu.warns(nil))
    }

    func testMenuBarDimsOnlyWhenStoppedWithoutAProblem() {
        XCTAssertTrue(StatusMenu.dims(.stopped, problem: nil))
        XCTAssertFalse(StatusMenu.dims(.stopped, problem: "port"))
        XCTAssertFalse(StatusMenu.dims(.running, problem: nil))
    }

    func testMenuBarLabelNamesTheProblem() {
        XCTAssertEqual(StatusMenu.accessibilityLabel(nil), "LCS: Local Comic Server")
        XCTAssertEqual(StatusMenu.accessibilityLabel("offline"), "LCS: a comics folder is offline")
        XCTAssertEqual(StatusMenu.accessibilityLabel("port"), "LCS: the port is in use by another app")
        XCTAssertEqual(StatusMenu.accessibilityLabel("crash"), "LCS: the server stopped unexpectedly")
        XCTAssertEqual(StatusMenu.accessibilityLabel("other"), "LCS: the server can't start")
    }

    func testMenuBarWarningSitsBesideTheMark() throws {
        let plain = try XCTUnwrap(StatusMenu.icon(warning: false))
        let warning = try XCTUnwrap(StatusMenu.icon(warning: true))
        XCTAssertTrue(plain.isTemplate && warning.isTemplate)
        XCTAssertGreaterThan(warning.size.width, plain.size.width)
        XCTAssertEqual(warning.size.height, plain.size.height)
        add(XCTAttachment(image: warning))
    }

    func testQRCodeIsPNG() throws {
        let png = try XCTUnwrap(ServerChannel.qrPNG("http://192.168.1.20:18081"))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    /// A listening socket on 127.0.0.1:port, like another app holding it.
    private func listen(_ port: Int) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard ok == 0, Darwin.listen(fd, 1) == 0 else { close(fd); throw POSIXError(.EADDRINUSE) }
        return fd
    }
}
