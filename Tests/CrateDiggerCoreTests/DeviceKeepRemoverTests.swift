import XCTest
@testable import CrateDiggerCore

/// The deleting half, on a stand-in for the player: every file is sent
/// through the door first, so the journal is a real one.
final class DeviceKeepRemoverTests: XCTestCase {
    private var iPod: FakeIPod!
    private var mac: URL!
    private var before: [String: String] = [:]
    private var volumeUUID: String? = "TEST-VOLUME"
    private let sentIn = UUID()

    override func setUpWithError() throws {
        iPod = try FakeIPod()
        mac = FileManager.default.temporaryDirectory.appendingPathComponent("cd-keep-mac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        before = try iPod.manifest()
    }

    override func tearDownWithError() throws {
        iPod.assertPlayerStateUntouched(since: before)
        try? FileManager.default.removeItem(at: mac)
        try? FileManager.default.removeItem(at: iPod.root)
    }

    private lazy var journal = DeviceWriteJournal(profileID: UUID(), directory: mac.appendingPathComponent("journal"))

    private func executor(expects uuid: String? = "TEST-VOLUME") -> DeviceFileExecutor {
        let mounted = volumeUUID
        return DeviceFileExecutor(volumeRoot: iPod.root, expectedVolumeUUID: uuid,
                                  policy: DeviceWritePolicy(musicSubpath: "Music", enabledRoles: [.audio, .cover, .temp]),
                                  journal: journal, volumeUUID: { _ in mounted }, freeSpace: { _ in 1 << 40 },
                                  rootMustBeMountPoint: false)
    }

    private func door(session: UUID = UUID(), expects uuid: String? = "TEST-VOLUME") -> DeviceTransferDoor {
        DeviceTransferDoor(executor: executor(expects: uuid), sessionID: session)
    }

    private func libraryTrack(_ title: String, album: String = "Bloom", number: Int = 1) throws -> LoadedTrack {
        let url = mac.appendingPathComponent("Library/\(album)/\(title).flac")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("library \(title)".utf8).write(to: url)
        return keepSong(url.path, title, album: album, number: number)
    }

    /// Sends `track` through the door; what a plan would then ask to remove.
    private func send(_ track: LoadedTrack, to folder: String? = nil) throws -> DeviceKeepRemoval {
        let path = "\(folder ?? "Music/Beach House/\(track.track.album ?? "")")/\(track.track.title).m4a"
        let staged = mac.appendingPathComponent(UUID().uuidString)
        try Data("converted \(track.track.title)".utf8).write(to: staged)
        let destination = iPod.root.appendingPathComponent(path)
        try door(session: sentIn).copyAudio(from: staged, to: destination, libraryPath: track.track.fileURL.path)
        let size = Int64(try Data(contentsOf: destination).count)
        return DeviceKeepRemoval(relativePath: path, bytes: size, libraryPaths: [track.track.fileURL.path], sentIn: sentIn,
                                 track: keepSong(destination.path, track.track.title, album: track.track.album ?? "",
                                                 number: track.track.trackNumber))
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: iPod.root.appendingPathComponent(path).path)
    }

    /// Runs `removal` and expects the file to have survived it.
    private func assertKept(_ removal: DeviceKeepRemoval, by door: DeviceTransferDoor? = nil,
                            file: StaticString = #filePath, line: UInt = #line) {
        let outcome = DeviceKeepRemover(door: door ?? self.door()).run([removal])
        XCTAssertEqual(outcome.removed, [], file: file, line: line)
        XCTAssertEqual(outcome.failed.map(\.removal), [removal], file: file, line: line)
        XCTAssertEqual(outcome.removedPaths, [], file: file, line: line)
        XCTAssertTrue(exists(removal.relativePath), file: file, line: line)
    }

    // MARK: What goes

