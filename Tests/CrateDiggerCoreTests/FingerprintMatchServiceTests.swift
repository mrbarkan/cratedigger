#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// DEEP SCAN end to end with a fake fpcalc and canned answers from AcoustID and
/// MusicBrainz: nothing is spawned, fetched or slept on.
final class FingerprintMatchServiceTests: XCTestCase {

    private final class StubProtocol: URLProtocol {
        nonisolated(unsafe) static var handler: ((URL) -> (status: Int, body: String))?

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url, let answer = Self.handler?(url),
                  let response = HTTPURLResponse(url: url, statusCode: answer.status,
                                                 httpVersion: nil, headerFields: nil)
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    /// Reads every file but those whose name starts with "broken".
    private struct FakeFpcalc: CommandRunning {
        func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
            let broken = URL(fileURLWithPath: arguments.last ?? "").lastPathComponent.hasPrefix("broken")
            return CommandOutput(
                terminationStatus: broken ? 2 : 0,
                standardOutput: broken ? "" : #"{"duration":200,"fingerprint":"AQAD"}"#,
                standardError: ""
            )
        }
    }

    private func service() -> FingerprintMatchService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: config)
        return FingerprintMatchService(
            fingerprinter: AudioFingerprintService(fpcalcURL: URL(fileURLWithPath: "/fpcalc"), runner: FakeFpcalc()),
            acoustID: AcoustIDClient(session: session, apiKey: "test", minimumRequestInterval: 0),
            musicBrainz: MusicBrainzReleaseClient(
                session: session, gate: MusicBrainzGate(interval: .zero), retryPause: .zero
            )
        )
    }

    /// AcoustID recognises the files in order as `recordings`, each listed on
    /// `releases`; `nil` is a file it does not know. MusicBrainz answers with
    /// the release asked for, when `details` holds it.
    private func stub(recordings: [String?], releases: [String] = ["rel"], details: [String: String]) {
        var remaining = recordings
        let listed = releases.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
        StubProtocol.handler = { url in
            guard url.host == "api.acoustid.org" else {
                guard let body = details[url.lastPathComponent] else { return (404, "{}") }
                return (200, body)
            }
            guard let id = remaining.removeFirst() else { return (200, #"{"status":"ok","results":[]}"#) }
            return (200, """
            {"status":"ok","results":[{"score":0.9,"recordings":[{"id":"\(id)","releases":[\(listed)]}]}]}
            """)
        }
    }

    private let titles = ["Fine Time", "All the Way", "Love Less"]

    private func detail(_ releaseID: String, trackCount: Int = 3) -> String {
        let tracks = (1...trackCount).map { position in
            let title = position <= titles.count ? titles[position - 1] : "Extra \(position)"
            return """
            {"position":\(position),"title":"\(title)","length":200000,"recording":{"id":"rec-\(position)"}}
            """
        }.joined(separator: ",")
        return """
        {"id":"\(releaseID)","title":"Technique","artist-credit":[{"name":"New Order"}],
         "media":[{"position":1,"tracks":[\(tracks)]}]}
        """
    }

    private func file(_ name: String, number: Int, tagged: Bool = false) -> LoadedTrack {
        let url = URL(fileURLWithPath: "/M/New Order - Technique/\(name).flac")
        var metadata = ConversionMetadata()
        if tagged {
            metadata.title = titles[number - 1]
            metadata.artist = "New Order"
            metadata.albumArtist = "New Order"
            metadata.album = "Technique"
            metadata.trackNumber = number
            metadata.trackTotal = 3
        }
        return LoadedTrack(
            track: AudioTrack(fileURL: url, title: name, durationSeconds: 200),
            metadata: metadata
        )
    }

    private var album: [LoadedTrack] { (1...3).map { file("0\($0)", number: $0) } }

    func testAWholeAlbumHeardCanBeAppliedUnseen() async throws {
        stub(recordings: ["rec-1", "rec-2", "rec-3"], details: ["rel": detail("rel")])

        let result = await service().match(for: album)

        let match = try XCTUnwrap(result.matches.first)
        XCTAssertEqual(match.audioEvidence, AudioEvidence(agreeingFiles: 3, recognisedFiles: 3, albumFiles: 3))
        XCTAssertTrue(match.canApplyUnattended)
        XCTAssertEqual(result.recognisedFiles, 3)
        XCTAssertNil(result.alreadyCorrect)
    }

    func testOneRecognisedFileIsOfferedButNeverAppliedUnseen() async throws {
        stub(recordings: ["rec-1", nil, nil], details: ["rel": detail("rel")])

        let result = await service().match(for: album)

        let match = try XCTUnwrap(result.matches.first)
        XCTAssertEqual(match.score, 1)
        XCTAssertEqual(match.audioEvidence, AudioEvidence(agreeingFiles: 1, recognisedFiles: 1, albumFiles: 3))
        XCTAssertFalse(match.canApplyUnattended)
    }

    func testTagsTheAudioAgreesWithAreReportedAsCorrect() async {
        stub(recordings: ["rec-1", "rec-2", "rec-3"], details: ["rel": detail("rel")])
        let tagged = (1...3).map { file("0\($0)", number: $0, tagged: true) }

        let result = await service().match(for: tagged)

        XCTAssertEqual(result.matches, [])
        XCTAssertEqual(result.alreadyCorrect?.candidate.title, "Technique")
    }

    func testATiedVoteLeadsWithTheReleaseClosestToTheAlbumsSize() async {
        stub(recordings: ["rec-1", "rec-2", "rec-3"], releases: ["deluxe", "original"],
             details: ["deluxe": detail("deluxe", trackCount: 20), "original": detail("original")])

        let result = await service().match(for: album)

        XCTAssertEqual(result.matches.map(\.candidate.providerID), ["original", "deluxe"])
    }

    func testFilesThatCannotBeReadAreCounted() async {
        stub(recordings: [], details: [:])

        let result = await service().match(for: [file("broken 1", number: 1), file("broken 2", number: 2)])

        XCTAssertEqual(result.unreadableFiles, 2)
        XCTAssertEqual(result.failedLookups, 0)
        XCTAssertEqual(result.matches, [])
    }

    func testAnUnreachableAcoustIDIsCounted() async {
        StubProtocol.handler = nil

        let result = await service().match(for: album)

        XCTAssertEqual(result.failedLookups, 3)
        XCTAssertNil(result.serviceError)
    }

    func testAReleaseThatCannotBeFetchedIsCounted() async {
        stub(recordings: ["rec-1", "rec-2", "rec-3"], details: [:])

        let result = await service().match(for: album)

        XCTAssertEqual(result.failedReleases, 1)
        XCTAssertEqual(result.recognisedFiles, 3)
        XCTAssertEqual(result.matches, [])
    }

    func testARefusalPartWayKeepsWhatWasAlreadyRecognised() async {
        var lookups = 0
        let release = detail("rel")
        StubProtocol.handler = { url in
            guard url.host == "api.acoustid.org" else { return (200, release) }
            lookups += 1
            guard lookups < 3 else {
                return (400, #"{"status":"error","error":{"code":14,"message":"rate limit exceeded"}}"#)
            }
            return (200, """
            {"status":"ok","results":[{"score":0.9,"recordings":[{"id":"rec-\(lookups)","releases":[{"id":"rel"}]}]}]}
            """)
        }

        let result = await service().match(for: album)

        XCTAssertEqual(result.serviceError, .service(code: 14, message: "rate limit exceeded"))
        XCTAssertEqual(result.recognisedFiles, 2)
        XCTAssertEqual(result.matches.first?.audioEvidence,
                       AudioEvidence(agreeingFiles: 2, recognisedFiles: 2, albumFiles: 3))
    }
}
#endif
