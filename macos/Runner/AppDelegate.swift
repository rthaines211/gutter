import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  /// Under XCTest the real app is only the test host: never touch the real
  /// server, its support dir or keychain item.
  static let underTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

  // No super calls: FlutterAppDelegate doesn't implement these two, and
  // calling super raises an exception AppKit swallows, silently skipping the rest.
  override func applicationDidFinishLaunching(_ notification: Notification) {
    // Started here, not from Dart, so the server runs before Flutter asks.
    if !Self.underTest { ServerSupervisor.shared.boot() }
  }

  override func applicationWillTerminate(_ notification: Notification) {
    // Quit never leaves the helper holding the port.
    if !Self.underTest { ServerSupervisor.shared.stop() }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
