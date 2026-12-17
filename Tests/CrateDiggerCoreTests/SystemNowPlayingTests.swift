import XCTest
@testable import CrateDiggerCore

/// What macOS is told is playing decides where the media keys go: an app the
/// system sees as paused never receives them, and the Play key launches Music
/// instead. A stream used to publish nothing, so a playing radio stream left
/// the keys dead.
final class SystemNowPlayingTests: XCTestCase {
    private func track(artworkHash: String? = "abc") -> AudioTrack {
        var audio = AudioTrack(
            fileURL: URL(fileURLWithPath: "/m/a.flac"), title: "Song",
            artist: "Artist", album: "Album", formatName: "flac"
        )
        audio.artworkHash = artworkHash
        return audio
    }

    private func stream(kind: StreamKind, thumbnail: String? = "https://i.ytimg.com/vi/x/hq.jpg") -> StreamSource {
        StreamSource(
            id: "s", url: "https://youtu.be/x", title: "Lofi Radio", channel: "Channel",
            kind: kind, hue: 0, addedAt: Date(), thumbnailURL: thumbnail
        )
    }

    func testPlayingLiveStreamIsPublishedAsPlaying() throws {
        let item = try XCTUnwrap(SystemNowPlaying.resolve(
            stream: stream(kind: .live), track: track(), state: .playing,
            currentTime: 120, duration: 0
        ))
        XCTAssertEqual(item.title, "Lofi Radio")
        XCTAssertEqual(item.artist, "Channel")
        XCTAssertNil(item.album)
        XCTAssertEqual(item.rate, 1)
        XCTAssertTrue(item.isLiveStream)
        XCTAssertNil(item.duration, "a live stream has no length to scrub")
        XCTAssertNil(item.elapsed)
        XCTAssertEqual(item.artwork, .remote(URL(string: "https://i.ytimg.com/vi/x/hq.jpg")!))
    }

    func testStreamOutranksThePausedLibraryTrackUnderIt() throws {
        // Starting a stream pauses the library track; the stream is what plays.
        let item = try XCTUnwrap(SystemNowPlaying.resolve(
            stream: stream(kind: .mix), track: track(), state: .playing,
            currentTime: 30, duration: 3600
        ))
        XCTAssertEqual(item.title, "Lofi Radio")
        XCTAssertFalse(item.isLiveStream)
        XCTAssertEqual(item.duration, 3600)
        XCTAssertEqual(item.elapsed, 30)
    }

    func testVideoWithUnknownLengthPublishesNoDuration() throws {
        let item = try XCTUnwrap(SystemNowPlaying.resolve(
            stream: stream(kind: .video, thumbnail: nil), track: nil, state: .paused,
            currentTime: 0, duration: 0
        ))
        XCTAssertEqual(item.rate, 0)
        XCTAssertNil(item.duration)
        XCTAssertNil(item.artwork)
    }

    func testLibraryTrackIsPublishedAsBefore() throws {
        let item = try XCTUnwrap(SystemNowPlaying.resolve(
            stream: nil, track: track(), state: .playing, currentTime: 12, duration: 240
        ))
        XCTAssertEqual(item.title, "Song")
        XCTAssertEqual(item.artist, "Artist")
        XCTAssertEqual(item.album, "Album")
        XCTAssertEqual(item.duration, 240)
        XCTAssertEqual(item.elapsed, 12)
        XCTAssertEqual(item.rate, 1)
        XCTAssertFalse(item.isLiveStream)
        XCTAssertEqual(item.artwork, .library(hash: "abc"))
    }

    func testPausedTrackHasRateZero() throws {
        let item = try XCTUnwrap(SystemNowPlaying.resolve(
            stream: nil, track: track(artworkHash: nil), state: .paused, currentTime: 12, duration: 240
        ))
        XCTAssertEqual(item.rate, 0)
        XCTAssertNil(item.artwork)
    }

    func testNothingLoadedPublishesNothing() {
        XCTAssertNil(SystemNowPlaying.resolve(stream: nil, track: nil, state: .idle, currentTime: 0, duration: 0))
    }
}
