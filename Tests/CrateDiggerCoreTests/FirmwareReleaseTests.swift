import XCTest
@testable import CrateDiggerCore

final class FirmwareReleaseTests: XCTestCase {
    private func parse(_ id: String, target: String = "ipodvideo") throws -> FirmwareRelease {
        try FirmwareRelease.parse(FirmwareFixtures.releaseJSON(id), source: FirmwareFixtures.source(id),
                                  target: target)
    }

    func testPodBox() throws {
        let release = try parse("podbox")
        XCTAssertEqual(release.sourceID, "podbox")
        XCTAssertEqual(release.title, "Latest build")
        XCTAssertEqual(release.tag, "latest")
        XCTAssertEqual(release.assetName, "rockbox-ipodvideo-5g-no-tools.zip")
        XCTAssertEqual(release.size, 24_767_527)
        XCTAssertEqual(release.sha256, "e25bc6e4be7be2adc6ef849427826c4cbd7fbf975dbb8a134920563cdfbadfd3")
        XCTAssertEqual(release.fileDate, ISO8601DateFormatter().date(from: "2026-12-23T18:26:49Z"))
        XCTAssertEqual(release.assetURL.absoluteString, "https://github.com/anthonyfletcher/podbox/"
                       + "releases/download/latest/rockbox-ipodvideo-5g-no-tools.zip")
    }

    func testRockPodAndRockWheel() throws {
        XCTAssertEqual(try parse("rockpod").assetName, "rockbox-ipodvideo-5g.zip")
        let wheel = try parse("rockwheel")
        XCTAssertEqual(wheel.assetName, "rockbox.zip")
        XCTAssertEqual(wheel.tag, "v3.0.1")
    }

    func testNotesLoseTheirCarriageReturns() throws {
        let notes = try FirmwareRelease.parse(json(body: "One\r\nTwo\r\n"),
                                              source: FirmwareFixtures.source("podbox"), target: "ipodvideo").notes
        XCTAssertEqual(notes, "One\nTwo\n")
    }

    func testNoAssetForTheModel() {
        XCTAssertThrowsError(try parse("podbox", target: "ipod6g")) {
            XCTAssertEqual($0 as? FirmwareFetchError, .noAsset("PodBox"))
        }
    }

    func testADraftAndAMalformedAnswer() throws {
        let source = FirmwareFixtures.source("podbox")
        XCTAssertThrowsError(try FirmwareRelease.parse(json(draft: true), source: source, target: "ipodvideo")) {
            XCTAssertEqual($0 as? FirmwareFetchError, .noRelease("PodBox"))
        }
        for bad in [Data("<html>".utf8), Data("{}".utf8), json(date: "yesterday"),
                    json(url: "http://github.com/x.zip")] {
            XCTAssertThrowsError(try FirmwareRelease.parse(bad, source: source, target: "ipodvideo")) {
                XCTAssertEqual($0 as? FirmwareFetchError, .unreadable)
            }
        }
    }

    func testAMissingDigestIsNoHash() throws {
        let release = try FirmwareRelease.parse(json(), source: FirmwareFixtures.source("podbox"),
                                                target: "ipodvideo")
        XCTAssertNil(release.sha256)
    }

    private func json(body: String = "", draft: Bool = false, date: String = "2026-12-23T18:26:49Z",
                      url: String = "https://github.com/x.zip") -> Data {
        let object: [String: Any] = [
            "tag_name": "latest", "name": "Latest", "draft": draft, "body": body,
            "assets": [["name": "rockbox-ipodvideo-5g.zip", "size": 10, "updated_at": date,
                        "browser_download_url": url]],
        ]
        return try! JSONSerialization.data(withJSONObject: object)
    }
}
