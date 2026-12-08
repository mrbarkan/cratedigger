import XCTest
@testable import CrateDiggerCore

final class AudioTrackTests: XCTestCase {
    func testWithIDChangesOnlyIdentity() {
        let original = AudioTrack(
            fileURL: URL(fileURLWithPath: "/Music/sideA.aiff"),
            title: "Side A", artist: "Lorde", album: "Solar Power",
            durationSeconds: 2570, formatName: "AIFF", bitrateKbps: 1411,
            sampleRateHz: 44100, year: 2021, trackNumber: 1, trackTotal: 2,
            discNumber: 1, discTotal: 1, artworkSource: .embedded, artworkHash: "abc"
        )
        let newID = UUID()
        let copy = original.withID(newID)

        XCTAssertEqual(copy.id, newID)
        XCTAssertNotEqual(copy.id, original.id)
        // Everything else is identical.
        XCTAssertEqual(copy.withID(original.id), original)
    }

    private let hiRes = AudioTrack(
        fileURL: URL(fileURLWithPath: "/Music/a.flac"), title: "A", formatName: "FLAC",
        sampleRateHz: 96_000, bitDepth: 24
    )

    func testCopiesCarryBitDepth() {
        XCTAssertEqual(hiRes.withID(UUID()).bitDepth, 24)
        XCTAssertEqual(hiRes.withFileURL(URL(fileURLWithPath: "/Music/b.flac")).bitDepth, 24)
    }

    func testBitDepthRoundTripsAndIsOmittedWhenNil() throws {
        let encoded = try JSONEncoder().encode(hiRes)
        XCTAssertEqual(try JSONDecoder().decode(AudioTrack.self, from: encoded), hiRes)

        var plain = hiRes
        plain.bitDepth = nil
        let json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertFalse(json.contains("bitDepth"), "a nil depth is not written")
    }

    /// Every library, catalog and snapshot saved before the field existed.
    func testATrackSavedWithoutBitDepthStillDecodes() throws {
        var plain = hiRes
        plain.bitDepth = nil
        let old = try JSONEncoder().encode(plain)
        let decoded = try JSONDecoder().decode(AudioTrack.self, from: old)
        XCTAssertNil(decoded.bitDepth)
        XCTAssertEqual(decoded.sampleRateHz, 96_000)
    }
}
