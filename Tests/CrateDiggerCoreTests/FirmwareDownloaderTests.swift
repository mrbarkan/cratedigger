import CryptoKit
import XCTest
@testable import CrateDiggerCore

final class FirmwareDownloaderTests: XCTestCase {
    private struct Answer {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        var redirect: String?
        var error: URLError.Code?
        /// Sends the body and then nothing more, as a line that went dead.
        var stalls = false
    }

    private final class Stub: URLProtocol {
        nonisolated(unsafe) static var handler: ((URLRequest) -> Answer)?
        nonisolated(unsafe) static var requests: [URLRequest] = []
        nonisolated(unsafe) static var stalled: (() -> Void)?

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
            if answer.stalls {
                Self.stalled?()
            } else {
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    /// The bytes received and expected, as the downloader reports them.
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [[Int64]] = []
        var all: [[Int64]] { lock.withLock { seen } }
        func add(_ received: Int64, _ total: Int64) { lock.withLock { seen.append([received, total]) } }
    }

    private var folder: URL!
    private var progress = Progress()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("FirmwareDownloaderTests-\(UUID().uuidString)", isDirectory: true)
        Stub.requests = []
    }

    override func tearDownWithError() throws {
        Stub.handler = nil
        Stub.stalled = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private var podbox: FirmwareSource { FirmwareFixtures.source("podbox") }
    private let zip = Data(String(repeating: "firmware ", count: 2000).utf8)
    private let newZip = Data(String(repeating: "newer firmware ", count: 2000).utf8)

    private func downloader(maximumSize: Int = 1 << 20, free: Int64 = .max) -> GitHubFirmwareDownloader {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return GitHubFirmwareDownloader(configuration: configuration, maximumSize: maximumSize,
                                        freeSpace: { _ in free })
    }

    private func sha256(_ data: Data) -> String { SHA256.hash(data: data).hexString }

    private func release(of data: Data) -> FirmwareRelease {
        FirmwareFixtures.release(size: data.count, sha256: sha256(data))
    }

    private func releaseJSON(of data: Data, asset: String = "rockbox-ipodvideo-5g-no-tools.zip") -> Data {
        Data("""
        {"tag_name": "latest", "name": "Latest build", "assets": [{
          "name": "\(asset)", "size": \(data.count), "digest": "sha256:\(sha256(data))",
          "updated_at": "2026-12-24T10:00:00Z",
          "browser_download_url": "https://github.com/anthonyfletcher/podbox/releases/download/latest/\(asset)"}]}
        """.utf8)
    }

    private func download(_ release: FirmwareRelease,
                          with downloader: GitHubFirmwareDownloader? = nil) async throws
        -> (file: URL, release: FirmwareRelease) {
        let progress = progress
        return try await (downloader ?? self.downloader()).package(
            for: podbox, target: "ipodvideo", release: release, into: folder,
            progress: { progress.add($0, $1) })
    }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func assertFails<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath,
                                                   line: UInt = #line, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("no error", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? E, expected, "\(error)", file: file, line: line)
        }
    }

    // MARK: - The package

    func testAGoodFileIsKeptUnderItsHash() async throws {
        Stub.handler = { [zip] _ in Answer(headers: ["Content-Length": "\(zip.count)"], body: zip) }
        let wanted = release(of: zip)
        let got = try await download(wanted)

        XCTAssertEqual(got.release, wanted)
        XCTAssertEqual(got.file.lastPathComponent, sha256(zip) + ".zip")
        XCTAssertEqual(try Data(contentsOf: got.file), zip)
        XCTAssertEqual(files(), [sha256(zip) + ".zip"])
        XCTAssertEqual(progress.all.last, [Int64(zip.count), Int64(zip.count)])

        let request = try XCTUnwrap(Stub.requests.first)
        XCTAssertEqual(Stub.requests.count, 1)
        XCTAssertEqual(request.url, wanted.assetURL)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), ReleaseProviderSupport.userAgent)
        XCTAssertEqual(request.timeoutInterval, 30)
        XCTAssertFalse(request.httpShouldHandleCookies)
    }

    func testAFileReplacedMeanwhileIsReadAgain() async throws {
        let json = releaseJSON(of: newZip)
        Stub.handler = { [newZip] request in
            request.url?.host == "api.github.com" ? Answer(body: json) : Answer(body: newZip)
        }
        let got = try await download(release(of: zip))

        XCTAssertEqual(got.release.sha256, sha256(newZip))
        XCTAssertEqual(try Data(contentsOf: got.file), newZip)
        XCTAssertEqual(files(), [sha256(newZip) + ".zip"])
        XCTAssertEqual(Stub.requests.compactMap { $0.url?.host }, ["github.com", "api.github.com", "github.com"])
    }

    func testTwoWrongHashesLeaveNoFile() async {
        let json = releaseJSON(of: zip)
        Stub.handler = { [newZip] request in
            request.url?.host == "api.github.com" ? Answer(body: json) : Answer(body: newZip)
        }
        await assertFails(FirmwareDownloadError.damaged) { _ = try await download(release(of: zip)) }
        XCTAssertEqual(files(), [])
        // The release is read once more, not again and again.
        XCTAssertEqual(Stub.requests.count, 3)
        XCTAssertEqual(FirmwareDownloadError.damaged.errorDescription,
                       "The download is damaged or was replaced. Try again.")
    }

    func testAReleaseWithoutAChecksumIsRefusedUnasked() async {
        Stub.handler = { _ in Answer() }
        // A digest that is no hash must not become a file name either.
        for digest in [nil, "aa11", "../../" + String(repeating: "a", count: 58)] {
            await assertFails(FirmwareDownloadError.noDigest("PodBox")) {
                _ = try await download(FirmwareFixtures.release(size: 10, sha256: digest))
            }
        }
        XCTAssertTrue(Stub.requests.isEmpty)
        XCTAssertEqual(FirmwareDownloadError.noDigest("PodBox").errorDescription,
                       "PodBox published no checksum for this file, so CrateDigger cannot prove the download.")
    }

    func testTooLargeByWhatTheReleaseSays() async {
        Stub.handler = { _ in Answer() }
        await assertFails(FirmwareZipError.tooLarge) {
            _ = try await download(release(of: zip), with: downloader(maximumSize: zip.count - 1))
        }
        XCTAssertTrue(Stub.requests.isEmpty)
    }

    func testTooLargeByHeader() async {
        Stub.handler = { [zip] _ in Answer(headers: ["Content-Length": "5000000"], body: zip) }
        await assertFails(FirmwareZipError.tooLarge) { _ = try await download(release(of: zip)) }
        XCTAssertEqual(files(), [])
    }

    func testTooLargeByBody() async {
        Stub.handler = { _ in Answer(body: Data(count: 100_001)) }
        await assertFails(FirmwareZipError.tooLarge) {
            _ = try await download(release(of: zip), with: downloader(maximumSize: 100_000))
        }
        XCTAssertEqual(files(), [])
    }

    /// Not only once the Mac has taken it all: here the end never comes.
    func testTooLargeStopsTheDownloadOnItsWay() async {
        Stub.handler = { _ in Answer(body: Data(count: 100_001), stalls: true) }
        let started = Date()
        await assertFails(FirmwareZipError.tooLarge) {
            _ = try await download(release(of: zip), with: downloader(maximumSize: 100_000))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "well before the line counts as dead")
        XCTAssertEqual(files(), [])
    }

    func testARedirectToGitHubsFileHostIsFollowed() async throws {
        Stub.handler = { [zip] request in
            request.url?.host == "github.com"
                ? Answer(redirect: "https://objects.githubusercontent.com/file") : Answer(body: zip)
        }
        let got = try await download(release(of: zip))
        XCTAssertEqual(try Data(contentsOf: got.file), zip)
        XCTAssertEqual(Stub.requests.compactMap { $0.url?.host }, ["github.com", "objects.githubusercontent.com"])
    }

    func testAForeignRedirectIsNotFollowed() async {
        for target in ["https://example.com/x.zip", "http://objects.githubusercontent.com/file"] {
            Stub.requests = []
            Stub.handler = { _ in Answer(redirect: target) }
            await assertFails(FirmwareFetchError.unreadable) { _ = try await download(release(of: zip)) }
            XCTAssertEqual(Stub.requests.compactMap { $0.url?.host }, ["github.com"], target)
            XCTAssertEqual(files(), [], target)
        }
    }

    func testAForeignAddressIsNeverAsked() async {
        Stub.handler = { _ in Answer() }
        for address in ["https://example.com/x.zip", "http://github.com/x.zip"] {
            let release = FirmwareRelease(sourceID: "podbox", title: "", tag: "", notes: "", assetName: "x.zip",
                                          assetURL: URL(string: address)!, size: 10, sha256: sha256(zip),
                                          fileDate: Date())
            await assertFails(FirmwareFetchError.unreadable) { _ = try await download(release) }
        }
        XCTAssertTrue(Stub.requests.isEmpty)
    }

    func testFailures() async {
        let cases: [(Answer, FirmwareFetchError)] = [
            (Answer(status: 403), .limited), (Answer(status: 429), .limited),
            (Answer(status: 404), .noRelease("PodBox")), (Answer(status: 500), .unreadable),
            (Answer(error: .notConnectedToInternet), .offline), (Answer(error: .timedOut), .unreachable),
            (Answer(error: .networkConnectionLost), .unreachable),
        ]
        for (answer, expected) in cases {
            Stub.handler = { _ in answer }
            await assertFails(expected) { _ = try await download(release(of: zip)) }
            XCTAssertEqual(files(), [])
        }
    }

    func testCancelLeavesNothing() async throws {
        let stalled = expectation(description: "stalled")
        Stub.stalled = { stalled.fulfill() }
        Stub.handler = { [zip] _ in
            Answer(headers: ["Content-Length": "\(zip.count)"], body: zip.prefix(100), stalls: true)
        }
        let downloader = downloader()
        let task = Task { [folder, zip, sha = sha256(zip), podbox] in
            try await downloader.package(for: podbox, target: "ipodvideo",
                                         release: FirmwareFixtures.release(size: zip.count, sha256: sha),
                                         into: folder!, progress: { _, _ in })
        }
        await fulfillment(of: [stalled], timeout: 5)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("no error")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(files(), [])
    }

    func testTheFileThatIsThereIsUsed() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kept = folder.appendingPathComponent(sha256(zip) + ".zip")
        try zip.write(to: kept)
        Stub.handler = { _ in Answer(error: .notConnectedToInternet) }
        // No room either: a file that is there needs none.
        let got = try await download(release(of: zip), with: downloader(free: 0))
        XCTAssertEqual(got.file.lastPathComponent, kept.lastPathComponent)
        XCTAssertTrue(Stub.requests.isEmpty)
        XCTAssertEqual(progress.all, [[Int64(zip.count), Int64(zip.count)]])
    }

    func testAFileThatIsThereButWrongIsDownloadedAgain() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: folder.appendingPathComponent(sha256(zip) + ".zip"))
        try Data("half".utf8).write(to: folder.appendingPathComponent(sha256(zip) + ".zip.part"))
        try Data("another".utf8).write(to: folder.appendingPathComponent("kept.zip"))
        Stub.handler = { [zip] _ in Answer(body: zip) }
        let got = try await download(release(of: zip))
        XCTAssertEqual(try Data(contentsOf: got.file), zip)
        XCTAssertEqual(files(), [sha256(zip) + ".zip", "kept.zip"].sorted())
    }

    func testNoRoomOnTheMac() async {
        Stub.handler = { _ in Answer() }
        let missing = Int64(zip.count - 100)
        await assertFails(FirmwareDownloadError.noRoomOnMac(missing)) {
            _ = try await download(release(of: zip), with: downloader(free: 100))
        }
        XCTAssertTrue(Stub.requests.isEmpty)
        XCTAssertEqual(FirmwareDownloadError.noRoomOnMac(40_000_000).errorDescription,
                       "This Mac needs 40 MB more for the download. Free some space and try again.")
    }

    // MARK: - Themes

    private let themesJSON = Data("""
    {"tag_name": "latest", "name": "Themes", "assets": [
      {"name": "Scrim.zip", "size": 5, "digest": "sha256:ABC",
       "updated_at": "2026-12-20T10:00:00Z",
       "browser_download_url": "https://github.com/anthonyfletcher/podbox-themes/releases/download/latest/Scrim.zip"},
      {"name": "all-themes.zip", "size": 500, "digest": "sha256:def",
       "updated_at": "2026-12-20T10:00:00Z",
       "browser_download_url": "https://github.com/anthonyfletcher/podbox-themes/releases/download/latest/all-themes.zip"},
      {"name": "preview.png", "size": 9, "digest": "sha256:aaa",
       "updated_at": "2026-12-20T10:00:00Z",
       "browser_download_url": "https://github.com/anthonyfletcher/podbox-themes/releases/download/latest/preview.png"},
      {"name": "Jive.zip", "size": 7, "digest": null,
       "updated_at": "2026-12-21T10:00:00Z",
       "browser_download_url": "https://github.com/anthonyfletcher/podbox-themes/releases/download/latest/Jive.zip"}
    ]}
    """.utf8)

    func testTheThemeListing() async throws {
        Stub.handler = { [themesJSON] _ in Answer(body: themesJSON) }
        let themes = try await downloader().themes(repository: "anthonyfletcher/podbox-themes")

        XCTAssertEqual(themes.map(\.name), ["Scrim.zip", "Jive.zip"])
        XCTAssertEqual(themes.first?.sha256, "abc")
        XCTAssertEqual(themes.first?.size, 5)
        XCTAssertNil(themes.last?.sha256)
        XCTAssertEqual(themes.last?.fileDate, ISO8601DateFormatter().date(from: "2026-12-21T10:00:00Z"))
        let request = try XCTUnwrap(Stub.requests.first)
        XCTAssertEqual(request.url?.absoluteString,
                       "https://api.github.com/repos/anthonyfletcher/podbox-themes/releases/tags/latest")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), ReleaseProviderSupport.userAgent)
    }

    func testAThemeListingThatFails() async {
        let cases: [(Answer, FirmwareFetchError)] = [
            (Answer(status: 403), .limited), (Answer(body: Data("no".utf8)), .unreadable),
            (Answer(status: 404), .noRelease("anthonyfletcher/podbox-themes")),
        ]
        for (answer, expected) in cases {
            Stub.handler = { _ in answer }
            await assertFails(expected) {
                _ = try await downloader().themes(repository: "anthonyfletcher/podbox-themes")
            }
        }
    }

    private func asset(of data: Data, sha256 digest: String?) -> FirmwareAsset {
        FirmwareAsset(name: "Scrim.zip", url: URL(string: "https://github.com/a/b/releases/download/latest/Scrim.zip")!,
                      size: data.count, sha256: digest, fileDate: Date())
    }

    func testAThemeIsProvenToo() async throws {
        Stub.handler = { [zip] _ in Answer(body: zip) }
        let file = try await downloader().theme(asset(of: zip, sha256: sha256(zip)), into: folder,
                                                   progress: { [progress] in progress.add($0, $1) })
        XCTAssertEqual(file.lastPathComponent, sha256(zip) + ".zip")
        XCTAssertEqual(try Data(contentsOf: file), zip)
        XCTAssertEqual(progress.all.last, [Int64(zip.count), Int64(zip.count)], "a slow one does not look stuck")

        Stub.requests = []
        Stub.handler = { [newZip] _ in Answer(body: newZip) }
        await assertFails(FirmwareDownloadError.damaged) {
            _ = try await downloader().theme(asset(of: newZip, sha256: sha256(Data("other".utf8))), into: folder,
                                               progress: { _, _ in })
        }
        XCTAssertEqual(Stub.requests.count, 1)
        XCTAssertEqual(files(), [sha256(zip) + ".zip"])

        await assertFails(FirmwareDownloadError.noDigest("Scrim.zip")) {
            _ = try await downloader().theme(asset(of: zip, sha256: nil), into: folder, progress: { _, _ in })
        }
    }

    // MARK: - All of them together

    func testTheBarIsFullOnlyWhenTheLastFileIsThere() throws {
        let progress = FirmwareDownloadProgress(sizes: [80, 15, 5])
        XCTAssertEqual(progress.fraction(file: 0, received: 0), 0)
        XCTAssertEqual(progress.fraction(file: 0, received: 80), 0.8)
        XCTAssertEqual(progress.fraction(file: 1, received: 5), 0.85)
        XCTAssertEqual(progress.fraction(file: 2, received: 5), 1)
        // More than was announced never runs into the next file.
        XCTAssertEqual(progress.fraction(file: 0, received: 90), 0.8)
        XCTAssertNil(progress.fraction(file: 3, received: 1))
        XCTAssertNil(FirmwareDownloadProgress(sizes: [0]).fraction(file: 0, received: 1))
    }
}
