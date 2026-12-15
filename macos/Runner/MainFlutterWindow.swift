import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var serverChannel: ServerChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    if !AppDelegate.underTest {
      serverChannel = ServerChannel(messenger: flutterViewController.engine.binaryMessenger, supervisor: .shared)
    }

    super.awakeFromNib()
  }
}
