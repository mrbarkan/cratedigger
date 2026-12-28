#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

private func song(_ path: String, title: String, artist: String = "Beach House", album: String = "Teen Dream",
                  number: Int? = 1, disc: Int? = nil, seconds: Double = 291.757) -> LoadedTrack {
    LoadedTrack(
        track: AudioTrack(fileURL: URL(fileURLWithPath: path), title: title, artist: artist, album: album,
                          durationSeconds: seconds, trackNumber: number, discNumber: disc),
        metadata: ConversionMetadata(title: title, artist: artist, album: album, trackNumber: number, discNumber: disc))
}

final class DevicePlayResolverTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/Volumes/IPOD")

    private func resolver(catalog: [LoadedTrack], library: [LoadedTrack], prefix: String? = "/<HDD0>",
                          hints: [String: String] = [:]) -> DevicePlayResolver {
        DevicePlayResolver(catalog: catalog, library: library, mountRoot: root, pathPrefix: prefix, hints: hints)
    }

    private let zebraOnDevice = song("/Volumes/IPOD/Music/Beach House/2010 Teen Dream/01 - Zebra.m4a", title: "Zebra")
    private let zebraPath = "/<HDD0>/Music/Beach House/2010 Teen Dream/01 - Zebra.m4a"

    func testTheTagsNameTheTrackNotTheFile() {
        let zebra = song("/Lib/a/x.flac", title: "ZEBRA")
        let result = resolver(catalog: [zebraOnDevice], library: [zebra, song("/Lib/a/y.flac", title: "Norway", number: 3)])
            .match(devicePath: zebraPath, lengthMS: 291_757)
        XCTAssertEqual(result, .matched(zebra))
    }

    func testAPathWithoutThePrefixIsReadToo() {
        let zebra = song("/Lib/x.flac", title: "Zebra")
        let resolver = resolver(catalog: [zebraOnDevice], library: [zebra])
        XCTAssertEqual(resolver.match(devicePath: String(zebraPath.dropFirst("/<HDD0>".count)), lengthMS: 0), .matched(zebra))
        XCTAssertEqual(resolver.match(devicePath: zebraPath.replacingOccurrences(of: "HDD0", with: "microSD1"), lengthMS: 0),
                       .unmatched, "another volume's file")
    }

    func testAccentsAndCaseInThePath() {
        let decomposed = "Live in Gdańsk".decomposedStringWithCanonicalMapping
        let device = song("/Volumes/IPOD/Music/\(decomposed)/02.m4a", title: "Echoes", album: "Live in Gdańsk", number: 2)
        let library = song("/Lib/e.flac", title: "Echoes", album: "Live in Gdańsk", number: 2)
        let composed = "/<HDD0>/music/" + "Live in Gdańsk".precomposedStringWithCanonicalMapping + "/02.M4A"
        XCTAssertEqual(resolver(catalog: [device], library: [library]).match(devicePath: composed, lengthMS: 0), .matched(library))
    }

    func testAlbumSlotAndTitleMustAllAgree() {
        for other in [song("/Lib/1.flac", title: "Norway"), song("/Lib/2.flac", title: "Zebra", number: 2),
                      song("/Lib/3.flac", title: "Zebra", disc: 2), song("/Lib/4.flac", title: "Zebra", album: "Live"),
                      song("/Lib/5.flac", title: "Zebra", artist: "John Butler Trio")] {
            XCTAssertEqual(resolver(catalog: [zebraOnDevice], library: [other]).match(devicePath: zebraPath, lengthMS: 291_757),
                           .unmatched, other.track.fileURL.path)
        }
        let unnumbered = song("/Lib/6.flac", title: "Zebra", number: nil)
        XCTAssertEqual(resolver(catalog: [zebraOnDevice], library: [unnumbered]).match(devicePath: zebraPath, lengthMS: 291_757),
                       .matched(unnumbered), "the title stands in for a missing number")
    }

    func testAFileNoLongerOnTheDeviceIsUnmatched() {
        XCTAssertEqual(resolver(catalog: [], library: [song("/Lib/x.flac", title: "Zebra")])
            .match(devicePath: zebraPath, lengthMS: 291_757), .unmatched)
    }

    func testTheLengthTellsTwoCopiesApart() {
        let single = song("/Lib/edit.flac", title: "Zebra", seconds: 200)
        let full = song("/Lib/full.flac", title: "Zebra", seconds: 290.5)
        let resolver = resolver(catalog: [zebraOnDevice], library: [single, full])
        XCTAssertEqual(resolver.match(devicePath: zebraPath, lengthMS: 291_757), .matched(full))
        XCTAssertEqual(resolver.match(devicePath: zebraPath, lengthMS: 250_000), .ambiguous)
    }

    func testAHintChoosesOnlyAmongTracksTheTagsAccept() {
        let flac = song("/Lib/x.flac", title: "Zebra"), mp3 = song("/Lib/x.mp3", title: "Zebra")
        let norway = song("/Lib/n.flac", title: "Norway", number: 3)
        let key = DeviceWritePolicy.key(forRelativePath: "Music/Beach House/2010 Teen Dream/01 - Zebra.m4a")
        func match(_ hints: [String: String]) -> DevicePlayMatch {
            resolver(catalog: [zebraOnDevice], library: [flac, mp3, norway], hints: hints)
                .match(devicePath: zebraPath, lengthMS: 291_757)
        }
        XCTAssertEqual(match([:]), .ambiguous)
        XCTAssertEqual(match([key: "/Lib/x.mp3"]), .matched(mp3))
        XCTAssertEqual(match([key: "/Lib/n.flac"]), .ambiguous, "the tags reject it")
    }

    func testLooseSinglesGoByTitle() {
        let device = song("/Volumes/IPOD/Music/Zebra.mp3", title: "Zebra", album: "", number: 1)
        let zebra = song("/Lib/Singles/z.mp3", title: "Zebra", album: "", number: 4)
        let other = song("/Lib/Singles/n.mp3", title: "Norway", album: "", number: 1)
        XCTAssertEqual(resolver(catalog: [device], library: [zebra, other])
            .match(devicePath: "/<HDD0>/Music/Zebra.mp3", lengthMS: 0), .matched(zebra))
    }

    func testALooseSingleOfAnotherLengthIsAnotherRecording() {
        let lecture = song("/Volumes/IPOD/Music/Lecture/Track 01.mp3", title: "Track 01", album: "", seconds: 3600)
        let other = song("/Lib/Other CD/Track 01.mp3", title: "Track 01", album: "", seconds: 180)
        let resolver = resolver(catalog: [lecture], library: [other])
        XCTAssertEqual(resolver.match(devicePath: "/<HDD0>/Music/Lecture/Track 01.mp3", lengthMS: 3_600_000), .unmatched)
        XCTAssertEqual(resolver.match(devicePath: "/<HDD0>/Music/Lecture/Track 01.mp3", lengthMS: 0), .unmatched,
                       "a playlist entry has no length, but the file does")
    }

    func testAFileReplacedInAnotherFormatIsStillFound() {
        let device = song("/Volumes/IPOD/Music/X/Al/1.flac", title: "Zebra")
        let zebra = song("/Lib/x.flac", title: "Zebra")
        let resolver = resolver(catalog: [device], library: [zebra])
        XCTAssertEqual(resolver.match(devicePath: "/<HDD0>/Music/X/Al/1.mp3", lengthMS: 291_000), .matched(zebra))
        XCTAssertEqual(resolver.match(devicePath: "/<HDD0>/Music/X/Al/1.mp3", lengthMS: 200_000), .unmatched)
        XCTAssertEqual(resolver.match(devicePath: "/<HDD0>/Music/X/Al/2.mp3", lengthMS: 291_000), .unmatched)
    }

    func testAFileGoneFromTheDeviceIsTheOneTheJournalSent() {
        let zebra = song("/Lib/x.flac", title: "Zebra")
        let key = DeviceWritePolicy.key(forRelativePath: "Music/Old Folder/1.mp3")
        let resolver = resolver(catalog: [zebraOnDevice], library: [zebra], hints: [key: "/Lib/x.flac"])
        XCTAssertEqual(resolver.match(devicePath: "/<HDD0>/Music/Old Folder/1.mp3", lengthMS: 291_757), .matched(zebra))
        XCTAssertEqual(resolver.match(devicePath: "/<HDD0>/Music/Old Folder/1.mp3", lengthMS: 200_000), .unmatched)
    }

    /// Alone on the device it is X's album; in the library it is Various Artists'.
    func testATrackOfACompilationSentAloneIsFoundByTheJournal() {
        let device = song("/Volumes/IPOD/Music/X/Comp/1.m4a", title: "One", artist: "X", album: "Comp")
        let one = song("/Lib/Comp/1.flac", title: "One", artist: "X", album: "Comp")
        let two = song("/Lib/Comp/2.flac", title: "Two", artist: "Y", album: "Comp", number: 2)
        let key = DeviceWritePolicy.key(forRelativePath: "Music/X/Comp/1.m4a")
        func match(_ hints: [String: String], lengthMS: Int = 291_757) -> DevicePlayMatch {
            resolver(catalog: [device], library: [one, two], hints: hints)
                .match(devicePath: "/<HDD0>/Music/X/Comp/1.m4a", lengthMS: lengthMS)
        }
        XCTAssertEqual(match([:]), .unmatched)
        XCTAssertEqual(match([key: "/Lib/Comp/1.flac"]), .matched(one))
        XCTAssertEqual(match([key: "/Lib/Comp/1.flac"], lengthMS: 100_000), .unmatched)
        XCTAssertEqual(match([key: "/Lib/Comp/2.flac"]), .unmatched, "another title")
    }
}