    func testAProvenFileGoesAndTheJournalSaysSo() throws {
        let removal = try send(libraryTrack("Myth"))
        let session = UUID()
        let outcome = DeviceKeepRemover(door: door(session: session)).run([removal])
        XCTAssertEqual(outcome.removed, [removal])
        XCTAssertEqual(outcome.changes, .audio)
        XCTAssertFalse(exists(removal.relativePath))
        XCTAssertEqual(journal.records(sessionID: session).map(\.kind), [.deleted])
        XCTAssertNil(journal.backupFolderIfUsed(sessionID: session), "audio is not backed up")
        XCTAssertNil(journal.ownedRecord(forKey: DeviceWritePolicy.key(forRelativePath: removal.relativePath)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: removal.libraryPaths[0]), "the library is not touched")

        let again = DeviceKeepRemover(door: door()).run([removal])
        XCTAssertEqual(again.alreadyGone, [removal])
        XCTAssertEqual(again.removedPaths, [removal.track.track.fileURL.path])
    }

    func testACancelKeepsTheRest() throws {
        let removals = try [send(libraryTrack("Myth")), send(libraryTrack("Wild", number: 2))]
        var asked = 0
        let outcome = DeviceKeepRemover(door: door()).run(removals, isCancelled: { asked += 1; return asked > 1 })
        XCTAssertTrue(outcome.wasCancelled)
        XCTAssertEqual(outcome.removed, [removals[0]])
        XCTAssertTrue(exists(removals[1].relativePath))
    }

    // MARK: Proven again at the moment it goes

    func testAFileWhoseSizeChangedStays() throws {
        let removal = try send(libraryTrack("Myth"))
        try iPod.addFile(removal.relativePath, Data("something of the owner's".utf8))
        assertKept(removal)
    }

