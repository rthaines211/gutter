import XCTest
@testable import SpinRack

/// Temp dirs and an injected old password only: never the real LCS install or keychain item.
@MainActor
final class LCSMigrationTests: XCTestCase {
    private var tmp: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private var service: String!

    override func setUp() async throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lcs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        suite = "spinrack.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        service = "com.ryanhaines.spinrack.server.tests.\(UUID().uuidString)"
    }

    override func tearDown() async throws {
        Keychain.setPassword(nil, service: service)
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func dir(_ name: String) throws -> URL {
        let u = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func make() -> ServerSupervisor {
        ServerSupervisor(support: tmp.appendingPathComponent("support"), defaults: defaults,
                         helperURL: nil, keychainService: service)
    }

    /// An old install: a plain bookmark of `comics` and a config with port 9191.
    private func oldInstall() throws -> (old: URL, comics: URL) {
        let old = try dir("old"), comics = try dir("comics")
        try comics.bookmarkData().write(to: old.appendingPathComponent("folder.bookmark"))
        try "db_path: x\nport: 9191\n".write(to: old.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        return (old, comics)
    }

    private func folders(_ s: ServerSupervisor) -> [String] {
        (s.status()["folders"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
            .map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    }

    func testPortFromConfig() {
        XCTAssertEqual(LCSMigration.port(fromConfig: "db_path: x\nport: 9191\n"), 9191)
        XCTAssertNil(LCSMigration.port(fromConfig: "db_path: x\n"))
    }

    func testFindsOldInstall() throws {
        let a = try dir("a"), b = try dir("b")
        try "port: 1\n".write(to: b.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        XCTAssertEqual(LCSMigration.findOldInstall(in: [a, b]), b)
        XCTAssertNil(LCSMigration.findOldInstall(in: [a]))
    }

    func testImportsFolderPortPassword() throws {
        let (old, comics) = try oldInstall()
        let s = make()
        LCSMigration.run(supervisor: s, defaults: defaults, dirs: [old], oldPassword: { "pw" }, confirmQuitLCS: { true })
        XCTAssertEqual(folders(s), [comics.resolvingSymlinksInPath().path])
        XCTAssertEqual(s.status()["port"] as? Int, 9191)
        XCTAssertEqual(s.status()["password"] as? String, "pw")
        XCTAssertTrue(defaults.bool(forKey: LCSMigration.flagKey))
    }

    func testRunsOnce() throws {
        let (old, _) = try oldInstall()
        defaults.set(true, forKey: LCSMigration.flagKey)
        let s = make()
        LCSMigration.run(supervisor: s, defaults: defaults, dirs: [old], oldPassword: { "pw" }, confirmQuitLCS: { true })
        XCTAssertTrue(folders(s).isEmpty)
        XCTAssertNil(defaults.object(forKey: "port"))
        XCTAssertEqual(s.status()["password"] as? String, "")
    }

    func testSkipsWhenFoldersExist() throws {
        let (old, _) = try oldInstall()
        let mine = try dir("mine")
        let s = make()
        try s.addFolder(mine)
        LCSMigration.run(supervisor: s, defaults: defaults, dirs: [old], oldPassword: { "pw" }, confirmQuitLCS: { true })
        XCTAssertEqual(folders(s), [mine.resolvingSymlinksInPath().path])
        XCTAssertNil(defaults.object(forKey: "port"))
        XCTAssertEqual(s.status()["password"] as? String, "")
        XCTAssertTrue(defaults.bool(forKey: LCSMigration.flagKey))
    }

    func testNotNowAsksAgainNextLaunch() throws {
        let (old, _) = try oldInstall()
        let s = make()
        LCSMigration.run(supervisor: s, defaults: defaults, dirs: [old], oldPassword: { "pw" }, confirmQuitLCS: { false })
        XCTAssertTrue(folders(s).isEmpty)
        XCTAssertFalse(defaults.bool(forKey: LCSMigration.flagKey))
    }

    func testNoOldInstallSetsFlag() throws {
        let s = make()
        LCSMigration.run(supervisor: s, defaults: defaults, dirs: [try dir("empty")], oldPassword: { "pw" }, confirmQuitLCS: { true })
        XCTAssertTrue(defaults.bool(forKey: LCSMigration.flagKey))
        XCTAssertEqual(s.status()["password"] as? String, "")
    }

    func testOfflineFolderRetriedOnLaterLaunch() throws {
        let (old, comics) = try oldInstall()
        try FileManager.default.removeItem(at: comics) // like an unmounted share: path known, won't resolve
        let s = make()
        LCSMigration.run(supervisor: s, defaults: defaults, dirs: [old], oldPassword: { "pw" }, confirmQuitLCS: { true })
        XCTAssertTrue(folders(s).isEmpty)
        XCTAssertEqual(s.status()["port"] as? Int, 9191)
        XCTAssertEqual(s.status()["password"] as? String, "pw")
        XCTAssertTrue(defaults.bool(forKey: LCSMigration.flagKey))
        XCTAssertTrue(defaults.bool(forKey: LCSMigration.pendingKey))

        // Next launch, the share is back; port and password are not re-imported.
        try FileManager.default.createDirectory(at: comics, withIntermediateDirectories: true)
        s.setPort(9300)
        LCSMigration.run(supervisor: s, defaults: defaults, dirs: [old], oldPassword: { "other" },
                         confirmQuitLCS: { XCTFail("no prompt on retry"); return false })
        XCTAssertEqual(folders(s), [comics.resolvingSymlinksInPath().path])
        XCTAssertEqual(s.status()["port"] as? Int, 9300)
        XCTAssertEqual(s.status()["password"] as? String, "pw")
        XCTAssertFalse(defaults.bool(forKey: LCSMigration.pendingKey))
    }

    func testUnresolvableBookmarkImportsPortAndPassword() throws {
        let old = try dir("old")
        try Data("not a bookmark".utf8).write(to: old.appendingPathComponent("folder.bookmark"))
        try "port: 9191\n".write(to: old.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        let s = make()
        LCSMigration.run(supervisor: s, defaults: defaults, dirs: [old], oldPassword: { "pw" }, confirmQuitLCS: { true })
        XCTAssertTrue(folders(s).isEmpty)
        XCTAssertEqual(s.status()["port"] as? Int, 9191)
        XCTAssertEqual(s.status()["password"] as? String, "pw")
        XCTAssertTrue(defaults.bool(forKey: LCSMigration.flagKey))
        XCTAssertFalse(defaults.bool(forKey: LCSMigration.pendingKey), "no path: nothing to retry")
    }
}
