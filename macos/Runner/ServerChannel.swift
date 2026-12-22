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
        case "closeWindow": NSApp.mainWindow?.performClose(nil); result(nil)
        case "openUrl":
            if let s = args["url"] as? String, let u = URL(string: s), u.scheme == "https" {
                NSWorkspace.shared.open(u)
            }
            result(nil)
        default: result(FlutterMethodNotImplemented)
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
