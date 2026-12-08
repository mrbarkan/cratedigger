#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// The sidebar's merged crate list, the count wording, and the batch the app
/// runs off the main actor.
final class SmartCrateSidebarTests: XCTestCase {

    // MARK: - Order

    func testAlphabeticalCratesAndSmartCratesMergeAlphabetically() {
        let entries = SmartCrateSidebar.entries(crates: ["Jazz", "Personal Crate", "Vinyl"],
                                                smartCrates: ["unplayed", "Hi-Res", "Zebra"])
        XCTAssertEqual(entries, [.smart("Hi-Res"), .crate("Jazz"), .crate("Personal Crate"),
                                 .smart("unplayed"), .crate("Vinyl"), .smart("Zebra")])
    }

    /// A dragged crate order is the owner's and stays; smart crates slot in
    /// before the first crate that sorts after them.
    func testADraggedCrateOrderIsKept() {
        let entries = SmartCrateSidebar.entries(crates: ["Vinyl", "Jazz"], smartCrates: ["Hi-Res", "Unplayed"])
        XCTAssertEqual(entries.filter { !$0.isSmart }, [.crate("Vinyl"), .crate("Jazz")])
        XCTAssertEqual(entries, [.smart("Hi-Res"), .smart("Unplayed"), .crate("Vinyl"), .crate("Jazz")])
    }

    func testEitherListMayBeEmpty() {
        XCTAssertEqual(SmartCrateSidebar.entries(crates: [], smartCrates: ["b", "A"]), [.smart("A"), .smart("b")])
        XCTAssertEqual(SmartCrateSidebar.entries(crates: ["B", "A"], smartCrates: []), [.crate("B"), .crate("A")])
        XCTAssertEqual(SmartCrateSidebar.entries(crates: [], smartCrates: []), [])
    }

    func testEntriesOfTheTwoKindsNeverShareAnID() {
        XCTAssertNotEqual(SidebarCrateEntry.crate("Jazz").id, SidebarCrateEntry.smart("Jazz").id)
        XCTAssertEqual(SidebarCrateEntry.smart("Jazz").name, "Jazz")
    }

    // MARK: - Words

    func testReadoutCountsTracksAndAlbumsForAnAlbumCrate() {
        XCTAssertEqual(SmartCrateSidebar.readout(SmartCrateSummary(tracks: 412, albums: 38), scope: .tracks), "412 tracks")
        XCTAssertEqual(SmartCrateSidebar.readout(SmartCrateSummary(tracks: 412, albums: 38), scope: .albums),
                       "38 albums · 412 tracks")
        XCTAssertEqual(SmartCrateSidebar.readout(SmartCrateSummary(tracks: 1, albums: 1), scope: .albums),
                       "1 album · 1 track")
        XCTAssertEqual(SmartCrateSidebar.readout(SmartCrateSummary(tracks: 14_200, albums: nil), scope: .tracks),
                       "14,200 tracks")
        XCTAssertEqual(SmartCrateSidebar.readout(SmartCrateSummary(tracks: 0, albums: 0), scope: .albums),
                       "0 albums · 0 tracks")
    }

    func testEditorReadoutExplainsAnUnfinishedCrate() {
        let summary = SmartCrateSummary(tracks: 3, albums: 1)
        XCTAssertEqual(SmartCrateSidebar.editorReadout(for: SmartCrate(name: "A"), summary: summary),
                       "Add a rule to start.")
        let limited = SmartCrate(name: "A", limit: SmartCrate.Limit(count: 50, by: .playCount))
        XCTAssertTrue(SmartCrateSidebar.editorReadout(for: limited, summary: summary).contains("A limit narrows"))
        let unfinished = SmartCrate(name: "A", rules: [SmartRule(.genre, .contains, .text(""))])
        XCTAssertEqual(SmartCrateSidebar.editorReadout(for: unfinished, summary: summary),
                       "Finish a rule to see what it matches.")
        let ready = SmartCrate(name: "A", rules: [SmartRule(.genre, .contains, .text("jazz"))])
        XCTAssertEqual(SmartCrateSidebar.editorReadout(for: ready, summary: nil), "Counting…")
        XCTAssertEqual(SmartCrateSidebar.editorReadout(for: ready, summary: summary), "3 tracks")
        var mixed = ready
        mixed.rules.append(SmartRule(.title, .contains, .text("")))
        XCTAssertEqual(SmartCrateSidebar.editorReadout(for: mixed, summary: summary),
                       "3 tracks · 1 unfinished rule left out")
    }