    func testAFileWrittenToSinceStaysThoughItsSizeIsTheSame() throws {
        let removal = try send(libraryTrack("Myth"))
        let url = iPod.root.appendingPathComponent(removal.relativePath)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(2 * 86_400)], ofItemAtPath: url.path)
        assertKept(removal)
    }

    func testAFileOfTheSameSizeWithAnOlderDateStays() throws {
        let removal = try send(libraryTrack("Myth"))
        let url = iPod.root.appendingPathComponent(removal.relativePath)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30 * 86_400)], ofItemAtPath: url.path)
        assertKept(removal)
    }

    func testAFileTheJournalDoesNotKnowStays() throws {
        let track = try libraryTrack("Myth")
        try iPod.addFile("Music/Mine/Myth.m4a", Data("mine".utf8))
        assertKept(DeviceKeepRemoval(relativePath: "Music/Mine/Myth.m4a", bytes: 4, libraryPaths: [track.track.fileURL.path],
                                     sentIn: sentIn, track: track))
    }

    func testAFileSentAgainSinceThePlanStays() throws {
        let removal = try send(libraryTrack("Myth"))
        let staged = mac.appendingPathComponent("again")
        try Data("CONVERTED Myth".utf8).write(to: staged)
        try door().copyAudio(from: staged, to: iPod.root.appendingPathComponent(removal.relativePath), overwrites: true)
        assertKept(removal)
    }

    func testAFileWhoseLibraryFileIsGoneOrEmptyStays() throws {
        let removal = try send(libraryTrack("Myth"))
        try Data().write(to: URL(fileURLWithPath: removal.libraryPaths[0]))
        assertKept(removal)
        try FileManager.default.removeItem(atPath: removal.libraryPaths[0])
        assertKept(removal)
        try FileManager.default.createDirectory(atPath: removal.libraryPaths[0], withIntermediateDirectories: true)
        assertKept(removal)
    }

    func testEveryLibraryFileNamedHasToBeThereAndOneHasToBeNamed() throws {
        let sent = try send(libraryTrack("Myth"))
        for paths in [[], sent.libraryPaths + ["/nowhere/Myth.flac"]] {
            assertKept(DeviceKeepRemoval(relativePath: sent.relativePath, bytes: sent.bytes, libraryPaths: paths,
                                         sentIn: sentIn, track: sent.track))
        }
    }

    func testALibraryFileOnTheDeviceProvesNothingEvenThroughALink() throws {
        let sent = try send(libraryTrack("Myth"))
        let onDevice = iPod.root.appendingPathComponent(sent.relativePath)
        let link = mac.appendingPathComponent("link.m4a")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: onDevice)
        for path in [onDevice.path, link.path] {
            assertKept(DeviceKeepRemoval(relativePath: sent.relativePath, bytes: sent.bytes, libraryPaths: [path],
                                         sentIn: sentIn, track: sent.track))
        }
    }

    func testAnotherVolumeKeepsEverything() throws {
        let removal = try send(libraryTrack("Myth"))
        volumeUUID = "ANOTHER"
        assertKept(removal)
        assertKept(removal, by: door(expects: "ANOTHER"))
        volumeUUID = nil
        assertKept(removal, by: door(expects: nil))
    }

    func testAWriteRecordedWithoutAVolumeProvesNothing() throws {
        volumeUUID = nil
        let staged = mac.appendingPathComponent("staged")
        try Data("converted".utf8).write(to: staged)
        let path = "Music/A/Myth.m4a"
        try door(session: sentIn, expects: nil).copyAudio(from: staged, to: iPod.root.appendingPathComponent(path))
        volumeUUID = "TEST-VOLUME"
        let track = try libraryTrack("Myth")
        assertKept(DeviceKeepRemoval(relativePath: path, bytes: 9, libraryPaths: [track.track.fileURL.path],
                                     sentIn: sentIn, track: track))
    }

    func testAFolderOrALinkAtThePathStays() throws {
        let removal = try send(libraryTrack("Myth"))
        let url = iPod.root.appendingPathComponent(removal.relativePath)
        try FileManager.default.removeItem(at: url)
        let other = try iPod.addFile("Music/Other/Myth.m4a", Data("converted Myth".utf8))
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: other)
        assertKept(removal)
        XCTAssertTrue(exists("Music/Other/Myth.m4a"))
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        assertKept(removal)
    }

    func testThePlayersOwnFoldersAreRefusedWhateverTheProof() throws {
        let track = try libraryTrack("Myth")
        let path = "iPod_Control/iTunes/iTunesDB"
        let outcome = executor().apply([.deleteSentAudio(relativePath: path, sentIn: sentIn,
                                                       libraryFiles: [track.track.fileURL.path])], sessionID: UUID())
        XCTAssertNotEqual(outcome.first, .deleted)
        XCTAssertTrue(exists(path))
    }

    func testTheReasonAloneDeletesNothing() throws {
        let removal = try send(libraryTrack("Myth"))
        let results = executor().apply([.delete(relativePath: removal.relativePath, reason: .sentAudio)], sessionID: UUID())
        XCTAssertEqual(results.first, .refusedForeign)
        XCTAssertTrue(exists(removal.relativePath))
    }

    // MARK: The cover

    private let coverPath = "Music/Beach House/Bloom/cover.jpg"

    private func writeCover() throws {
        XCTAssertTrue(try door().writeCover(Data([0xff, 0xd8, 1, 2, 3]), to: iPod.root.appendingPathComponent(coverPath)))
    }

    func testOurCoverLeavesWithTheLastTrackAndNotBefore() throws {
        let removals = try [send(libraryTrack("Myth")), send(libraryTrack("Wild", number: 2))]
        try writeCover()
        XCTAssertEqual(DeviceKeepRemover(door: door()).run([removals[0]]).coversRemoved, [])
        XCTAssertTrue(exists(coverPath))
        try iPod.addFile("Music/Beach House/Bloom/.DS_Store", Data("x".utf8))
        let session = UUID()
        let outcome = DeviceKeepRemover(door: door(session: session)).run([removals[1]])
        XCTAssertEqual(outcome.coversRemoved, [coverPath])
        XCTAssertEqual(outcome.changes, [.audio, .covers])
        XCTAssertFalse(exists(coverPath))
        XCTAssertNotNil(journal.backupFolderIfUsed(sessionID: session))
        XCTAssertTrue(exists("Music/Beach House/Bloom"), "the folder stays")
    }

    func testACoverOfTheOwnersOrOneChangedStays() throws {
        let removal = try send(libraryTrack("Myth"))
        try iPod.addFile(coverPath, Data("the owner's".utf8))
        XCTAssertEqual(DeviceKeepRemover(door: door()).run([removal]).coversRemoved, [])
        XCTAssertTrue(exists(coverPath))

        try FileManager.default.removeItem(at: iPod.root.appendingPathComponent(coverPath))
        let again = try send(libraryTrack("Myth"))
        try writeCover()
        try iPod.addFile(coverPath, Data([0xff, 0xd8, 9, 9, 9]))
        XCTAssertEqual(DeviceKeepRemover(door: door()).run([again]).coversRemoved, [])
        XCTAssertTrue(exists(coverPath))
    }

    func testACoverSomethingElseStillUsesStays() throws {
        for other in ["Music/Beach House/Bloom/Mine.mp3", "Music/Beach House/Bloom/Video.m4v",
                      "Music/Beach House/Bloom/Mine.ape", "Music/Beach House/Bloom/booklet.pdf",
                      "Music/Beach House/Bloom/CD2/Mine.mp3"] {
            let removal = try send(libraryTrack("Myth"))
            if !exists(coverPath) { try writeCover() }
            let url = try iPod.addFile(other, Data("x".utf8))
            XCTAssertEqual(DeviceKeepRemover(door: door()).run([removal]).coversRemoved, [], other)
            XCTAssertTrue(exists(coverPath), other)
            try FileManager.default.removeItem(at: other.contains("CD2") ? url.deletingLastPathComponent() : url)
        }
    }

    func testACoverStaysWhenItsTrackDid() throws {
        let removal = try send(libraryTrack("Myth"))
        try writeCover()
        try FileManager.default.removeItem(atPath: removal.libraryPaths[0])
        XCTAssertEqual(DeviceKeepRemover(door: door()).run([removal]).coversRemoved, [])
        XCTAssertTrue(exists(coverPath))
    }

    // MARK: The whole of it (what M15 checks on the iPod)

    /// Tick a crate with two albums, sync, take one out of the crate, sync:
    /// only that album goes, and the owner's own album is never looked at.
    func testOneAlbumTakenOutOfACrateIsTheOnlyOneToGo() throws {
        try iPod.addAlbum(category: nil, artist: "Owner", folder: "Own Album", tracks: ["1.mp3"])
        let bloom = try [libraryTrack("Myth"), libraryTrack("Wild", number: 2)]
        let dream = try [libraryTrack("Zebra", album: "Teen Dream")]
        let own = keepSong(iPod.root.appendingPathComponent("Music/Owner/Own Album/1.mp3").path, "1", artist: "Owner", album: "Own Album")
        for track in bloom + dream { _ = try send(track) }
        try writeCover()

        let crate = KeptPlaylist(kind: .crate, name: "iPod")
        let writer = DeviceCatalogWriter(store: DeviceCatalogStore(directory: mac.appendingPathComponent("catalogs")))
        let scanned = (bloom + dream).map { track in
            keepSong(iPod.root.appendingPathComponent("Music/Beach House/\(track.track.album ?? "")/\(track.track.title).m4a").path,
                     track.track.title, album: track.track.album ?? "", number: track.track.trackNumber)
        } + [own]
        XCTAssertTrue(writer.saveScan(scanned, key: "ipod", token: writer.scanToken(key: "ipod")))
        let store = DeviceKeepMemoryStore(directory: mac.appendingPathComponent("keep"))
        let profile = UUID()

        func plan(_ ticked: [LoadedTrack], copied: Set<String> = []) throws -> DeviceKeepPlan {
            let music = iPod.root.appendingPathComponent("Music")
            var input = DeviceKeepPlanner.Input(volumeRoot: iPod.root, musicFolder: music)
            input.rules = DeviceKeepRules(lists: [crate])
            input.copiedForTicks = copied
            input.tracks = [.list(crate): ticked]
            input.library = bloom + dream
            input.volumeUUID = volumeUUID
            input.catalog = try XCTUnwrap(writer.load(key: "ipod"))
            input.listing = DeviceMusicListing.read(musicFolder: music, volumeRoot: iPod.root, isVolumeThere: { true })
            input.sent = journal.ownedAudioRecords(volumeUUID: volumeUUID)
            input.memory = store.read(profileID: profile, volumeUUID: "TEST-VOLUME")
            return DeviceKeepPlanner.plan(input)
        }

        let first = try plan(bloom + dream, copied: Set(["Bloom/Myth", "Bloom/Wild", "Teen Dream/Zebra"].map {
            DeviceWritePolicy.key(forRelativePath: "Music/Beach House/\($0).m4a")
        }))
        XCTAssertEqual(first.stops, [])
        XCTAssertEqual(first.toRemove, [])
        XCTAssertEqual(first.toAdd.count, 0)
        try store.save(first.memory, profileID: profile, volumeUUID: "TEST-VOLUME")

        let second = try plan(dream)
        XCTAssertEqual(second.stops, [])
        XCTAssertEqual(second.toRemove.map(\.track.track.title), ["Myth", "Wild"])
        let outcome = DeviceKeepRemover(door: door()).run(second.toRemove)
        XCTAssertEqual(outcome.removed.count, 2)
        XCTAssertEqual(outcome.coversRemoved, [coverPath])
        XCTAssertEqual(writer.patch(key: "ipod", adding: [], removingPaths: outcome.removedPaths)?.map(\.track.title).sorted(),
                       ["1", "Zebra"])

        let third = try plan(dream)
        XCTAssertEqual(third.stops, [])
        XCTAssertEqual(third.toRemove, [])
        XCTAssertEqual(third.toAdd.count, 0)
        XCTAssertEqual(third.memory.covered.count, 1)
        XCTAssertTrue(exists("Music/Owner/Own Album/1.mp3"))
        XCTAssertTrue(exists("Music/Beach House/Teen Dream/Zebra.m4a"))
    }

    // MARK: The listing

    func testTheListingHoldsWhatAScanWouldRead() throws {
        try iPod.addAlbum(category: nil, artist: "A", folder: "B", tracks: ["1.mp3", "2.m4a"], appleDoubleTwins: true)
        try iPod.addFile("Music/notes.txt", Data("x".utf8))
        let music = iPod.root.appendingPathComponent("Music")
        let listing = try XCTUnwrap(DeviceMusicListing.read(musicFolder: music, volumeRoot: iPod.root, isVolumeThere: { true }))
        XCTAssertTrue(listing.keys.isSuperset(of: ["music/a/b/1.mp3", "music/a/b/2.m4a"]))
        XCTAssertFalse(listing.keys.contains { $0.contains("._") || $0.hasSuffix(".jpg") || $0.hasSuffix(".txt") })
        XCTAssertEqual(listing.file(at: "music/a/b/1.mp3")?.size, 17)
    }

    func testAFolderThatCannotBeListedGivesNoListing() throws {
        let folder = try iPod.addAlbum(category: nil, artist: "A", folder: "B", tracks: ["1.mp3"])
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        XCTAssertNil(DeviceMusicListing.read(musicFolder: iPod.root.appendingPathComponent("Music"), volumeRoot: iPod.root,
                                             isVolumeThere: { true }))
    }

    func testAStoppedReadingGivesNothing() throws {
        try iPod.addAlbum(category: nil, artist: "A", folder: "B", tracks: ["1.mp3"])
        let music = iPod.root.appendingPathComponent("Music")
        XCTAssertNil(DeviceMusicListing.read(musicFolder: music, volumeRoot: iPod.root, isVolumeThere: { true }, isCancelled: { true }))
        XCTAssertNil(DeviceSpaceUse.measure(volumeRoot: iPod.root, catalog: [], isVolumeThere: { true }, isCancelled: { true }))
    }

    func testNoMusicFolderIsEmptyAndNoVolumeIsNoListing() {
        let gone = mac.appendingPathComponent("gone")
        XCTAssertNil(DeviceMusicListing.read(musicFolder: gone.appendingPathComponent("Music"), volumeRoot: gone, isVolumeThere: { true }))
        XCTAssertEqual(DeviceMusicListing.read(musicFolder: mac.appendingPathComponent("Music"), volumeRoot: mac,
                                               isVolumeThere: { true })?.keys, [])
    }

    /// The folder a volume was mounted on can stay behind, empty.
    func testAFolderWithoutItsVolumeIsNoEmptyDevice() throws {
        let left = mac.appendingPathComponent("left")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        let music = left.appendingPathComponent("Music")
        XCTAssertNil(DeviceMusicListing.read(musicFolder: music, volumeRoot: left, isVolumeThere: { false }))
        var answers = [true, false]
        XCTAssertNil(DeviceMusicListing.read(musicFolder: music, volumeRoot: left, isVolumeThere: { answers.removeFirst() }),
                     "it went while it was read")
        XCTAssertFalse(DeviceFileExecutor.isVolume(nil, mountedAt: left))
        XCTAssertFalse(DeviceFileExecutor.isVolume("TEST-VOLUME", mountedAt: left))
        let start = URL(fileURLWithPath: "/")
        XCTAssertTrue(DeviceFileExecutor.isVolume(nil, mountedAt: start))
        XCTAssertTrue(DeviceFileExecutor.isVolume(DeviceFileExecutor.systemVolumeUUID(start), mountedAt: start))
        XCTAssertFalse(DeviceFileExecutor.isVolume("ANOTHER", mountedAt: start))
    }

    // MARK: Space

    func testSpaceIsCountedByKind() throws {
        try iPod.addFile("Music/A/song.mp3", Data(count: 100))
        try iPod.addFile("Music/Books/book.m4b", Data(count: 200))
        try iPod.addFile("Movies/Film.mpg", Data(count: 400))
        try iPod.addFile("Movies/Film.jpg", Data(count: 10))
        try iPod.addFile("TV Shows/Show/1.mpg", Data(count: 30))
        let catalog = [keepSong(iPod.root.path + "/Music/A/song.mp3", "Song"),
                       keepSong(iPod.root.path + "/Music/A/song.mp3", "Listed twice"),
                       keepSong(iPod.root.path + "/Music/Books/book.m4b", "Book"),
                       keepSong(iPod.root.path + "/Music/gone.mp3", "Gone")]
        let measured = DeviceSpaceUse.measuredFiles(volumeRoot: iPod.root, catalog: catalog)
        let use = DeviceSpaceUse(files: measured.files, videoBytes: measured.videoBytes, videos: measured.videos,
                                 capacity: 2000, free: 1000)
        XCTAssertEqual(use.videos, 2, "the poster is none")
        XCTAssertEqual([use.music, use.spokenWord, use.video, use.other, use.free], [100, 200, 440, 260, 1000])
        XCTAssertEqual(use.total, 2000)
        XCTAssertNotNil(DeviceSpaceUse.measure(volumeRoot: iPod.root, catalog: catalog, isVolumeThere: { true }))
        XCTAssertNil(DeviceSpaceUse.measure(volumeRoot: iPod.root, catalog: catalog, isVolumeThere: { false }))
        XCTAssertNil(DeviceSpaceUse.measure(volumeRoot: mac.appendingPathComponent("gone"), catalog: [], isVolumeThere: { true }))
    }
}
