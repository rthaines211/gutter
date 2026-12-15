import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  /// Under XCTest the real app is only the test host: never touch the real
  /// server, its support dir or keychain item.
  static let underTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

  private var statusMenu: StatusMenu?

  // No super calls: FlutterAppDelegate doesn't implement these two, and
  // calling super raises an exception AppKit swallows, silently skipping the rest.
  override func applicationDidFinishLaunching(_ notification: Notification) {
    if Self.underTest { return }
    statusMenu = StatusMenu(supervisor: .shared) { [weak self] in self?.showMainWindow() }
    // Once, before the first start: folder, port and password from the old LCS app.
    LCSMigration.run(supervisor: .shared, defaults: .standard, dirs: LCSMigration.oldSupportDirs,
                     oldPassword: { Keychain.password(service: LCSMigration.oldKeychainService) },
                     confirmQuitLCS: LCSMigration.askToQuitLCS)
    // Started here, not from Dart, so the server runs before Flutter asks.
    ServerSupervisor.shared.boot()
  }

  override func applicationWillTerminate(_ notification: Notification) {
    // Quit never leaves the helper holding the port.
    if !Self.underTest { ServerSupervisor.shared.stop() }
  }

  // Closing the window keeps the server running behind the menu bar item.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // Finder or Dock reopen while the window is closed.
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag { showMainWindow() }
    return true
  }

  // Folders opened with the app (Finder "Open With", `open -a`) become comics folders.
  // Anything else still goes to Flutter's plugins.
  override func application(_ application: NSApplication, open urls: [URL]) {
    let isDir = { (u: URL) in (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    let others = urls.filter { !isDir($0) }
    if !others.isEmpty { super.application(application, open: others) }
    if Self.underTest { return }
    for url in urls where isDir(url) {
      do { try ServerSupervisor.shared.addFolder(url) } catch { NSAlert(error: error).runModal() }
    }
  }

  func showMainWindow() {
    NSApp.setActivationPolicy(.regular)
    mainFlutterWindow?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
