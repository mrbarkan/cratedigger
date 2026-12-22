#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class LibraryCleanupServiceTests: XCTestCase {
    func testFindDeadTracks() throws {
        try withTemporaryDirectory(prefix: "CleanupDeadTracks") { tempDir in
            let existingURL = tempDir.appendingPathComponent("exists.mp3")
            let deadURL = tempDir.appendingPathComponent("dead.mp3")
            
            try "stub".write(to: existingURL, atomically: true, encoding: .utf8)
            
            let track1 = AudioTrack(fileURL: existingURL, title: "Track 1", artist: "Artist", album: "Album")
            let track2 = AudioTrack(fileURL: deadURL, title: "Track 2", artist: "Artist", album: "Album")
            
            let loaded1 = LoadedTrack(track: track1, metadata: ConversionMetadata())
            let loaded2 = LoadedTrack(track: track2, metadata: ConversionMetadata())
            
            let index = LibraryIndex.build(from: [loaded1, loaded2])
            
            let cleanupService = LibraryCleanupService(fileManager: .default)
            let deadTracks = cleanupService.findDeadTracks(in: index)
            
            XCTAssertEqual(deadTracks.count, 1)
            XCTAssertEqual(deadTracks.first?.track.id, track2.id)
        }
    }
    
    func testFindDuplicatesPriority() throws {
        try withTemporaryDirectory(prefix: "CleanupDuplicates") { tempDir in
            let urlFLAC = tempDir.appendingPathComponent("song_lossless.flac")
            let urlMP3High = tempDir.appendingPathComponent("song_high.mp3")
            let urlMP3Low = tempDir.appendingPathComponent("song_low.mp3")
            
            // Create dummy files with different sizes so size fallback is tested too
            try "lossless large file".write(to: urlFLAC, atomically: true, encoding: .utf8)
            try "high bitrate medium".write(to: urlMP3High, atomically: true, encoding: .utf8)
            try "low".write(to: urlMP3Low, atomically: true, encoding: .utf8)
            
            // 1. FLAC (Lossless)
            let trackFLAC = AudioTrack(
                fileURL: urlFLAC, title: "Adventure", artist: "Daft Punk", album: "Discovery",
                durationSeconds: 200, formatName: "flac", bitrateKbps: 900, sampleRateHz: 44100
            )

            // 2. MP3 320kbps
            let trackMP3High = AudioTrack(
                fileURL: urlMP3High, title: "Adventure", artist: "Daft Punk", album: "Discovery",
                durationSeconds: 200, formatName: "mp3", bitrateKbps: 320, sampleRateHz: 44100
            )

            // 3. MP3 128kbps
            let trackMP3Low = AudioTrack(
                fileURL: urlMP3Low, title: "Adventure", artist: "Daft Punk", album: "Discovery",
                durationSeconds: 200, formatName: "mp3", bitrateKbps: 128, sampleRateHz: 44100
            )
            
            let loadedFLAC = LoadedTrack(track: trackFLAC, metadata: ConversionMetadata())
            let loadedMP3High = LoadedTrack(track: trackMP3High, metadata: ConversionMetadata())
            let loadedMP3Low = LoadedTrack(track: trackMP3Low, metadata: ConversionMetadata())
            
            let index = LibraryIndex.build(from: [loadedFLAC, loadedMP3High, loadedMP3Low])
            
            let cleanupService = LibraryCleanupService(fileManager: .default)
            let duplicates = cleanupService.findDuplicates(in: index, mode: .strict)
            
            XCTAssertEqual(duplicates.count, 1)
            let group = duplicates[0]
            
            // Lossless (FLAC) should be the best version
            XCTAssertEqual(group.bestTrack.track.id, trackFLAC.id)
            
            // MP3s should be designated as worst tracks
            XCTAssertEqual(group.worstTracks.count, 2)
            XCTAssertEqual(group.worstTracks[0].track.id, trackMP3High.id) // 320 is better than 128
            XCTAssertEqual(group.worstTracks[1].track.id, trackMP3Low.id)
        }
    }
    
    private func grouped() throws -> (LibraryIndex, [LoadedTrack]) {
        // Two pressings of Discovery, each with "One More Time".
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func mk(_ album: String, _ fmt: String) throws -> LoadedTrack {
            let url = dir.appendingPathComponent("\(album)-\(fmt).\(fmt)")
            try "x".write(to: url, atomically: true, encoding: .utf8)
            let t = AudioTrack(fileURL: url, title: "One More Time", artist: "Daft Punk",
                               album: album, durationSeconds: 200, formatName: fmt, bitrateKbps: 900, sampleRateHz: 44100)
            return LoadedTrack(track: t, metadata: ConversionMetadata())
        }
        let us = try mk("Discovery", "flac")
        let jp = try mk("Discovery (JP)", "alac")
        let planner = OutputPathPlanner()
        let group = AlbumGroup(id: "g1", name: "Discovery", artistID: "daft punk",
                               originalYear: 1999, primaryKey: planner.albumFolderKey(for: us),
                               members: [VersionMember(key: planner.albumFolderKey(for: us)),
                                         VersionMember(key: planner.albumFolderKey(for: jp))])
        return (LibraryIndex.build(from: [us, jp], groups: [group]), [us, jp])
    }

    /// Two byte-identical copies whose duration was never probed (0s) must
    /// still be flagged: exact file-size match stands in for the duration
    /// check. This is the " (1).flac" double-import case.
    func testUnknownDurationDuplicatesClusterByExactFileSize() throws {
        try withTemporaryDirectory(prefix: "CleanupUnknownDuration") { tempDir in
            let original = tempDir.appendingPathComponent("01 - Yi.flac")
            let copy = tempDir.appendingPathComponent("01 - Yi (1).flac")
            try "identical flac bytes".write(to: original, atomically: true, encoding: .utf8)
            try "identical flac bytes".write(to: copy, atomically: true, encoding: .utf8)

            func mk(_ url: URL) -> LoadedTrack {
                LoadedTrack(track: AudioTrack(fileURL: url, title: "Yi", artist: "Bon Iver",
                                              album: "i,i", durationSeconds: 0),
                            metadata: ConversionMetadata())
            }

            let index = LibraryIndex.build(from: [mk(original), mk(copy)])
            let dupes = LibraryCleanupService(fileManager: .default).findDuplicates(in: index)

            XCTAssertEqual(dupes.count, 1)
            XCTAssertEqual(dupes.first?.worstTracks.count, 1)
        }
    }

    /// Unknown durations with *different* sizes stay unflagged — size is the
    /// only verification left, so anything short of an exact match is not
    /// enough evidence to offer a file for deletion.
    func testUnknownDurationDifferentSizesStayUnflagged() throws {
        try withTemporaryDirectory(prefix: "CleanupUnknownDurationSizes") { tempDir in
            let a = tempDir.appendingPathComponent("01 - Yi.flac")
            let b = tempDir.appendingPathComponent("01 - Yi (1).flac")
            try "short bytes".write(to: a, atomically: true, encoding: .utf8)
            try "noticeably longer different bytes".write(to: b, atomically: true, encoding: .utf8)

            func mk(_ url: URL) -> LoadedTrack {
                LoadedTrack(track: AudioTrack(fileURL: url, title: "Yi", artist: "Bon Iver",
                                              album: "i,i", durationSeconds: 0),
                            metadata: ConversionMetadata())
            }

            let index = LibraryIndex.build(from: [mk(a), mk(b)])
            let dupes = LibraryCleanupService(fileManager: .default).findDuplicates(in: index)
            XCTAssertEqual(dupes.count, 0)
        }
    }

    func testGroupedVersionsNotFlaggedAsDuplicates() throws {
        let (index, _) = try grouped()
        let dupes = LibraryCleanupService(fileManager: .default).findDuplicates(in: index)
        XCTAssertEqual(dupes.count, 0)
    }

    /// Broad mode has no album key, so cross-pressing tracks share the same
    /// artist/title match key. With matching durations (200s for both
    /// pressings) the duration guard would happily cluster them — only the
    /// version-group fence (versionAlbumOfTrack) keeps "One More Time" on
    /// the US pressing from being flagged as a duplicate of the JP pressing.
    func testVersionGroupFenceHoldsInBroadMode() throws {
        let (index, _) = try grouped()
        let dupes = LibraryCleanupService(fileManager: .default).findDuplicates(in: index, mode: .broad)
        XCTAssertEqual(dupes.count, 0)
    }

    /// Two pressings whose files carry the exact same tags are not two
    /// pressings, they are one rip filed twice: the fence opens for those.
    func testIdenticallyTaggedVersionsAreFlagged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func mk(_ folder: String) throws -> LoadedTrack {
            let sub = dir.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let url = sub.appendingPathComponent("01 One More Time.flac")
            try "x".write(to: url, atomically: true, encoding: .utf8)
            let t = AudioTrack(fileURL: url, title: "One More Time", artist: "Daft Punk",
                               album: "Discovery", durationSeconds: 200, formatName: "flac",
                               bitrateKbps: 900, sampleRateHz: 44100, year: 2001, trackNumber: 1)
            return LoadedTrack(track: t, metadata: ConversionMetadata())
        }
        let us = try mk("Discovery")
        let jp = try mk("Discovery [JP]")
        // Same tags, different folders: the index keeps them apart with a
        // discriminator, and the group lists both keys as it would have them.
        let index = LibraryIndex.build(from: [us, jp])
        let keys = index.allAlbums.compactMap(\.folderKey)
        XCTAssertEqual(keys.count, 2, "fixture: two same-tagged folders must index as two albums")
        let group = AlbumGroup(id: "g1", name: "Discovery", artistID: "daft punk",
                               originalYear: 2001, primaryKey: keys[0],
                               members: keys.map { VersionMember(key: $0) })
        let grouped = LibraryIndex.build(from: [us, jp], groups: [group])
        XCTAssertTrue(grouped.allAlbums.contains { $0.isVersionGroup }, "fixture: the group must fold")
        let dupes = LibraryCleanupService(fileManager: .default).findDuplicates(in: grouped, mode: .strict)
        XCTAssertEqual(dupes.count, 1)
    }

    func testDuplicateWithinSinglePressingStillFlagged() throws {
        // Same pressing ("Discovery") contains "One More Time" twice.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func mk(_ album: String, _ file: String) throws -> LoadedTrack {
            let url = dir.appendingPathComponent(file)
            try "x".write(to: url, atomically: true, encoding: .utf8)
            let t = AudioTrack(fileURL: url, title: "One More Time", artist: "Daft Punk",
                               album: album, durationSeconds: 200, formatName: "flac", bitrateKbps: 900, sampleRateHz: 44100)
            return LoadedTrack(track: t, metadata: ConversionMetadata())
        }
        let a = try mk("Discovery", "a.flac")
        let b = try mk("Discovery", "b.flac")          // duplicate inside the same pressing
        let jp = try mk("Discovery (JP)", "jp.flac")
        let planner = OutputPathPlanner()
        let group = AlbumGroup(id: "g1", name: "Discovery", artistID: "daft punk",
                               originalYear: 1999, primaryKey: planner.albumFolderKey(for: a),
                               members: [VersionMember(key: planner.albumFolderKey(for: a)),
                                         VersionMember(key: planner.albumFolderKey(for: jp))])
        let index = LibraryIndex.build(from: [a, b, jp], groups: [group])
        let dupes = LibraryCleanupService(fileManager: .default).findDuplicates(in: index, mode: .strict)
        XCTAssertEqual(dupes.count, 1)
    }

    func testDeleteAndCopyTracks() throws {
        try withTemporaryDirectory(prefix: "CleanupDeleteCopy") { tempDir in
            let file1 = tempDir.appendingPathComponent("track1.mp3")
            let file2 = tempDir.appendingPathComponent("track2.mp3")

            try "song1".write(to: file1, atomically: true, encoding: .utf8)
            try "song2".write(to: file2, atomically: true, encoding: .utf8)

            let track1 = LoadedTrack(track: AudioTrack(fileURL: file1, title: "Track 1"), metadata: ConversionMetadata())
            let track2 = LoadedTrack(track: AudioTrack(fileURL: file2, title: "Track 2"), metadata: ConversionMetadata())

            let cleanupService = LibraryCleanupService(fileManager: .default)

            // Copy to a new folder
            let destFolder = tempDir.appendingPathComponent("CopiedFolder")
            try cleanupService.copyTracks([track1, track2], to: destFolder)

            XCTAssertTrue(FileManager.default.fileExists(atPath: destFolder.appendingPathComponent("track1.mp3").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: destFolder.appendingPathComponent("track2.mp3").path))

            // Delete track1 (non-trash, simple delete for test speed and reliability)
            try cleanupService.deleteTracks([track1], useTrash: false)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file1.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: file2.path))
        }
    }

    func testNormalizeForMatchStripsDecorationAndPunctuation() {
        XCTAssertEqual(
            LibraryCleanupService.normalizeForMatch("One More Time (Remastered 2011)"),
            "one more time"
        )
        XCTAssertEqual(
            LibraryCleanupService.normalizeForMatch("Harder, Better, Faster, Stronger [Explicit]"),
            "harder better faster stronger"
        )
        // Different-recording markers are NOT stripped.
        XCTAssertEqual(
            LibraryCleanupService.normalizeForMatch("Around the World (Live)"),
            "around the world live"
        )
    }

    func testNormalizeForMatchUnifiesFeaturing() {
        let a = LibraryCleanupService.normalizeForMatch("Stardust feat. Ben Diamond")
        let b = LibraryCleanupService.normalizeForMatch("Stardust ft. Ben Diamond")
        let c = LibraryCleanupService.normalizeForMatch("Stardust featuring Ben Diamond")
        XCTAssertEqual(a, b)
        XCTAssertEqual(b, c)
    }

    func testDuplicateMatchKeyNilForEmptyTitle() {
        XCTAssertNil(LibraryCleanupService.duplicateMatchKey(artist: "Daft Punk", title: "  "))
        XCTAssertNotNil(LibraryCleanupService.duplicateMatchKey(artist: "", title: "Aerodynamic"))
    }

    func testNormalizeForMatchKeepsProtectedMarkersInMixedBrackets() {
        XCTAssertEqual(
            LibraryCleanupService.normalizeForMatch("One More Time (Live Remastered Version)"),
            "one more time live remastered version"
        )
        XCTAssertEqual(LibraryCleanupService.normalizeForMatch("Song (Monochrome Mix)"), "song monochrome mix")
        XCTAssertEqual(LibraryCleanupService.normalizeForMatch("Song (Stereotype Remix)"), "song stereotype remix")
    }

    func testNormalizeForMatchDoesNotCorruptWordsEndingInFt() {
        XCTAssertEqual(LibraryCleanupService.normalizeForMatch("Swift."), "swift")
        XCTAssertEqual(LibraryCleanupService.normalizeForMatch("Left. Right."), "left right")
    }

    private func makeLoaded(
        _ dir: URL, file: String, title: String, artist: String = "Daft Punk",
        album: String = "Discovery", duration: Double, format: String = "mp3",
        bitrate: Int = 320
    ) throws -> LoadedTrack {
        let url = dir.appendingPathComponent(file)
        try "stub \(file)".write(to: url, atomically: true, encoding: .utf8)
        let track = AudioTrack(
            fileURL: url, title: title, artist: artist, album: album,
            durationSeconds: duration, formatName: format, bitrateKbps: bitrate,
            sampleRateHz: 44100
        )
        return LoadedTrack(track: track, metadata: ConversionMetadata())
    }

    func testDurationGuardSplitsDifferentEdits() throws {
        try withTemporaryDirectory(prefix: "CleanupDuration") { dir in
            let radio = try makeLoaded(dir, file: "radio.mp3", title: "One More Time", duration: 212)
            let extended = try makeLoaded(dir, file: "ext.mp3", title: "One More Time", duration: 421)
            let close = try makeLoaded(dir, file: "close.mp3", title: "One More Time", duration: 213.5)

            let index = LibraryIndex.build(from: [radio, extended, close])
            let groups = LibraryCleanupService().findDuplicates(in: index, mode: .broad)

            // 212 & 213.5 cluster; 421 stands alone → exactly one group of two.
            XCTAssertEqual(groups.count, 1)
            XCTAssertEqual(groups[0].worstTracks.count, 1)
            let ids = Set([groups[0].bestTrack.track.id] + groups[0].worstTracks.map { $0.track.id })
            XCTAssertEqual(ids, Set([radio.track.id, close.track.id]))
        }
    }

    func testStrictRequiresSameAlbumBroadDoesNot() throws {
        try withTemporaryDirectory(prefix: "CleanupModes") { dir in
            let onAlbum = try makeLoaded(dir, file: "album.flac", title: "Da Funk",
                                         album: "Homework", duration: 328, format: "flac", bitrate: 900)
            let onComp = try makeLoaded(dir, file: "comp.mp3", title: "Da Funk",
                                        album: "House Classics Vol. 2", duration: 328)
            let index = LibraryIndex.build(from: [onAlbum, onComp])
            let service = LibraryCleanupService()

            XCTAssertTrue(service.findDuplicates(in: index, mode: .strict).isEmpty)
            XCTAssertEqual(service.findDuplicates(in: index, mode: .broad).count, 1)
        }
    }

    func testIgnoredSignatureSuppressesGroup() throws {
        try withTemporaryDirectory(prefix: "CleanupIgnore") { dir in
            let a = try makeLoaded(dir, file: "a.flac", title: "Aerodynamic", duration: 208, format: "flac")
            let b = try makeLoaded(dir, file: "b.mp3", title: "Aerodynamic", duration: 208)
            let index = LibraryIndex.build(from: [a, b])
            let service = LibraryCleanupService()

            let groups = service.findDuplicates(in: index, mode: .strict)
            XCTAssertEqual(groups.count, 1)
            let sig = LibraryCleanupService.signature(for: groups[0])
            XCTAssertFalse(sig.isEmpty)

            XCTAssertTrue(service.findDuplicates(in: index, mode: .strict, ignoring: [sig]).isEmpty)
        }
    }

    // MARK: - Fixtures for ranking, grouping and the trash plan

    /// A library entry, with a stub file on disk unless `file` is false.
    private func entry(
        _ path: URL, title: String = "Song", artist: String = "Band", album: String = "Record",
        duration: Double = 200, format: String = "mp3", bitrate: Int? = 320, rate: Int? = 44_100,
        depth: Int? = nil, track: Int? = nil, disc: Int? = nil, content: String? = nil, file: Bool = true
    ) throws -> LoadedTrack {
        if file {
            try FileManager.default.createDirectory(
                at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (content ?? "stub \(path.lastPathComponent)").write(to: path, atomically: true, encoding: .utf8)
        }
        return LoadedTrack(
            track: AudioTrack(
                fileURL: path, title: title, artist: artist, album: album, durationSeconds: duration,
                formatName: format, bitrateKbps: bitrate, sampleRateHz: rate, bitDepth: depth,
                trackNumber: track, discNumber: disc),
            metadata: ConversionMetadata())
    }

    private func groups(
        _ tracks: [LoadedTrack], mode: DuplicateScanMode = .strict,
        service: LibraryCleanupService = LibraryCleanupService()
    ) -> [DuplicateGroup] {
        service.findDuplicates(in: LibraryIndex.build(from: tracks), mode: mode)
    }

    private func path(_ track: LoadedTrack) -> String { TrackStore.key(for: track.track.fileURL) }

    private func lookup(_ tracks: [LoadedTrack]) -> (String) -> LoadedTrack? {
        let records = Dictionary(tracks.map { (path($0), $0) }, uniquingKeysWith: { a, _ in a })
        return { records[$0] }
    }

    private let driveOut = LibraryCleanupService(isVolumeMounted: { $0 != "NoSuchDrive" })
    private let onMissingDrive = URL(fileURLWithPath: "/Volumes/NoSuchDrive/Music/song.flac")

    // MARK: - Ranking

    func testMissingLosslessCopyNeverOutranksPresentLossyOne() throws {
        try withTemporaryDirectory(prefix: "CleanupMissingBest") { dir in
            let flac = try entry(dir.appendingPathComponent("song.flac"), format: "FLAC", bitrate: 900, file: false)
            let mp3 = try entry(dir.appendingPathComponent("song.mp3"))
            let found = groups([flac, mp3])
            XCTAssertEqual(found.count, 1)
            XCTAssertEqual(path(found[0].bestTrack), path(mp3))
            XCTAssertEqual(found[0].missingPaths, [path(flac)])
        }
    }

    func testGroupWithNoPresentCopyIsNotAGroup() throws {
        try withTemporaryDirectory(prefix: "CleanupAllMissing") { dir in
            let a = try entry(dir.appendingPathComponent("a.flac"), file: false)
            let b = try entry(dir.appendingPathComponent("b.mp3"), file: false)
            XCTAssertTrue(groups([a, b]).isEmpty)
        }
    }

    func testCopyOnAnUnmountedDriveIsLeftOut() throws {
        try withTemporaryDirectory(prefix: "CleanupOffline") { dir in
            let offline = try entry(onMissingDrive, format: "FLAC", bitrate: 900, file: false)
            let a = try entry(dir.appendingPathComponent("a.mp3"))
            let b = try entry(dir.appendingPathComponent("b.mp3"), bitrate: 128)
            XCTAssertTrue(groups([offline, a], service: driveOut).isEmpty)
            let found = groups([offline, a, b], service: driveOut)
            XCTAssertEqual(found.map { $0.members.map { path($0) } }, [[path(a), path(b)]])
        }
    }

    private func best(_ tracks: [LoadedTrack]) -> String? {
        groups(tracks).first.map { path($0.bestTrack) }
    }

    func testDSDOutranksHiResPCM() throws {
        try withTemporaryDirectory(prefix: "CleanupDSD") { dir in
            let dsd = try entry(dir.appendingPathComponent("song.dsf"), format: "DSD64",
                                bitrate: 5645, rate: 352_800)
            let flac = try entry(dir.appendingPathComponent("song.flac"), format: "FLAC",
                                 bitrate: 9000, rate: 352_800, depth: 24)
            XCTAssertEqual(best([flac, dsd]), path(dsd))
        }
    }

    func testBitDepthBeatsBitrateAmongLosslessCopies() throws {
        try withTemporaryDirectory(prefix: "CleanupDepth") { dir in
            let wav = try entry(dir.appendingPathComponent("a16.wav"), format: "PCM_S16LE", bitrate: 1411, depth: 16)
            let flac = try entry(dir.appendingPathComponent("a24.flac"), format: "FLAC", bitrate: 700, depth: 24)
            XCTAssertEqual(best([wav, flac]), path(flac))
        }
    }

    func testUnknownBitDepthIsNotALoss() throws {
        try withTemporaryDirectory(prefix: "CleanupUnknownDepth") { dir in
            let old = try entry(dir.appendingPathComponent("old.flac"), format: "FLAC",
                                bitrate: 1000, rate: 48_000, depth: nil)
            let new = try entry(dir.appendingPathComponent("new.flac"), format: "FLAC",
                                bitrate: 900, rate: 44_100, depth: 16)
            XCTAssertEqual(best([new, old]), path(old))
        }
    }

    func testSampleRateBeatsBitrateAmongLosslessCopies() throws {
        try withTemporaryDirectory(prefix: "CleanupRate") { dir in
            let low = try entry(dir.appendingPathComponent("low.wav"), format: "PCM_S24LE",
                                bitrate: 4600, rate: 96_000, depth: 24)
            let high = try entry(dir.appendingPathComponent("high.flac"), format: "FLAC",
                                 bitrate: 3000, rate: 192_000, depth: 24)
            XCTAssertEqual(best([low, high]), path(high))
        }
    }

    // MARK: - Same file twice

    func testTwoSpellingsOfOneFileAreNotDuplicates() throws {
        try withTemporaryDirectory(prefix: "CleanupAlias") { dir in
            let real = try entry(dir.appendingPathComponent("Music/x.mp3"))
            let link = dir.appendingPathComponent("Linked")
            try FileManager.default.createSymbolicLink(
                at: link, withDestinationURL: dir.appendingPathComponent("Music"))
            let alias = try entry(link.appendingPathComponent("x.mp3"), file: false)
            XCTAssertTrue(groups([real, alias]).isEmpty)
        }
    }

    func testTrashingAFileAlsoMovesItsOtherSpellings() throws {
        try withTemporaryDirectory(prefix: "CleanupAliasPlan") { dir in
            let flac = try entry(dir.appendingPathComponent("song.flac"), format: "FLAC", bitrate: 900)
            let mp3 = try entry(dir.appendingPathComponent("Music/x.mp3"))
            let link = dir.appendingPathComponent("Linked")
            try FileManager.default.createSymbolicLink(
                at: link, withDestinationURL: dir.appendingPathComponent("Music"))
            let alias = try entry(link.appendingPathComponent("x.mp3"), file: false)
            let found = groups([flac, mp3, alias])
            XCTAssertEqual(found.first?.members.count, 2)

            let shown = found[0].worstTracks[0]
            let other = path(shown) == path(mp3) ? alias : mp3
            let plan = LibraryCleanupService().planTrash(
                groups: found, ticked: [path(shown)], currentRecord: lookup([flac, mp3, alias]))
            XCTAssertEqual(plan.trash.map { path($0) }, [path(shown)])

            let done = plan.changes(afterTrashing: plan.trash)
            XCTAssertEqual(done.purge, [path(shown), path(other)])
            XCTAssertEqual(done.repoint.mapValues { path($0) },
                           [path(shown): path(flac), path(other): path(flac)])
            XCTAssertTrue(plan.changes(afterTrashing: []).purge.isEmpty)
        }
    }

    // MARK: - Which tracks are the same recording

    func testStrictKeepsDifferentTrackAndDiscNumbersApart() throws {
        try withTemporaryDirectory(prefix: "CleanupNumbers") { dir in
            let four = try entry(dir.appendingPathComponent("4.mp3"), title: "Interlude", duration: 42, track: 4)
            let nine = try entry(dir.appendingPathComponent("9.mp3"), title: "Interlude", duration: 43, track: 9)
            XCTAssertTrue(groups([four, nine]).isEmpty)
            XCTAssertEqual(groups([four, nine], mode: .broad).count, 1)

            let one = try entry(dir.appendingPathComponent("d1.mp3"), title: "Intro", track: 1, disc: 1)
            let two = try entry(dir.appendingPathComponent("d2.mp3"), title: "Intro", track: 1, disc: 2)
            XCTAssertTrue(groups([one, two]).isEmpty)

            let untagged = try entry(dir.appendingPathComponent("copy.mp3"), title: "Intro")
            XCTAssertEqual(groups([one, untagged]).count, 1)
        }
    }

    func testUntaggedFilesPairOnlyByExactSize() throws {
        try withTemporaryDirectory(prefix: "CleanupUntagged") { dir in
            func rip(_ name: String, duration: Double, content: String) throws -> LoadedTrack {
                try entry(dir.appendingPathComponent(name), title: "Track 01", artist: "", album: "",
                          duration: duration, content: content)
            }
            let a = try rip("A/Track 01.wav", duration: 214, content: "one song")
            let b = try rip("B/Track 01.wav", duration: 215, content: "another song")
            XCTAssertTrue(groups([a, b]).isEmpty)
            XCTAssertTrue(groups([a, b], mode: .broad).isEmpty)

            let copy = try rip("C/Track 01.wav", duration: 214, content: "one song")
            XCTAssertEqual(groups([a, b, copy]).map { Set($0.members.map { path($0) }) },
                           [[path(a), path(copy)]])
        }
    }

    func testAClusterNeverSpansMoreThanTwoSeconds() throws {
        try withTemporaryDirectory(prefix: "CleanupChain") { dir in
            let chain = try [200.0, 202, 204, 206].map {
                try entry(dir.appendingPathComponent("\(Int($0)).mp3"), duration: $0)
            }
            let found = groups(chain)
            XCTAssertEqual(found.count, 2)
            XCTAssertTrue(found.allSatisfy { $0.members.count == 2 })
        }
    }

    // MARK: - Versions of one recording

    func testMonoAndStereoAreDuplicatesAndSaySo() throws {
        try withTemporaryDirectory(prefix: "CleanupMono") { dir in
            let mono = try entry(dir.appendingPathComponent("m.mp3"), title: "Song (Mono)")
            let stereo = try entry(dir.appendingPathComponent("s.mp3"), title: "Song (Stereo)")
            let found = groups([mono, stereo])
            XCTAssertEqual(found.map(\.mixesVersions), [true])
            XCTAssertEqual(found[0].defaultTickedPaths, [path(found[0].worstTracks[0])])
        }
    }

    func testEditionsAreMarkedAsVersionsAndRemastersAreNot() throws {
        try withTemporaryDirectory(prefix: "CleanupEdition") { dir in
            let plain = try entry(dir.appendingPathComponent("a.mp3"), album: "Nevermind")
            let deluxe = try entry(dir.appendingPathComponent("b.mp3"), album: "Nevermind (Deluxe Edition)")
            XCTAssertEqual(groups([plain, deluxe]).map(\.mixesVersions), [true])

            let remaster = try entry(dir.appendingPathComponent("c.mp3"), album: "Nevermind (Remastered)",
                                     bitrate: 128)
            let found = groups([plain, remaster])
            XCTAssertEqual(found.map(\.mixesVersions), [false])
            XCTAssertEqual(found[0].defaultTickedPaths, [path(remaster)])
        }
    }

    // MARK: - Trash plan

    /// A lossless best copy and two lossy ones, all on disk.
    private func threeCopies(_ dir: URL) throws -> [LoadedTrack] {
        [try entry(dir.appendingPathComponent("song.flac"), format: "FLAC", bitrate: 900),
         try entry(dir.appendingPathComponent("high.mp3")),
         try entry(dir.appendingPathComponent("low.mp3"), bitrate: 128)]
    }

    func testPlanRepointsToTheCurrentRecordOfTheKeptCopy() throws {
        try withTemporaryDirectory(prefix: "CleanupPlan") { dir in
            let tracks = try threeCopies(dir)
            let found = groups(tracks)
            let retagged = try entry(tracks[0].track.fileURL, title: "New Title", format: "FLAC", file: false)

            let plan = LibraryCleanupService().planTrash(
                groups: found, ticked: found[0].defaultTickedPaths,
                currentRecord: lookup([retagged, tracks[1], tracks[2]]))

            XCTAssertEqual(plan.trash.map { path($0) }, [path(tracks[1]), path(tracks[2])])
            XCTAssertEqual(plan.repoint[path(tracks[1])]?.track.title, "New Title")
            XCTAssertTrue(plan.deadPaths.isEmpty)
            XCTAssertTrue(plan.skipped.isEmpty)
            XCTAssertEqual(plan.songsLosingEveryCopy, 0)
        }
    }

    func testPlanRefusesWhenTheKeptCopyHasSinceGone() throws {
        try withTemporaryDirectory(prefix: "CleanupPlanGone") { dir in
            let tracks = try threeCopies(dir)
            let found = groups(tracks)
            try FileManager.default.removeItem(at: tracks[0].track.fileURL)

            let plan = LibraryCleanupService().planTrash(
                groups: found, ticked: found[0].defaultTickedPaths, currentRecord: lookup(tracks))
            XCTAssertTrue(plan.trash.isEmpty)
            XCTAssertTrue(plan.repoint.isEmpty)
            XCTAssertEqual(plan.skipped.map(\.reason), [.keptCopyUnavailable, .keptCopyUnavailable])
        }
    }

    func testPlanSkipsAGroupWhoseMemberLeftTheLibrary() throws {
        try withTemporaryDirectory(prefix: "CleanupPlanChanged") { dir in
            let tracks = try threeCopies(dir)
            let found = groups(tracks)
            let plan = LibraryCleanupService().planTrash(
                groups: found, ticked: found[0].defaultTickedPaths,
                currentRecord: lookup([tracks[1], tracks[2]]))
            XCTAssertTrue(plan.trash.isEmpty)
            XCTAssertEqual(plan.skipped.map(\.reason), [.libraryChanged, .libraryChanged])
        }
    }

    func testPlanRepointsAndPurgesADeadRowWithoutTrashingIt() throws {
        try withTemporaryDirectory(prefix: "CleanupPlanDead") { dir in
            let tracks = try threeCopies(dir)
            try FileManager.default.removeItem(at: tracks[1].track.fileURL)
            let found = groups(tracks)

            let plan = LibraryCleanupService().planTrash(
                groups: found, ticked: found[0].defaultTickedPaths, currentRecord: lookup(tracks))
            XCTAssertEqual(plan.trash.map { path($0) }, [path(tracks[2])])
            XCTAssertEqual(plan.deadPaths, [path(tracks[1])])
            let done = plan.changes(afterTrashing: [])
            XCTAssertEqual(done.purge, [path(tracks[1])])
            XCTAssertEqual(done.repoint.mapValues { path($0) }, [path(tracks[1]): path(tracks[0])])
        }
    }

    func testPlanLeavesAFileWhoseDriveHasBeenUnplugged() throws {
        try withTemporaryDirectory(prefix: "CleanupPlanUnplugged") { dir in
            let here = try entry(dir.appendingPathComponent("a.flac"), format: "FLAC", bitrate: 900)
            let away = try entry(onMissingDrive, file: false)
            let group = DuplicateGroup(bestTrack: here, worstTracks: [away])
            let plan = driveOut.planTrash(
                groups: [group], ticked: [path(away)], currentRecord: lookup([here, away]))
            XCTAssertTrue(plan.trash.isEmpty)
            XCTAssertTrue(plan.changes(afterTrashing: []).purge.isEmpty)
            XCTAssertEqual(plan.skipped.map(\.reason), [.driveDisconnected])
        }
    }

    func testPlanNeverTrashesTheFileItKeeps() throws {
        try withTemporaryDirectory(prefix: "CleanupPlanSame") { dir in
            let real = try entry(dir.appendingPathComponent("Music/x.mp3"))
            let link = dir.appendingPathComponent("Linked")
            try FileManager.default.createSymbolicLink(
                at: link, withDestinationURL: dir.appendingPathComponent("Music"))
            let alias = try entry(link.appendingPathComponent("x.mp3"), file: false)
            let plan = LibraryCleanupService().planTrash(
                groups: [DuplicateGroup(bestTrack: real, worstTracks: [alias])],
                ticked: [path(alias)], currentRecord: lookup([real, alias]))
            XCTAssertTrue(plan.trash.isEmpty)
            XCTAssertEqual(plan.skipped.map(\.reason), [.sameFileAsKeptCopy])
        }
    }

    func testPlanCountsSongsThatWouldKeepNoCopy() throws {
        try withTemporaryDirectory(prefix: "CleanupPlanAll") { dir in
            let tracks = try threeCopies(dir)
            let plan = LibraryCleanupService().planTrash(
                groups: groups(tracks), ticked: Set(tracks.map { path($0) }), currentRecord: lookup(tracks))
            XCTAssertEqual(plan.trash.count, 3)
            XCTAssertTrue(plan.repoint.isEmpty)
            XCTAssertEqual(plan.songsLosingEveryCopy, 1)
        }
    }

    // MARK: - Ticks

    func testTicksStartFromTheGroupsAndKeepTheOwnersChoices() throws {
        try withTemporaryDirectory(prefix: "CleanupTicks") { dir in
            let tracks = try threeCopies(dir)
            let found = groups(tracks)
            var ticks = DuplicateTicks()
            XCTAssertEqual(ticks.ticked(in: found), [path(tracks[1]), path(tracks[2])])

            ticks.set(false, path: path(tracks[1]), in: found)
            ticks.set(true, path: path(tracks[0]), in: found)
            XCTAssertEqual(ticks.ticked(in: found), [path(tracks[0]), path(tracks[2])])
            XCTAssertTrue(ticks.ticked(in: []).isEmpty)
        }
    }

    func testAFileThatBecomesBestIsNotTickedByAnOlderChoice() throws {
        try withTemporaryDirectory(prefix: "CleanupTicksStale") { dir in
            let tracks = try threeCopies(dir)
            let before = groups(tracks)
            var ticks = DuplicateTicks()
            ticks.set(false, path: path(tracks[1]), in: before)
            ticks.set(true, path: path(tracks[1]), in: before)

            let after = [DuplicateGroup(bestTrack: tracks[1], worstTracks: [tracks[2]])]
            XCTAssertEqual(ticks.ticked(in: after), [path(tracks[2])])
        }
    }

    // MARK: - Trashing and copying file by file

    func testTrashingReportsEachFileSeparately() throws {
        try withTemporaryDirectory(prefix: "CleanupPerFile") { dir in
            let locked = try entry(dir.appendingPathComponent("locked/a.mp3"))
            let fine = try entry(dir.appendingPathComponent("b.mp3"))
            let gone = try entry(dir.appendingPathComponent("c.mp3"), file: false)
            let away = try entry(onMissingDrive, file: false)
            let folder = dir.appendingPathComponent("locked").path
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }

            let outcome = driveOut.trashTracks([locked, fine, gone, away], useTrash: false)
            XCTAssertEqual(outcome.trashed, [fine])
            XCTAssertEqual(outcome.failed.map(\.track), [locked])
            XCTAssertEqual(outcome.alreadyGone, [gone])
            XCTAssertEqual(outcome.offline, [away])
        }
    }

    func testDeleteTracksRefusesADisconnectedDriveBeforeTouchingAnything() throws {
        try withTemporaryDirectory(prefix: "CleanupDeleteOffline") { dir in
            let fine = try entry(dir.appendingPathComponent("b.mp3"))
            let away = try entry(onMissingDrive, file: false)
            XCTAssertThrowsError(try driveOut.deleteTracks([fine, away], useTrash: false))
            XCTAssertTrue(FileManager.default.fileExists(atPath: fine.track.fileURL.path))
        }
    }

    func testCopyingSkipsAndCountsMissingSources() throws {
        try withTemporaryDirectory(prefix: "CleanupCopyMissing") { dir in
            let gone = try entry(dir.appendingPathComponent("gone.mp3"), file: false)
            let fine = try entry(dir.appendingPathComponent("fine.mp3"))
            let out = dir.appendingPathComponent("out")
            let outcome = try LibraryCleanupService().copyTracks([gone, fine], to: out)
            XCTAssertEqual(outcome.copied, 1)
            XCTAssertEqual(outcome.missing, [gone.track.fileURL])
            XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("fine.mp3").path))
        }
    }
}
#endif
