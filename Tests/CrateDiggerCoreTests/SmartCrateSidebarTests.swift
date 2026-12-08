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
