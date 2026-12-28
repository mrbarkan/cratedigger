import XCTest
@testable import CrateDiggerCore

final class FirstAnswerTests: XCTestCase {
    func testWhatAnswersInTimeIsTaken() async {
        let found = await answer(within: 5, or: "nothing") { "an iPod" }
        XCTAssertEqual(found, "an iPod")
    }

    func testWhatHangsIsNotWaitedFor() async {
        let hang = DispatchSemaphore(value: 0)
        let found = await answer(within: 0.05, or: "nothing") {
            hang.wait()
            return "too late"
        }
        XCTAssertEqual(found, "nothing")
        hang.signal()   // the late answer goes nowhere
    }
}
