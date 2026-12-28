#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

private let bom = Data([0xef, 0xbb, 0xbf])

private func song(_ path: String, title: String, album: String = "Teen Dream", number: Int? = 1,
                  seconds: Double = 291) -> LoadedTrack {
    LoadedTrack(
        track: AudioTrack(fileURL: URL(fileURLWithPath: path), title: title, artist: "Beach House", album: album,
                          durationSeconds: seconds, trackNumber: number),
        metadata: ConversionMetadata(title: title, artist: "Beach House", album: album, trackNumber: number))
}

final class PodBoxPlaylistWriterTests: XCTestCase {
    func testRendersExactlyWhatThePlayerWrites() {
        let relative = String(FakeIPod.playlistLine.dropFirst("/<HDD0>/".count).dropLast())
        XCTAssertEqual(PodBoxPlaylistWriter.render(relativePaths: [relative], prefix: "/<HDD0>"),
                       bom + Data(FakeIPod.playlistLine.utf8))
    }

    func testAccentsAreWrittenComposed() {
        let decomposed = "Music/Gdańsk.m4a".decomposedStringWithCanonicalMapping
        let data = PodBoxPlaylistWriter.render(relativePaths: [decomposed], prefix: "/<HDD0>")
        XCTAssertEqual(data, bom + Data("/<HDD0>/Music/Gdańsk.m4a\n".precomposedStringWithCanonicalMapping.utf8))
    }

    func testFileNames() {
        func name(_ playlist: String, taken: Set<String> = []) -> String? {
            PodBoxPlaylistWriter.fileName(for: playlist, taken: taken)
        }
        XCTAssertEqual(name("Road: Trip?"), "Road- Trip.m3u8")
        XCTAssertEqual(name("Mix~1"), "Mix-1.m3u8", "a FAT short name the policy refuses")
        XCTAssertEqual(name("Rock", taken: ["rock.m3u8"]), "Rock (CrateDigger).m3u8")
        XCTAssertEqual(name("Rock", taken: ["rock.m3u8", "rock (cratedigger).m3u8"]), "Rock (CrateDigger 2).m3u8")
        XCTAssertNil(name("..."))
        let long = name(String(repeating: "é", count: 300))!
        XCTAssertTrue(FATName.fitsPlayerPath("Playlists/" + long, prefix: "/<HDD0>"), long)
    }
}

final class PodBoxPlaylistReaderTests: XCTestCase {
    func testBOMCommentsAndLineEndings() {
        let data = bom + Data("#EXTM3U\r\n/<HDD0>/Music/Gdańsk.m4a  \r\n\r\n#EXTINF:1,x\r\n..\\Music\\b.mp3".utf8)
        XCTAssertEqual(PodBoxPlaylistReader.paths(in: data), ["/<HDD0>/Music/Gdańsk.m4a", "../Music/b.mp3"])
    }

    func testOtherBytesAreReadInTheCodepage() {
        XCTAssertEqual(PodBoxPlaylistReader.paths(in: Data([0x2f, 0xe9, 0x0a])), ["/é"])
    }

    func testLinesBecomePathsFromTheVolume() {
        func path(_ line: String) -> String { PodBoxPlaylistReader.volumePath(line, playlistDirectory: "Playlists") }
        XCTAssertEqual(path("/<HDD0>/Music/a.mp3"), "/<HDD0>/Music/a.mp3")
        XCTAssertEqual(path("../Music/a.mp3"), "/Music/a.mp3")
        XCTAssertEqual(path("./a.mp3"), "/Playlists/a.mp3")
    }
}

/// Every test ends by proving the player's own files were not touched.
final class DevicePlaylistPlannerTests: XCTestCase {
    private var iPod: FakeIPod!
    private var before: [String: String] = [:]
    private var journalDir: URL!
    private var journal: DeviceWriteJournal!
    private let volume = "VOLUME-UUID-1"
    private let folder = "Music/Beach House/2010 Teen Dream"
    private let road = KeptPlaylist(kind: .playlist, name: "Road")
    private let zebra = song("/Lib/zebra.flac", title: "Zebra")
    private let norway = song("/Lib/norway.flac", title: "Norway", number: 3)
    private let gone = song("/Lib/used.flac", title: "Used to Be", number: 4)

