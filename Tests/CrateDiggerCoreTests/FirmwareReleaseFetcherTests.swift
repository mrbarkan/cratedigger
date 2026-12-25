import XCTest
@testable import CrateDiggerCore

final class FirmwareReleaseFetcherTests: XCTestCase {
    private struct Answer {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        var redirect: String?
        var error: URLError.Code?
    }

    private final class Stub: URLProtocol {
        nonisolated(unsafe) static var handler: ((URLRequest) -> Answer)?
        nonisolated(unsafe) static var requests: [URLRequest] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            Self.requests.append(request)
            let answer = Self.handler!(request)
            if let code = answer.error {
                client?.urlProtocol(self, didFailWithError: URLError(code))
                return
            }
            var headers = answer.headers
            headers["Location"] = answer.redirect
            let response = HTTPURLResponse(url: request.url!, statusCode: answer.redirect == nil ? answer.status : 302,
                                           httpVersion: "HTTP/1.1", headerFields: headers)!
            if let target = answer.redirect {
                var next = request
                next.url = URL(string: target)!
                client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: answer.body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private var fetcher: GitHubFirmwareFetcher!

    override func setUp() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        fetcher = GitHubFirmwareFetcher(session: URLSession(configuration: configuration))
        Stub.requests = []
    }

    override func tearDown() { Stub.handler = nil }

    private var podbox: FirmwareSource { FirmwareFixtures.source("podbox") }

    /// Serves `archive` by range, as GitHub's file host does.
    private func serve(_ archive: Data) {
        Stub.handler = { request in
            let range = request.value(forHTTPHeaderField: "Range")!.dropFirst("bytes=".count)
            let ends = range.split(separator: "-").map { Int($0)! }
            return Answer(status: 206, headers: ["Content-Range": "bytes \(range)/\(archive.count)"],
                          body: archive.subdata(in: ends[0]..<(ends[1] + 1)))
        }
    }

    private func ranges() -> [String] { Stub.requests.compactMap { $0.value(forHTTPHeaderField: "Range") } }

    private func assertFails(_ expected: FirmwareFetchError, file: StaticString = #filePath, line: UInt = #line,
                             _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("no error", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? FirmwareFetchError, expected, file: file, line: line)
        }
    }

