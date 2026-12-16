import CoreML
import XCTest
@testable import SpinRack

final class PanelBridgeTests: XCTestCase {
  // The app's bundle holds the compiled model the panels channel loads.
  func testPanelModelIsBundledAndLoads() throws {
    let url = try XCTUnwrap(Bundle.main.url(forResource: "PanelDetector", withExtension: "mlmodelc"))
    XCTAssertNoThrow(try MLModel(contentsOf: url))
  }
}
