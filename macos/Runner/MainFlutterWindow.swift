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

    // The page's colours continue into the title bar (Dart's `MacTitleBar`).
    // The content still starts below it, so the bar drags as usual.
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    titlebarSeparatorStyle = .none
    let windowChannel = FlutterMethodChannel(
      name: "app.spinrack/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "titleBar", let args = call.arguments as? [String: Any] else {
        return result(FlutterMethodNotImplemented)
      }
      self?.paintTitleBar(args)
      result(nil)
    }
    self.windowChannel = windowChannel

    NotificationCenter.default.addObserver(
      self, selector: #selector(menuBarOpened), name: NSMenu.didBeginTrackingNotification,
      object: nil)

    super.awakeFromNib()
  }

  private var windowChannel: FlutterMethodChannel?

  /// Flutter's menus don't validate their items, so AppKit never renames
  /// "Enter Full Screen". Done as the menu bar opens, since Dart rebuilds it.
  @objc private func menuBarOpened(_ note: Notification) {
    Self.nameFullScreenItem(in: NSApp.mainMenu, fullScreen: styleMask.contains(.fullScreen))
  }

  static func nameFullScreenItem(in menu: NSMenu?, fullScreen: Bool) {
    for item in menu?.items ?? [] {
      if item.action == #selector(NSWindow.toggleFullScreen(_:)) {
        item.title = fullScreen ? "Exit Full Screen" : "Enter Full Screen"
      }
      nameFullScreenItem(in: item.submenu, fullScreen: fullScreen)
    }
  }

  /// `split` points of `left` at the leading edge, `right` after it. A
  /// transparent title bar shows the window's background.
  private func paintTitleBar(_ args: [String: Any]) {
    func color(_ key: String) -> NSColor {
      let argb = (args[key] as? NSNumber)?.uint32Value ?? 0xFF00_0000
      return NSColor(
        srgbRed: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
        blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
    }
    let split = (args["split"] as? NSNumber)?.doubleValue ?? 0
    let left = color("left")
    let right = color("right")
    // The bar's own controls follow the page, not the system setting.
    appearance = NSAppearance(named: args["dark"] as? Bool == true ? .darkAqua : .aqua)
    guard split > 0 else {
      backgroundColor = right
      return
    }
    // A pattern starts at the window's left edge. This one is wider than any
    // window, so it never repeats.
    let pattern = NSImage(size: NSSize(width: 16384, height: 8), flipped: false) { rect in
      right.setFill()
      rect.fill()
      left.setFill()
      NSRect(x: 0, y: 0, width: split, height: rect.height).fill()
      return true
    }
    backgroundColor = NSColor(patternImage: pattern)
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
