import XCTest
@testable import SpinRack

final class ClaudeExtensionTests: XCTestCase {
    private var tmp: URL!

    override func setUp() {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ext-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    private func run(_ tool: String, _ args: [String], env: [String: String]? = nil) -> (status: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        if let env { p.environment = env }
        let o = Pipe(), e = Pipe()
        p.standardOutput = o
        p.standardError = e
        try! p.run()
        let out = o.fileHandleForReading.readDataToEndOfFile()
        let err = e.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }

    private func unzipped(_ app: URL) throws -> (file: URL, dir: URL) {
        let file = try ClaudeExtension.write(app: app, version: "1.2.3", to: tmp.appendingPathComponent("out"))
        let dir = tmp.appendingPathComponent("unzipped")
        XCTAssertEqual(run("/usr/bin/ditto", ["-x", "-k", file.path, dir.path]).status, 0)
        return (file, dir)
    }

    func testContents() throws {
        let (file, dir) = try unzipped(URL(fileURLWithPath: "/Applications/LCS.app"))
        XCTAssertEqual(file.lastPathComponent, "lcs-reading.mcpb")
        // Exactly two entries: no folder entry, no ._ or __MACOSX files.
        let names = run("/usr/bin/unzip", ["-Z1", file.path]).out.split(separator: "\n").map(String.init).sorted()
        XCTAssertEqual(names, ["manifest.json", "server/launch.sh"])
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("manifest.json"))) as! [String: Any]
        XCTAssertEqual(json["manifest_version"] as? String, "0.3")
        XCTAssertEqual(json["name"] as? String, "lcs-reading")
        XCTAssertEqual(json["display_name"] as? String, "LCS: What to read next")
        XCTAssertEqual(json["version"] as? String, "1.2.3")
        XCTAssertEqual(json["description"] as? String, "Suggests what to read next from your own comics. Read-only.")
        XCTAssertEqual((json["author"] as? [String: String])?["name"], "LCS")
        XCTAssertEqual((json["compatibility"] as? [String: [String]])?["platforms"], ["darwin"])
        let server = json["server"] as! [String: Any]
        XCTAssertEqual(server["type"] as? String, "binary")
        XCTAssertEqual(server["entry_point"] as? String, "server/launch.sh")
        let mcp = server["mcp_config"] as! [String: Any]
        XCTAssertEqual(mcp["command"] as? String, "/bin/sh")
        XCTAssertEqual(mcp["args"] as? [String], ["${__dirname}/server/launch.sh"])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("out").path)
        XCTAssertEqual(leftovers, ["lcs-reading.mcpb"])
    }

    func testReplacesAnEarlierFile() throws {
        let out = tmp.appendingPathComponent("out")
        _ = try ClaudeExtension.write(app: URL(fileURLWithPath: "/A/LCS.app"), version: "1", to: out)
        let file = try ClaudeExtension.write(app: URL(fileURLWithPath: "/B/LCS.app"), version: "2", to: out)
        XCTAssertEqual(run("/usr/bin/unzip", ["-p", file.path, "manifest.json"]).out.contains("\"2\""), true)
    }

    func testHoldsNoAddressOrPassword() throws {
        let suite = "spinrack.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("https://reading.example.test", forKey: "readingServerURL")
        let (_, dir) = try unzipped(URL(fileURLWithPath: "/Applications/LCS.app"))
        for f in ["manifest.json", "server/launch.sh"] {
            let text = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
            XCTAssertFalse(text.contains("reading.example.test"), f)
            XCTAssertFalse(text.lowercased().contains("password"), f)
        }
    }

    /// An app whose name has quotes, a $, spaces and a newline, with a stub for the LCS binary.
    func testLauncherQuotesThePath() throws {
        let app = tmp.appendingPathComponent("It's $HOME \"LCS\" `x`\n.app")
        let bin = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let record = tmp.appendingPathComponent("args.txt")
        let stub = bin.appendingPathComponent("LCS")
        try "#!/bin/sh\nprintf '%s\\n' \"$0\" \"$@\" > '\(record.path)'\n".write(to: stub, atomically: true, encoding: .utf8)
        chmod(stub.path, 0o755)
        let (_, dir) = try unzipped(app)
        let r = run("/bin/sh", [dir.appendingPathComponent("server/launch.sh").path])
        XCTAssertEqual(r.status, 0, r.err)
        XCTAssertEqual(r.out, "")
        let lines = try String(contentsOf: record, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(lines.last, "")
        XCTAssertEqual(Array(lines.dropLast()).suffix(2).last, "--claude")
        XCTAssertTrue(lines.joined(separator: "\n").hasPrefix(stub.path))
        XCTAssertEqual(lines.count, 4) // $0 holds a newline, so 2 lines + --claude + trailing
    }

    func testLauncherSaysWhenLCSMoved() throws {
        let (_, dir) = try unzipped(tmp.appendingPathComponent("gone.app"))
        let r = run("/bin/sh", [dir.appendingPathComponent("server/launch.sh").path])
        XCTAssertEqual(r.status, 1)
        XCTAssertEqual(r.err, "LCS isn't where it was. Open LCS and click Connect again.\n")
        XCTAssertEqual(r.out, "")
    }

    func testMoveProblem() {
        XCTAssertTrue(ClaudeExtension.mustMove(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/LCS.app")))
        XCTAssertFalse(ClaudeExtension.mustMove(URL(fileURLWithPath: NSHomeDirectory() + "/Applications/LCS.app")))
    }
}
