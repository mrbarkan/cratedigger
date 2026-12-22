#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class LibraryOrganizerServiceTests: XCTestCase {
    func testOrganizeMove() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerMoveTest") { tempDir in
            let sourceDir = tempDir.appendingPathComponent("Original")
            let destDir = tempDir.appendingPathComponent("Organized")
            
            try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            
            let trackURL = sourceDir.appendingPathComponent("original_file.flac")
            try "music data".write(to: trackURL, atomically: true, encoding: .utf8)
            
            let track = AudioTrack(
                fileURL: trackURL,
                title: "Telegraph Lines",
                artist: "Boards of Canada",
                album: "The Campfire Headphase",
                year: 2005,
                trackNumber: 3
            )
            let loadedTrack = LoadedTrack(track: track, metadata: ConversionMetadata(
                title: "Telegraph Lines",
                artist: "Boards of Canada",
                albumArtist: "Boards of Canada",
                album: "The Campfire Headphase",
                trackNumber: 3,
                year: 2005
            ))
            
            let organizer = LibraryOrganizerService(fileManager: .default)
            
            try await organizer.organize(
                tracks: [loadedTrack],
                destinationFolder: destDir,
                copyOnly: false
            )
            
            // Expected target layout:
            // Organized/Boards of Canada/[2005] - The Campfire Headphase/03 - Telegraph Lines.flac
            let expectedURL = destDir
                .appendingPathComponent("Boards of Canada")
                .appendingPathComponent("[2005] - The Campfire Headphase")
                .appendingPathComponent("03 - Telegraph Lines.flac")
            
            XCTAssertTrue(FileManager.default.fileExists(atPath: expectedURL.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: trackURL.path)) // Move: original should be deleted
        }
    }
    
    func testOrganizePreservesRecordMarkers() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerMarkersTest") { tempDir in
            let sourceDir = tempDir.appendingPathComponent("Original")
            let destDir = tempDir.appendingPathComponent("Organized")
            try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

            let trackURL = sourceDir.appendingPathComponent("sideA.aiff")
            try "music data".write(to: trackURL, atomically: true, encoding: .utf8)

            let loaded = LoadedTrack(
                track: AudioTrack(fileURL: trackURL, title: "Side A", artist: "Lorde", album: "Solar Power"),
                metadata: ConversionMetadata(albumArtist: "Lorde", album: "Solar Power"),
                recordMarkers: [
                    RecordMarker(startSeconds: 0, endSeconds: 180, title: "Track 01"),
                    RecordMarker(startSeconds: 180, endSeconds: 400, title: "Track 02")
                ]
            )

            let organizer = LibraryOrganizerService(fileManager: .default)
            let result = try await organizer.organize(tracks: [loaded], destinationFolder: destDir, copyOnly: true)

            // Markers survive the move/copy (they're time-based, not path-based).
            XCTAssertEqual(result.first?.recordMarkers?.count, 2)
            XCTAssertEqual(result.first?.recordMarkers?[1].title, "Track 02")
            XCTAssertNotEqual(result.first?.track.fileURL, trackURL, "file should be relocated")
        }
    }

    func testOrganizePreservesDiscAndTotals() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerDiscTest") { tempDir in
            let sourceDir = tempDir.appendingPathComponent("Original")
            let destDir = tempDir.appendingPathComponent("Organized")
            try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

            let trackURL = sourceDir.appendingPathComponent("d2t01.flac")
            try "music data".write(to: trackURL, atomically: true, encoding: .utf8)

            let loaded = LoadedTrack(
                track: AudioTrack(fileURL: trackURL, title: "20th Century Towers",
                                  artist: "Death Cab for Cutie", album: "The Photo Album",
                                  trackNumber: 1, trackTotal: 3, discNumber: 2, discTotal: 3),
                metadata: ConversionMetadata(albumArtist: "Death Cab for Cutie", album: "The Photo Album")
            )

            let organizer = LibraryOrganizerService(fileManager: .default)
            let result = try await organizer.organize(tracks: [loaded], destinationFolder: destDir, copyOnly: true)

            // The browser groups discs off AudioTrack's own fields — the repointed
            // copy must keep them or a multi-disc album collapses into "DISC 1".
            let moved = try XCTUnwrap(result.first?.track)
            XCTAssertNotEqual(moved.fileURL, trackURL, "file should be relocated")
            XCTAssertEqual(moved.discNumber, 2)
            XCTAssertEqual(moved.discTotal, 3)
            XCTAssertEqual(moved.trackTotal, 3)
        }
    }

    func testOrganizeCopyAndCollision() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerCopyTest") { tempDir in
            let sourceDir = tempDir.appendingPathComponent("Original")
            let destDir = tempDir.appendingPathComponent("Organized")
            
            try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            
            let trackURL = sourceDir.appendingPathComponent("original_file.mp3")
            try "mp3 data".write(to: trackURL, atomically: true, encoding: .utf8)
            
            let track = AudioTrack(
                fileURL: trackURL,
                title: "Song",
                artist: "Artist",
                album: "Album",
                year: 2020,
                trackNumber: 1
            )
            let loadedTrack = LoadedTrack(track: track, metadata: ConversionMetadata(
                title: "Song",
                artist: "Artist",
                albumArtist: "Artist",
                album: "Album",
                trackNumber: 1,
                year: 2020
            ))
            
            let organizer = LibraryOrganizerService(fileManager: .default)
            
            // First run: Copy
            try await organizer.organize(
                tracks: [loadedTrack],
                destinationFolder: destDir,
                copyOnly: true
            )
            
            let targetURL = destDir
                .appendingPathComponent("Artist")
                .appendingPathComponent("[2020] - Album")
                .appendingPathComponent("01 - Song.mp3")
            
            XCTAssertTrue(FileManager.default.fileExists(atPath: targetURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: trackURL.path)) // Copy: original remains
            
            // Second run: same source, unchanged bytes → already imported. The
            // organizer must reuse the existing copy, not mint "01 - Song (1)".
            let rerun = try await organizer.organize(
                tracks: [loadedTrack],
                destinationFolder: destDir,
                copyOnly: true
            )

            let collisionURL = destDir
                .appendingPathComponent("Artist")
                .appendingPathComponent("[2020] - Album")
                .appendingPathComponent("01 - Song (1).mp3")

            XCTAssertFalse(FileManager.default.fileExists(atPath: collisionURL.path),
                           "re-importing an identical file must not duplicate it")
            XCTAssertEqual(rerun.first?.track.fileURL.path, targetURL.path,
                           "the returned track should point at the existing library copy")
        }
    }

    func testOrganizeCollisionStillUniquesDifferentContent() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerRealCollisionTest") { tempDir in
            let sourceDir = tempDir.appendingPathComponent("Original")
            let destDir = tempDir.appendingPathComponent("Organized")
            try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

            // A different recording that plans to the same target name.
            let occupiedURL = destDir
                .appendingPathComponent("Artist")
                .appendingPathComponent("[2020] - Album")
            try FileManager.default.createDirectory(at: occupiedURL, withIntermediateDirectories: true)
            try "an entirely different recording".write(
                to: occupiedURL.appendingPathComponent("01 - Song.mp3"), atomically: true, encoding: .utf8)

            let trackURL = sourceDir.appendingPathComponent("original_file.mp3")
            try "mp3 data".write(to: trackURL, atomically: true, encoding: .utf8)
            let loadedTrack = LoadedTrack(
                track: AudioTrack(fileURL: trackURL, title: "Song", artist: "Artist",
                                  album: "Album", year: 2020, trackNumber: 1),
                metadata: ConversionMetadata(title: "Song", artist: "Artist", albumArtist: "Artist",
                                             album: "Album", trackNumber: 1, year: 2020)
            )

            let organizer = LibraryOrganizerService(fileManager: .default)
            let result = try await organizer.organize(tracks: [loadedTrack], destinationFolder: destDir, copyOnly: true)

            let collisionURL = occupiedURL.appendingPathComponent("01 - Song (1).mp3")
            XCTAssertTrue(FileManager.default.fileExists(atPath: collisionURL.path),
                          "different content with the same name must still be uniqued, never overwritten or dropped")
            XCTAssertEqual(result.first?.track.fileURL.path, collisionURL.path)
        }
    }
    
    func testOrganizeWithoutAlbumArtist() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerNoArtistTest") { tempDir in
            let sourceDir = tempDir.appendingPathComponent("Original")
            let destDir = tempDir.appendingPathComponent("Organized")
            
            try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            
            let nestedDir = sourceDir.appendingPathComponent("FolderA").appendingPathComponent("FolderB")
            try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
            
            let track1URL = nestedDir.appendingPathComponent("track1.mp3")
            let track2URL = nestedDir.appendingPathComponent("track2.mp3")
            try "track 1 data".write(to: track1URL, atomically: true, encoding: .utf8)
            try "track 2 data".write(to: track2URL, atomically: true, encoding: .utf8)
            
            let track1 = AudioTrack(fileURL: track1URL, title: "Track 1")
            let track2 = AudioTrack(fileURL: track2URL, title: "Track 2")
            let loaded1 = LoadedTrack(track: track1, metadata: ConversionMetadata(title: "Track 1"))
            let loaded2 = LoadedTrack(track: track2, metadata: ConversionMetadata(title: "Track 2"))
            
            let organizer = LibraryOrganizerService(fileManager: .default)
            
            let result = try await organizer.organize(
                tracks: [loaded1, loaded2],
                destinationFolder: destDir,
                copyOnly: true,
                organiseByAlbumArtist: false
            )
            
            let expected1 = destDir.appendingPathComponent("track1.mp3")
            let expected2 = destDir.appendingPathComponent("track2.mp3")
            
            XCTAssertTrue(FileManager.default.fileExists(atPath: expected1.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: expected2.path))
            
            XCTAssertEqual(result.count, 2)
            XCTAssertEqual(result[0].track.fileURL.path, expected1.path)
            XCTAssertEqual(result[1].track.fileURL.path, expected2.path)
        }
    }
    
    func testOrganizeWithoutAlbumArtistHierarchical() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerNoArtistHierarchicalTest") { tempDir in
            let sourceDir = tempDir.appendingPathComponent("Original")
            let destDir = tempDir.appendingPathComponent("Organized")
            
            try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            
            let dirA = sourceDir.appendingPathComponent("FolderA")
            let dirB = sourceDir.appendingPathComponent("FolderB")
            try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
            
            let track1URL = dirA.appendingPathComponent("track1.mp3")
            let track2URL = dirB.appendingPathComponent("track2.mp3")
            try "track 1".write(to: track1URL, atomically: true, encoding: .utf8)
            try "track 2".write(to: track2URL, atomically: true, encoding: .utf8)
            
            let track1 = AudioTrack(fileURL: track1URL, title: "Track 1")
            let track2 = AudioTrack(fileURL: track2URL, title: "Track 2")
            let loaded1 = LoadedTrack(track: track1, metadata: ConversionMetadata(title: "Track 1"))
            let loaded2 = LoadedTrack(track: track2, metadata: ConversionMetadata(title: "Track 2"))
            
            let organizer = LibraryOrganizerService(fileManager: .default)
            
            let result = try await organizer.organize(
                tracks: [loaded1, loaded2],
                destinationFolder: destDir,
                copyOnly: true,
                organiseByAlbumArtist: false
            )
            
            let expected1 = destDir.appendingPathComponent("FolderA").appendingPathComponent("track1.mp3")
            let expected2 = destDir.appendingPathComponent("FolderB").appendingPathComponent("track2.mp3")
            
            XCTAssertTrue(FileManager.default.fileExists(atPath: expected1.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: expected2.path))
            
            XCTAssertEqual(result.count, 2)
            XCTAssertEqual(result[0].track.fileURL.path, expected1.path)
            XCTAssertEqual(result[1].track.fileURL.path, expected2.path)
        }
    }
}

