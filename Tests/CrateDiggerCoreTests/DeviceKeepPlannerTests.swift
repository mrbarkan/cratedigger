import XCTest
@testable import CrateDiggerCore

private let iPod = URL(fileURLWithPath: "/Volumes/CDTEST")
private let volume = "KEEP-VOLUME"

func keepSong(_ path: String, _ title: String, artist: String = "Beach House", album: String = "Bloom",
              number: Int? = 1, seconds: Double = 240, albumArtist: String? = nil, genre: String? = nil,
              tags: [MetadataTagPair] = [], total: Int? = nil) -> LoadedTrack {
    var metadata = ConversionMetadata(title: title, artist: artist, album: album, trackNumber: number)
    metadata.albumArtist = albumArtist
    metadata.genre = genre
    metadata.customTagPairs = tags
    metadata.trackTotal = total
    return LoadedTrack(
        track: AudioTrack(fileURL: URL(fileURLWithPath: path), title: title, artist: artist, album: album,
                          durationSeconds: seconds, trackNumber: number),
        metadata: metadata)
}

/// A library, a device and what CrateDigger knows of it, all made up. Files
/// put on the device with `send` are ours, covered, and proven.
private struct World {
    var crates: [String: [LoadedTrack]] = [:]
    var ticked: [String] = []
    var library: [LoadedTrack] = []
    var device: [LoadedTrack] = []
    var files: [DeviceMusicListing.File] = []
    var sent: [DeviceFileRecord] = []
    var memory = DeviceKeepMemory()
    var notOnMac: Set<String> = []
    var protected: Set<String> = []
    var passedM15 = true
    var musicFolder = "Music"
    let session = UUID()

    static func source(_ crate: String) -> DeviceKeepSource { .list(KeptPlaylist(kind: .crate, name: crate)) }

    static func relative(_ track: LoadedTrack, ext: String = "m4a") -> String {
        "Music/\(track.track.artist)/\(track.track.album)/\(track.track.trackNumber ?? 0) \(track.track.title).\(ext)"
    }

    /// Puts a copy of `track` on the device, as an earlier sync would have.
    mutating func send(_ track: LoadedTrack, at path: String? = nil, covered: Bool = true, size: Int64 = 1000) {
        let path = path ?? Self.relative(track)
        device.append(keepSong(iPod.appendingPathComponent(path).path, track.track.title, artist: track.track.artist,
                               album: track.track.album, number: track.track.trackNumber,
                               seconds: track.track.durationSeconds, total: track.metadata.trackTotal))
        files.append(.init(relativePath: path, size: size))
        sent.append(DeviceFileRecord(relativePath: path, kind: .created, role: "audio", size: size,
                                     libraryPath: track.track.fileURL.path, volumeUUID: volume, sessionID: session))
        if covered {
            memory.covered[DeviceWritePolicy.key(forRelativePath: path)] =
                .init(libraryPath: track.track.fileURL.path, sentIn: session)
        }
    }

    var input: DeviceKeepPlanner.Input {
        var input = DeviceKeepPlanner.Input(volumeRoot: iPod, musicFolder: iPod.appendingPathComponent(musicFolder))
        input.rules = DeviceKeepRules(lists: ticked.map { KeptPlaylist(kind: .crate, name: $0) })
        for (name, tracks) in crates { input.tracks[Self.source(name)] = tracks }
        input.library = library
        input.volumeUUID = volume
        input.passedM15 = passedM15
        input.catalog = device
        // A look lists the music folder only.
        input.listing = DeviceMusicListing(files: files.filter {
            $0.relativePath.lowercased().hasPrefix(musicFolder.lowercased() + "/")
        })
        input.sent = sent
        var memory = memory
        for name in ticked where memory.sources[Self.source(name).memoryKey] == nil {
            memory.sources[Self.source(name).memoryKey] = crates[name]?.count
        }
        input.memory = .memory(memory)
        let (gone, locked) = (notOnMac, protected)
        input.libraryFile = { gone.contains($0) ? .missing : locked.contains($0) ? .copyProtected : .readable(bytes: 5000) }
        return input
    }
}

final class DeviceKeepPlannerTests: XCTestCase {
    private let myth = keepSong("/Lib/Bloom/01.flac", "Myth", number: 1, seconds: 258)
    private let wild = keepSong("/Lib/Bloom/02.flac", "Wild", number: 2, seconds: 298)
    private let zebra = keepSong("/Lib/Teen Dream/01.flac", "Zebra", album: "Teen Dream", number: 1, seconds: 291)

    /// Three tracks sent and covered, of which the ticked crate now wants
    /// only Zebra: Myth and Wild are to go.
    private func unticked() -> World {
        var world = World()
        world.library = [myth, wild, zebra]
        world.ticked = ["Jazz"]
        world.crates = ["Jazz": [zebra]]
        for track in world.library { world.send(track) }
        return world
    }

    private func removed(_ input: DeviceKeepPlanner.Input) -> [String] {
        DeviceKeepPlanner.plan(input).toRemove.map(\.track.track.title).sorted()
    }

    private func assertStops(_ input: DeviceKeepPlanner.Input, _ stop: DeviceKeepRemovalStop,
                             file: StaticString = #filePath, line: UInt = #line) {
        let plan = DeviceKeepPlanner.plan(input)
        XCTAssertEqual(plan.stops, [stop], file: file, line: line)
        XCTAssertEqual(plan.toRemove, [], file: file, line: line)
    }

