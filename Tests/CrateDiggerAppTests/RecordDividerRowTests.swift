import XCTest
@testable import CrateDiggerApp

final class RecordDividerRowTests: XCTestCase {
    private func row(_ start: Double, _ end: Double, _ title: String = "Track 01") -> RecordDividerDraftRow {
        RecordDividerDraftRow(startSeconds: start, endSeconds: end, title: title)
    }

    private func bounds(_ rows: [RecordDividerDraftRow]) -> [[Double]] {
        rows.map { [$0.startSeconds, $0.endSeconds] }
    }

    func testASharedBoundaryMovesBothRows() {
        var rows = [row(0, 200), row(200, 400)]
        rows.nudgeBoundary(at: 1, isStart: true, by: -1)
        XCTAssertEqual(bounds(rows), [[0, 199], [199, 400]])
        rows.nudgeBoundary(at: 0, isStart: false, by: 1)
        XCTAssertEqual(bounds(rows), [[0, 200], [200, 400]])
    }

    /// Saved markers leave a gap where a track was skipped.
    func testAGapKeepsTheNeighbourWhereItIs() {
        var rows = [row(0, 200), row(420, 600)]
        rows.nudgeBoundary(at: 1, isStart: true, by: -1)
        XCTAssertEqual(bounds(rows), [[0, 200], [419, 600]])
        rows.nudgeBoundary(at: 0, isStart: false, by: 1)
        XCTAssertEqual(bounds(rows), [[0, 201], [419, 600]])
    }

    func testANudgeStopsAtTheNeighbourAcrossAGap() {
        var rows = [row(0, 200), row(201, 400)]
        rows.nudgeBoundary(at: 1, isStart: true, by: -5)
        XCTAssertEqual(bounds(rows), [[0, 200], [200, 400]])

        rows = [row(0, 200), row(201, 400)]
        rows.nudgeBoundary(at: 0, isStart: false, by: 5)
        XCTAssertEqual(bounds(rows), [[0, 201], [201, 400]])
    }

    func testOnlyATitleTheUserTypedCounts() {
        XCTAssertFalse(row(0, 1, "Track 07").hasTypedTitle)
        XCTAssertFalse(row(0, 1, "Track 07 (2) (2)").hasTypedTitle)
        XCTAssertFalse(row(0, 1, "").hasTypedTitle)
        XCTAssertTrue(row(0, 1, "So What").hasTypedTitle)
        XCTAssertTrue(row(0, 1, "Track 07 reprise").hasTypedTitle)
    }
}