extension LibraryOrganizerServiceTests {
    /// Importing an album with unlabeled artwork writes an auto-classified
    /// manifest into the destination folder (cover promoted), so the ART grid
    /// shows real roles instead of AUTO and the right image leads.
    func testImportWritesAutoManifestForUnlabeledArtwork() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerManifestTest") { tempDir in
            let sourceDir = tempDir.appendingPathComponent("Original")
            let destDir = tempDir.appendingPathComponent("Organized")
            try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

            let trackURL = sourceDir.appendingPathComponent("01 Song.mp3")
            try "audio".write(to: trackURL, atomically: true, encoding: .utf8)
            // A real 1x1 PNG so the dimension sniffer has a header to read.
            let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
            try png.write(to: sourceDir.appendingPathComponent("scan01.png"))

            let loaded = LoadedTrack(
                track: AudioTrack(fileURL: trackURL, title: "Song", artist: "A", album: "B"),
                metadata: ConversionMetadata(title: "Song", artist: "A", album: "B")
            )
            let organizer = LibraryOrganizerService(fileManager: .default)
            _ = try await organizer.organize(tracks: [loaded], destinationFolder: destDir, copyOnly: true)

            let candidates = FileManager.default.enumerator(at: destDir, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }
                .filter { $0.lastPathComponent == ArtworkManifest.fileName } ?? []
            XCTAssertEqual(candidates.count, 1, "expected one auto-written manifest under \(destDir.path), got \(candidates)")
            let manifest = try XCTUnwrap(ArtworkManifest.load(from: candidates[0].deletingLastPathComponent()))
            XCTAssertEqual(manifest.roles["scan01.png"], ArtworkRole.cover,
                           "the only unlabeled square image should be promoted to cover")
        }
    }
}