final class DevicePlayImportTests: XCTestCase {
    private var iPod: FakeIPod!
    private var before: [String: String] = [:]
    private var index: URL!
    private let volume = "B0B0-CAFE"
    private let now = Date(timeIntervalSince1970: 1_798_000_000)   // 2026-12-23
    private let zebra = song("/Lib/zebra.flac", title: "Zebra")
    private let norway = song("/Lib/norway.flac", title: "Norway", number: 3)
    private let folder = ".rockbox/library/user/"
    private let zebraPath = "/<HDD0>/Music/Classics/Beach House/2010 Teen Dream/01 - Zebra.m4a"
    private let norwayPath = "/<HDD0>/Music/Classics/Beach House/2010 Teen Dream/03 - Norway.m4a"
    // 12:00 on 1 and 2 December, by the player's clock.
    private let dec1 = 1_796_126_400, dec2 = 1_796_212_800

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    override func setUpWithError() throws {
        iPod = try FakeIPod()
        try iPod.addAlbum(category: "Classics", artist: "Beach House", folder: "2010 Teen Dream",
                          tracks: ["01 - Zebra.m4a", "03 - Norway.m4a"])
        index = FileManager.default.temporaryDirectory
            .appendingPathComponent("DevicePlayImportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
        before = try iPod.manifest()
    }

    override func tearDownWithError() throws {
        iPod.assertPlayerStateUntouched(since: before)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: index.path)
        try? FileManager.default.removeItem(at: index)
        iPod = nil
    }

