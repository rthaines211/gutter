import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var serverChannel: ServerChannel?
  private var panelBridge: PanelBridge?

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
    // Guided view: the iOS Core ML panel model, same `app.comic_reader/panels` channel.
    panelBridge = PanelBridge(messenger: flutterViewController.engine.binaryMessenger)

    // Two-finger double tap: the reader toggles fit and 100% at that point.
    let readerChannel = FlutterMethodChannel(
      name: "app.spinrack/reader", binaryMessenger: flutterViewController.engine.binaryMessenger)
    smartMagnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .smartMagnify) {
      [weak self, weak flutterViewController] event in
      if let self, event.window === self, let view = flutterViewController?.view {
        let p = view.convert(event.locationInWindow, from: nil)
        let y = view.isFlipped ? p.y : view.bounds.height - p.y
        readerChannel.invokeMethod("smartZoom", arguments: ["x": Double(p.x), "y": Double(y)])
      }
      return event
    }

    super.awakeFromNib()
  }

  private var smartMagnifyMonitor: Any?

  deinit {
    if let smartMagnifyMonitor { NSEvent.removeMonitor(smartMagnifyMonitor) }
  }

  // Not released (releasedWhenClosed="NO"), so Flutter keeps running; without
  // a window the app lives only in the menu bar, with no Dock icon.
  override func close() {
    super.close()
    if !AppDelegate.underTest { NSApp.setActivationPolicy(.accessory) }
  }
}
