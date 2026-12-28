#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class PlaybackLogParserTests: XCTestCase {
    private func parse(_ text: String) -> (entries: [PlayLogEntry], malformed: Int) {
        PlaybackLogParser.entries(in: Data(text.utf8))
    }

    /// The bytes copied off a real player.
    func testTheRealLog() {
        let result = parse(FakeIPod.playbackLog)
        XCTAssertEqual(result.malformed, 0, "the boot line is a comment")
        XCTAssertEqual(result.entries.map(\.timestamp), [1_794_435_900, 1_794_436_675])
        XCTAssertEqual(result.entries.map(\.elapsedMS), [28_746, 33_158])
        XCTAssertEqual(result.entries.map(\.lengthMS), [291_757, 291_757])
        XCTAssertEqual(result.entries[0].path, "/<HDD0>/Music/Classics/Beach House/2010 Teen Dream/01 - Zebra.m4a")
        XCTAssertEqual(result.entries[0].text,
                       "1794435900:28746:291757:/<HDD0>/Music/Classics/Beach House/2010 Teen Dream/01 - Zebra.m4a")
    }

    func testOnlyTheFirstThreeColonsSeparate() {
        XCTAssertEqual(parse("1:2:3:/Music/a:b/c.mp3\n").entries.map(\.path), ["/Music/a:b/c.mp3"])
    }

    func testCRLFAndBlankLines() {
        let result = parse("1:2:3:/a.mp3\r\n\r\n\n4:5:6:/b.mp3\n")
        XCTAssertEqual(result.entries.map(\.path), ["/a.mp3", "/b.mp3"])
        XCTAssertEqual(result.malformed, 0)
    }

    func testBadLinesAreCountedAndCostNothingElse() {
        let result = parse("x:2:3:/a.mp3\n1:-2:3:/a.mp3\n1::3:/a.mp3\n1:2:3:\n1:2:3\n99999999999999999999:2:3:/a.mp3\n4:5:6:/b.mp3\n")
        XCTAssertEqual(result.entries.map(\.path), ["/b.mp3"])
        XCTAssertEqual(result.malformed, 6)
    }

    func testALineWithNoEndIsLeftForLater() {
        let result = parse("1:2:3:/a.mp3\n4:5:6:/Music/half a na")
        XCTAssertEqual(result.entries.map(\.path), ["/a.mp3"])
        XCTAssertEqual(result.malformed, 0)
    }

    func testAnEndlessLineIsMalformed() {
        let long = "1:2:3:/" + String(repeating: "a", count: PlaybackLogParser.maxLineBytes)
        XCTAssertEqual(parse(long + "\n4:5:6:/b.mp3\n").entries.map(\.path), ["/b.mp3"])
        XCTAssertEqual(parse(long + "\n").malformed, 1)
    }

    func testElapsedNeverPassesAKnownLength() {
        XCTAssertEqual(parse("1:900:600:/a.mp3\n1:900:0:/a.mp3\n").entries.map(\.elapsedMS), [600, 900])
    }

    func testRotatedLogsComeFirstByNumber() {
        let names = ["playback.log", "playback_0010.log", "playback_0002.log", "PLAYBACK_0001.LOG", "plays.dat",
                     "playback_.log", "playback_a.log", "._playback_0003.log", "playback_errors.log"]
        XCTAssertEqual(PlaybackLogParser.orderedLogNames(names),
                       ["PLAYBACK_0001.LOG", "playback_0002.log", "playback_0010.log", "playback.log"])
    }
}

final class PlaybackLogReaderTests: XCTestCase {
    private var iPod: FakeIPod!
    private var before: [String: String] = [:]
    private let folder = ".rockbox/library/user/"

    override func setUpWithError() throws { iPod = try FakeIPod() }

    override func tearDown() { iPod = nil }

    private func snapshot() throws { before = try iPod.manifest() }

    func testReadsTheWholeFamilyOldestFirstAndTouchesNothing() throws {
        try iPod.addFile(folder + "playback.log", Data("3:1:9:/c\n".utf8))
        try iPod.addFile(folder + "playback_0001.log", Data("1:1:9:/a\nnonsense\n".utf8))
        try iPod.addFile(folder + "playback_0002.log", Data("2:1:9:/b\n".utf8))
        // The same plays again, for an uploader. Never read.
        try iPod.addFile(".scrobbler.log", Data("#AUDIOSCROBBLER/1.1\nA\tB\tC\t1\t9\tL\t3\t\n".utf8))
        try snapshot()

        let log = try XCTUnwrap(PlaybackLogReader.read(volumeRoot: iPod.root))

        XCTAssertEqual(log.entries.map(\.path), ["/a", "/b", "/c"])
        XCTAssertEqual(log.malformed, 1)
        XCTAssertEqual(log.unread, [])
        iPod.assertPlayerStateUntouched(since: before)
    }