    // MARK: Helpers

    private func write(_ lines: [String], to name: String = "playback.log") throws {
        try iPod.addFile(folder + name, Data(lines.map { $0 + "\n" }.joined().utf8))
        before = try iPod.manifest()
    }

    private func store() -> ListeningStore { ListeningStore(fileURL: index.appendingPathComponent("library.cdplays")) }
    private func ledger() -> DevicePlayLedger { DevicePlayLedger(indexDirectory: index) }

    private func plan(library: [LoadedTrack]? = nil, ledger: DevicePlayLedger? = nil) throws -> DevicePlayImportPlan {
        let album = iPod.root.appendingPathComponent("Music/Classics/Beach House/2010 Teen Dream")
        let catalog = [song(album.appendingPathComponent("01 - Zebra.m4a").path, title: "Zebra"),
                       song(album.appendingPathComponent("03 - Norway.m4a").path, title: "Norway", number: 3)]
        let resolver = DevicePlayResolver(catalog: catalog, library: library ?? [zebra, norway], mountRoot: iPod.root,
                                          pathPrefix: "/<HDD0>")
        return DevicePlayImporter.plan(log: try XCTUnwrap(PlaybackLogReader.read(volumeRoot: iPod.root)),
                                       resolver: resolver, ledger: ledger ?? self.ledger(), volumeUUID: volume,
                                       calendar: calendar, now: now)
    }