    override func setUpWithError() throws {
        iPod = try FakeIPod()
        try iPod.addAlbum(category: nil, artist: "Beach House", folder: "2010 Teen Dream",
                          tracks: ["01 - Zebra.m4a", "03 - Norway.m4a"], cover: false)
        before = try iPod.manifest()
        journalDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DevicePlaylistTests-\(UUID().uuidString)", isDirectory: true)
        journal = DeviceWriteJournal(profileID: UUID(), directory: journalDir)
    }

    override func tearDownWithError() throws {
        iPod.assertPlayerStateUntouched(since: before)
        try? FileManager.default.removeItem(at: journalDir)
        iPod = nil
    }

    // MARK: Helpers

    private var catalog: [LoadedTrack] {
        [("01 - Zebra.m4a", "Zebra", 1), ("03 - Norway.m4a", "Norway", 3)].map { file, title, number in
            song(iPod.root.appendingPathComponent("\(folder)/\(file)").path, title: title, number: number)
        }
    }

    private func firmware(prefix: String? = "/<HDD0>", config: String? = nil) -> DeviceFirmware {
        DeviceFirmware(flavour: .podBox, layout: 5, build: nil,
                       config: PodBoxConfig(defaultConfig: nil, config: config), playerPathPrefix: prefix)
    }

    private func plan(_ kept: [KeptPlaylist], _ tracks: [KeptPlaylist: [LoadedTrack]],
                      firmware: DeviceFirmware? = nil, keptIsIncomplete: Bool = false) -> DevicePlaylistPlan {
        DevicePlaylistPlanner.plan(kept: kept, keptIsIncomplete: keptIsIncomplete, tracks: tracks, catalog: catalog, library: [zebra, norway, gone],
                                   volumeRoot: iPod.root, firmware: firmware ?? self.firmware(),
                                   journal: journal, volumeUUID: volume)
    }

    @discardableResult
    private func apply(_ plan: DevicePlaylistPlan, passedM7: Bool = true, freeSpace: Int64 = 1 << 40,
                       expecting: Set<String> = ["written", "deleted"],
                       file: StaticString = #filePath, line: UInt = #line) -> [DeviceFileOutcome] {
        let policy = DevicePlaylistPlanner.policy(from: DeviceWritePolicy(musicSubpath: "Music"),
                                                  firmware: firmware())
        let executor = DeviceFileExecutor(volumeRoot: iPod.root, expectedVolumeUUID: volume, policy: policy,
                                          journal: journal, volumeUUID: { [volume] _ in volume },
                                          freeSpace: { _ in freeSpace }, rootMustBeMountPoint: false)
        let outcomes = DevicePlaylistPlanner.apply(
            DevicePlaylistPlanner.operations(of: plan, passedM7: passedM7).operations, of: plan,
            through: executor, sessionID: UUID())
        XCTAssertTrue(outcomes.allSatisfy { expecting.contains("\($0)") }, "\(outcomes)", file: file, line: line)
        return outcomes
    }

    private var playlists: [String] {
        iPod.allRelativePaths(under: "Playlists").map { String($0.dropFirst("Playlists/".count)) }
    }

    private func text(_ name: String) throws -> String {
        String(decoding: try Data(contentsOf: iPod.root.appendingPathComponent("Playlists/\(name)")).dropFirst(3),
               as: UTF8.self)
    }

    private let zebraLine = "/<HDD0>/Music/Beach House/2010 Teen Dream/01 - Zebra.m4a\n"
    private let norwayLine = "/<HDD0>/Music/Beach House/2010 Teen Dream/03 - Norway.m4a\n"

    // MARK: Writing

    func testWritesTheFilesOnTheDeviceInOrderAndCountsTheRest() throws {
        let plan = plan([road], [road: [norway, gone, zebra]])
        XCTAssertEqual(plan.missing, [road: 1])
        apply(plan)
        XCTAssertEqual(try text("Road.m3u8"), norwayLine + zebraLine)
        XCTAssertEqual(self.plan([road], [road: [norway, gone, zebra]]).operations.count, 0, "nothing changed")
    }

    func testNoPrefixNoPlaylists() {
        let plan = plan([road], [road: [zebra]], firmware: firmware(prefix: nil))
        XCTAssertNotNil(plan.refusal)
        XCTAssertTrue(plan.operations.isEmpty)
    }