/// Move mode deletes a source folder, so it may only do that when nothing in it
/// would be lost.
final class LibraryOrganizerSourceRemovalTests: XCTestCase {
    private let fm = FileManager.default

    private func write(_ text: String, to url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func track(_ url: URL, number: Int) -> LoadedTrack {
        LoadedTrack(
            track: AudioTrack(fileURL: url, title: "Song \(number)", artist: "Artist", album: "Album",
                              trackNumber: number),
            metadata: ConversionMetadata(title: "Song \(number)", artist: "Artist", albumArtist: "Artist",
                                         album: "Album", trackNumber: number))
    }

    /// Moves the tracks into `<root>/Library` and returns the album folder there.
    private func move(_ urls: [URL], under root: URL) async throws -> URL {
        let library = root.appendingPathComponent("Library")
        let tracks = urls.enumerated().map { track($0.element, number: $0.offset + 1) }
        try await LibraryOrganizerService().organize(tracks: tracks, destinationFolder: library)
        return library.appendingPathComponent("Artist").appendingPathComponent("Album")
    }

    func testALooseFileLeavesUnrelatedFilesAndFoldersWhereTheyAre() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerLooseTest") { root in
            let source = root.appendingPathComponent("Downloads")
            let song = source.appendingPathComponent("song.mp3")
            try write("audio", to: song)
            try write("notes", to: source.appendingPathComponent("notes.txt"))
            try write("returns", to: source.appendingPathComponent("Taxes/2025.pdf"))

            _ = try await move([song], under: root)

            XCTAssertFalse(fm.fileExists(atPath: song.path))
            XCTAssertTrue(fm.fileExists(atPath: source.appendingPathComponent("notes.txt").path))
            XCTAssertTrue(fm.fileExists(atPath: source.appendingPathComponent("Taxes/2025.pdf").path))
        }
    }

    func testAFolderStillHoldingAudioStays() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerDSFTest") { root in
            let source = root.appendingPathComponent("Source")
            let song = source.appendingPathComponent("song.mp3")
            let dsd = source.appendingPathComponent("other.dsf")
            try write("audio", to: song)
            try write("dsd", to: dsd)

            let album = try await move([song], under: root)

            XCTAssertTrue(fm.fileExists(atPath: dsd.path))
            XCTAssertFalse(fm.fileExists(atPath: album.appendingPathComponent("other.dsf").path),
                           "audio is not a supporting file")
        }
    }

    func testAHiddenFileKeepsTheFolder() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerHiddenTest") { root in
            let source = root.appendingPathComponent("Source")
            let song = source.appendingPathComponent("song.mp3")
            let hidden = source.appendingPathComponent(".secret")
            try write("audio", to: song)
            try write("keep me", to: hidden)

            _ = try await move([song], under: root)

            XCTAssertTrue(fm.fileExists(atPath: hidden.path))
        }
    }

    func testOurOwnArtworkManifestDoesNotKeepTheFolder() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerManifestTest") { root in
            let source = root.appendingPathComponent("Source")
            let song = source.appendingPathComponent("song.mp3")
            try write("audio", to: song)
            try write("cover", to: source.appendingPathComponent("cover.jpg"))
            try ArtworkManifest().save(to: source)

            let album = try await move([song], under: root)

            XCTAssertFalse(fm.fileExists(atPath: source.path))
            XCTAssertTrue(fm.fileExists(atPath: album.appendingPathComponent(ArtworkManifest.fileName).path))
        }
    }

    func testAnAlbumFolderWhoseExtrasWereCopiedIsRemoved() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerCleanupTest") { root in
            let source = root.appendingPathComponent("Source")
            let song = source.appendingPathComponent("song.mp3")
            try write("audio", to: song)
            try write("cover", to: source.appendingPathComponent("cover.jpg"))
            try write("log", to: source.appendingPathComponent("rip.log"))
            try write("page", to: source.appendingPathComponent("Scans/page1.jpg"))
            try write("finder", to: source.appendingPathComponent(".DS_Store"))

            let album = try await move([song], under: root)

            XCTAssertFalse(fm.fileExists(atPath: source.path))
            for name in ["cover.jpg", "rip.log", "Scans/page1.jpg"] {
                XCTAssertTrue(fm.fileExists(atPath: album.appendingPathComponent(name).path), name)
            }
        }
    }

    /// CD1 and CD2 file into one album folder, which has room for one cover.jpg.
    func testADiscFolderWhoseCoverWasNotCopiedStays() async throws {
        try await withTemporaryDirectory(prefix: "OrganizerDiscCoverTest") { root in
            let cd1 = root.appendingPathComponent("Rip/CD1")
            let cd2 = root.appendingPathComponent("Rip/CD2")
            let first = cd1.appendingPathComponent("a.mp3")
            let second = cd2.appendingPathComponent("b.mp3")
            try write("one", to: first)
            try write("two", to: second)
            try write("front", to: cd1.appendingPathComponent("cover.jpg"))
            try write("a different front", to: cd2.appendingPathComponent("cover.jpg"))

            _ = try await move([first, second], under: root)

            XCTAssertFalse(fm.fileExists(atPath: cd1.path))
            XCTAssertTrue(fm.fileExists(atPath: cd2.appendingPathComponent("cover.jpg").path))
        }
    }
}
#endif
