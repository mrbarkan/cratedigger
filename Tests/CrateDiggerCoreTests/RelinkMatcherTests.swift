#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class RelinkMatcherTests: XCTestCase {
    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    func testMatchesByFilename() {
        let map = RelinkMatcher.match(
            missing: [url("/old/Album/01.flac")],
            candidates: [url("/new/Album/01.flac"), url("/new/Album/02.flac")]
        )
        XCTAssertEqual(map[url("/old/Album/01.flac")], url("/new/Album/01.flac"))
    }

    func testUnmatchedFileIsOmitted() {
        let map = RelinkMatcher.match(
            missing: [url("/old/gone.flac")],
            candidates: [url("/new/other.flac")]
        )
        XCTAssertTrue(map.isEmpty)
    }

    func testCaseInsensitiveFilename() {
        let map = RelinkMatcher.match(
            missing: [url("/old/Song.FLAC")],
            candidates: [url("/new/song.flac")]
        )
        XCTAssertEqual(map[url("/old/Song.FLAC")], url("/new/song.flac"))
    }

    func testAmbiguousNamePrefersLongestSharedTrailingPath() {
        let map = RelinkMatcher.match(
            missing: [url("/old/Rock/Album/01.flac")],
            candidates: [url("/new/Jazz/Album/01.flac"), url("/new/Rock/Album/01.flac")]
        )
        XCTAssertEqual(map[url("/old/Rock/Album/01.flac")], url("/new/Rock/Album/01.flac"))
    }

    func testDuplicateFilenamesClaimDistinctCandidates() {
        let missing = [url("/old/A/01.flac"), url("/old/B/01.flac")]
        let map = RelinkMatcher.match(
            missing: missing,
            candidates: [url("/new/A/01.flac"), url("/new/B/01.flac")]
        )
        XCTAssertEqual(map[url("/old/A/01.flac")], url("/new/A/01.flac"))
        XCTAssertEqual(map[url("/old/B/01.flac")], url("/new/B/01.flac"))
        XCTAssertEqual(Set(map.values).count, 2, "each candidate used at most once")
    }

    func testExactOwnerClaimsItsFileBeforeAWeakerMatch() {
        let map = RelinkMatcher.match(
            missing: [url("/old/A/01.flac"), url("/old/B/01.flac")],
            candidates: [url("/new/B/01.flac")]
        )
        XCTAssertEqual(map, [url("/old/B/01.flac"): url("/new/B/01.flac")])
    }

    func testNameAloneIsNotEnoughWhenSeveralLibraryTracksShareIt() {
        let missing = [url("/old/A/01.flac")]
        let candidates = [url("/new/Other/01.flac")]
        let shared = RelinkMatcher.match(
            missing: missing, candidates: candidates,
            library: [url("/old/A/01.flac"), url("/old/C/01.FLAC")])
        XCTAssertTrue(shared.isEmpty)
        let alone = RelinkMatcher.match(missing: missing, candidates: candidates, library: missing)
        XCTAssertEqual(alone, [url("/old/A/01.flac"): url("/new/Other/01.flac")])
    }

    func testFilesTheCratesHoldAreNotCandidates() {
        let map = RelinkMatcher.match(
            missing: [url("/old/B/01 Intro.mp3")],
            candidates: [url("/Music/A/01 Intro.mp3")],
            held: [url("/music/a/01 intro.mp3")]
        )
        XCTAssertTrue(map.isEmpty)
    }

    private func loaded(_ path: String, id: UUID = UUID()) -> LoadedTrack {
        LoadedTrack(track: AudioTrack(id: id, fileURL: URL(fileURLWithPath: path), title: "t"),
                    metadata: ConversionMetadata())
    }

    /// A renamed dig folder is staged again at launch, so the new paths are
    /// already in the Prep Crate when the owner points at the folder.
    func testAStagedCopyDoesNotBlockItsOwnFile() {
        let old = url("/Users/x/Rips/song.flac")
        let new = url("/Users/x/Vinyl Rips/song.flac")
        XCTAssertEqual(RelinkMatcher.match(missing: [old], candidates: [new], library: [old, new]), [old: new])
    }

    func testNameAloneIsNotEnoughBetweenSeveralCandidates() {
        let map = RelinkMatcher.match(
            missing: [url("/old/A/01.flac")],
            candidates: [url("/new/B/01.flac"), url("/new/C/01.flac")])
        XCTAssertTrue(map.isEmpty)
    }

    func testAStagedCopyOfARelinkedFileIsADuplicate() {
        let relinked = loaded("/New/Album/01.flac")
        let staged = loaded("/new/album/01.FLAC")
        let other = loaded("/New/Album/02.flac")

        XCTAssertEqual(
            RelinkMatcher.stagedDuplicates(in: [staged, other, relinked], of: [relinked]),
            [staged.track.id])
    }

    func testAudioPropertiesComeFromTheNewFileAndTagsStay() {
        let old = LoadedTrack(
            track: AudioTrack(fileURL: URL(fileURLWithPath: "/m/x.mp3"), title: "Mine",
                              durationSeconds: 100, formatName: "flac", bitrateKbps: 900,
                              sampleRateHz: 96000, bitDepth: 24),
            metadata: ConversionMetadata(title: "Mine"))
        let fresh = LoadedTrack(
            track: AudioTrack(fileURL: URL(fileURLWithPath: "/m/x.mp3"), title: "File's",
                              durationSeconds: 99, formatName: "mp3", bitrateKbps: 192,
                              sampleRateHz: 44100),
            metadata: ConversionMetadata(title: "File's"))

        let updated = old.takingAudioProperties(of: fresh)

        XCTAssertEqual(updated.track.id, old.track.id)
        XCTAssertEqual(updated.track.title, "Mine")
        XCTAssertEqual(updated.metadata, old.metadata)
        XCTAssertEqual(updated.track.durationSeconds, 99)
        XCTAssertEqual(updated.track.formatName, "mp3")
        XCTAssertEqual(updated.track.bitrateKbps, 192)
        XCTAssertEqual(updated.track.sampleRateHz, 44100)
        XCTAssertNil(updated.track.bitDepth)
    }
}
#endif