    func testAPlayersPlaylistIsNeverOverwritten() throws {
        let pl = KeptPlaylist(kind: .crate, name: "pl")
        let plan = plan([pl], [pl: [zebra]])
        apply(plan)
        XCTAssertEqual(playlists, ["Pl.m3u8", "pl (CrateDigger).m3u8"])
        XCTAssertEqual(try text("Pl.m3u8"), FakeIPod.playlistLine)
    }

    /// A list that is there in the very words CrateDigger would write proves
    /// something only when CrateDigger wrote it.
    func testAListWithTheSameWordsIsOnlyOursWhenTheJournalSaysSo() throws {
        let kept = plan([road], [road: [zebra]])
        XCTAssertFalse(kept.isOwnersOnly, "it is still to be written")
        try iPod.addFile("Playlists/Road.m3u8", bom + Data(zebraLine.utf8))
        let owners = plan([road], [road: [zebra]])
        XCTAssertEqual(owners.operations.count, 0)
        XCTAssertTrue(owners.isOwnersOnly)

        try FileManager.default.removeItem(at: iPod.root.appendingPathComponent("Playlists/Road.m3u8"))
        apply(kept)
        let ours = plan([road], [road: [zebra]])
        XCTAssertEqual(ours.operations.count, 0)
        XCTAssertFalse(ours.isOwnersOnly)
        XCTAssertFalse(plan([road], [road: [gone]]).isOwnersOnly, "none of its songs are on the iPod")
    }

    func testTwoListsOfOneNameGetTwoFiles() {
        let crate = KeptPlaylist(kind: .crate, name: "Road")
        apply(plan([road, crate], [road: [zebra], crate: [norway]]))
        XCTAssertEqual(playlists, ["Pl.m3u8", "Road (CrateDigger).m3u8", "Road.m3u8"])
        XCTAssertTrue(plan([crate, road], [road: [zebra], crate: [norway]]).operations.isEmpty,
                      "each keeps the file it has, whatever order they are ticked in")
        apply(plan([crate], [crate: [norway]]))
        XCTAssertEqual(playlists, ["Pl.m3u8", "Road.m3u8"], "the one left takes the plain name")
    }

    func testOurFileEditedOnTheIPodIsLeftAlone() throws {
        apply(plan([road], [road: [zebra]]))
        try iPod.addFile("Playlists/Road.m3u8", Data("edited\n".utf8))

        let again = plan([road], [road: [zebra]])
        XCTAssertEqual(again.changedOnDevice, ["Road.m3u8"])
        apply(again)
        apply(plan([], [:]))
        XCTAssertEqual(playlists, ["Pl.m3u8", "Road.m3u8"])
    }

    func testTooManyEntriesAreReported() {
        XCTAssertEqual(DevicePlaylistPlanner.entryLimit(firmware()), 2000)
        XCTAssertEqual(DevicePlaylistPlanner.entryLimit(firmware(config: "max files in playlist: 1000\n")), 1000)
        let many = plan([road], [road: Array(repeating: zebra, count: 2001)])
        XCTAssertEqual(many.overLimit, [road: 1])
        XCTAssertEqual(many.operations.count, 1)
    }

    // MARK: Removing

    func testUntickingRemovesOnlyOurs() {
        apply(plan([road], [road: [zebra]]))
        apply(plan([], [:]))
        XCTAssertEqual(playlists, ["Pl.m3u8"])
    }

    /// Lost is not unticked, and a lost list keeps its name too.
    func testNothingGoesWhileSomeTicksAreLost() throws {
        apply(plan([road], [road: [zebra]]))
        XCTAssertTrue(plan([], [:], keptIsIncomplete: true).operations.isEmpty)
        let crate = KeptPlaylist(kind: .crate, name: "Road")
        apply(plan([crate], [crate: [norway]], keptIsIncomplete: true))
        XCTAssertEqual(playlists, ["Pl.m3u8", "Road (CrateDigger).m3u8", "Road.m3u8"])
        XCTAssertEqual(try text("Road.m3u8"), zebraLine)
    }

