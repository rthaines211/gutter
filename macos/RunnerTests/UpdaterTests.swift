import XCTest
@testable import SpinRack

final class UpdaterTests: XCTestCase {
    func testPublicKey() {
        XCTAssertTrue(Updater.isPublicKey(Data(repeating: 7, count: 32).base64EncodedString()))
        XCTAssertFalse(Updater.isPublicKey(Data(repeating: 7, count: 64).base64EncodedString()))
        XCTAssertFalse(Updater.isPublicKey(""))
        XCTAssertFalse(Updater.isPublicKey("not a key"))
        XCTAssertFalse(Updater.isPublicKey(nil))
    }

    func testMenuTitle() {
        XCTAssertEqual(Updater.menuTitle(available: nil), "Check for Updates…")
        XCTAssertEqual(Updater.menuTitle(available: "1.2.0"), "Update to LCS 1.2.0…")
    }

    /// Installed copies only ever ask this address, and only take signed answers.
    func testFeed() {
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertEqual(info["SUFeedURL"] as? String,
                       "https://github.com/rthaines211/spinrack/releases/latest/download/appcast.xml")
        XCTAssertEqual(info["SURequireSignedFeed"] as? Bool, true)
        XCTAssertEqual(info["SUVerifyUpdateBeforeExtraction"] as? Bool, true)
    }
}
