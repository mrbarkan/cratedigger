import XCTest
@testable import CrateDiggerCore

final class DeviceKeepMemoryTests: XCTestCase {
    private var folder: URL!
    private var store: DeviceKeepMemoryStore!
    private let profile = UUID()
    private let volume = "1234-ABCD"
    private let session = UUID()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cd-keep-\(UUID().uuidString)")
        store = DeviceKeepMemoryStore(directory: folder)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var file: URL { folder.appendingPathComponent("\(profile.uuidString)/\(volume).json") }

    private func memory(_ paths: [String: String]) -> DeviceKeepMemory {
        DeviceKeepMemory(covered: paths.mapValues { .init(libraryPath: $0, sentIn: session) })
    }

    private func read() -> DeviceKeepMemoryStore.Reading { store.read(profileID: profile, volumeUUID: volume) }

    func testNothingSavedIsAnEmptyMemory() {
        XCTAssertEqual(read(), .memory(DeviceKeepMemory()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "reading writes nothing")
    }

    func testRoundTripPerVolumeAndProfile() throws {
        let saved = memory(["music/a.m4a": "/Lib/a.flac"])
        try store.save(saved, profileID: profile, volumeUUID: volume)
        XCTAssertEqual(read(), .memory(saved))
        XCTAssertEqual(store.read(profileID: profile, volumeUUID: "OTHER"), .memory(DeviceKeepMemory()))
        XCTAssertEqual(store.read(profileID: UUID(), volumeUUID: volume), .memory(DeviceKeepMemory()))
    }

    func testWhetherASyncCopiedForTicks() throws {
        func hasCopied(_ volumeUUID: String?) -> Bool { store.hasCopied(profileID: profile, volumeUUID: volumeUUID) }
        XCTAssertFalse(hasCopied(volume))
        try store.save(memory(["music/a.m4a": "/Lib/a.flac"]), profileID: profile, volumeUUID: volume)
        XCTAssertTrue(hasCopied(volume))
        XCTAssertFalse(hasCopied("OTHER"))
        XCTAssertFalse(hasCopied(nil))
        try store.save(DeviceKeepMemory(), profileID: profile, volumeUUID: volume)
        XCTAssertFalse(hasCopied(volume), "all of it was removed or let go of")
    }

    func testADamagedFileReadsAsDamagedAndCanBeStartedAfresh() throws {
        try store.save(memory(["music/a.m4a": "/Lib/a.flac"]), profileID: profile, volumeUUID: volume)
        let whole = try Data(contentsOf: file)
        for bytes in [Data(), whole.dropLast(20), Data(#"{"version":1}"#.utf8), Data("[]".utf8)] {
            try bytes.write(to: file)
            XCTAssertEqual(read(), .damaged)
        }
        store.repoint(["/Lib/a.flac": "/Lib/b.flac"])
        XCTAssertEqual(read(), .damaged, "a move does not make it look sound")
        try store.save(DeviceKeepMemory(), profileID: profile, volumeUUID: volume)
        XCTAssertEqual(read(), .memory(DeviceKeepMemory()))
    }

    func testAFileOfAnotherVolumeReadsAsDamaged() throws {
        try store.save(memory(["music/a.m4a": "/Lib/a.flac"]), profileID: profile, volumeUUID: "OTHER")
        try FileManager.default.copyItem(at: file.deletingLastPathComponent().appendingPathComponent("OTHER.json"), to: file)
        XCTAssertEqual(read(), .damaged)
    }

    func testAFileOfANewerVersionIsNeverSavedOver() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let newer = Data(#"{"version":2,"other":true}"#.utf8)
        try newer.write(to: file)
        XCTAssertEqual(read(), .newer)
        XCTAssertThrowsError(try store.save(DeviceKeepMemory(), profileID: profile, volumeUUID: volume)) {
            XCTAssertEqual($0 as? DeviceKeepMemoryError, .newerVersion)
        }
        store.repoint(["/Lib/a.flac": "/Lib/b.flac"])
        store.follow(.artist("A"), renamedTo: .artist("B"), profileID: profile)
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }

    func testMovesReachEveryDeviceAndASwapReadsRight() throws {
        let other = UUID()
        let saved = memory(["1": "/Lib/a.flac", "2": "/Lib/b.flac", "3": "/Lib/c.flac"])
        try store.save(saved, profileID: profile, volumeUUID: volume)
        try store.save(saved, profileID: other, volumeUUID: "V2")
        store.repoint(["/Lib/a.flac": "/Lib/b.flac", "/Lib/b.flac": "/Lib/a.flac"])
        let expected = memory(["1": "/Lib/b.flac", "2": "/Lib/a.flac", "3": "/Lib/c.flac"])
        XCTAssertEqual(read(), .memory(expected))
        XCTAssertEqual(store.read(profileID: other, volumeUUID: "V2"), .memory(expected))
    }

    /// What the owner sends by hand is theirs from then on, by the library
    /// track or by the file on the device it was found to be.
    func testSendingByHandLetsGoOfTheFile() throws {
        let root = URL(fileURLWithPath: "/Volumes/CDTEST")
        let sent = keepSong("/Lib/mp3/myth.mp3", "Myth"), there = keepSong(root.path + "/Music/Bloom/Myth.m4a", "Myth")
        let review = DeviceTransferReview(
            albums: DeviceTransferMatcher().compare(sending: [sent], catalog: [there], settings: .init(), leftAlone: []),
            mountedRoot: root, musicFolder: root.appendingPathComponent("Music"), settings: nil, reviewedAlbumFolders: [:])
        let saved = memory(["music/bloom/myth.m4a": "/Lib/flac/myth.flac", "music/old/myth.m4a": "/Lib/mp3/myth.mp3",
                            "music/b.m4a": "/Lib/b.flac"])
        try store.save(saved, profileID: profile, volumeUUID: volume)
        store.release([], comparedIn: review, profileID: profile)
        XCTAssertEqual(read(), .memory(saved))
        store.release([sent], comparedIn: review, profileID: profile)
        XCTAssertEqual(read(), .memory(memory(["music/b.m4a": "/Lib/b.flac"])))
    }

    func testARenamedListKeepsItsCountOnThatProfileOnly() throws {
        let old = DeviceKeepSource.list(KeptPlaylist(kind: .crate, name: "Jazz"))
        let new = DeviceKeepSource.list(KeptPlaylist(kind: .crate, name: "Blue"))
        var saved = DeviceKeepMemory()
        saved.sources = [old.memoryKey: 12]
        let other = UUID()
        try store.save(saved, profileID: profile, volumeUUID: volume)
        try store.save(saved, profileID: other, volumeUUID: volume)
        store.follow(old, renamedTo: new, profileID: profile)
        guard case .memory(let renamed) = read(),
              case .memory(let untouched) = store.read(profileID: other, volumeUUID: volume) else { return XCTFail() }
        XCTAssertEqual(renamed.sources, [new.memoryKey: 12])
        XCTAssertEqual(untouched.sources, [old.memoryKey: 12])
    }

    // MARK: What a sync is about to copy

    private func expect(_ copies: [String: String], arrived: [String: DeviceKeepMemory.Covered] = [:]) throws {
        try store.expect(copies, sentIn: session, arrived: arrived, profileID: profile, volumeUUID: volume)
    }

    private func saved() throws -> DeviceKeepMemory {
        guard case .memory(let memory) = read() else { throw CocoaError(.fileReadCorruptFile) }
        return memory
    }

    func testWhatASyncIsAboutToCopyIsKeptBesideWhatIsCovered() throws {
        try store.save(memory(["music/a.m4a": "/Lib/a.flac"]), profileID: profile, volumeUUID: volume)
        try expect(["music/b.m4a": "/Lib/b.flac"])
        XCTAssertEqual(try saved().covered.keys.sorted(), ["music/a.m4a"])
        XCTAssertEqual(try saved().expected, ["music/b.m4a": .init(libraryPath: "/Lib/b.flac", sentIn: session)])
    }

    func testAFileWithoutThePartReadsAsBeforeAndOneThatNeedsNoneHasNone() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = #"{"memory":{"covered":{"music/a.m4a":{"libraryPath":"/Lib/a.flac","sentIn":"\#(session.uuidString)"}},"sources":{}},"version":1,"volumeUUID":"\#(volume)"}"#
        try Data(old.utf8).write(to: file)
        XCTAssertEqual(read(), .memory(memory(["music/a.m4a": "/Lib/a.flac"])))
        store.repoint(["/Lib/a.flac": "/Lib/b.flac"])
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("expected"))
    }

