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

    func testOnlyBrowseAndOverviewAreBuilt() {
        XCTAssertEqual(DevicePages.built, [.browse, .overview])
    }

    // MARK: What moves between them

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
