import XCTest
@testable import CrateDiggerCore

/// Which pages a device has, and which of them the panel shows.
final class DevicePagesTests: XCTestCase {
    private let one = UUID()
    private let two = UUID()
    private let all = DevicePage.allCases

    private func facts(_ kind: ExternalDeviceKind = .sdCard, rockbox: Bool = false, copy: Bool = false,
                       unfinished: Bool = false) -> DevicePageFacts {
        DevicePageFacts(kind: kind, hasRockboxFolder: rockbox, hasFirmwareCopy: copy, hasUnfinishedFirmware: unfinished)
    }

    // MARK: Which pages

    func testAnSDCardWithNoRockboxHasFivePages() {
        XCTAssertEqual(DevicePages.pages(facts()), [.browse, .overview, .music, .artwork, .setup])
    }

    func testARockboxIPodOrAKnownFirmwareHasSevenPagesInOrder() {
        let seven: [DevicePage] = [.browse, .overview, .music, .artwork, .firmware, .settings, .setup]
        XCTAssertEqual(DevicePages.pages(facts(.rockboxIPod)), seven)
        XCTAssertEqual(DevicePages.pages(facts(rockbox: true)), seven)
        XCTAssertEqual(DevicePages.pages(facts(copy: true)), seven)
        XCTAssertEqual(DevicePages.pages(facts(unfinished: true)), seven)
    }

    func testTitles() {
        XCTAssertEqual(DevicePage.allCases.map(\.title),
                       ["Browse", "Overview", "Music", "Artwork", "Firmware", "iPod Settings", "Setup"])
    }

    func testWhichPagesAreBuilt() {
        XCTAssertEqual(DevicePages.built, [.browse, .overview, .music, .artwork, .firmware, .settings, .setup])
    }

    private func seen(rockbox: Bool = false, copy: Bool = false, unfinished: Bool = false) -> DeviceLastSeen {
        var seen = DeviceLastSeen()
        seen.connected = .init(.init(model: nil, firmwareName: nil, firmwareBuildDay: nil, otherFirmwares: [],
                                     hasRockboxFolder: rockbox, hasFirmwareCopy: copy, hasUnfinishedFirmware: unfinished,
                                     videoLimit: nil, notes: []),
                               at: Date(timeIntervalSince1970: 0), volumeUUID: "A")
        return seen
    }

    func testWhatWasLastSeenCountsUntilTheDeviceWasLookedAt() {
        for seen in [seen(rockbox: true), seen(copy: true), seen(unfinished: true)] {
            XCTAssertTrue(DevicePages.pages(facts().adding(seen, isLookedAt: false)).contains(.firmware))
            XCTAssertFalse(DevicePages.pages(facts().adding(seen, isLookedAt: true)).contains(.firmware),
                           "looked at now, and nothing was there")
        }
        XCTAssertTrue(DevicePages.pages(facts(rockbox: true).adding(seen(), isLookedAt: false)).contains(.firmware))
        XCTAssertFalse(DevicePages.pages(facts().adding(DeviceLastSeen(), isLookedAt: false)).contains(.firmware))
    }

    // MARK: What moves between them

    func testARemovedDeviceStartsAnew() {
        var state = DevicePageState()
        state.handle(.chose(.music), profileID: one)
        state.handle(.chose(.setup), profileID: two)
        state.forget(profileID: one)
        XCTAssertEqual(state.page(for: one, among: all), .overview)
        XCTAssertEqual(state.page(for: two, among: all), .setup)
    }

    func testOverviewFirstThenThePageLastUsed() {
        var state = DevicePageState()
        XCTAssertEqual(state.page(for: one, among: all), .overview)
        state.handle(.chose(.firmware), profileID: one)
        XCTAssertEqual(state.page(for: one, among: all), .firmware)
    }

    func testTwoDevicesKeepTheirOwnPages() {
        var state = DevicePageState()
        state.handle(.chose(.music), profileID: one)
        state.handle(.chose(.setup), profileID: two)
        XCTAssertEqual(state.page(for: one, among: all), .music)
        XCTAssertEqual(state.page(for: two, among: all), .setup)
    }

    func testSearchRevealAndColumnsOrGalleryGiveBrowse() {
        for event: DevicePageEvent in [.search, .reveal, .columnsOrGallery] {
            var state = DevicePageState()
            state.handle(.chose(.firmware), profileID: one)
            state.handle(event, profileID: one)
            XCTAssertEqual(state.page(for: one, among: all), .browse, "\(event)")
        }
    }

    func testARefreshAndABackgroundJobChangeNothing() {
        var state = DevicePageState()
        state.handle(.chose(.firmware), profileID: one)
        let before = state
        state.handle(.sameSourceRefreshed, profileID: one)
        state.handle(.backgroundJobEnded, profileID: one)
        XCTAssertEqual(state, before)
    }

    func testAnOpenRightColumnShowsBrowseAndClosingItShowsThePageAgain() {
        var state = DevicePageState()
        state.handle(.chose(.firmware), profileID: one)
        XCTAssertEqual(state.shown(for: one, among: all, rightColumnTaken: true), .browse)
        XCTAssertEqual(state.shown(for: one, among: all, rightColumnTaken: false), .firmware)
    }

    func testAPageTheDeviceNoLongerHasFallsBackToOverview() {
        var state = DevicePageState()
        state.handle(.chose(.firmware), profileID: one)
        XCTAssertEqual(state.page(for: one, among: DevicePages.pages(facts())), .overview)
        XCTAssertEqual(state.shown(for: one, among: DevicePages.pages(facts()), rightColumnTaken: false), .overview)
    }
}
