import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var serverChannel: ServerChannel?

  override func awakeFromNib() {
    // No Dart under XCTest: its keychain reads would prompt and hang the test host.
    if AppDelegate.underTest { super.awakeFromNib(); return }
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    serverChannel = ServerChannel(messenger: flutterViewController.engine.binaryMessenger, supervisor: .shared)

    super.awakeFromNib()
  }

  // Not released (releasedWhenClosed="NO"), so Flutter keeps running; without
  // a window the app lives only in the menu bar, with no Dock icon.
  override func close() {
    super.close()
    if !AppDelegate.underTest { NSApp.setActivationPolicy(.accessory) }
  }
}
