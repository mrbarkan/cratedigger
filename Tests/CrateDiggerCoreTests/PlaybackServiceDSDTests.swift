import XCTest
@testable import CrateDiggerCore

private final class FakeEngine: PlaybackEngineProtocol {
    var onItemReady: (() -> Void)?
    var onItemFailed: ((String) -> Void)?
    var onItemEnded: (() -> Void)?
    var onPeriodicTime: ((Double, Double) -> Void)?
    var currentTimeSeconds: Double = 0
    var durationSeconds: Double = 0
    private(set) var replacedURLs: [URL] = []
    private(set) var playCount = 0
    private(set) var pauseCount = 0
    func replaceCurrentItem(url: URL) { replacedURLs.append(url) }
    func play() { playCount += 1 }
    func pause() { pauseCount += 1 }
    func seek(toSeconds: Double) {}
    func setVolume(_ volume: Double) {}
    func setOutputDeviceUID(_ uid: String?) {}
}

/// Decoder whose completion we fire manually, to exercise the async seam.
private final class ManualDecoder: DSDPlaybackDecoding {
    var pending: ((Result<URL, Error>) -> Void)?
    let tempURL = URL(fileURLWithPath: "/tmp/decoded.caf")
    func canDecode(_ url: URL) -> Bool { url.pathExtension.lowercased() == "dsf" }
    func decode(_ url: URL, completion: @escaping (Result<URL, Error>) -> Void) { pending = completion }
    func fireSuccess() { pending?(.success(tempURL)); pending = nil }
}

private func item(_ path: String) -> PlaybackQueueItem {
    PlaybackQueueItem(url: URL(fileURLWithPath: path), title: "t", artist: "a", album: "b", durationSeconds: 100)
}

final class PlaybackServiceDSDTests: XCTestCase {
    func testNonDSDLoadsDirectly() {
        let engine = FakeEngine(); let decoder = ManualDecoder()
        let svc = PlaybackService(engine: engine, decoder: decoder)
        svc.load(queue: [item("/x/song.flac")], startIndex: 0, autoPlay: false)
        XCTAssertEqual(engine.replacedURLs, [URL(fileURLWithPath: "/x/song.flac")])
    }

    func testDSDDecodesBeforeReplacingItem() async {
        let engine = FakeEngine(); let decoder = ManualDecoder()
        let svc = PlaybackService(engine: engine, decoder: decoder)
        svc.load(queue: [item("/x/song.dsf")], startIndex: 0, autoPlay: false)
        // Nothing handed to the engine until decode finishes.
        XCTAssertTrue(engine.replacedURLs.isEmpty)
        decoder.fireSuccess()
        // The completion hops to the main queue (real decodes land on a
        // background queue) — pump it, matching the convention other
        // PlaybackService tests in this target use.
        await pumpMainQueue()
        XCTAssertEqual(engine.replacedURLs, [decoder.tempURL])
    }

    /// The engine still holds the previous track while the next one decodes.
    func testThePreviousTrackIsSilentAndCannotAdvanceTheQueueDuringADecode() async {
        let engine = FakeEngine(); let decoder = ManualDecoder()
        let svc = PlaybackService(engine: engine, decoder: decoder)
        svc.load(queue: [item("/x/a.flac"), item("/x/b.dsf"), item("/x/c.flac")], startIndex: 0, autoPlay: true)
        engine.onItemReady?()
        let pauses = engine.pauseCount
        let plays = engine.playCount

        svc.next()
        XCTAssertEqual(engine.pauseCount, pauses + 1)

        engine.onItemEnded?()
        engine.onItemReady?()
        svc.play()
        XCTAssertEqual(svc.currentIndex, 1, "the old item ending must not skip the decoding track")
        XCTAssertEqual(svc.state, .loading)
        XCTAssertEqual(engine.playCount, plays, "the old item must not be resumed")

        decoder.fireSuccess()
        await pumpMainQueue()
        engine.onItemReady?()
        XCTAssertEqual(svc.state, .playing)
        XCTAssertEqual(engine.playCount, plays + 1)
    }

    func testPauseDuringADecodeHolds() async {
        let engine = FakeEngine(); let decoder = ManualDecoder()
        let svc = PlaybackService(engine: engine, decoder: decoder)
        svc.load(queue: [item("/x/a.dsf")], startIndex: 0, autoPlay: true)
        svc.pause()
        decoder.fireSuccess()
        await pumpMainQueue()
        engine.onItemReady?()

        XCTAssertEqual(svc.state, .paused)
        XCTAssertEqual(engine.playCount, 0)
    }

    func testStaleDecodeIsDropped() async {
        let engine = FakeEngine(); let decoder = ManualDecoder()
        let svc = PlaybackService(engine: engine, decoder: decoder)
        svc.load(queue: [item("/x/a.dsf"), item("/x/b.flac")], startIndex: 0, autoPlay: false)
        let staleCompletion = decoder.pending          // decode of a.dsf in flight
        svc.next()                                      // user skips to b.flac
        XCTAssertEqual(engine.replacedURLs, [URL(fileURLWithPath: "/x/b.flac")])
        staleCompletion?(.success(decoder.tempURL))     // a.dsf decode lands late
        // The completion hops to the main queue — pump it so the stale-drop
        // guard actually runs before we assert (matching the convention in
        // testDSDDecodesBeforeReplacingItem).
        await pumpMainQueue()
        // The late decode must NOT replace the now-current flac.
        XCTAssertEqual(engine.replacedURLs, [URL(fileURLWithPath: "/x/b.flac")])
    }
}