    // MARK: - Editing

    func testChangingTheFieldStartsTheRuleOver() {
        let rule = SmartRule(.bitrate, .isAtLeast, .number(320))
        XCTAssertEqual(rule.changing(field: .bitrate), rule)
        XCTAssertEqual(rule.changing(field: .genre), SmartRule(.genre, .contains, .text("")))
        XCTAssertEqual(rule.changing(field: .quality),
                       SmartRule(.quality, .equals, .text(AudioQuality.allCases[0].rawValue)))
        XCTAssertEqual(rule.changing(field: .hasArtwork), SmartRule(.hasArtwork, .isTrue))
        XCTAssertEqual(rule.changing(field: .rating), SmartRule(.rating, .equals, .number(1)))
    }

    func testChangingTheOperatorKeepsAValueOfTheSameKind() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(SmartRule(.bitrate, .isAtLeast, .number(320)).changing(op: .isAtMost),
                       SmartRule(.bitrate, .isAtMost, .number(320)))
        XCTAssertEqual(SmartRule(.genre, .contains, .text("jazz")).changing(op: .notEquals),
                       SmartRule(.genre, .notEquals, .text("jazz")))
        XCTAssertEqual(SmartRule(.genre, .contains, .text("jazz")).changing(op: .isEmpty),
                       SmartRule(.genre, .isEmpty))
        XCTAssertEqual(SmartRule(.genre, .isEmpty).changing(op: .contains), SmartRule(.genre, .contains, .text("")))
        XCTAssertEqual(SmartRule(.lastPlayed, .inLastDays, .days(7)).changing(op: .notInLastDays),
                       SmartRule(.lastPlayed, .notInLastDays, .days(7)))
        XCTAssertEqual(SmartRule(.lastPlayed, .inLastDays, .days(7)).changing(op: .isBefore, now: now),
                       SmartRule(.lastPlayed, .isBefore, .date(now)))
        XCTAssertEqual(SmartRule(.lastPlayed, .isBefore, .date(now)).changing(op: .inLastDays),
                       SmartRule(.lastPlayed, .inLastDays, .days(30)))
    }

    func testNumberTextReadsWhatAPersonTypes() {
        XCTAssertEqual(RuleNumberText.value(from: "320", field: .bitrate), 320)
        XCTAssertEqual(RuleNumberText.value(from: "4:30", field: .duration), 270)
        XCTAssertEqual(RuleNumberText.value(from: "270", field: .duration), 270)
        XCTAssertEqual(RuleNumberText.value(from: "9", field: .rating), 5, "held to five stars")
        XCTAssertEqual(RuleNumberText.value(from: "0", field: .rating), 1)
        XCTAssertNil(RuleNumberText.value(from: "", field: .bitrate))
        XCTAssertNil(RuleNumberText.value(from: "fast", field: .bitrate))
        XCTAssertNil(RuleNumberText.value(from: "-3", field: .playCount))
        XCTAssertNil(RuleNumberText.value(from: "4:xx", field: .duration))
    }

    /// Every number here is whole, so a comma or a point is a thousands
    /// separator and never a decimal point.
    func testSeparatorsAreGroupingNeverADecimalPoint() {
        XCTAssertEqual(RuleNumberText.value(from: "1,000", field: .bitrate), 1000)
        XCTAssertEqual(RuleNumberText.value(from: "1.000", field: .bitrate), 1000)
        XCTAssertEqual(RuleNumberText.value(from: "1 000", field: .playCount), 1000)
        XCTAssertEqual(RuleNumberText.value(from: "1\u{2009}000", field: .playCount), 1000, "a thin space")
        XCTAssertEqual(RuleNumberText.value(from: "1\u{202F}000", field: .playCount), 1000)
        XCTAssertEqual(RuleNumberText.value(from: "12,345,678", field: .playCount), 12_345_678)
        XCTAssertNil(RuleNumberText.value(from: "2,5", field: .bitrate), "not a whole number, and not 25")
        XCTAssertNil(RuleNumberText.value(from: "320.0", field: .bitrate))
        XCTAssertNil(RuleNumberText.value(from: "1,00", field: .bitrate))
        XCTAssertNil(RuleNumberText.value(from: ",", field: .bitrate))
        XCTAssertNil(RuleNumberText.value(from: "1,,000", field: .bitrate))
    }

    func testASampleRateUnderAThousandIsKilohertz() {
        XCTAssertEqual(RuleNumberText.value(from: "44100", field: .sampleRate), 44_100)
        XCTAssertEqual(RuleNumberText.value(from: " 44100 ", field: .sampleRate), 44_100)
        XCTAssertEqual(RuleNumberText.value(from: "44,100", field: .sampleRate), 44_100)
        XCTAssertEqual(RuleNumberText.value(from: "44.100", field: .sampleRate), 44_100)
        XCTAssertEqual(RuleNumberText.value(from: "44.1", field: .sampleRate), 44_100)
        XCTAssertEqual(RuleNumberText.value(from: "44,1", field: .sampleRate), 44_100)
        XCTAssertEqual(RuleNumberText.value(from: "96", field: .sampleRate), 96_000)
        XCTAssertEqual(RuleNumberText.value(from: "88.2", field: .sampleRate), 88_200)
        XCTAssertEqual(RuleNumberText.value(from: "192,000", field: .sampleRate), 192_000)
        XCTAssertEqual(RuleNumberText.value(from: "2,822,400", field: .sampleRate), 2_822_400)
        XCTAssertEqual(RuleNumberText.value(from: "999", field: .sampleRate), 999_000)
        XCTAssertEqual(RuleNumberText.value(from: "1000", field: .sampleRate), 1000)
        XCTAssertEqual(RuleNumberText.value(from: "0", field: .sampleRate), 0)
        XCTAssertNil(RuleNumberText.value(from: "44.1k", field: .sampleRate))
        // Only a sample rate: 96 kbps is 96.
        XCTAssertEqual(RuleNumberText.value(from: "96", field: .bitrate), 96)
    }

    func testACountIsAWholeNumberOfOneOrMore() {
        XCTAssertEqual(RuleNumberText.count(from: "50"), 50)
        XCTAssertEqual(RuleNumberText.count(from: " 1,000 "), 1000)
        XCTAssertNil(RuleNumberText.count(from: "0"))
        XCTAssertNil(RuleNumberText.count(from: "abc"))
        XCTAssertNil(RuleNumberText.count(from: ""))
        XCTAssertNil(RuleNumberText.count(from: "2.5"))
    }

    /// What the box shows once a value is stored: the number as kept, so
    /// "44.1" becomes "44100" and a rating of "0" becomes "1".
    func testNumberTextShowsWhatIsStored() {
        XCTAssertEqual(RuleNumberText.text(for: 320, field: .bitrate), "320")
        XCTAssertEqual(RuleNumberText.text(for: 44_100, field: .sampleRate), "44100")
        XCTAssertEqual(RuleNumberText.text(for: 270, field: .duration), "4:30")
        XCTAssertEqual(RuleNumberText.text(for: .nan, field: .bitrate), "")
        XCTAssertEqual(RuleNumberText.unit(for: .duration), "min:sec")
        XCTAssertEqual(RuleNumberText.unit(for: .bitrate), "kbps")
        XCTAssertNil(RuleNumberText.unit(for: .year))
        XCTAssertEqual(RuleNumberText.placeholder(for: .sampleRate), "44100 or 44.1")
        XCTAssertEqual(RuleNumberText.placeholder(for: .bitrate), "")
        for (typed, field) in [("44.1", RuleField.sampleRate), ("0", .rating), ("1,000", .playCount), ("4:30", .duration)] {
            let stored = RuleNumberText.value(from: typed, field: field)!
            let shown = RuleNumberText.text(for: stored, field: field)
            XCTAssertEqual(RuleNumberText.value(from: shown, field: field), stored, "\(typed) shows as \(shown)")
        }
    }

    /// What is saved and counted leaves the unfinished rows out, so an empty
    /// box never empties the crate and a number that is not one never reaches
    /// the file.
    func testAFinishedCrateDropsWhatCannotBeAsked() throws {
        let crate = SmartCrate(name: "A", rules: [
            SmartRule(.genre, .contains, .text("jazz")),
            SmartRule(.title, .contains, .text("  ")),
            SmartRule(.bitrate, .isAtLeast, .number(.nan)),
        ], limit: SmartCrate.Limit(count: 10, by: .genre))
        XCTAssertEqual(crate.unfinishedRuleCount, 2)
        XCTAssertEqual(crate.finished.rules, [SmartRule(.genre, .contains, .text("jazz"))])
        XCTAssertNil(crate.finished.limit, "a limit by a text field orders nothing")
        XCTAssertNoThrow(try JSONEncoder().encode(crate.finished))
        let limited = SmartCrate(name: "A", rules: crate.rules, limit: SmartCrate.Limit(count: 10, by: .playCount))
        XCTAssertEqual(limited.finished.limit, SmartCrate.Limit(count: 10, by: .playCount))
    }

    func testSaveNeedsOneValidRule() {
        XCTAssertFalse(SmartCrateSidebar.canSave(SmartCrate(name: "A")))
        XCTAssertFalse(SmartCrateSidebar.canSave(SmartCrate(name: "A", rules: [SmartRule(.genre, .contains, .text(" "))])))
        XCTAssertTrue(SmartCrateSidebar.canSave(SmartCrate(name: "A", rules: [
            SmartRule(.genre, .contains, .text("")), SmartRule(.rating, .isEmpty),
        ])))
    }

    // MARK: - Batch

    private var library: [LoadedTrack] {
        [
            SmartCrateEvaluatorTests.track(path: "/m/a/1.flac", title: "A1", album: "A", kbps: 900, artworkHash: "cover"),
            SmartCrateEvaluatorTests.track(path: "/m/a/2.flac", title: "A2", album: "A", kbps: 900),
            SmartCrateEvaluatorTests.track(path: "/m/b/1.mp3", title: "B1", album: "B", format: "MP3", kbps: 128),
        ]
    }

    func testTheBatchEvaluatesEveryCrateOverOneGrouping() {
        let tracks = library
        let crates = [
            SmartCrate(name: "Flac", rules: [SmartRule(.format, .equals, .text("FLAC"))]),
            SmartCrate(name: "Covered albums", rules: [SmartRule(.hasArtwork, .isTrue)], scope: .albums),
            SmartCrate(name: "Nothing", rules: [SmartRule(.year, .equals, .number(1066))]),
        ]
        let result = SmartCrateBatch.evaluate(crates, in: tracks, statsByPath: [:])
        XCTAssertEqual(result.memberships["Flac"]?.trackIDs, [tracks[0].track.id, tracks[1].track.id])
        XCTAssertEqual(result.memberships["Flac"]?.summary, SmartCrateSummary(tracks: 2, albums: 1))
        XCTAssertEqual(result.memberships["Covered albums"]?.summary, SmartCrateSummary(tracks: 2, albums: 1),
                       "one covered track covers its album")
        XCTAssertEqual(result.memberships["Nothing"]?.trackIDs, [])
        XCTAssertEqual(result.grouping.albums.albumCount, 2)
    }

    /// The grouping is kept while it fits the library and rebuilt when the
    /// library has changed size under it.
    func testAGroupingForAnotherLibraryIsRebuilt() {
        let tracks = library
        let stale = SmartCrateBatch.Grouping(tracks: Array(tracks.prefix(1)))
        let crate = SmartCrate(name: "Albums", rules: [SmartRule(.format, .equals, .text("MP3"))], scope: .albums)
        let result = SmartCrateBatch.evaluate([crate], in: tracks, statsByPath: [:], grouping: stale)
        XCTAssertEqual(result.memberships["Albums"]?.trackIDs, [tracks[2].track.id])
        XCTAssertTrue(result.grouping.describes(tracks))
    }

    /// The same members in the same order is the same crate to draw, whatever
    /// changed underneath: this is what lets a play that moved nothing leave
    /// the browser alone.
    func testMembershipIsEqualWhenTheMembersAre() {
        let tracks = library
        let crate = SmartCrate(name: "Unplayed", rules: [SmartRule(.playCount, .equals, .number(0))])
        let before = SmartCrateBatch.evaluate([crate], in: tracks, statsByPath: [:]).memberships["Unplayed"]
        let skipped = [ListeningStore.key(for: tracks[0].track.fileURL):
                        ListeningStats(playCount: 0, skipCount: 1, lastPlayed: nil,
                                       dateAdded: Date(timeIntervalSince1970: 0), rating: 0)]
        let afterSkip = SmartCrateBatch.evaluate([crate], in: tracks, statsByPath: skipped).memberships["Unplayed"]
        XCTAssertEqual(before, afterSkip)
        let played = [ListeningStore.key(for: tracks[0].track.fileURL):
                        ListeningStats(playCount: 1, skipCount: 0, lastPlayed: nil,
                                       dateAdded: Date(timeIntervalSince1970: 0), rating: 0)]
        let afterPlay = SmartCrateBatch.evaluate([crate], in: tracks, statsByPath: played).memberships["Unplayed"]
        XCTAssertNotEqual(before, afterPlay)
        XCTAssertEqual(afterPlay?.trackIDs, [tracks[1].track.id, tracks[2].track.id])
    }
}
#endif
