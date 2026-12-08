#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class MetadataProbeServiceTests: XCTestCase {
    func testProbeParsesTagsAndArtworkDisposition() throws {
        let json = """
        {
          "streams": [
            {
              "index": 0,
              "codec_type": "audio",
              "disposition": { "attached_pic": 0 },
              "tags": { "language": "und" }
            },
            {
              "index": 1,
              "codec_type": "video",
              "disposition": { "attached_pic": 1 },
              "tags": { "comment": "Cover (front)" }
            }
          ],
          "format": {
            "tags": {
              "ARTIST": "Thom Yorke",
              "ALBUM": "The Eraser RMXS [Japan]"
            }
          }
        }
        """

        try withTemporaryDirectory(prefix: "CrateDiggerMetadataProbeTests") { temporaryDirectory in
            let fakeFFprobeURL = try writeExecutableStub(
                named: "ffprobe",
                contents: "#!/bin/sh\necho ffprobe stub\n",
                in: temporaryDirectory
            )

            let service = try MetadataProbeService(
                ffprobeExecutableURL: fakeFFprobeURL,
                commandRunner: FixedOutputCommandRunner(
                    output: CommandOutput(terminationStatus: 0, standardOutput: json, standardError: "")
                ),
                fileManager: FileManager.default
            )

            let metadata = try service.probe(url: temporaryDirectory.appendingPathComponent("sample.flac"))

            XCTAssertEqual(metadata.formatTags["ARTIST"], "Thom Yorke")
            XCTAssertEqual(metadata.formatTags["ALBUM"], "The Eraser RMXS [Japan]")
            XCTAssertEqual(metadata.streams.count, 2)
        }
    }


    /// Regression: tracks showed a dash instead of a time because ffprobe's
    /// duration was never parsed, leaving AVFoundation's 0 as the only answer.
    func testProbeParsesFormatAndStreamDuration() throws {
        let json = """
        {
          "streams": [
            { "index": 0, "codec_type": "audio", "duration": "245.373062" }
          ],
          "format": { "duration": "245.400000", "bit_rate": "1004000" }
        }
        """
        let metadata = try probe(json)
        XCTAssertEqual(metadata.formatDurationSeconds ?? 0, 245.4, accuracy: 0.001)
        XCTAssertEqual(metadata.primaryAudioStream?.durationSeconds ?? 0, 245.373062, accuracy: 0.001)
        XCTAssertEqual(metadata.resolvedDurationSeconds ?? 0, 245.4, accuracy: 0.001)
    }

    func testResolvedDurationFallsBackToAudioStreamWhenContainerHasNone() throws {
        let json = """
        {
          "streams": [
            { "index": 0, "codec_type": "audio", "duration": "180.5" }
          ],
          "format": { "duration": "N/A" }
        }
        """
        let metadata = try probe(json)
        XCTAssertNil(metadata.formatDurationSeconds)
        XCTAssertEqual(metadata.resolvedDurationSeconds ?? 0, 180.5, accuracy: 0.001)
    }

    func testResolvedDurationIsNilWhenNothingReportsOne() throws {
        let json = """
        { "streams": [ { "index": 0, "codec_type": "audio" } ], "format": {} }
        """
        XCTAssertNil(try probe(json).resolvedDurationSeconds)
    }

    /// A zero or negative duration is as useless as a missing one.
    func testResolvedDurationRejectsZero() throws {
        let json = """
        {
          "streams": [ { "index": 0, "codec_type": "audio", "duration": "0.000000" } ],
          "format": { "duration": "0" }
        }
        """
        XCTAssertNil(try probe(json).resolvedDurationSeconds)
    }

    // MARK: - Bit depth

    /// FLAC and ALAC: `bits_per_sample` is 0 and the depth is the string in
    /// `bits_per_raw_sample`.
    func testBitDepthComesFromBitsPerRawSample() throws {
        let json = """
        { "streams": [ { "index": 0, "codec_type": "audio", "codec_name": "flac",
                         "sample_rate": "96000", "bits_per_sample": 0, "bits_per_raw_sample": "24" } ],
          "format": {} }
        """
        XCTAssertEqual(try probe(json).primaryAudioStream?.bitDepth, 24)
    }

    /// PCM: no raw value at all, the depth is the number in `bits_per_sample`.
    func testBitDepthFallsBackToBitsPerSample() throws {
        let absent = """
        { "streams": [ { "index": 0, "codec_type": "audio", "codec_name": "pcm_s16le", "bits_per_sample": 16 } ],
          "format": {} }
        """
        XCTAssertEqual(try probe(absent).primaryAudioStream?.bitDepth, 16)

        let zero = """
        { "streams": [ { "index": 0, "codec_type": "audio", "codec_name": "pcm_s24le",
                         "bits_per_sample": 24, "bits_per_raw_sample": "0" } ],
          "format": {} }
        """
        XCTAssertEqual(try probe(zero).primaryAudioStream?.bitDepth, 24)
    }

    /// A lossy codec reports 0 or nothing. That is no depth, never a depth of 0.
    func testLossyCodecsHaveNoBitDepth() throws {
        let zero = """
        { "streams": [ { "index": 0, "codec_type": "audio", "codec_name": "mp3", "bits_per_sample": 0 } ],
          "format": {} }
        """
        XCTAssertNil(try probe(zero).primaryAudioStream?.bitDepth)

        let nothing = """
        { "streams": [ { "index": 0, "codec_type": "audio", "codec_name": "aac" } ], "format": {} }
        """
        XCTAssertNil(try probe(nothing).primaryAudioStream?.bitDepth)

        let notANumber = """
        { "streams": [ { "index": 0, "codec_type": "audio", "codec_name": "opus",
                         "bits_per_sample": 0, "bits_per_raw_sample": "N/A" } ],
          "format": {} }
        """
        XCTAssertNil(try probe(notANumber).primaryAudioStream?.bitDepth)
    }

    /// DSD is left as the probe gives it.
    func testDSDKeepsWhatTheProbeReports() throws {
        let json = """
        { "streams": [ { "index": 0, "codec_type": "audio", "codec_name": "dsd_lsbf_planar",
                         "sample_rate": "352800", "bits_per_sample": 8, "bits_per_raw_sample": "1" } ],
          "format": {} }
        """
        XCTAssertEqual(try probe(json).primaryAudioStream?.bitDepth, 1)
    }

    private func probe(_ json: String) throws -> ProbedMetadata {
        var result: ProbedMetadata!
        try withTemporaryDirectory(prefix: "CrateDiggerProbeDuration") { dir in
            let stub = try writeExecutableStub(named: "ffprobe",
                                               contents: "#!/bin/sh\necho stub\n",
                                               in: dir)
            let service = try MetadataProbeService(
                ffprobeExecutableURL: stub,
                commandRunner: FixedOutputCommandRunner(
                    output: CommandOutput(terminationStatus: 0, standardOutput: json, standardError: "")
                ),
                fileManager: FileManager.default
            )
            result = try service.probe(url: dir.appendingPathComponent("sample.flac"))
        }
        return result
    }

    func testProbeThrowsOnCommandFailure() throws {
        try withTemporaryDirectory(prefix: "CrateDiggerMetadataProbeTests") { temporaryDirectory in
            let fakeFFprobeURL = try writeExecutableStub(
                named: "ffprobe",
                contents: "#!/bin/sh\necho ffprobe stub\n",
                in: temporaryDirectory
            )

            let service = try MetadataProbeService(
                ffprobeExecutableURL: fakeFFprobeURL,
                commandRunner: FixedOutputCommandRunner(
                    output: CommandOutput(terminationStatus: 1, standardOutput: "", standardError: "ffprobe failed")
                ),
                fileManager: FileManager.default
            )

            XCTAssertThrowsError(
                try service.probe(url: temporaryDirectory.appendingPathComponent("sample.flac"))
            )
        }
    }
}

private struct FixedOutputCommandRunner: CommandRunning {
    let output: CommandOutput

    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        output
    }
}
#endif
