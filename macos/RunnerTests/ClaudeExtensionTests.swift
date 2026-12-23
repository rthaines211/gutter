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
        // The two files and the folder between them; no ._ or __MACOSX entries.
        let names = run("/usr/bin/unzip", ["-Z1", file.path]).out.split(separator: "\n").map(String.init).sorted()
        XCTAssertEqual(names, ["manifest.json", "server/", "server/launch.sh"])
        let listing = run("/usr/bin/unzip", ["-Z", file.path]).out.split(separator: "\n")
        XCTAssertTrue(listing.contains { $0.hasPrefix("-rwxr-xr-x") && $0.hasSuffix("server/launch.sh") }, "launch.sh keeps 755")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: dir.appendingPathComponent("server/launch.sh").path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("out").path)
        XCTAssertEqual(leftovers, ["lcs-reading.mcpb"])
    }

    func testReplacesAnEarlierFile() throws {
        let out = tmp.appendingPathComponent("out")
        _ = try ClaudeExtension.write(app: URL(fileURLWithPath: "/A/LCS.app"), version: "1", to: out)
        let file = try ClaudeExtension.write(app: URL(fileURLWithPath: "/B/LCS.app"), version: "2", to: out)
        XCTAssertEqual(run("/usr/bin/unzip", ["-p", file.path, "manifest.json"]).out.contains("\"2\""), true)
    }

    /// Whole contents pinned: anything added to either file (an address, a password) fails.
    func testHoldsOnlyThePathAndVersion() throws {
        let (_, dir) = try unzipped(URL(fileURLWithPath: "/Applications/It's LCS.app"))
        let script = try String(contentsOf: dir.appendingPathComponent("server/launch.sh"), encoding: .utf8)
        XCTAssertEqual(script, """
        #!/bin/sh
        APP='/Applications/It'\\''s LCS.app'
        if [ ! -x "$APP/Contents/MacOS/LCS" ]; then
          echo "LCS isn't where it was. Open LCS and click Connect again." >&2
          exit 1
        fi
        exec "$APP/Contents/MacOS/LCS" --claude

        """)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("manifest.json")))
        let expected: [String: Any] = [
            "manifest_version": "0.3",
            "name": "lcs-reading",
            "display_name": "LCS: What to read next",
            "version": "1.2.3",
            "description": "Suggests what to read next from your own comics. Can add series to your queues and save matches if you allow it in LCS.",
            "author": ["name": "LCS"],
            "server": [
                "type": "binary",
                "entry_point": "server/launch.sh",
                "mcp_config": ["command": "/bin/sh", "args": ["${__dirname}/server/launch.sh"]],
            ] as [String: Any],
            "compatibility": ["platforms": ["darwin"]],
        ]
        XCTAssertEqual(json as? NSDictionary, expected as NSDictionary)
    }

    func testReadOnlyFolderThrowsAndLeavesNothing() throws {
        let out = tmp.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        chmod(out.path, 0o555)
        defer { chmod(out.path, 0o755) }
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("lcs-ext-") })
        XCTAssertThrowsError(try ClaudeExtension.write(app: URL(fileURLWithPath: "/Applications/LCS.app"), version: "1", to: out))
        let after = Set(try FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("lcs-ext-") })
        XCTAssertEqual(after, before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])
    }

    /// With exec the stub is the same process the shell was, so Claude's signals reach LCS.
    func testLauncherExecs() throws {
        let app = tmp.appendingPathComponent("LCS.app")
        let bin = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let stub = bin.appendingPathComponent("LCS")
        try "#!/bin/sh\necho $$\n".write(to: stub, atomically: true, encoding: .utf8)
        chmod(stub.path, 0o755)
        let (_, dir) = try unzipped(app)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [dir.appendingPathComponent("server/launch.sh").path]
        let o = Pipe()
        p.standardOutput = o
        try p.run()
        let out = o.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "\(p.processIdentifier)\n")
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
