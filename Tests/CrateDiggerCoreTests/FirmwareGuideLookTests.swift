import XCTest
@testable import CrateDiggerCore

/// The newest releases the guide shows: when they are asked for, and what is
/// kept of an answer or of none.
final class FirmwareGuideLookTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_798_113_600)
    private func later(hours: Double) -> Date { noon.addingTimeInterval(hours * 3600) }

    private func due(_ releases: FirmwareGuideReleases, at now: Date) -> [String] {
        FirmwareGuideLook.dueSources(releases, now: now).map(\.id)
    }

    func testItIsDueOnceADay() {
        XCTAssertTrue(FirmwareGuideLook.isDue(last: nil, now: noon))
        XCTAssertFalse(FirmwareGuideLook.isDue(last: noon, now: later(hours: 23)))
        XCTAssertTrue(FirmwareGuideLook.isDue(last: noon, now: later(hours: 24)))
        XCTAssertTrue(FirmwareGuideLook.isDue(last: later(hours: 1), now: noon), "the clock was set back")
    }

    func testEachSourceIsDueByItself() {
        var releases = FirmwareGuideReleases()
        XCTAssertEqual(due(releases, at: noon), ["podbox", "rockpod", "rockwheel"])
        releases.add(FirmwareFixtures.release(sourceID: "rockpod", tag: "v5.5"), at: noon)
        XCTAssertEqual(due(releases, at: later(hours: 1)), ["podbox", "rockwheel"])
        XCTAssertEqual(due(releases, at: later(hours: 25)), ["podbox", "rockpod", "rockwheel"])
    }

    /// GitHub's hourly limit: not asked again at every scroll. With no network
    /// it was never asked.
    func testAFailedLookKeepsWhatWasKnown() {
        var releases = FirmwareGuideReleases()
        let release = FirmwareFixtures.release()
        releases.add(release, at: noon)
        releases.failed("podbox", FirmwareFetchError.limited, at: later(hours: 30))
        XCTAssertEqual(releases.read["podbox"], .init(release: release, at: noon))
        XCTAssertFalse(due(releases, at: later(hours: 31)).contains("podbox"))
        XCTAssertTrue(due(releases, at: later(hours: 54)).contains("podbox"))

        for error: Error in [FirmwareFetchError.offline, FirmwareFetchError.unreachable, CancellationError()] {
            var untouched = FirmwareGuideReleases()
            untouched.failed("podbox", error, at: noon)
            XCTAssertEqual(untouched, FirmwareGuideReleases())
        }
    }

    /// The files are for the iPod Video only, so far; a version is the same for all.
    func testWhichFileIsAskedFor() {
        let source = FirmwareFixtures.source("rockpod")
        XCTAssertEqual(FirmwareGuideLook.target("ipodvideo", of: source), "ipodvideo")
        XCTAssertEqual(FirmwareGuideLook.target("ipod6g", of: source), "ipodvideo")
        XCTAssertEqual(FirmwareGuideLook.target(nil, of: source), "ipodvideo")
    }

    /// PodBox's notes run to pages, and the guide shows none.
    func testTheyAreKeptWithoutTheirNotes() throws {
        let defaults = makeScratchDefaults()
        let store = PreferencesStore(defaults: defaults)
        XCTAssertEqual(store.firmwareGuideReleases, FirmwareGuideReleases())

        let full = try FirmwareRelease.parse(FirmwareFixtures.releaseJSON("rockwheel"),
                                             source: FirmwareFixtures.source("rockwheel"), target: "ipodvideo")
        XCTAssertFalse(full.notes.isEmpty)
        var releases = FirmwareGuideReleases()
        releases.add(full, at: noon)
        store.firmwareGuideReleases = releases
        let kept = try XCTUnwrap(store.firmwareGuideReleases.read["rockwheel"])
        XCTAssertEqual(kept.release.tag, full.tag)
        XCTAssertEqual(kept.release.sha256, full.sha256)
        XCTAssertEqual(kept.release.notes, "")
        XCTAssertEqual(kept.at, noon)

        defaults.set(Data("{\"read\":7}".utf8), forKey: "cratedigger.firmware.guide")
        XCTAssertEqual(store.firmwareGuideReleases, FirmwareGuideReleases())
    }
}
