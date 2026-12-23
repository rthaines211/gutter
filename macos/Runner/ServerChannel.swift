import AppKit
import CoreImage
import FlutterMacOS

/// The `app.spinrack/server` channel: Dart calls into `ServerSupervisor`,
/// and every supervisor change is pushed back as `status`.
@MainActor
final class ServerChannel {
    private let channel: FlutterMethodChannel
    private let supervisor: ServerSupervisor

    init(messenger: FlutterBinaryMessenger, supervisor: ServerSupervisor) {
        channel = FlutterMethodChannel(name: "app.spinrack/server", binaryMessenger: messenger)
        self.supervisor = supervisor
        supervisor.observe { [weak self] in
            guard let self else { return }
            self.channel.invokeMethod("status", arguments: self.supervisor.status())
        }
        channel.setMethodCallHandler { [weak self] call, result in
            // Flutter delivers platform-channel calls on the main thread.
            MainActor.assumeIsolated { self?.handle(call, result) }
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "status": result(supervisor.status())
        case "start": supervisor.boot(); result(nil)
        case "stop": supervisor.stop(); result(nil)
        case "restart", "retry": supervisor.restart(); result(nil)
        case "addFolder": pickFolders(result)
        case "removeFolder":
            if let path = args["path"] as? String { supervisor.removeFolder(path: path) }
            result(nil)
        case "setPort":
            if let port = args["port"] as? Int { supervisor.setPort(port) }
            result(nil)
        case "setPassword":
            if let pw = args["password"] as? String { supervisor.setPassword(pw) }
            result(nil)
        case "setLaunchAtLogin":
            do {
                try supervisor.setLaunchAtLogin(args["on"] as? Bool ?? false)
                result(nil)
            } catch {
                result(FlutterError(code: "setLaunchAtLogin", message: error.localizedDescription, details: nil))
            }
        case "chooseMatchingData": pickMatchingData(result)
        case "clearMatchingData":
            do { try supervisor.setMatchingData(nil); result(nil) } catch { result(Self.matchingError(error)) }
        case "copyDiagnostics":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(supervisor.diagnostics(), forType: .string)
            result(nil)
        case "showLogs": NSWorkspace.shared.open(supervisor.logURL); result(nil)
        case "qrCode":
            guard let png = Self.qrPNG(args["text"] as? String ?? "") else {
                return result(FlutterError(code: "qrCode", message: "Could not make a QR code", details: nil))
            }
            result(FlutterStandardTypedData(bytes: png))
        case "revealInFinder":
            if let path = args["path"] as? String { Self.reveal(path) }
            result(nil)
        case "setComicVineKey":
            // A FlutterError makes first run show "Couldn't save the key".
            result(supervisor.setComicVineKey(args["key"] as? String ?? "")
                ? nil
                : FlutterError(code: "keychain", message: "could not save the ComicVine key", details: nil))
        case "hasComicVineKey": result(supervisor.hasComicVineKey())
        case "readingServer": result(ReadingServer.standard.status())
        case "setReadingServer":
            let ok = ReadingServer.standard.save(url: args["url"] as? String ?? "",
                                                 password: args["password"] as? String ?? "",
                                                 issuesRead: args["issuesRead"] as? Int ?? 0)
            result(ok ? nil : FlutterError(code: "keychain", message: "could not save the reading server", details: nil))
        case "removeReadingServer":
            result(ReadingServer.standard.remove()
                ? nil
                : FlutterError(code: "keychain", message: "could not remove the reading server", details: nil))
        case "setQueuesAllowed":
            result(ReadingServer.standard.setQueuesAllowed(args["on"] as? Bool ?? false)
                ? nil
                : FlutterError(code: "switch", message: "could not change the queues switch", details: nil))
        case "setMatchesAllowed":
            result(ReadingServer.standard.setMatchesAllowed(args["on"] as? Bool ?? false)
                ? nil
                : FlutterError(code: "switch", message: "could not change the matches switch", details: nil))
        case "connectClaude": connectClaude(result)
        case "checkForUpdates": Updater.shared.check(); result(nil)
        case "closeWindow": NSApp.mainWindow?.performClose(nil); result(nil)
        case "openUrl":
            if let s = args["url"] as? String, let u = URL(string: s), u.scheme == "https" {
                NSWorkspace.shared.open(u)
            }
            result(nil)
        default: result(FlutterMethodNotImplemented)
        }
    }