    func testWhatIsExpectedFollowsAMoveAndIsLetGoWhenSentByHand() throws {
        try expect(["music/a.m4a": "/Lib/a.flac", "music/b.m4a": "/Lib/b.flac", "music/c.m4a": "/Lib/c.flac"])
        store.repoint(["/Lib/a.flac": "/New/a.flac"])
        XCTAssertEqual(try saved().expected["music/a.m4a"]?.libraryPath, "/New/a.flac")
        store.release(libraryPaths: ["/Lib/b.flac"], keys: ["music/c.m4a"], profileID: profile)
        XCTAssertEqual(try saved().expected.keys.sorted(), ["music/a.m4a"])
    }

    /// The sync after one that was cut off: what had arrived is covered
    /// before a new copy to the same name is expected, unless the owner has
    /// sent it by hand since it was looked at.
    func testWhatArrivedIsCoveredBeforeTheNextSyncStarts() throws {
        try expect(["music/a.m4a": "/Lib/a.flac", "music/b.m4a": "/Lib/b.flac"])
        let arrived = try saved().expected
        store.release(libraryPaths: ["/Lib/b.flac"], keys: [], profileID: profile)
        let next = UUID()
        try store.expect(["music/a.m4a": "/Lib/a.flac"], sentIn: next, arrived: arrived, profileID: profile, volumeUUID: volume)
        XCTAssertEqual(try saved().covered, ["music/a.m4a": .init(libraryPath: "/Lib/a.flac", sentIn: session)])
        XCTAssertEqual(try saved().expected, ["music/a.m4a": .init(libraryPath: "/Lib/a.flac", sentIn: next)])
    }