    func testARenameThatWasFollowedMovesTheFile() {
        apply(plan([road], [road: [zebra]]))
        let kept = KeptPlaylist.renaming([road], .playlist, from: "Road", to: "Trip")
        XCTAssertEqual(kept, [KeptPlaylist(kind: .playlist, name: "Trip")])
        apply(plan(kept, [kept[0]: [zebra]]))
        XCTAssertEqual(playlists, ["Pl.m3u8", "Trip.m3u8"])
    }

    /// The list a tick stands for: spelled the same, else the same but for letter case.
    func testATickFindsItsListWhateverTheCase() {
        XCTAssertEqual(road.match(among: ["Pop", "Road"]), "Road")
        XCTAssertEqual(road.match(among: ["ROAD", "Road"]), "Road", "its own spelling first")
        XCTAssertEqual(road.match(among: ["ROAD", "road"]), "ROAD")
        XCTAssertEqual(KeptPlaylist(kind: .crate, name: "CAFE\u{301}").match(among: ["Café"]), "Café")
        XCTAssertNil(road.match(among: ["Roads"]))
    }

    func testARenameTakesATickOfAnotherCaseAlong() {
        let tick = KeptPlaylist(kind: .playlist, name: "ROAD"), trip = KeptPlaylist(kind: .playlist, name: "Trip")
        XCTAssertEqual(KeptPlaylist.renaming([tick], .playlist, from: "Road", to: "Trip", among: ["Pop", "Trip"]), [trip])
        XCTAssertEqual(KeptPlaylist.renaming([tick], .playlist, from: "Road", to: "Trip", among: ["ROAD", "Trip"]), [tick],
                       "there is a list of that very name")
        XCTAssertEqual(KeptPlaylist.renaming([tick], .crate, from: "Road", to: "Trip", among: ["Trip"]), [tick])
    }

    func testAListWhoseNewFileCannotBeWrittenKeepsItsOldOne() {
        apply(plan([road], [road: [zebra]]))
        let trip = KeptPlaylist(kind: .playlist, name: "Trip")
        apply(plan([trip], [trip: [zebra]]), freeSpace: 1 << 20, expecting: ["refusedNoSpace"])
        XCTAssertEqual(playlists, ["Pl.m3u8", "Road.m3u8"])

        apply(plan([], [:]), freeSpace: 1 << 20)
        XCTAssertEqual(playlists, ["Pl.m3u8"], "one no longer kept goes, room or not")
    }

    func testARenameInCaseOnlyKeepsOneFile() {
        apply(plan([road], [road: [zebra]]))
        let kept = KeptPlaylist(kind: .playlist, name: "ROAD")
        apply(plan([kept], [kept: [zebra, norway]]))
        XCTAssertEqual(playlists.map { $0.lowercased() }, ["pl.m3u8", "road.m3u8"])
    }

    func testAListTheLibraryCannotFindStaysAsItIs() throws {
        apply(plan([road], [road: [zebra]]))
        let lost = plan([road], [:])
        XCTAssertEqual(lost.notFound, [road])
        XCTAssertTrue(lost.operations.isEmpty)
    }

    func testNothingOnTheDeviceWritesNothing() {
        let plan = plan([road], [road: [gone]])
        XCTAssertEqual(plan.empty, [road])
        XCTAssertTrue(plan.operations.isEmpty)
        XCTAssertTrue(self.plan([road], [road: []]).operations.isEmpty)
    }

    func testAnEmptiedListKeepsAFileThatStillPlaysAndLosesADeadOne() throws {
        apply(plan([road], [road: [zebra]]))
        XCTAssertTrue(plan([road], [road: [gone]]).operations.isEmpty)

        try FileManager.default.removeItem(at: iPod.root.appendingPathComponent("\(folder)/01 - Zebra.m4a"))
        apply(plan([road], [road: [zebra]]))
        XCTAssertEqual(playlists, ["Pl.m3u8"])
    }

    // MARK: The gate and reading back