    /// Writes the extension file and has Claude open it (its install window). The answer
    /// comes from the open's completion. A FlutterError carries the reason.
    private func connectClaude(_ result: @escaping FlutterResult) {
        func fail(_ code: String, _ message: String) { result(FlutterError(code: code, message: message, details: nil)) }
        guard ClaudeExtension.claudeApp != nil else { return fail("noClaude", "Claude isn't installed.") }
        let app = Bundle.main.bundleURL
        guard !ClaudeExtension.mustMove(app) else { return fail("moveLCS", "Move LCS to your Applications folder first.") }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        do {
            let file = try ClaudeExtension.write(app: app, version: version, to: ReadingServer.standard.dir)
            try ClaudeExtension.open(file) { error in
                if let error { fail("extension", error.localizedDescription) } else { result(nil) }
            }
        } catch ClaudeExtension.Failure.noClaude {
            fail("noClaude", "Claude isn't installed.")
        } catch {
            fail("extension", "Couldn't make the Claude extension file.")
        }
    }

    /// Error correction M, scaled ×10 with nearest sampling so the modules stay sharp.
    static func qrPNG(_ text: String) -> Data? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let img = f.outputImage?.samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        return NSBitmapImageRep(ciImage: img).representation(using: .png, properties: [:])
    }

    /// Selects the file in Finder, or opens its folder when the file is gone.
    static func reveal(_ path: String) {
        let u = URL(fileURLWithPath: path)
        let target = FileManager.default.fileExists(atPath: path) ? u : u.deletingLastPathComponent()
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    /// Directories only, several at once. Null when cancelled, else the new status.
    private func pickFolders(_ result: @escaping FlutterResult) {
        Self.chooseFolders { [weak self] urls in
            guard let self, !urls.isEmpty else { return result(nil) }
            do {
                // ponytail: each folder restarts a running helper; batch if picking many hurts.
                for url in urls { try self.supervisor.addFolder(url) }
                result(self.supervisor.status())
            } catch {
                result(FlutterError(code: "addFolder", message: error.localizedDescription, details: nil))
            }
        }
    }

    private func pickMatchingData(_ result: @escaping FlutterResult) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the matching data file (localcv.db)."
        panel.begin { [supervisor] response in
            MainActor.assumeIsolated {
                do {
                    try Self.useMatchingData(response == .OK ? panel.url : nil, supervisor: supervisor)
                    result(nil)
                } catch {
                    result(Self.matchingError(error))
                }
            }
        }
    }

    private static func matchingError(_ e: Error) -> FlutterError {
        FlutterError(code: "matchingData", message: e.localizedDescription, details: nil)
    }

    struct NotADatabase: LocalizedError {
        var errorDescription: String? { "That file isn't a matching data file." }
    }

    /// nil = cancelled: nothing changes. The server only logs a file it can't use and
    /// leaves matching off, so anything that isn't a database is refused here.
    static func useMatchingData(_ url: URL?, supervisor: ServerSupervisor) throws {
        guard let url else { return }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.read(upToCount: 16) == Data("SQLite format 3\0".utf8) else { throw NotADatabase() }
        try supervisor.setMatchingData(url)
    }

    /// The folder panel, shared with the menu bar item. `done` gets [] when cancelled.
    static func chooseFolders(_ done: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose the folders your comics are in."
        panel.begin { response in
            MainActor.assumeIsolated { done(response == .OK ? panel.urls : []) }
        }
    }
}
