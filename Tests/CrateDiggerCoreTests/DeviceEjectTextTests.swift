import XCTest
@testable import CrateDiggerCore

final class DeviceEjectTextTests: XCTestCase {
    /// macOS only says "OSStatus error -47" for it.
    func testADiskInUseSaysWhatToClose() {
        let busy = NSError(domain: NSOSStatusErrorDomain, code: -47)
        XCTAssertEqual(DeviceEjectText.problem(busy),
                       "An app or a window on this Mac still uses it. Close what has its files open, then eject it again.")
    }

    func testAnyOtherProblemKeepsTheSystemsWordsAndSaysWhatToDo() {
        let other = NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "The disk is not there."])
        XCTAssertEqual(DeviceEjectText.problem(other), "The disk is not there. Wait a moment, then eject it again.")
    }
}