    func testTheReleaseRequest() async throws {
        let json = try FirmwareFixtures.releaseJSON("podbox")
        Stub.handler = { _ in Answer(body: json) }
        let release = try await fetcher.release(for: podbox, target: "ipodvideo")
        XCTAssertEqual(release.assetName, "rockbox-ipodvideo-5g-no-tools.zip")
        let request = try XCTUnwrap(Stub.requests.first)
        XCTAssertEqual(request.url?.absoluteString,
                       "https://api.github.com/repos/anthonyfletcher/podbox/releases/tags/latest")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), ReleaseProviderSupport.userAgent)
        XCTAssertEqual(request.timeoutInterval, 15)
        XCTAssertFalse(request.httpShouldHandleCookies)
    }

    func testNewestReleaseAddress() async throws {
        let json = try FirmwareFixtures.releaseJSON("rockpod")
        Stub.handler = { _ in Answer(body: json) }
        _ = try await fetcher.release(for: FirmwareFixtures.source("rockpod"), target: "ipodvideo")
        XCTAssertEqual(Stub.requests.first?.url?.absoluteString,
                       "https://api.github.com/repos/nuxcodes/rockpod/releases/latest")
    }

    func testFailures() async {
        let cases: [(Answer, FirmwareFetchError)] = [
            (Answer(status: 403), .limited), (Answer(status: 429), .limited),
            (Answer(status: 404), .noRelease("PodBox")), (Answer(status: 500), .unreadable),
            (Answer(error: .notConnectedToInternet), .offline), (Answer(error: .timedOut), .unreachable),
            (Answer(error: .cannotFindHost), .unreachable), (Answer(error: .networkConnectionLost), .unreachable),
            (Answer(body: Data(count: 2 * 1024 * 1024 + 1)), .unreadable),
        ]
        for (answer, expected) in cases {
            Stub.handler = { _ in answer }
            await assertFails(expected) { _ = try await fetcher.release(for: podbox, target: "ipodvideo") }
        }
        XCTAssertEqual(FirmwareFetchError.noRelease("PodBox").errorDescription,
                       "PodBox has no release to read right now. Try again later.")
        XCTAssertEqual(FirmwareFetchError.unreachable.errorDescription,
                       "CrateDigger could not reach GitHub. Check the internet connection and try again.")
    }

    func testARedirectToAForeignHostIsNotFollowed() async {
        Stub.handler = { _ in Answer(redirect: "https://example.com/release.json") }
        await assertFails(.unreadable) { _ = try await fetcher.release(for: podbox, target: "ipodvideo") }
        XCTAssertEqual(Stub.requests.compactMap { $0.url?.host }, ["api.github.com"])
    }

    func testARedirectToGitHubsFileHostIsFollowed() async throws {
        let archive = ZipMaker.zip([.init(".rockbox/rockbox.ipod", "image")])
        serve(archive)
        let part = Stub.handler!
        Stub.handler = { request in
            guard request.url?.host == "github.com" else { return part(request) }
            return Answer(redirect: "https://objects.githubusercontent.com/file")
        }
        let crcs = try await fetcher.archiveCRCs(of: FirmwareFixtures.release(size: archive.count))
        XCTAssertEqual(crcs.count, 1)
        XCTAssertEqual(Stub.requests.compactMap { $0.url?.host }, ["github.com", "objects.githubusercontent.com"])
    }

    func testAForeignAddressIsNeverAsked() async {
        var release = FirmwareFixtures.release()
        release = FirmwareRelease(sourceID: release.sourceID, title: "", tag: "", notes: "", assetName: "",
                                  assetURL: URL(string: "https://example.com/x.zip")!, size: 100,
                                  sha256: nil, fileDate: release.fileDate)
        Stub.handler = { _ in Answer() }
        await assertFails(.unreadable) { _ = try await fetcher.archiveCRCs(of: release) }
        XCTAssertTrue(Stub.requests.isEmpty)
    }

    func testTheFilesAReleaseBrings() async throws {
        let archive = ZipMaker.zip([.init(".rockbox/"), .init(".rockbox/rockbox.ipod", "image"),
                                    .init(".rockbox/themes/Scrim.cfg", "s"), .init("readme.txt", "x")])
        serve(archive)
        let files = try await fetcher.archiveFiles(of: FirmwareFixtures.release(size: archive.count))
        XCTAssertEqual(files, ["rockbox.ipod", "themes/Scrim.cfg"])
    }

    func testCRCsFromTheLast64KB() async throws {
        let archive = ZipMaker.zip([.init(".rockbox/pad", Data(count: 100_000)),
                                    .init(".rockbox/rockbox.ipod", "image")])
        serve(archive)
        let crcs = try await fetcher.archiveCRCs(of: FirmwareFixtures.release(size: archive.count))
        XCTAssertEqual(crcs, ["rockbox.ipod": FirmwareZip.crc32(Data("image".utf8))])
        XCTAssertEqual(ranges(), ["bytes=\(archive.count - 65536)-\(archive.count - 1)"])
    }

    func testADirectoryThatStartsEarlierIsReadAgain() async throws {
        let items = (0..<700).map { ZipMaker.Item(".rockbox/" + String(repeating: "a", count: 90) + "\($0)") }
        let archive = ZipMaker.zip(items + [.init(".rockbox/rockbox.ipod", "image")])
        serve(archive)
        let crcs = try await fetcher.archiveCRCs(of: FirmwareFixtures.release(size: archive.count))
        XCTAssertEqual(crcs.count, 1)
        XCTAssertEqual(ranges().count, 2)
        XCTAssertGreaterThan(Int(ranges()[1].dropFirst(6).split(separator: "-")[0])!, 0)
    }

    func testOnlyAPartOfTheSameFileIsAccepted() async {
        let archive = ZipMaker.zip([.init(".rockbox/rockbox.ipod", "image")])
        let release = FirmwareFixtures.release(size: archive.count)
        // The whole file instead of the part.
        Stub.handler = { _ in Answer(status: 200, body: archive) }
        await assertFails(.unreadable) { _ = try await fetcher.archiveCRCs(of: release) }
        // Replaced meanwhile: the file is another length now.
        serve(archive + Data(count: 10))
        await assertFails(.unreadable) { _ = try await fetcher.archiveCRCs(of: release) }
        // Too short an answer.
        Stub.handler = { _ in
            Answer(status: 206, headers: ["Content-Range": "bytes 0-\(archive.count - 1)/\(archive.count)"],
                   body: Data(archive.dropLast()))
        }
        await assertFails(.unreadable) { _ = try await fetcher.archiveCRCs(of: release) }
    }

    func testAZipWithoutAnImageOrThatIsNoZip() async {
        for archive in [ZipMaker.zip([.init(".rockbox/x", "x")]), Data(count: 500)] {
            serve(archive)
            await assertFails(.unreadable) {
                _ = try await fetcher.archiveCRCs(of: FirmwareFixtures.release(size: archive.count))
            }
        }
    }

    func testAnImpossibleSizeAsksForNothing() async {
        Stub.handler = { _ in Answer() }
        for size in [0, -5, Int.max] {
            await assertFails(.unreadable) {
                _ = try await fetcher.archiveCRCs(of: FirmwareFixtures.release(size: size))
            }
        }
        XCTAssertTrue(Stub.requests.isEmpty)
    }
}
