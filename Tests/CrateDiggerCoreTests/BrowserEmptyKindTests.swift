#if canImport(XCTest)
import XCTest
@testable import CrateDiggerCore

final class BrowserEmptyKindTests: XCTestCase {
    func testPrepCrateExplainsItself() {
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .prepCrate, disconnected: false), .prepCrate)
    }

    func testEmptyNamedCrateIsNotNoLibrary() {
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .localCrate(name: "Jazz"), disconnected: false),
                       .emptyCrate(name: "Jazz"))
    }

    func testASmartCrateMatchingNothingPointsAtItsRules() {
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .smartCrate(name: "Hi-Res"), disconnected: false),
                       .emptySmartCrate(name: "Hi-Res"))
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .smartCrate(name: "Hi-Res"), disconnected: true),
                       .disconnected)
    }

    func testAllRecordsWithNothingIsNoLibrary() {
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .localAll, disconnected: false), .noLibrary)
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .other, disconnected: false), .noLibrary)
    }

    /// A device has no folder to open, so it is never "no library loaded".
    func testADeviceWithNothingToShowSaysWhy() {
        func kind(connected: Bool, read: Bool) -> BrowserEmptyKind {
            BrowserEmptyKind.resolve(source: .device(isConnected: connected, isRead: read), disconnected: true)
        }
        XCTAssertEqual(kind(connected: false, read: false), .deviceAway)
        XCTAssertEqual(kind(connected: false, read: true), .deviceAway)
        XCTAssertEqual(kind(connected: true, read: false), .deviceNotRead)
        XCTAssertEqual(kind(connected: true, read: true), .emptyDevice)
    }

    func testDisconnectedWinsForLocalSourcesOnly() {
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .localAll, disconnected: true), .disconnected)
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .localCrate(name: "Jazz"), disconnected: true), .disconnected)
        // The Prep Crate and non-library sources keep their own message: that is
        // today's behaviour (`isLocalSource` excludes them) and it stays.
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .prepCrate, disconnected: true), .prepCrate)
        XCTAssertEqual(BrowserEmptyKind.resolve(source: .other, disconnected: true), .noLibrary)
    }
}
#endif