    func testNothingIsExpectedOverANewerVersionsFile() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let newer = Data(#"{"version":2}"#.utf8)
        try newer.write(to: file)
        XCTAssertThrowsError(try expect(["music/a.m4a": "/Lib/a.flac"]))
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }

    // MARK: Rules

    func testAnArtistIsWhoTheBrowserFilesTheAlbumUnder() {
        let own = keepSong("/Lib/a/1.flac", "Myth")
        let guest = keepSong("/Lib/a/2.flac", "Guest Song", artist: "Someone Else", number: 2, albumArtist: "Beach House")
        let other = keepSong("/Lib/b/1.flac", "Else", artist: "Other", album: "B")
        let rules = DeviceKeepRules(artists: ["beach house", "Nobody"])
        let tracks = rules.artistTracks(in: [own, guest, other])
        XCTAssertEqual(tracks[.artist("beach house")]?.map(\.track.title), ["Myth", "Guest Song"])
        XCTAssertNil(tracks[.artist("Nobody")], "no tracks means not found, not empty")
    }

    func testATickTwiceIsOneSource() {
        let list = KeptPlaylist(kind: .playlist, name: "Drive")
        XCTAssertEqual(DeviceKeepRules(lists: [list, list], artists: ["A", "A"]).sources, [.list(list), .artist("A")])
        XCTAssertTrue(DeviceKeepRules(isIncomplete: true).isEmpty)
    }
}
