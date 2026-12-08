#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// Which tier a track lands in, from what the scan recorded about it.
final class AudioQualityTests: XCTestCase {

    private func quality(_ format: String?, ext: String = "bin", kbps: Int? = nil,
                         rate: Int? = nil, depth: Int? = nil) -> AudioQuality {
        AudioQuality.of(AudioTrack(fileURL: URL(fileURLWithPath: "/Music/track.\(ext)"), title: "T",
                                   formatName: format, bitrateKbps: kbps, sampleRateHz: rate, bitDepth: depth))
    }

    private struct Row {
        let format: String?
        var ext = "bin"
        var kbps: Int?
        var rate: Int?
        var depth: Int?
        let expected: AudioQuality
        var line: UInt = #line
    }

    private func check(_ rows: [Row]) {
        for row in rows {
            XCTAssertEqual(quality(row.format, ext: row.ext, kbps: row.kbps, rate: row.rate, depth: row.depth),
                           row.expected,
                           "\(row.format ?? "nil").\(row.ext) \(row.kbps ?? 0) kbps \(row.rate ?? 0) Hz \(row.depth ?? 0) bit",
                           line: row.line)
        }
    }

    func testTitlesRanksAndOrder() {
        XCTAssertEqual(AudioQuality.allCases, [.hiRes, .lossless, .lossyHigh, .lossyStandard, .lossyLow, .unknown])
        XCTAssertEqual(AudioQuality.allCases.map(\.rank), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(AudioQuality.allCases.map(\.title),
                       ["Hi-Res Lossless", "Lossless", "Lossy · High", "Lossy · Standard", "Lossy · Low",
                        "Unknown Quality"])
        XCTAssertEqual(AudioQuality.allCases.map(\.rawValue),
                       ["hiRes", "lossless", "lossyHigh", "lossyStandard", "lossyLow", "unknown"])
    }

    func testLosslessTiersAndTheirBoundaries() {
        check([
            Row(format: "FLAC", kbps: 900, rate: 44_100, depth: 16, expected: .lossless),
            Row(format: "FLAC", rate: 48_000, depth: 16, expected: .lossless),
            Row(format: "FLAC", rate: 88_200, depth: 16, expected: .hiRes),
            Row(format: "FLAC", rate: 44_100, depth: 24, expected: .hiRes),
            Row(format: "FLAC", rate: 96_000, depth: 24, expected: .hiRes),
            // Scanned before bit depth was recorded: the rate alone decides.
            Row(format: "FLAC", rate: 44_100, expected: .lossless),
            Row(format: "FLAC", rate: 192_000, expected: .hiRes),
            Row(format: "FLAC", expected: .lossless),
            // A lossless file's bitrate says nothing about its tier.
            Row(format: "FLAC", kbps: 120, rate: 44_100, depth: 16, expected: .lossless),
        ])
    }

    /// The names a scan really records: ffprobe's codec name, uppercased.
    func testEveryLosslessFormatIsLossless() {
        for format in ["FLAC", "ALAC", "WAV", "AIFF", "AIFC", "PCM_S16LE", "PCM_S24BE", "PCM_F32LE",
                       "APE", "WAVPACK", "TTA", "WMALOSSLESS"] {
            XCTAssertEqual(quality(format, rate: 44_100, depth: 16), .lossless, format)
            XCTAssertEqual(quality(format, rate: 96_000, depth: 24), .hiRes, format)
        }
    }

    func testLossyTiersAndTheirBoundaries() {
        check([
            Row(format: "MP3", kbps: 320, expected: .lossyHigh),
            Row(format: "MP3", kbps: 256, expected: .lossyHigh),
            Row(format: "MP3", kbps: 255, expected: .lossyStandard),
            Row(format: "MP3", kbps: 160, expected: .lossyStandard),
            Row(format: "MP3", kbps: 159, expected: .lossyLow),
            Row(format: "MP3", kbps: 64, expected: .lossyLow),
            // A lossy file is never promoted by its sample rate.
            Row(format: "OPUS", kbps: 128, rate: 48_000, expected: .lossyLow),
            Row(format: "AAC", kbps: 256, rate: 96_000, expected: .lossyHigh),
        ])
    }

    func testEveryLossyFormatIsLossy() {
        for format in ["MP3", "AAC", "VORBIS", "OPUS", "WMAV2", "WMAPRO", "MUSEPACK7", "MUSEPACK8", "MPC",
                       "MP2", "AC3"] {
            XCTAssertEqual(quality(format, kbps: 320), .lossyHigh, format)
        }
    }

    func testDSDIsAlwaysHiRes() {
        check([
            Row(format: "DSD64", rate: 2_822_400, depth: 1, expected: .hiRes),
            Row(format: "DSD128", expected: .hiRes),
            Row(format: "DSD", expected: .hiRes),
            Row(format: "DSD_LSBF_PLANAR", rate: 352_800, expected: .hiRes),
            Row(format: "DSF", expected: .hiRes),
            Row(format: nil, ext: "dsf", expected: .hiRes),
            Row(format: nil, ext: "dff", expected: .hiRes),
        ])
    }

    /// An MP4 container is AAC or ALAC. The codec name settles it when the
    /// scan has one; with only the container, a bit depth or a bitrate no AAC
    /// file reaches says ALAC.
    func testAmbiguousM4A() {
        check([
            Row(format: "ALAC", ext: "m4a", kbps: 850, rate: 44_100, depth: 16, expected: .lossless),
            Row(format: "ALAC", ext: "m4a", kbps: 2_800, rate: 96_000, depth: 24, expected: .hiRes),
            Row(format: "AAC", ext: "m4a", kbps: 256, expected: .lossyHigh),
            // Lossy by codec, whatever the bitrate.
            Row(format: "AAC", ext: "m4a", kbps: 900, expected: .lossyHigh),
            Row(format: "M4A", ext: "m4a", kbps: 256, expected: .lossyHigh),
            Row(format: "M4A", ext: "m4a", kbps: 128, expected: .lossyLow),
            Row(format: "M4A", ext: "m4a", kbps: 700, expected: .lossyHigh),
            Row(format: "M4A", ext: "m4a", kbps: 701, rate: 44_100, expected: .lossless),
            Row(format: "M4A", ext: "m4a", kbps: 2_800, rate: 96_000, expected: .hiRes),
            Row(format: "M4A", ext: "m4a", kbps: 600, rate: 44_100, depth: 16, expected: .lossless),
            Row(format: nil, ext: "m4a", kbps: 900, expected: .lossless),
            Row(format: nil, ext: "m4a", kbps: 192, expected: .lossyStandard),
            Row(format: "MOV", ext: "m4a", kbps: 192, expected: .lossyStandard),
            Row(format: "M4A", ext: "m4a", expected: .unknown),
        ])
    }

    func testUnknown() {
        check([
            Row(format: "MP3", expected: .unknown),
            Row(format: "MP3", kbps: 0, expected: .unknown),
            Row(format: nil, expected: .unknown),
            Row(format: "", expected: .unknown),
            Row(format: "MYSTERY", kbps: 320, rate: 96_000, depth: 24, expected: .unknown),
        ])
    }

    /// The extension answers only when the name is empty or is just a
    /// container. A codec this build does not know stays unknown.
    func testTheExtensionAnswersOnlyForAnEmptyOrContainerName() {
        check([
            Row(format: nil, ext: "flac", rate: 44_100, expected: .lossless),
            Row(format: "  ", ext: "wv", rate: 44_100, expected: .lossless),
            Row(format: nil, ext: "mp3", kbps: 192, expected: .lossyStandard),
            Row(format: "MATROSKA", ext: "flac", rate: 44_100, expected: .lossless),
            Row(format: "ASF", ext: "wma", kbps: 96, expected: .lossyLow),
            Row(format: "MYSTERY", ext: "ogg", kbps: 96, expected: .unknown),
            Row(format: "MYSTERY", ext: "flac", rate: 96_000, depth: 24, expected: .unknown),
            Row(format: "flac", ext: "bin", rate: 44_100, expected: .lossless),
        ])
    }

    /// A lossy stream in a lossless-looking file is lossy: DTS in a `.wav`,
    /// and the companded and ADPCM codecs whose names start with "pcm".
    func testLossyCodecsNeverReadLosslessFromTheirNameOrExtension() {
        check([
            Row(format: "DTS", ext: "wav", kbps: 1_411, rate: 44_100, expected: .lossyHigh),
            Row(format: "DCA", ext: "wav", kbps: 1_411, expected: .lossyHigh),
            Row(format: "PCM_MULAW", ext: "wav", kbps: 64, rate: 8_000, depth: 8, expected: .lossyLow),
            Row(format: "PCM_ALAW", ext: "wav", kbps: 64, expected: .lossyLow),
            Row(format: "ADPCM_MS", ext: "wav", kbps: 176, rate: 44_100, depth: 4, expected: .lossyStandard),
            Row(format: "ADPCM_IMA_WAV", ext: "wav", kbps: 352, expected: .lossyHigh),
            Row(format: "WMALOSSLESS", ext: "wma", rate: 44_100, depth: 16, expected: .lossless),
            Row(format: "PCM_S16LE", ext: "wav", rate: 44_100, depth: 16, expected: .lossless),
        ])
    }

    func testWantsBitDepthOnlyForLosslessTracksWithNone() {
        func wants(_ format: String?, ext: String = "bin", kbps: Int? = nil, depth: Int? = nil) -> Bool {
            AudioQuality.wantsBitDepth(AudioTrack(fileURL: URL(fileURLWithPath: "/Music/t.\(ext)"), title: "T",
                                                  formatName: format, bitrateKbps: kbps, bitDepth: depth))
        }
        XCTAssertTrue(wants("FLAC"))
        XCTAssertTrue(wants("ALAC"))
        XCTAssertTrue(wants("PCM_S24LE"))
        XCTAssertTrue(wants(nil, ext: "flac"))
        XCTAssertTrue(wants("M4A", ext: "m4a", kbps: 900), "an MP4 too big to be AAC is ALAC")
        XCTAssertFalse(wants("FLAC", depth: 16), "already known")
        XCTAssertFalse(wants("DSD64"), "DSD is Hi-Res whatever its depth")
        XCTAssertFalse(wants(nil, ext: "dsf"))
        XCTAssertFalse(wants("MP3", kbps: 320))
        XCTAssertFalse(wants("M4A", ext: "m4a", kbps: 256))
        XCTAssertFalse(wants("DTS", ext: "wav"))
        XCTAssertFalse(wants("MYSTERY", ext: "flac"))
    }

    func testCodableByRawValue() throws {
        let data = try JSONEncoder().encode([AudioQuality.hiRes, .lossyStandard])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"["hiRes","lossyStandard"]"#)
        XCTAssertEqual(try JSONDecoder().decode([AudioQuality].self, from: data), [.hiRes, .lossyStandard])
    }
}
#endif
