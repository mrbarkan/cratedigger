#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class BitDepthBackfillTests: XCTestCase {

    private func track(_ path: String, format: String?, kbps: Int? = nil, depth: Int? = nil,
                       title: String = "T") -> LoadedTrack {
        LoadedTrack(
            track: AudioTrack(fileURL: URL(fileURLWithPath: path), title: title, formatName: format,
                              bitrateKbps: kbps, sampleRateHz: 44_100, bitDepth: depth),
            metadata: ConversionMetadata(title: title))
    }

    // MARK: - Candidates

    func testCandidatesAreLosslessTracksWithNoDepthInLibraryOrder() {
        let tracks = [
            track("/m/a.flac", format: "FLAC"),
            track("/m/b.mp3", format: "MP3", kbps: 320),
            track("/m/c.m4a", format: "ALAC"),
            track("/m/d.flac", format: "FLAC", depth: 16),
            track("/m/e.dsf", format: "DSD64"),
            track("/m/f.wav", format: "PCM_S24LE"),
            track("/m/g.wav", format: "DTS", kbps: 1_411),
            track("/m/h.m4a", format: "AAC", kbps: 256),
        ]
        XCTAssertEqual(BitDepthBackfill.candidates(in: tracks).map(\.path), ["/m/a.flac", "/m/c.m4a", "/m/f.wav"])
    }

    func testCandidatesLeaveOutWhatWasTriedAndListEachFileOnce() {
        let tracks = [
            track("/m/a.flac", format: "FLAC"),
            track("/m/a.flac", format: "FLAC"),          // the same file in a second crate
            track("/m/b.flac", format: "FLAC"),
        ]
        XCTAssertEqual(BitDepthBackfill.candidates(in: tracks).map(\.path), ["/m/a.flac", "/m/b.flac"])
        XCTAssertEqual(BitDepthBackfill.candidates(in: tracks, excluding: ["/m/a.flac"]).map(\.path), ["/m/b.flac"])
    }

    func testARemoteTrackIsNeverACandidate() {
        let remote = LoadedTrack(
            track: AudioTrack(fileURL: URL(string: "https://music.example/rest/stream?id=7")!, title: "R",
                              formatName: "FLAC"),
            metadata: ConversionMetadata(title: "R"))
        XCTAssertEqual(BitDepthBackfill.candidates(in: [remote]), [])
    }

    // MARK: - Applying

    func testApplyChangesOnlyTheBitDepthOfTheStoredTrack() throws {
        try withTemporaryDirectory(prefix: "bitdepth") { dir in
            let store = TrackStore(fileURL: dir.appendingPathComponent("library.cdtracks"))
            store.upsert(track("/m/a.flac", format: "FLAC", title: "Scanned"))
            store.upsert(track("/m/b.flac", format: "FLAC", depth: 16))
            // Retagged while the probe was running: the store has the new title.
            let scanned = try XCTUnwrap(store.track(path: "/m/a.flac"))
            var editedTrack = scanned.track
            editedTrack.title = "Edited"
            let edited = LoadedTrack(track: editedTrack, metadata: ConversionMetadata(title: "Edited", genre: "Jazz"),
                                     recordMarkers: [RecordMarker(startSeconds: 0, endSeconds: 10, title: "Side A")])
            store.upsert(edited)
            let before = store.revision

            let changed = BitDepthBackfill.apply(
                ["/m/a.flac": 24, "/m/b.flac": 24, "/m/gone.flac": 24, "/m/zero.flac": 0], to: store)

            XCTAssertEqual(changed, 1)
            var expectedTrack = editedTrack
            expectedTrack.bitDepth = 24
            let expected = LoadedTrack(track: expectedTrack, metadata: edited.metadata,
                                       recordMarkers: edited.recordMarkers)
            XCTAssertEqual(store.track(path: "/m/a.flac"), expected, "nothing but the depth moved")
            XCTAssertEqual(store.track(path: "/m/b.flac")?.track.bitDepth, 16, "a depth already there is kept")
            XCTAssertNil(store.track(path: "/m/gone.flac"), "a track no longer in the library is not put back")
            XCTAssertEqual(store.count, 2)
            XCTAssertEqual(store.revision, before + 1)
            XCTAssertEqual(AudioQuality.of(expected.track), .hiRes)
        }
    }

    func testApplyingNothingLeavesTheStoreClean() throws {
        try withTemporaryDirectory(prefix: "bitdepth") { dir in
            let store = TrackStore(fileURL: dir.appendingPathComponent("library.cdtracks"))
            store.upsert(track("/m/a.flac", format: "FLAC", depth: 16))
            let before = store.revision
            XCTAssertEqual(BitDepthBackfill.apply(["/m/a.flac": 24], to: store), 0)
            XCTAssertEqual(BitDepthBackfill.apply([:], to: store), 0)
            XCTAssertEqual(store.revision, before)
        }
    }

    // MARK: - The store's revision

    func testTheRevisionMovesOnlyOnARealChange() throws {
        try withTemporaryDirectory(prefix: "bitdepth") { dir in
            let store = TrackStore(fileURL: dir.appendingPathComponent("library.cdtracks"))
            XCTAssertEqual(store.revision, 0)
            let one = track("/m/a.flac", format: "FLAC")
            store.upsert(one)
            XCTAssertEqual(store.revision, 1)
            store.upsert(one)
            XCTAssertEqual(store.revision, 1, "the same track again is no change")
            store.remove(path: "/m/missing.flac")
            XCTAssertEqual(store.revision, 1)
            store.remove(path: "/m/a.flac")
            XCTAssertEqual(store.revision, 2)
            let other = TrackStore(fileURL: dir.appendingPathComponent("other.cdtracks"))
            XCTAssertNotEqual(store.identity, other.identity)
        }
    }

    // MARK: - The probe

    func testTheProbeAsksFFprobeForTheDepthAlone() throws {
        try withTemporaryDirectory(prefix: "bitdepth") { dir in
            let stub = try writeExecutableStub(named: "ffprobe", contents: "#!/bin/sh\necho stub\n", in: dir)
            let runner = RecordingRunner(output: #"""
            { "programs": [], "streams": [ { "codec_type": "audio", "bits_per_sample": 0, "bits_per_raw_sample": "24" } ] }
            """#)
            let service = try MetadataProbeService(ffprobeExecutableURL: stub, commandRunner: runner)
            let file = dir.appendingPathComponent("a.flac")
            XCTAssertEqual(try service.bitDepth(of: file), 24)
            let arguments = try XCTUnwrap(runner.calls.first)
            XCTAssertEqual(arguments, ["-v", "error", "-select_streams", "a:0", "-show_entries",
                                       "stream=codec_type,bits_per_raw_sample,bits_per_sample",
                                       "-of", "json", file.path])
            XCTAssertFalse(arguments.contains("-show_format"), "no tags are read")
        }
    }

    func testTheProbeGivesNoDepthForALossyStreamOrAFailure() async throws {
        try await withTemporaryDirectory(prefix: "bitdepth") { dir in
            let stub = try writeExecutableStub(named: "ffprobe", contents: "#!/bin/sh\necho stub\n", in: dir)
            let lossy = try MetadataProbeService(ffprobeExecutableURL: stub, commandRunner: RecordingRunner(
                output: #"{ "streams": [ { "codec_type": "audio", "bits_per_sample": 0 } ] }"#))
            XCTAssertNil(try lossy.bitDepth(of: dir.appendingPathComponent("a.mp3")))

            let failing = try MetadataProbeService(ffprobeExecutableURL: stub,
                                                   commandRunner: RecordingRunner(output: "", status: 1))
            XCTAssertThrowsError(try failing.bitDepth(of: dir.appendingPathComponent("a.flac")))
            // The file is not there, so the fallback is not asked and there is no depth.
            let depth = await BitDepthProbe(ffprobe: failing).bitDepth(of: dir.appendingPathComponent("missing.flac"))
            XCTAssertNil(depth)
        }
    }
}

private final class RecordingRunner: CommandRunning, @unchecked Sendable {
    private let output: String
    private let status: Int32
    private(set) var calls: [[String]] = []

    init(output: String, status: Int32 = 0) {
        self.output = output
        self.status = status
    }

    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        calls.append(arguments)
        return CommandOutput(terminationStatus: status, standardOutput: output, standardError: status == 0 ? "" : "failed")
    }
}
#endif