    func testAFileOverTheCapSaysSo() throws {
        try iPod.addFile(folder + "playback.log", Data("1:1:9:/a\n2:1:9:/b\n".utf8))
        let log = try XCTUnwrap(PlaybackLogReader.read(volumeRoot: iPod.root, fileCap: 12, totalCap: 100))
        XCTAssertEqual(log.entries.map(\.path), ["/a"], "a line the cap cut is not half read")
        XCTAssertEqual(log.unread, ["playback.log"])
        let exact = try XCTUnwrap(PlaybackLogReader.read(volumeRoot: iPod.root, fileCap: 18, totalCap: 100))
        XCTAssertEqual(exact.unread, [])
        XCTAssertEqual(exact.entries.count, 2)
    }

    func testTheTotalCapKeepsTheNewest() throws {
        try iPod.addFile(folder + "playback.log", Data("2:1:9:/b\n".utf8))
        try iPod.addFile(folder + "playback_0001.log", Data("1:1:9:/a\n".utf8))
        let log = try XCTUnwrap(PlaybackLogReader.read(volumeRoot: iPod.root, fileCap: 100, totalCap: 9))
        XCTAssertEqual(log.entries.map(\.path), ["/b"])
        XCTAssertEqual(log.unread, ["playback_0001.log"])
    }

    func testAnythingButAPlainFileIsNotRead() throws {
        let elsewhere = try iPod.addFile("Music/other.txt", Data("1:1:9:/a\n".utf8))
        let live = iPod.root.appendingPathComponent(folder + "playback.log")
        try FileManager.default.removeItem(at: live)
        try FileManager.default.createSymbolicLink(at: live, withDestinationURL: elsewhere)
        let log = try XCTUnwrap(PlaybackLogReader.read(volumeRoot: iPod.root))
        XCTAssertEqual(log.entries, [])
        XCTAssertEqual(log.unread, ["playback.log"])
    }

    func testNoLogIsNil() throws {
        XCTAssertNil(PlaybackLogReader.read(volumeRoot: try FakeIPod(flavour: .stockRockbox).root))
        XCTAssertNil(PlaybackLogReader.read(volumeRoot: try FakeIPod(flavour: .noRockbox).root))
    }
}

final class PlayerClockTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)   // 2026-12-23
    private let newYork = TimeZone(identifier: "America/New_York")!

    private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func epoch(_ wall: String) -> Int { Int(utc(wall + "Z").timeIntervalSince1970) }

    func testTheWallClockIsReadInTheMacsZone() {
        // The real entry: 22:25 on the player's screen, 11 November.
        XCTAssertEqual(PlayerClock.date(localEpoch: 1_794_435_900, timeZone: newYork, now: now),
                       utc("2026-11-12T03:25:00Z"))
    }

    func testEachDayKeepsItsOwnOffset() {
        XCTAssertEqual(PlayerClock.date(localEpoch: epoch("2026-07-01T12:00:00"), timeZone: newYork, now: now),
                       utc("2026-07-01T16:00:00Z"), "summer time, though it is winter now")
    }

    func testTheHoursTheClocksChange() throws {
        // 01:30 happens twice on 1 November; 02:30 never on 8 March.
        let twice = try XCTUnwrap(PlayerClock.date(localEpoch: epoch("2026-11-01T01:30:00"), timeZone: newYork, now: now))
        XCTAssertTrue([utc("2026-11-01T05:30:00Z"), utc("2026-11-01T06:30:00Z")].contains(twice))
        let never = try XCTUnwrap(PlayerClock.date(localEpoch: epoch("2026-03-08T02:30:00"), timeZone: newYork, now: now))
        XCTAssertEqual(never.timeIntervalSince(utc("2026-03-08T07:00:00Z")), 0, accuracy: 3600)
    }

    func testAClockThatWasNeverSetHasNoDate() {
        for wall in ["2000-01-01T00:10:00", "2006-12-31T23:59:59"] {
            XCTAssertNil(PlayerClock.date(localEpoch: epoch(wall), timeZone: newYork, now: now), wall)
        }
        XCTAssertNotNil(PlayerClock.date(localEpoch: epoch("2007-01-01T00:00:00"), timeZone: newYork, now: now))
        XCTAssertNil(PlayerClock.date(localEpoch: 0, timeZone: newYork, now: now))
        XCTAssertNil(PlayerClock.date(localEpoch: Int.max, timeZone: newYork, now: now))
    }

    func testADayAheadIsATimeZoneAndMoreIsNot() {
        let local = Int(now.timeIntervalSince1970) + newYork.secondsFromGMT(for: now)
        XCTAssertNotNil(PlayerClock.date(localEpoch: local + 35 * 3600, timeZone: newYork, now: now))
        XCTAssertNil(PlayerClock.date(localEpoch: local + 37 * 3600, timeZone: newYork, now: now))
    }
}
#endif
