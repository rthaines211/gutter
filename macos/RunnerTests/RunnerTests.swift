import Cocoa
import XCTest
@testable import SpinRack

class RunnerTests: XCTestCase {

  @MainActor func testFullScreenItemSaysWhatItDoes() {
    let item = NSMenuItem(
      title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
    let view = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
    view.submenu = NSMenu(title: "View")
    view.submenu?.addItem(item)
    let bar = NSMenu()
    bar.addItem(view)
    MainFlutterWindow.nameFullScreenItem(in: bar, fullScreen: true)
    XCTAssertEqual(item.title, "Exit Full Screen")
    MainFlutterWindow.nameFullScreenItem(in: bar, fullScreen: false)
    XCTAssertEqual(item.title, "Enter Full Screen")
    XCTAssertEqual(view.title, "View")
  }

}