    /// Reads everything from disk, as a fresh launch would.
    @discardableResult
    private func importAll() throws -> DevicePlayBatch? {
        var ledger = ledger()
        return try DevicePlayImporter.apply(try plan(ledger: ledger), to: store(), ledger: &ledger, now: now)
    }

    // MARK: Plan

    /// The owner's check M6, on the bytes of the real log.
    func testTheTwoRealEntriesAreSkips() throws {
        let plan = try plan()
        XCTAssertEqual(plan.items.map(\.libraryPath), ["/Lib/zebra.flac", "/Lib/zebra.flac"])
        XCTAssertEqual(plan.items.map(\.isPlay), [false, false], "29 s and 33 s of 292 s")
        XCTAssertEqual(plan.items[0].date, ISO8601DateFormatter().date(from: "2026-11-11T22:25:00Z"))
        XCTAssertEqual([plan.playCount, plan.skipCount, plan.trackCount], [0, 2, 1])
    }

    func testEveryLineIsAccountedFor() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)",
                   "\(dec1):200000:200000:/<HDD0>/Music/gone.mp3",
                   "\(dec1 + 1):0:0:\(zebraPath)",          // no length
                   "\(dec1 + 2):19000:20000:\(norwayPath)", // too short for a play, heard out
                   "nonsense"])
        let plan = try plan()
        XCTAssertEqual(plan.playCount, 1)
        XCTAssertEqual(plan.unmatched.map(\.path), ["/<HDD0>/Music/gone.mp3"])
        XCTAssertEqual([plan.notCounted, plan.malformed, plan.alreadyImported], [2, 1, 0])
    }

    // MARK: The gate, the notice and the preview

    func testTheGate() {
        func refusal(_ capabilities: DeviceCapabilities = .playbackLogImport, trigger: DeviceSessionTrigger = .userAction,
                     uuid: Bool = true) -> String? {
            DevicePlayImporter.refusal(capabilities: capabilities, trigger: trigger, matchedByUUID: uuid)
        }
        XCTAssertNil(refusal())
        XCTAssertEqual(refusal([]), DevicePlayImporter.noLog)
        XCTAssertEqual(refusal(trigger: .mount), DevicePlayImporter.notAtMount)
        XCTAssertEqual(refusal(uuid: false), DevicePlayImporter.needsVolumeID)
    }

    func testNewPlaysAreCountedUntilTheyAreImported() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)", "\(dec1):291757:291757:\(zebraPath)",
                   "\(dec2):9000:291757:\(zebraPath)", "\(dec2):200000:200000:/<HDD0>/Music/gone.mp3"])
        let log = try XCTUnwrap(PlaybackLogReader.read(volumeRoot: iPod.root))
        let device = song(iPod.root.appendingPathComponent(String(zebraPath.dropFirst("/<HDD0>/".count))).path, title: "Zebra")
        let resolver = DevicePlayResolver(catalog: [device], library: [zebra], mountRoot: iPod.root, pathPrefix: "/<HDD0>")
        XCTAssertEqual(DevicePlayImporter.newPlayCount(log: log, ledger: ledger(), resolver: { resolver }), 1,
                       "a skip, a repeated line and a track that is gone are not new plays")
        XCTAssertEqual(DevicePlayImporter.newPlayCount(log: log, ledger: ledger(), resolver: { nil }), 2,
                       "never scanned: nothing can be matched yet")
        try importAll()
        XCTAssertEqual(DevicePlayImporter.newPlayCount(log: log, ledger: ledger(), resolver: { resolver }), 0)
        XCTAssertNil(DevicePlayText.notice(newPlays: 0))
        XCTAssertEqual(DevicePlayText.notice(newPlays: 1), "1 NEW PLAY")
    }

    /// What the owner reads in check M6.
    func testThePreviewOfTheTwoRealEntries() throws {
        let plan = try plan()
        XCTAssertEqual(DevicePlayText.summary(plan), "2 skips for 1 track.")
        let rows = DevicePlayRow.counted(in: plan)
        XCTAssertEqual(rows.map(\.heard), ["0:33 of 4:51", "0:28 of 4:51"])
        XCTAssertEqual(rows.map(\.isPlay), [false, false])
        XCTAssertEqual(rows[1].detail, "Beach House · Teen Dream")
        XCTAssertEqual(DevicePlayText.notes(plan), [])
    }

    func testThePreviewListsWhatIsLeftOut() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)", "\(dec1):3700000:3700000:/<HDD0>/Music/gone.mp3", "nonsense"])
        let plan = try plan()
        XCTAssertEqual(DevicePlayText.summary(plan), "1 play for 1 track; 1 could not be matched.")
        let row = try XCTUnwrap(DevicePlayRow.leftOut(plan.unmatched, timeZone: .gmt, now: now).first)
        XCTAssertEqual([row.title, row.detail, row.heard], ["gone.mp3", "/<HDD0>/Music", "1:01:40 of 1:01:40"])
        XCTAssertTrue(row.isPlay)
        XCTAssertEqual(DevicePlayText.notes(plan), ["1 line of the play log could not be read."])
        XCTAssertNil(DevicePlayText.synced(nil, plan: plan))
        XCTAssertEqual(DevicePlayText.synced(try importAll(), plan: plan),
                       "Brought back 1 play. 1 could not be matched; Import Plays… lists them.")
    }

    func testPlanningWritesNothing() throws {
        _ = try plan()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: index.path), [])
    }

    // MARK: Apply

    func testPlaysLandWithTheirDates() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)", "\(dec2):150000:291757:\(zebraPath)",
                   "\(dec2 + 60):9000:200000:\(norwayPath)"])
        try importAll()

        let zebraStats = try XCTUnwrap(store().stats(path: "/Lib/zebra.flac"))
        XCTAssertEqual(zebraStats.playCount, 2)
        XCTAssertEqual(zebraStats.lastPlayed, Date(timeIntervalSince1970: TimeInterval(dec2)))
        XCTAssertEqual(zebraStats.playsByMonth, ["2026-12": 2])
        XCTAssertEqual(zebraStats.dateAdded, now, "the day it was played is not the day it arrived")
        let norwayStats = try XCTUnwrap(store().stats(path: "/Lib/norway.flac"))
        XCTAssertEqual([norwayStats.playCount, norwayStats.skipCount], [0, 1])
        XCTAssertNil(norwayStats.lastPlayed)
    }

    func testImportingTwiceIsImportingOnce() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)"])
        XCTAssertNotNil(try importAll())
        XCTAssertNil(try importAll())
        XCTAssertEqual(store().stats(path: "/Lib/zebra.flac")?.playCount, 1)
        XCTAssertEqual(try plan().alreadyImported, 1)

        try write(["\(dec1):291757:291757:\(zebraPath)", "\(dec2):291757:291757:\(zebraPath)"])
        try importAll()
        XCTAssertEqual(store().stats(path: "/Lib/zebra.flac")?.playCount, 2, "only the new line")
    }

    func testApplyingOnePlanTwiceAddsNothing() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)"])
        var ledger = ledger()
        let plan = try plan(), store = store()
        XCTAssertNotNil(try DevicePlayImporter.apply(plan, to: store, ledger: &ledger, now: now))
        XCTAssertNil(try DevicePlayImporter.apply(plan, to: store, ledger: &ledger, now: now))
        XCTAssertEqual(store.stats(path: "/Lib/zebra.flac")?.playCount, 1)
    }

    func testAPlayWhoseFileMovedSinceThePreviewIsLeftForNextTime() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)", "\(dec2):200000:200000:\(norwayPath)"])
        let made = try plan()
        let moved = song("/New/zebra.flac", title: "Zebra")
        let now = made.leavingOutMovedTracks { ["/New/zebra.flac", "/Lib/norway.flac"].contains($0) }
        XCTAssertEqual(now.items.map(\.libraryPath), ["/Lib/norway.flac"])
        XCTAssertEqual(now.unmatched.map(\.path), [zebraPath])

        var ledger = ledger()
        let batch = try DevicePlayImporter.apply(now, to: store(), ledger: &ledger, now: self.now)
        XCTAssertNil(store().stats(path: "/Lib/zebra.flac"))
        XCTAssertEqual(try plan(library: [moved, norway]).items.map(\.libraryPath), ["/New/zebra.flac"])

        XCTAssertEqual(DevicePlayText.imported(batch, from: "IPOD", moved: 0).message,
                       "Your listening history now has 1 play from IPOD. Undo Last Import… in the device's menu takes them back.")
        XCTAssertTrue(DevicePlayText.imported(batch, from: "IPOD", moved: 1).message.hasSuffix(
            " 1 line of the play log was left out, because its file moved or left your library while the preview was open. "
                + "Choose Import Plays… again to count it."))
        XCTAssertEqual(DevicePlayText.imported(nil, from: "IPOD", moved: 2).title, "No plays were imported")
    }

    func testARotatedCopyAndTheLiveLogCountOnce() throws {
        let line = "\(dec1):291757:291757:\(zebraPath)"
        try write([line], to: "playback_0001.log")
        try write([line])
        XCTAssertEqual(try plan().playCount, 1)
        try importAll()
        // Now only in the rotated copy.
        try write([])
        XCTAssertNil(try importAll())
        XCTAssertEqual(store().stats(path: "/Lib/zebra.flac")?.playCount, 1)
    }

    func testTheSameLogOnANewDiskCountsOnce() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)"])
        try importAll()
        let again = try plan()
        XCTAssertTrue(again.items.isEmpty)
        XCTAssertTrue(ledger().contains(DevicePlayLedger.key(for: PlayLogEntry(
            text: "\(dec1):291757:291757:\(zebraPath)", timestamp: dec1, elapsedMS: 1, lengthMS: 1, path: "/x"))),
            "known by its line, whatever volume is asking")
    }

    func testUnmatchedPlaysAreOfferedAgain() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)", "\(dec2):200000:200000:\(norwayPath)"])
        var ledger = ledger()
        let first = try plan(library: [zebra])
        XCTAssertEqual(first.unmatched.count, 1)
        try DevicePlayImporter.apply(first, to: store(), ledger: &ledger, now: now)

        let second = try plan()
        XCTAssertEqual(second.items.map(\.libraryPath), ["/Lib/norway.flac"], "its track is in the library now")
        XCTAssertEqual(second.alreadyImported, 1)
    }

    func testAnUnsetClockCountsWithNoDate() throws {
        try write(["946685400:291757:291757:\(zebraPath)"]) // 2000-01-01
        try importAll()
        let stats = try XCTUnwrap(store().stats(path: "/Lib/zebra.flac"))
        XCTAssertEqual(stats.playCount, 1)
        XCTAssertNil(stats.lastPlayed)
        XCTAssertEqual(stats.playsByMonth, [:])
        var ledger = ledger()
        try DevicePlayImporter.undoLastImport(volumeUUID: volume, from: store(), ledger: &ledger)
        XCTAssertEqual(store().stats(path: "/Lib/zebra.flac")?.playCount, 0)
    }

    // MARK: Undo

    func testUndoPutsCountsMonthsAndLastPlayedBack() throws {
        let earlier = Date(timeIntervalSince1970: 1_795_000_000) // November
        let store1 = store()
        store1.recordPlay(path: "/Lib/zebra.flac", at: earlier)
        try store1.save()
        let original = try XCTUnwrap(store().stats(path: "/Lib/zebra.flac"))
        try write(["\(dec1):291757:291757:\(zebraPath)", "\(dec2):291757:291757:\(zebraPath)",
                   "\(dec2 + 60):9000:291757:\(zebraPath)"])
        try importAll()

        var ledger = ledger()
        let batch = try XCTUnwrap(try DevicePlayImporter.undoLastImport(volumeUUID: volume.lowercased(), from: store(), ledger: &ledger))

        XCTAssertEqual([batch.playCount, batch.skipCount], [2, 1])
        XCTAssertEqual(store().stats(path: "/Lib/zebra.flac"), original)
        XCTAssertNil(self.ledger().lastBatch(volumeUUID: volume))
        XCTAssertEqual(try plan().items.count, 3, "new again")
        XCTAssertNil(try DevicePlayImporter.undoLastImport(volumeUUID: volume, from: store(), ledger: &ledger))
    }

    func testUndoKeepsAPlayMadeSince() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)"])
        try importAll()
        let since = store()
        since.recordPlay(path: "/Lib/zebra.flac", at: now)
        try since.save()

        var ledger = ledger()
        try DevicePlayImporter.undoLastImport(volumeUUID: volume, from: store(), ledger: &ledger)

        let stats = try XCTUnwrap(store().stats(path: "/Lib/zebra.flac"))
        XCTAssertEqual(stats.playCount, 1)
        XCTAssertEqual(stats.lastPlayed, now)
    }

    func testUndoFollowsAFileThatMoved() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)"])
        try importAll()
        let moves = ["/Lib/zebra.flac": "/New/zebra.flac"]
        let moved = store()
        moved.repoint(pairs: moves)
        try moved.save()
        var ledger = ledger()
        XCTAssertTrue(ledger.repoint(moves))
        XCTAssertFalse(ledger.repoint(["/Lib/other.flac": "/New/other.flac"]))
        try ledger.save()

        ledger = self.ledger()
        try DevicePlayImporter.undoLastImport(volumeUUID: volume, from: store(), ledger: &ledger)
        XCTAssertEqual(store().stats(path: "/New/zebra.flac")?.playCount, 0)
    }

    func testOnlyTheLastFiveImportsCanBeUndone() throws {
        var ledger = ledger()
        for n in 0..<7 {
            ledger.record(batch: DevicePlayBatch(importedAt: now, items: [
                .init(key: "k\(n)", libraryPath: "/a", date: nil, month: nil, isPlay: true, previousLastPlayed: nil),
            ]), volumeUUID: volume)
        }
        var undone: [String] = []
        while let batch = ledger.removeLastBatch(volumeUUID: volume) { undone += batch.items.map(\.key) }
        XCTAssertEqual(undone, ["k6", "k5", "k4", "k3", "k2"])
        XCTAssertTrue(ledger.contains("k0"), "still never imported twice")
        XCTAssertFalse(ledger.contains("k2"))
    }

    // MARK: Failures

    func testAnUnreadableLedgerImportsNothingAndIsLeftAlone() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)"])
        let file = index.appendingPathComponent("library.cddeviceplays")
        for bytes in ["{ torn", #"{"version":99,"devices":{}}"#] {
            try Data(bytes.utf8).write(to: file)
            var ledger = ledger()
            let store = store()
            XCTAssertThrowsError(try DevicePlayImporter.apply(try plan(ledger: ledger), to: store, ledger: &ledger, now: now)) {
                XCTAssertEqual($0 as? DevicePlayLedgerError, .unreadable(path: file.path))
            }
            XCTAssertNil(store.stats(path: "/Lib/zebra.flac"))
            XCTAssertThrowsError(try ledger.save())
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), bytes)
        }
    }

    func testAFailedSaveLeavesTheCountsAsTheyWere() throws {
        try write(["\(dec1):291757:291757:\(zebraPath)"])
        let store = store()
        store.recordPlay(path: "/Lib/zebra.flac", at: now)
        try store.save()
        var ledger = ledger()
        let plan = try plan()
        // The history can be saved, the ledger cannot: a folder has its name.
        let blocked = index.appendingPathComponent("library.cddeviceplays")
        try FileManager.default.createDirectory(at: blocked.appendingPathComponent("x"), withIntermediateDirectories: true)

        XCTAssertThrowsError(try DevicePlayImporter.apply(plan, to: store, ledger: &ledger, now: now))

        XCTAssertEqual(store.stats(path: "/Lib/zebra.flac")?.playCount, 1)
        XCTAssertEqual(self.store().stats(path: "/Lib/zebra.flac")?.playCount, 1, "on disk too")
        XCTAssertNil(ledger.lastBatch(volumeUUID: volume))

        // Neither can be saved: nothing changes in memory either.
        try FileManager.default.removeItem(at: blocked)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: index.path)
        XCTAssertThrowsError(try DevicePlayImporter.apply(plan, to: store, ledger: &ledger, now: now))
        XCTAssertEqual(store.stats(path: "/Lib/zebra.flac")?.playCount, 1)
        XCTAssertNil(ledger.lastBatch(volumeUUID: volume))
    }
}
#endif