    private func assertKept(_ world: World, _ reason: DeviceKeepReason, file: StaticString = #filePath, line: UInt = #line) {
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.stops, [], file: file, line: line)
        XCTAssertEqual(plan.toRemove.map(\.track.track.title), ["Wild"], "only the other file goes", file: file, line: line)
        XCTAssertEqual(plan.kept[iPod.path + "/" + World.relative(myth)], reason, file: file, line: line)
    }

    // MARK: What goes

    func testWhatNoTickWantsAnyMoreGoes() {
        let plan = DeviceKeepPlanner.plan(unticked().input)
        XCTAssertEqual(plan.stops, [])
        XCTAssertEqual(plan.toRemove.map(\.track.track.title), ["Myth", "Wild"])
        XCTAssertEqual(plan.toRemove.first?.libraryPaths, ["/Lib/Bloom/01.flac"])
        XCTAssertEqual(plan.toRemove.first?.bytes, 1000)
        XCTAssertEqual(plan.toAdd.count, 0)
        XCTAssertEqual(plan.wantedCount, 1)
    }

    /// By its first tick, so what the ticks add is what the sync adds.
    func testEachNewTrackIsCountedForOneTick() {
        var world = World()
        world.library = [myth, wild, zebra]
        world.ticked = ["Dream Pop", "Jazz"]
        world.crates = ["Dream Pop": [myth, wild], "Jazz": [wild, zebra]]
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toAdd.count, 3)
        XCTAssertEqual(plan.askedForBy, ["/Lib/Bloom/01.flac": World.source("Dream Pop"), "/Lib/Bloom/02.flac": World.source("Dream Pop"),
                                         "/Lib/Teen Dream/01.flac": World.source("Jazz")])
    }

    func testUntilM15IsPassedOneAlbumGoesAtATime() {
        var world = unticked()
        world.ticked = ["Mix"]
        let other = keepSong("/Lib/Depression Cherry/01.flac", "Levitation", album: "Depression Cherry", seconds: 354)
        world.library.append(other)
        world.crates = ["Mix": [other]]
        XCTAssertEqual(removed(world.input), ["Myth", "Wild", "Zebra"])
        world.passedM15 = false
        var plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toRemove.map(\.track.track.title).sorted(), ["Myth", "Wild"], "the whole of one album")
        XCTAssertEqual(plan.heldBack, 1)
        world.crates = ["Mix": [other, zebra]]
        plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toRemove.count, 2)
        XCTAssertEqual(plan.heldBack, 0)
    }

    func testOnlyWhatWasConfirmedAndIsStillAskedForGoes() {
        var world = unticked()
        let confirmed = DeviceKeepPlanner.plan(world.input).toRemove
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).removals(confirmed: confirmed).count, 2)
        world.crates["Jazz"]?.append(myth)
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).removals(confirmed: confirmed).map(\.track.track.title), ["Wild"],
                       "ticked again since")
        var input = world.input
        input.isLibraryConnected = false
        XCTAssertEqual(DeviceKeepPlanner.plan(input).removals(confirmed: confirmed), [], "a stop came up since")
        XCTAssertEqual(DeviceKeepPlanner.plan(unticked().input).removals(confirmed: []), [], "nothing was confirmed")
    }

    func testASyncHasSomethingToNoteUntilItsMemoryIsSaved() {
        var world = World()
        world.library = [zebra]
        world.ticked = ["Jazz"]
        world.crates = ["Jazz": [zebra]]
        world.send(zebra, covered: false)
        var input = world.input
        input.memory = .memory(DeviceKeepMemory())
        let plan = DeviceKeepPlanner.plan(input)
        XCTAssertEqual(plan.toAdd.count, 0)
        XCTAssertTrue(plan.changesMemory)
        input.memory = .memory(plan.memory)
        XCTAssertFalse(DeviceKeepPlanner.plan(input).changesMemory)
        input.memory = .newer
        XCTAssertFalse(DeviceKeepPlanner.plan(input).changesMemory, "never written over, so never waiting")
        input.memory = .damaged
        XCTAssertTrue(DeviceKeepPlanner.plan(input).changesMemory)
        input.volumeUUID = nil
        XCTAssertFalse(DeviceKeepPlanner.plan(input).changesMemory, "not saved for a volume that could be another one")
        input.rules = DeviceKeepRules()
        XCTAssertFalse(DeviceKeepPlanner.plan(input).changesMemory)
    }

    func testNothingTickedIsOffAndChangesNothing() {
        var world = unticked()
        world.ticked = []
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertTrue(plan.isOff)
        XCTAssertEqual(plan.toRemove, [])
        XCTAssertEqual(plan.toAdd.count, 0)
        XCTAssertEqual(plan.memory, world.memory)
    }

    // MARK: One file stays

    func testAFileStillTickedStays() {
        var world = unticked()
        world.crates["Jazz"] = [zebra, myth]
        XCTAssertEqual(removed(world.input), ["Wild"])
    }

    func testAFileTickedByASecondSourceStays() {
        var world = unticked()
        world.ticked = ["Jazz", "Other"]
        world.crates["Other"] = [myth]
        XCTAssertEqual(removed(world.input), ["Wild"])
    }

    func testAFileWaitingInTheQueueStays() {
        var input = unticked().input
        input.queued = [myth]
        XCTAssertEqual(removed(input), ["Wild"])
    }

    func testAFileTheTicksNeverCoveredStays() {
        var world = unticked()
        world.memory.covered[DeviceWritePolicy.key(forRelativePath: World.relative(myth))] = nil
        XCTAssertEqual(removed(world.input), ["Wild"])
    }

    func testAFileNotInTheJournalStays() {
        var world = unticked()
        world.sent.removeAll { $0.relativePath == World.relative(myth) }
        assertKept(world, .notSentByCrateDigger)
    }

    func testAFileOfAnotherOrAnUnnamedVolumeStays() {
        for uuid in ["OTHER", nil] {
            var world = unticked()
            world.sent[0] = DeviceFileRecord(relativePath: World.relative(myth), kind: .created, role: "audio", size: 1000,
                                             libraryPath: myth.track.fileURL.path, volumeUUID: uuid, sessionID: world.session)
            assertKept(world, .notSentByCrateDigger)
        }
    }

    func testAJournalRecordThatIsNotAnAudioWriteProvesNothing() {
        for (kind, role) in [(DeviceFileRecord.Kind.deleted, "audio"), (.tempIntent, "audio"), (.created, "cover")] {
            var world = unticked()
            world.sent[0] = DeviceFileRecord(relativePath: World.relative(myth), kind: kind, role: role, size: 1000,
                                             volumeUUID: volume, sessionID: world.session)
            assertKept(world, .notSentByCrateDigger)
        }
    }

    func testAFileOfAnotherSizeStays() {
        var world = unticked()
        world.files[0] = .init(relativePath: World.relative(myth), size: 999)
        assertKept(world, .changedOnDevice)
    }

    func testAFileWhoseSizeWasNeverRecordedStays() {
        var world = unticked()
        world.sent[0] = DeviceFileRecord(relativePath: World.relative(myth), kind: .created, role: "audio",
                                         volumeUUID: volume, sessionID: world.session)
        assertKept(world, .changedOnDevice)
    }

    func testSomethingThatIsNotARegularFileStays() {
        var world = unticked()
        world.files[0] = .init(relativePath: World.relative(myth), size: nil)
        assertKept(world, .changedOnDevice)
    }

    /// The size says nothing when a tag was edited in place.
    func testAFileWrittenToSinceStays() {
        var world = unticked()
        world.files[0] = .init(relativePath: World.relative(myth), size: 1000, modified: Date().addingTimeInterval(3 * 86_400))
        assertKept(world, .changedOnDevice)
        // FAT keeps local time: the same date can read hours off.
        world.files[0] = .init(relativePath: World.relative(myth), size: 1000, modified: Date().addingTimeInterval(12 * 3600))
        XCTAssertEqual(removed(world.input), ["Myth", "Wild"])
    }

    /// Finder keeps a file's own date, so one put in its place can be older.
    func testAFileWithAnotherDateThanTheOneWrittenStays() {
        var world = unticked()
        let written = Date(timeIntervalSince1970: 1_700_000_000)
        let old = world.sent[0]
        world.sent[0] = DeviceFileRecord(relativePath: old.relativePath, kind: .created, role: "audio", size: old.size,
                                         libraryPath: old.libraryPath, volumeUUID: volume, sessionID: old.sessionID,
                                         modified: written)
        func dated(_ seconds: TimeInterval) -> World {
            var copy = world
            copy.files[0] = .init(relativePath: World.relative(myth), size: 1000, modified: written.addingTimeInterval(seconds))
            return copy
        }
        for seconds: TimeInterval in [-400 * 86_400, -100, 60, 86_400] { assertKept(dated(seconds), .changedOnDevice) }
        // FAT rounds to two seconds, and a change of time zone shifts it.
        for seconds: TimeInterval in [0, -1, 2, 3600, -5 * 3600 - 1, 5.5 * 3600] {
            XCTAssertEqual(removed(dated(seconds).input), ["Myth", "Wild"], "\(seconds)")
        }
    }

    func testTwoFilesUnderOneFATNameStay() {
        var world = unticked()
        world.files.append(.init(relativePath: World.relative(myth).uppercased(), size: 1000))
        assertKept(world, .changedOnDevice)
    }

    func testAFileSentAgainSinceStays() {
        var world = unticked()
        world.sent.append(DeviceFileRecord(relativePath: World.relative(myth), kind: .replaced, role: "audio", size: 1000,
                                           libraryPath: myth.track.fileURL.path, volumeUUID: volume, sessionID: UUID(),
                                           date: Date().addingTimeInterval(60)))
        assertKept(world, .replacedSince)
    }

    func testAFileWhoseLibraryTrackIsGoneStays() {
        var world = unticked()
        world.library.removeAll { $0.track.title == "Myth" }
        assertKept(world, .libraryTrackGone)
    }

    func testAFileWhoseLibraryFileIsNotOnTheMacStays() {
        var world = unticked()
        world.notOnMac = [myth.track.fileURL.path]
        assertKept(world, .libraryTrackGone)
    }

    func testAFileWhoseLibraryPathHoldsAnotherRecordingStays() {
        var world = unticked()
        world.library[0] = keepSong(myth.track.fileURL.path, "Something Else", number: 1, seconds: 100)
        assertKept(world, .libraryTrackGone)
    }

    func testWithoutALengthTheTitleHasToAgree() {
        var world = unticked()
        world.library[0] = keepSong(myth.track.fileURL.path, "Something Else", number: 1, seconds: 0)
        assertKept(world, .libraryTrackGone)
    }

    func testBothLibraryPathsHaveToBeThereWhenTheyDiffer() {
        var world = unticked()
        let key = DeviceWritePolicy.key(forRelativePath: World.relative(myth))
        world.memory.covered[key] = .init(libraryPath: "/Lib/gone.flac", sentIn: world.session)
        assertKept(world, .libraryTrackGone)
    }

    func testTheOnlyCopyOnTheDeviceIsNotItsOwnProof() {
        var world = unticked()
        world.library.append(world.device[0])
        assertKept(world, .isTheLibraryFile)
    }

    func testAFileSentFromATrackOnTheDeviceStays() {
        var world = unticked()
        let onDevice = keepSong(iPod.path + "/Backup/Myth.flac", "Myth", number: 1, seconds: 258)
        world.library[0] = onDevice
        world.sent[0].setLibraryPath(onDevice.track.fileURL.path, volume)
        world.memory.covered[DeviceWritePolicy.key(forRelativePath: World.relative(myth))] =
            .init(libraryPath: onDevice.track.fileURL.path, sentIn: world.session)
        assertKept(world, .libraryTrackGone)
    }

    // MARK: Copies, tags and replacements

    func testAnotherCopyOfATickedTrackKeepsTheFile() {
        var world = unticked()
        let mp3 = keepSong("/Lib/MP3/Bloom/01.mp3", "Myth", number: 1, seconds: 258)
        world.library.append(mp3)
        world.crates["Jazz"] = [zebra, mp3]
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toRemove.map(\.track.track.title), ["Wild"])
        XCTAssertEqual(plan.toAdd.count, 0, "the FLAC's copy is already there")
    }

    func testOneOfTwoLibraryCopiesIsSentAndItIsTheBetter() {
        var world = World()
        let mp3 = keepSong("/Lib/MP3/Bloom/01.mp3", "Myth", number: 1, seconds: 258)
        world.library = [mp3, myth]
        world.ticked = ["Jazz"]
        world.crates = ["Jazz": [mp3, myth]]
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).toAdd.map(\.track.fileURL.path), [myth.track.fileURL.path])
        world.notOnMac = [myth.track.fileURL.path]
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).toAdd.map(\.track.fileURL.path), [mp3.track.fileURL.path],
                       "the one that can be sent")
    }

    /// Nothing is sent for a ticked track the device's file already stands
    /// for, so that file may not go either.
    func testAFileThatCountsAsTheTickedTrackStays() {
        var world = unticked()
        let remaster = keepSong("/Lib/Remaster/01.flac", "Myth (2022 Remaster)", number: 1, seconds: 258)
        world.library.append(remaster)
        world.crates["Jazz"] = [zebra, remaster]
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toRemove.map(\.track.track.title), ["Wild"])
        XCTAssertEqual(plan.toAdd.count, 0)

        world.crates["Jazz"] = [zebra]
        var input = world.input
        input.queued = [remaster]
        XCTAssertEqual(removed(input), ["Wild"], "the same for one waiting in the queue")
    }

    func testARetaggedTrackIsNeitherRemovedNorSentAgain() {
        var world = unticked()
        let retagged = keepSong(myth.track.fileURL.path, "Myth (Remastered)", artist: "B.H.", album: "Bloom Deluxe",
                                number: 9, seconds: 258)
        world.library[0] = retagged
        world.crates["Jazz"] = [zebra, retagged]
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toRemove.map(\.track.track.title), ["Wild"])
        XCTAssertEqual(plan.toAdd.count, 0)
        XCTAssertNotNil(plan.memory.covered[DeviceWritePolicy.key(forRelativePath: World.relative(myth))])
    }

    func testABetterVersionOnTheDeviceIsCoveredAfreshBeforeItCanGo() {
        var world = unticked()
        world.crates["Jazz"] = [zebra, myth]
        let resent = UUID()
        world.sent[0] = DeviceFileRecord(relativePath: World.relative(myth), kind: .replaced, role: "audio", size: 1000,
                                         libraryPath: myth.track.fileURL.path, volumeUUID: volume, sessionID: resent)
        var input = world.input
        input.copiedForTicks = [DeviceWritePolicy.key(forRelativePath: World.relative(myth))]
        let plan = DeviceKeepPlanner.plan(input)
        XCTAssertEqual(plan.toRemove.map(\.track.track.title), ["Wild"])
        world.memory = plan.memory
        world.crates["Jazz"] = [zebra]
        XCTAssertEqual(removed(world.input), ["Myth", "Wild"], "covered now, so it can go")
        XCTAssertEqual(world.memory.covered[DeviceWritePolicy.key(forRelativePath: World.relative(myth))]?.sentIn, resent)
    }

    func testDuplicatesOnTheDeviceAllStayWhileTheTrackIsTicked() {
        var world = unticked()
        world.send(myth, at: "Music/Old/Myth.mp3")
        world.crates["Jazz"] = [zebra, myth]
        XCTAssertEqual(removed(world.input), ["Wild"])
    }

    // MARK: Nothing goes at all

    func testRemovalIsOffWithTheLibraryDisconnected() {
        var input = unticked().input
        input.isLibraryConnected = false
        assertStops(input, .libraryDisconnected)
    }

    func testRemovalIsOffWithoutAVolumeMatch() {
        var input = unticked().input
        input.volumeUUID = nil
        assertStops(input, .notMatchedByVolumeID)
    }

    func testRemovalIsOffWhenSomeTicksCouldNotBeRead() {
        var input = unticked().input
        input.rules.isIncomplete = true
        assertStops(input, .ticksIncomplete)
    }

    func testRemovalIsOffWhenTheMemoryCannotBeRead() {
        var input = unticked().input
        input.memory = .damaged
        assertStops(input, .memoryDamaged)
        input.memory = .newer
        assertStops(input, .memoryFromNewerVersion)
    }

    func testRemovalIsOffWhenATickedListIsNotFound() {
        var world = unticked()
        world.ticked = ["Jazz", "Gone"]
        assertStops(world.input, .sourceNotFound(World.source("Gone")))
    }

    func testACrateRenamedOutsideTheAppStopsRemoval() {
        var world = unticked()
        world.crates = ["Jazz Records": [zebra]]
        assertStops(world.input, .sourceNotFound(World.source("Jazz")))
    }

    func testACrateWhoseCaseChangedStillKnowsItHadTracks() {
        var world = unticked()
        world.memory.sources["crate:jazz"] = 3
        world.ticked = ["JAZZ"]
        world.crates = ["JAZZ": []]
        assertStops(world.input, .sourceEmptied(World.source("JAZZ")))
    }

    func testRemovalIsOffWhenAListThatHadTracksIsEmptyUntilItIsUnticked() {
        var world = unticked()
        world.memory.sources[World.source("Jazz").memoryKey] = 1
        world.crates["Jazz"] = []
        assertStops(world.input, .sourceEmptied(World.source("Jazz")))
        // And again at the next sync: the old count is kept.
        world.memory = DeviceKeepPlanner.plan(world.input).memory
        assertStops(world.input, .sourceEmptied(World.source("Jazz")))
    }

    func testAnEmptyListSeenForTheFirstTimeStopsOneSyncOnly() {
        var world = unticked()
        world.ticked = ["Jazz", "New"]
        world.crates["New"] = []
        var input = world.input
        guard case .memory(var memory) = input.memory else { return XCTFail() }
        memory.sources[World.source("New").memoryKey] = nil
        input.memory = .memory(memory)
        assertStops(input, .sourceEmptied(World.source("New")))
        input.memory = .memory(DeviceKeepPlanner.plan(input).memory)
        XCTAssertEqual(removed(input), ["Myth", "Wild"])
    }

    func testAListWithLostEntriesStopsRemoval() {
        var world = unticked()
        world.crates["Jazz"] = [zebra, keepSong("/Old Place/Bloom/01.flac", "01", album: "", number: nil, seconds: 0)]
        XCTAssertEqual(removed(world.input), ["Myth", "Wild"], "a file that is there and not in the library is no loss")
        world.notOnMac = ["/Old Place/Bloom/01.flac"]
        assertStops(world.input, .sourceIncomplete(World.source("Jazz")))
        world.notOnMac = [zebra.track.fileURL.path]
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).stops, [], "the library knows this one is missing")
    }

    func testATickedListSpellingAPathInOtherCaseKeepsItsTrack() {
        var world = unticked()
        world.crates["Jazz"] = [zebra, keepSong("/lib/bloom/01.FLAC", "01", artist: "", album: "", number: nil, seconds: 0)]
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(removed(world.input), ["Wild"])
        XCTAssertEqual(plan.toAdd.count, 0)
        XCTAssertEqual(plan.notInLibrary.count, 0)
    }

    func testAListedFileOutsideTheLibraryIsReported() {
        var world = unticked()
        world.crates["Jazz"] = [zebra, keepSong("/Downloads/Demo.flac", "Demo", album: "", number: nil, seconds: 0)]
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.notInLibrary.map(\.track.title), ["Demo"])
        XCTAssertEqual(plan.toAdd.count, 0)
        XCTAssertTrue(DeviceKeepText.notes(plan, deviceName: "IPOD").contains { $0.contains("not in your library") })
    }

    func testRemovalIsOffWhenTheCatalogIsNotTheDisk() {
        var extra = unticked()
        extra.files.append(.init(relativePath: "Music/New.mp3", size: 5))
        assertStops(extra.input, .catalogOutOfDate)

        var missing = unticked()
        missing.files.removeLast()
        assertStops(missing.input, .catalogOutOfDate)

        var unread = unticked().input
        unread.listing = nil
        assertStops(unread, .catalogOutOfDate)
        XCTAssertEqual(DeviceKeepPlanner.plan(unread).memory.covered.count, 3, "an unread device forgets nothing")
    }

    func testACatalogOfAnotherMountPointStopsRemoval() {
        var input = unticked().input
        input.volumeRoot = URL(fileURLWithPath: "/Volumes/CDTEST 1")
        input.musicFolder = input.volumeRoot.appendingPathComponent("Music")
        XCTAssertTrue(DeviceKeepPlanner.plan(input).stops.contains(.catalogOutOfDate))
        XCTAssertEqual(removed(input), [])
    }

    func testAdditionsGoOnWhileRemovalIsOff() {
        var world = unticked()
        let lazuli = keepSong("/Lib/Bloom/03.flac", "Lazuli", number: 3, seconds: 302)
        world.library.append(lazuli)
        world.ticked = ["Jazz", "Gone"]
        world.crates["Jazz"] = [lazuli]
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).toAdd.map(\.track.title), ["Lazuli"])
    }

    // MARK: To add

    func testOnlyWhatCanBeSentIsAdded() {
        var world = World()
        let outside = keepSong("/Elsewhere/x.mp3", "Not In Library", number: 7)
        world.library = [myth, wild, zebra]
        world.ticked = ["Jazz"]
        world.crates = ["Jazz": [myth, wild, zebra, outside]]
        world.notOnMac = [wild.track.fileURL.path]
        world.protected = [zebra.track.fileURL.path]
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toAdd.map(\.track.title), ["Myth"])
        XCTAssertEqual(plan.missingOnMac.map(\.track.title), ["Wild"])
        XCTAssertEqual(plan.copyProtected.map(\.track.title), ["Zebra"])
    }

    /// Ten tracks on the device of an album the library now has twelve of.
    private func grown(_ title: (Int) -> String = { "Song \($0)" }, totals: (Int) -> Int = { _ in 12 }) -> (World, [LoadedTrack]) {
        var world = World()
        let tracks = (1...12).map {
            keepSong("/Lib/Bloom/\($0).flac", title($0), number: $0, seconds: 100 + Double($0), total: totals($0))
        }
        world.library = tracks
        world.ticked = ["Jazz"]
        world.crates = ["Jazz": tracks]
        for number in 1...10 {
            world.send(keepSong("/Lib/Bloom/\(number).flac", "Song \(number)", number: number, seconds: 100 + Double(number), total: 10))
        }
        return (world, tracks)
    }

    /// The review's Replace takes the whole of the device's album away, so
    /// the whole of it has to be there to take its place.
    func testAnotherReleaseIsSentWhole() {
        let (world, tracks) = grown()
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toAdd.map(\.track.fileURL), tracks.map(\.track.fileURL))
        let review = DeviceTransferMatcher().compare(sending: plan.toAdd + plan.toCompare, catalog: world.device,
                                                     settings: world.input.settings, leftAlone: [])
        XCTAssertEqual(review.map(\.sent.count), [12])
        XCTAssertTrue(review[0].differences.contains(.differentRelease))
        XCTAssertEqual(plan.toRemove, [])
    }

    func testAnotherReleaseThatCannotBeSentWholeWaits() {
        for isProtected in [false, true] {
            var (world, tracks) = grown()
            if isProtected { world.protected = [tracks[0].track.fileURL.path] } else { world.notOnMac = [tracks[0].track.fileURL.path] }
            let plan = DeviceKeepPlanner.plan(world.input)
            XCTAssertEqual(plan.toAdd.count, 0)
            XCTAssertEqual(plan.waiting.map(\.track.title), ["Song 11", "Song 12"])
            XCTAssertEqual(DeviceKeepText.notes(plan, deviceName: "IPOD").count, 1)
        }
    }

    /// Only the two new tracks carry the new total: with the others they fill
    /// a gap, and alone they would read as another release.
    func testNewTracksThatAloneReadAsAnotherReleaseAreComparedWithTheRest() {
        let (world, _) = grown(totals: { $0 > 10 ? 12 : 10 })
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toAdd.map(\.track.title), ["Song 11", "Song 12"])
        XCTAssertEqual(plan.toCompare.count, 10)
        let review = DeviceTransferMatcher().compare(sending: plan.toAdd + plan.toCompare, catalog: world.device,
                                                     settings: world.input.settings, leftAlone: [])
        XCTAssertEqual(review.map(\.status), [.gaps])
        XCTAssertEqual(review[0].missing.map(\.track.title), ["Song 11", "Song 12"])
    }

    func testAnotherReleaseWithNothingMissingSendsNothing() {
        var (world, tracks) = grown()
        world.crates["Jazz"] = Array(tracks.prefix(10))
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toAdd.count + plan.toCompare.count, 0)
    }

    func testAPlainGapIsFilledWithTheMissingTracksOnly() {
        let (world, _) = grown(totals: { _ in 10 })
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toAdd.map(\.track.title), ["Song 11", "Song 12"])
        XCTAssertEqual(plan.toCompare.count, 0)
    }

    func testATrackInTwoTickedListsIsAddedOnce() {
        var world = World()
        world.library = [myth]
        world.ticked = ["A", "B"]
        world.crates = ["A": [myth], "B": [myth]]
        let plan = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(plan.toAdd.count, 1)
        XCTAssertEqual(plan.wantedCount, 1)
    }

    // MARK: Coverage

    func testOnlyOurOwnUnchangedFilesBecomeCovered() {
        var world = World()
        world.library = [myth, wild, zebra]
        world.ticked = ["Jazz"]
        world.crates = ["Jazz": [myth, wild, zebra]]
        for track in world.library { world.send(track, covered: false) }
        world.sent.removeAll { $0.relativePath == World.relative(wild) } // the owner's own file
        world.files[2] = .init(relativePath: World.relative(zebra), size: 7) // changed since
        var input = world.input
        XCTAssertEqual(DeviceKeepPlanner.plan(input).memory.covered, [:], "sent by hand, whatever is ticked since")
        input.copiedForTicks = Set(world.library.map { DeviceWritePolicy.key(forRelativePath: World.relative($0)) })
        XCTAssertEqual(DeviceKeepPlanner.plan(input).memory.covered.map(\.value.libraryPath), [myth.track.fileURL.path])
    }

    func testMusicSentByHandIsNeverRemovedThoughItWasTicked() {
        var world = unticked()
        world.memory.covered[DeviceWritePolicy.key(forRelativePath: World.relative(myth))] = nil
        world.crates["Jazz"] = [zebra, myth, wild]
        let ticked = DeviceKeepPlanner.plan(world.input)
        XCTAssertEqual(ticked.sentByHand, [myth.track.fileURL.path])
        world.memory = ticked.memory
        world.crates["Jazz"] = [zebra]
        XCTAssertEqual(removed(world.input), ["Wild"])
    }

    // MARK: A sync that was cut off

    /// Myth and Wild were copied for their tick, and Zebra was to be, when
    /// the device or the app went.
    private func cutOff() -> World {
        var world = World()
        world.library = [myth, wild, zebra]
        world.ticked = ["Jazz"]
        world.crates = ["Jazz": [myth, wild, zebra]]
        for track in [myth, wild] { world.send(track, covered: false) }
        for track in world.library {
            world.memory.expected[DeviceWritePolicy.key(forRelativePath: World.relative(track))] =
                .init(libraryPath: track.track.fileURL.path, sentIn: world.session)
        }
        return world
    }

    func testWhatACutOffSyncCopiedIsCoveredByTheNextLook() {
        var world = cutOff()
        let plan = DeviceKeepPlanner.plan(world.input)
        let arrived = [myth, wild].map { DeviceWritePolicy.key(forRelativePath: World.relative($0)) }.sorted()
        XCTAssertEqual(plan.arrived.keys.sorted(), arrived)
        XCTAssertEqual(plan.memory.covered.keys.sorted(), arrived)
        XCTAssertEqual(plan.memory.expected.count, 1, "Zebra may still be found by a look that sees it")
        XCTAssertEqual(plan.sentByHand, [])
        XCTAssertTrue(plan.changesMemory)

        world.crates["Jazz"] = [zebra]
        XCTAssertEqual(removed(world.input), ["Myth", "Wild"], "counted before any sync has noted them")
        var input = world.input
        input.endsSync = true
        XCTAssertEqual(DeviceKeepPlanner.plan(input).memory.expected, [:], "Zebra never came")
    }

    func testNothingIsCoveredOrForgottenWithoutAListing() {
        let world = cutOff()
        var input = world.input
        input.listing = nil
        input.endsSync = true
        let plan = DeviceKeepPlanner.plan(input)
        XCTAssertEqual(plan.arrived, [:])
        XCTAssertEqual(plan.memory.covered, [:])
        XCTAssertEqual(plan.memory.expected, world.memory.expected)
    }

    /// Only the very write the sync set out to make: not the owner's file, one
    /// changed since, one of another session, of another library track, or on
    /// another disk.
    func testOnlyTheExpectedWriteBecomesCovered() {
        let key = DeviceWritePolicy.key(forRelativePath: World.relative(myth))
        func covers(_ change: (inout World) -> Void) -> Bool {
            var world = cutOff()
            change(&world)
            return DeviceKeepPlanner.plan(world.input).memory.covered[key] != nil
        }
        XCTAssertTrue(covers { _ in })
        XCTAssertFalse(covers { $0.sent.removeFirst() })
        XCTAssertFalse(covers { $0.files[0] = .init(relativePath: World.relative(self.myth), size: 7) })
        XCTAssertFalse(covers { $0.memory.expected[key] = .init(libraryPath: self.myth.track.fileURL.path, sentIn: UUID()) })
        XCTAssertFalse(covers { $0.memory.expected[key] = .init(libraryPath: "/Lib/Other.flac", sentIn: $0.session) })
        XCTAssertFalse(covers { $0.library.removeFirst() })
        XCTAssertFalse(covers {
            $0.sent[0] = DeviceFileRecord(relativePath: World.relative(self.myth), kind: .created, role: "audio", size: 1000,
                                          libraryPath: self.myth.track.fileURL.path, volumeUUID: "OTHER", sessionID: $0.session)
        })
    }

    func testAFileThatWentIsForgotten() {
        var world = unticked()
        world.device.removeFirst()
        world.files.removeFirst()
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).memory.covered.count, 2)
    }

    // MARK: Property

    // MARK: Another music folder

    /// A sync into another folder and back: what the first one copied is
    /// still known, was never offered for removal while the folder was
    /// another, and goes when it is unticked in its own folder again.
    func testWhatLiesOutsideTheMusicFolderIsRemembered() {
        var world = unticked()
        world.crates = ["Jazz": [myth, wild, zebra]]
        let before = world.memory.covered

        world.musicFolder = "Songs"
        world.crates = ["Jazz": [zebra]]
        for endsSync in [false, true] {
            var input = world.input
            input.endsSync = endsSync
            let away = DeviceKeepPlanner.plan(input)
            XCTAssertEqual(away.toRemove, [], "nothing outside the music folder is offered")
            XCTAssertEqual(away.memory.covered, before)
        }
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).toAdd.map(\.track.title), ["Zebra"])

        world.memory = DeviceKeepPlanner.plan(world.input).memory
        world.musicFolder = "Music"
        XCTAssertEqual(removed(world.input), ["Myth", "Wild"])
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).toAdd.count, 0)
    }

    /// The journal is all that can speak for a file no look lists.
    func testWhatTheJournalNoLongerProvesOutsideTheMusicFolderIsForgotten() {
        var world = unticked()
        world.musicFolder = "Songs"
        let gone = DeviceWritePolicy.key(forRelativePath: World.relative(myth))
        let again = DeviceWritePolicy.key(forRelativePath: World.relative(wild))
        world.sent.removeAll { $0.relativeKey == gone }
        world.sent.append(DeviceFileRecord(relativePath: World.relative(wild), kind: .replaced, role: "audio", size: 1000,
                                           libraryPath: "/Lib/Bloom/02.flac", volumeUUID: volume, sessionID: UUID()))
        let kept = DeviceKeepPlanner.plan(world.input).memory.covered
        XCTAssertNil(kept[gone])
        XCTAssertNil(kept[again], "written again since, by hand")
        XCTAssertEqual(kept.count, 1)
    }

    /// What a cut off sync set out to copy into the other folder waits there
    /// for its look, also past the end of a sync in this one.
    func testWhatWasExpectedOutsideTheMusicFolderIsStillExpected() {
        var world = World()
        world.library = [myth, zebra]
        world.ticked = ["Jazz"]
        world.crates = ["Jazz": [myth, zebra]]
        world.send(myth, covered: false)
        let key = DeviceWritePolicy.key(forRelativePath: World.relative(myth))
        let expected = DeviceKeepMemory.Covered(libraryPath: myth.track.fileURL.path, sentIn: world.session)
        world.memory.expected = [key: expected, "music/never/came.m4a": expected]

        world.musicFolder = "Songs"
        var input = world.input
        input.endsSync = true
        world.memory = DeviceKeepPlanner.plan(input).memory
        XCTAssertEqual(world.memory.expected, [key: expected], "what the journal does not know never came")
        XCTAssertEqual(world.memory.covered, [:])

        world.musicFolder = "Music"
        XCTAssertEqual(DeviceKeepPlanner.plan(world.input).memory.covered[key], expected)
    }

    /// The kind and the layout only change where new files go: what was
    /// copied stays known, and is not copied again.
    func testAnotherKindOrLayoutForgetsNothing() {
        var world = unticked()
        world.crates = ["Jazz": [myth, wild, zebra]]
        var profile = ExternalDeviceProfile.genericStorage(name: "Player")
        profile.setKind(.rockboxIPod)
        for layout in RockboxLayoutPreset.allCases {
            var input = world.input
            input.settings = profile.transferSettings
            input.settings.mode = .copyOriginals
            if let template = layout.template { input.settings.templateConfig = template }
            input.settings.folderStructureMode = .metadataTemplate
            input.endsSync = true
            let plan = DeviceKeepPlanner.plan(input)
            XCTAssertEqual(plan.memory.covered, world.memory.covered, "\(layout)")
            XCTAssertEqual(plan.toAdd.count, 0, "\(layout)")
            XCTAssertEqual(plan.toRemove, [], "\(layout)")
        }
    }

    /// Over many made-up libraries, rules and devices: nothing CrateDigger
    /// did not send, that the ticks never covered, or that is still wanted is
    /// ever in the removal list. The facts are worked out here from how each
    /// file was made, not by asking the planner.
    func testNoWorldRemovesWhatItMustNot() {
        var random = SplitMix(state: 20_261_224)
        var removals = 0, cleanWorlds = 0
        for round in 0..<600 {
            var world = World()
            for artist in 0..<3 {
                for album in 0..<2 {
                    for number in 1...4 {
                        let title = "Song \(artist)\(album)\(number)"
                        let seconds = 100 + Double(artist * 100 + album * 40 + number * 7)
                        world.library.append(keepSong("/Lib/\(artist)/\(album)/\(number).flac", title, artist: "Artist \(artist)",
                                                      album: "Album \(artist)\(album)", number: number, seconds: seconds))
                        if random.chance(4) {
                            world.library.append(keepSong("/Lib/mp3/\(artist)/\(album)/\(number).mp3", title, artist: "Artist \(artist)",
                                                          album: "Album \(artist)\(album)", number: number, seconds: seconds))
                        }
                    }
                }
            }
            let all = world.library
            for name in ["A", "B", "C"] { world.crates[name] = all.filter { _ in random.chance(4) } }
            world.ticked = ["A", "B", "C"].filter { _ in random.chance(2) }

            /// Device paths a removal list may hold, by construction.
            var mayGo = Set<String>()
            let wanted = world.ticked.flatMap { world.crates[$0] ?? [] }
            let wantedSongs = Set(wanted.map { $0.track.album + "|" + $0.track.title })
            let wantedPaths = Set(wanted.map(\.track.fileURL.path))
            for (index, original) in all.enumerated() where random.chance(2) {
                // Retagged on the device by some other tool, now and then.
                var copy = original
                if random.chance(8) {
                    copy = keepSong(original.track.fileURL.path, "Renamed \(index)", artist: "Else", album: "Other",
                                    number: index, seconds: original.track.durationSeconds)
                }
                let path = "Music/\(index)/\(copy.track.title).m4a"
                let covered = random.chance(2) || random.chance(2)
                world.send(copy, at: path, covered: covered)
                var ok = covered
                switch random.next(12) {
                case 0: world.sent.removeLast(); ok = false
                case 1: world.files[world.files.count - 1] = .init(relativePath: path, size: 1); ok = false
                case 2:
                    world.sent[world.sent.count - 1] = DeviceFileRecord(
                        relativePath: path, kind: .created, role: "audio", size: 1000, libraryPath: original.track.fileURL.path,
                        volumeUUID: random.chance(2) ? nil : "OTHER", sessionID: world.session)
                    ok = false
                case 3:
                    world.sent[world.sent.count - 1] = DeviceFileRecord(
                        relativePath: path, kind: .replaced, role: "audio", size: 1000, libraryPath: original.track.fileURL.path,
                        volumeUUID: volume, sessionID: UUID())
                    ok = false
                case 4: world.notOnMac.insert(original.track.fileURL.path); ok = false
                case 6:
                    world.files[world.files.count - 1] = .init(relativePath: path, size: 1000,
                                                               modified: Date().addingTimeInterval(2 * 86_400))
                    ok = false
                case 5: world.library.removeAll { $0.track.fileURL == original.track.fileURL }; ok = false
                default: break
                }
                if wantedPaths.contains(original.track.fileURL.path)
                    || wantedSongs.contains(original.track.album + "|" + original.track.title) && copy.track.title == original.track.title
                    || world.ticked.isEmpty { ok = false }
                if ok { mayGo.insert(path) }
            }

            var input = world.input
            // An empty list does not stop it here: `World` says it was empty before.
            var stopped = false
            switch random.next(14) {
            case 0: input.isLibraryConnected = false; stopped = true
            case 1: input.memory = .damaged; stopped = true
            case 2: input.listing = nil; stopped = true
            case 3 where !world.ticked.isEmpty: input.tracks[World.source(world.ticked[0])] = nil; stopped = true
            case 4: input.rules.isIncomplete = true; stopped = true
            default: break
            }
            let plan = DeviceKeepPlanner.plan(input)
            let gone = Set(plan.toRemove.map(\.relativePath))
            XCTAssertTrue(gone.isSubset(of: mayGo), "round \(round): \(gone.subtracting(mayGo).sorted())")
            if stopped { XCTAssertEqual(gone, [], "round \(round)") }
            if !stopped, !plan.isOff {
                XCTAssertEqual(gone, mayGo, "round \(round): what may go does")
                cleanWorlds += 1
            }
            removals += gone.count

            // Once noted, there is nothing left to note, or SYNC would never go dark.
            input.memory = .memory(plan.memory)
            XCTAssertFalse(DeviceKeepPlanner.plan(input).changesMemory, "round \(round)")
        }
        XCTAssertGreaterThan(cleanWorlds, 100, "the worlds have to test something")
        XCTAssertGreaterThan(removals, 500, "the worlds have to test something")
    }
}

private extension DeviceFileRecord {
    /// The same write, sent from another library track.
    mutating func setLibraryPath(_ path: String, _ volumeUUID: String) {
        self = DeviceFileRecord(relativePath: relativePath, kind: kind, role: role, size: size, libraryPath: path,
                                volumeUUID: volumeUUID, sessionID: sessionID, date: date)
    }
}

/// A fixed-seed generator, so a failing round can be run again.
private struct SplitMix {
    var state: UInt64

    mutating func next(_ bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(bound))
    }

    /// True once in `n`.
    mutating func chance(_ n: Int) -> Bool { next(n) == 0 }
}
