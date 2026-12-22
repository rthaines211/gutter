import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var serverChannel: ServerChannel?

  override func awakeFromNib() {
    // No Dart under XCTest: its keychain reads would prompt and hang the test host.
    if AppDelegate.underTest { super.awakeFromNib(); return }
    let flutterViewController = FlutterViewController()
    // The desktop library layouts need room: 960x640 minimum.
    let minSize = NSSize(width: 960, height: 640)
    var windowFrame = self.frame
    windowFrame.size.width = max(windowFrame.width, minSize.width)
    windowFrame.size.height = max(windowFrame.height, minSize.height)
    self.contentViewController = flutterViewController
    self.contentMinSize = minSize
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
