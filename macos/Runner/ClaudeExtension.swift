import AppKit

/// The file Claude Desktop installs to run `LCS --claude`: a manifest and a launcher.
/// It holds the app's path and version only, never the reading server's address or password.
enum ClaudeExtension {
    enum Failure: Error { case noClaude, moveLCS, zip }

    static let fileName = "lcs-reading.mcpb"
    static let claudeBundleID = "com.anthropic.claudefordesktop"

    static var claudeApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) }

    /// A disk image or a translocated copy goes away; Claude would be left pointing at nothing.
    static func mustMove(_ app: URL) -> Bool {
        app.path.contains("/AppTranslocation/")
            || (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
    }

    /// Single quotes can't hold a quote, so each ' becomes '\'' ; nothing else is special inside them.
    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func launcher(app: URL) -> String {
        """
        #!/bin/sh
        APP=\(shellQuote(app.path))
        if [ ! -x "$APP/Contents/MacOS/LCS" ]; then
          echo "LCS isn't where it was. Open LCS and click Connect again." >&2
          exit 1
        fi
        exec "$APP/Contents/MacOS/LCS" --claude

        """
    }

    static func manifest(version: String) throws -> Data {
        let json: [String: Any] = [
            "manifest_version": "0.3",
            "name": "lcs-reading",
            "display_name": "LCS: What to read next",
            "version": version,
            "description": "Suggests what to read next from your own comics. Can add series to your queues and save matches if you allow it in LCS.",
            "author": ["name": "LCS"],
            "server": [
                "type": "binary",
                "entry_point": "server/launch.sh",
                "mcp_config": ["command": "/bin/sh", "args": ["${__dirname}/server/launch.sh"]],
            ] as [String: Any],
            "compatibility": ["platforms": ["darwin"]],
        ]
        return try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// Writes `dir/lcs-reading.mcpb`, replacing an earlier one. The zip is made under a
    /// temporary name and renamed into place, so a failure never leaves half a file.
    static func write(app: URL, version: String, to dir: URL) throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("lcs-ext-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: work) }
        let src = work.appendingPathComponent("src")
        try fm.createDirectory(at: src.appendingPathComponent("server"), withIntermediateDirectories: true)
        try manifest(version: version).write(to: src.appendingPathComponent("manifest.json"))
        let script = src.appendingPathComponent("server/launch.sh")
        try launcher(app: app).write(to: script, atomically: false, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(fileName + ".new")
        let final = dir.appendingPathComponent(fileName)
        unlink(tmp.path)
        defer { unlink(tmp.path) } // gone after the rename; cleans up after a failure
        // The zip holds manifest.json, the server/ folder entry and server/launch.sh (mode 755),
        // the layout of the one file Claude is known to install. --norsrc: no ._ files.
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--norsrc", src.path, tmp.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Failure.zip }
        guard rename(tmp.path, final.path) == 0 else { throw Failure.zip }
        return final
    }

    /// Asks Claude to open the file, which shows its install window. The answer arrives
    /// later, on the main thread. Throws `noClaude` when Claude isn't installed.
    static func open(_ file: URL, completion: @escaping (Error?) -> Void) throws {
        guard let claude = claudeApp else { throw Failure.noClaude }
        NSWorkspace.shared.open([file], withApplicationAt: claude, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            DispatchQueue.main.async { completion(error) }
        }
    }
}