    func testTheGate() {
        func refusal(_ capabilities: DeviceCapabilities = .playlistCatalog, trigger: DeviceSessionTrigger = .userAction,
                     uuid: Bool = true, m7: Bool = true) -> String? {
            DevicePlaylistPlanner.refusal(capabilities: capabilities, trigger: trigger, matchedByUUID: uuid, passedM7: m7)
        }
        XCTAssertNil(refusal())
        XCTAssertNotNil(refusal([]))
        XCTAssertNotNil(refusal(trigger: .mount))
        XCTAssertNotNil(refusal(uuid: false))
        XCTAssertEqual(refusal(m7: false), DevicePlaylistPlanner.waitsForM7)
        XCTAssertNil(DevicePlaylistPlanner.refusal(capabilities: .playlistCatalog, trigger: .userAction,
                                                   matchedByUUID: true, passedM7: false, pressed: true),
                     "Write Playlists Now is how M7 is run")
        XCTAssertNotNil(DevicePlaylistPlanner.refusal(capabilities: .playlistCatalog, trigger: .mount,
                                                      matchedByUUID: true, passedM7: false, pressed: true))
    }

    func testBeforeM7OnlyOnePlaylistIsWritten() {
        let crate = KeptPlaylist(kind: .crate, name: "Crate")
        let both = plan([road, crate], [road: [zebra], crate: [norway]])
        XCTAssertEqual(DevicePlaylistPlanner.operations(of: both, passedM7: true).operations.count, 2)

        XCTAssertEqual(DevicePlaylistPlanner.operations(of: both, passedM7: false).heldBack, 1)
        apply(both, passedM7: false)
        XCTAssertEqual(playlists, ["Pl.m3u8", "Road.m3u8"])

        // It did not play: untick it and press again.
        let undo = plan([], [:])
        XCTAssertEqual(DevicePlaylistPlanner.operations(of: undo, passedM7: false).heldBack, 0)
        apply(undo, passedM7: false)
        XCTAssertEqual(playlists, ["Pl.m3u8"])
    }

    func testBeforeM7ARenameHeldBackKeepsItsOldFile() {
        let lists = ["A", "B"].map { KeptPlaylist(kind: .playlist, name: $0) }
        apply(plan(lists, [lists[0]: [zebra], lists[1]: [norway]]))
        let renamed = ["A2", "B2"].map { KeptPlaylist(kind: .playlist, name: $0) }
        apply(plan(renamed, [renamed[0]: [zebra], renamed[1]: [norway]]), passedM7: false)
        XCTAssertEqual(playlists, ["A2.m3u8", "B.m3u8", "Pl.m3u8"])
    }

    /// It did not play: unticked, it goes whatever else is still held back.
    func testBeforeM7AnUntickedListGoes() {
        apply(plan([road], [road: [zebra]]))
        let lists = ["C", "D"].map { KeptPlaylist(kind: .playlist, name: $0) }
        apply(plan(lists, [lists[0]: [norway], lists[1]: [norway]]), passedM7: false)
        XCTAssertEqual(playlists, ["C.m3u8", "Pl.m3u8"])
    }

    // MARK: Finding the files

    func testALooseSingleOfAnotherLengthIsNotTheTrack() {
        func path(seconds: Double) -> String? {
            let device = song(iPod.root.appendingPathComponent("Music/Lecture/Track 01.mp3").path, title: "Track 01",
                              album: "", seconds: 3600)
            let track = song("/Lib/Other CD/Track 01.mp3", title: "Track 01", album: "", seconds: seconds)
            return DeviceTrackLocator(catalog: [device], library: [track], mountRoot: iPod.root, hints: [:]).path(for: track)
        }
        XCTAssertNil(path(seconds: 180))
        XCTAssertEqual(path(seconds: 3601), "Music/Lecture/Track 01.mp3")
    }

    func testATrackSentAloneFromACompilationIsFoundByTheJournal() {
        func track(_ path: String, _ title: String, by artist: String, _ number: Int) -> LoadedTrack {
            LoadedTrack(track: AudioTrack(fileURL: URL(fileURLWithPath: path), title: title, artist: artist, album: "Comp",
                                          durationSeconds: 200, trackNumber: number),
                        metadata: ConversionMetadata(title: title, artist: artist, album: "Comp", trackNumber: number))
        }
        let device = track(iPod.root.appendingPathComponent("Music/X/Comp/1.m4a").path, "One", by: "X", 1)
        let one = track("/Lib/Comp/1.flac", "One", by: "X", 1), two = track("/Lib/Comp/2.flac", "Two", by: "Y", 2)
        func path(_ hints: [String: String], for wanted: LoadedTrack) -> String? {
            DeviceTrackLocator(catalog: [device], library: [one, two], mountRoot: iPod.root, hints: hints).path(for: wanted)
        }
        let key = DeviceWritePolicy.key(forRelativePath: "Music/X/Comp/1.m4a")
        XCTAssertNil(path([:], for: one))
        XCTAssertEqual(path([key: "/Lib/Comp/1.flac"], for: one), "Music/X/Comp/1.m4a")
        XCTAssertNil(path([key: "/Lib/Comp/2.flac"], for: two), "another title")
    }

