import XCTest
@testable import CrateDiggerApp

final class ElapsedClockTests: XCTestCase {

    func testTruncatesRatherThanRounds() {
        XCTAssertEqual(59.9.asElapsedClock, "0:59")
        XCTAssertEqual(3599.9.asElapsedClock, "59:59")
    }

    func testShowsHoursPastTheHour() {
        XCTAssertEqual(4500.0.asElapsedClock, "1:15:00")
    }

    func testNegativeAndNotANumberReadAsZero() {
        XCTAssertEqual((-3.0).asElapsedClock, "0:00")
        XCTAssertEqual(Double.nan.asElapsedClock, "0:00")
    }
}