    func testThePlayersOwnAreTheOnesWeDidNotWrite() throws {
        func own() -> [String] {
            DevicePlaylistPlanner.playersOwn(volumeRoot: iPod.root, firmware: firmware(), journal: journal,
                                             volumeUUID: volume).map(\.name)
        }
        apply(plan([road], [road: [zebra]]))
        XCTAssertEqual(own(), ["Pl"])
        try iPod.addFile("Playlists/Road.m3u8", Data("edited\n".utf8))
        XCTAssertEqual(own(), ["Pl", "Road"], "edited on the player, so worth importing")
    }

    // MARK: Words

    func testTheSummarySaysOnlyWhatHappened() {
        var plan = DevicePlaylistPlan()
        XCTAssertNil(DevicePlaylistText.summary(plan: plan, written: 0, removed: 0, failed: 0))
        plan.missing = [road: 3]
        XCTAssertNil(DevicePlaylistText.summary(plan: plan, written: 0, removed: 0, failed: 0))
        XCTAssertEqual(DevicePlaylistText.summary(plan: plan, written: 2, removed: 1, failed: 0),
                       "2 playlists written, 1 playlist removed. 3 tracks left out, not on the device.")
        XCTAssertEqual(DevicePlaylistText.notes(plan), [])
        plan.notFound = [road]
        XCTAssertEqual(DevicePlaylistText.notes(plan).count, 1)
    }

    func testImportedPlaylistsNeverTakeAnExistingName() {
        XCTAssertEqual(Playlist.newName("Mine", existing: []), "Mine")
        XCTAssertEqual(Playlist.newName("mine", existing: ["Mine", "Mine 2"]), "mine 3")
        XCTAssertEqual(Playlist.newName("AC/DC", existing: []), "AC-DC")
        XCTAssertEqual(Playlist.newName("..", existing: []), "Playlist")
        XCTAssertEqual(DevicePlaylistText.imported(name: "Mine", found: 0, unmatched: ["a"]).title, "Nothing imported")
        XCTAssertTrue(DevicePlaylistText.imported(name: "Mine", found: 2, unmatched: ["/<HDD0>/Music/a.mp3"])
            .message.contains("2 of its 3 tracks"))
    }

    func testThePlayersPlaylistsAreListedAndRead() throws {
        try iPod.addFile("Playlists/Mine.m3u", Data("../\(folder)/03 - Norway.m4a\n/<HDD0>/Music/nothing.mp3\n".utf8))
        try iPod.addFile("Playlists/notes.txt", Data())
        let files = PodBoxPlaylistReader.files(volumeRoot: iPod.root, playlistDirectory: "Playlists")
        XCTAssertEqual(files.map(\.name), ["Mine", "Pl"])

        let lines = try XCTUnwrap(PodBoxPlaylistReader.read(files[0], volumeRoot: iPod.root))
        let resolver = DevicePlayResolver(catalog: catalog, library: [zebra, norway], mountRoot: iPod.root,
                                          pathPrefix: "/<HDD0>")
        let found = PodBoxPlaylistReader.tracks(lines: lines, playlistDirectory: "Playlists", resolver: resolver)
        XCTAssertEqual(found.tracks, [norway])
        XCTAssertEqual(found.unmatched, ["/<HDD0>/Music/nothing.mp3"])
    }

    func testKeptPlaylistsAreSavedWithTheProfile() throws {
        var preferences = PodBoxPreferences()
        preferences.keptPlaylists = [road]
        let data = try JSONEncoder().encode(preferences)
        XCTAssertEqual(try JSONDecoder().decode(PodBoxPreferences.self, from: data), preferences)
        let newer = Data(#"{"keptPlaylists":[{"kind":"later","name":"x"},{"kind":"crate","name":"y"}]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(PodBoxPreferences.self, from: newer).keptPlaylists,
                       [KeptPlaylist(kind: .crate, name: "y")])
    }
}
#endif
