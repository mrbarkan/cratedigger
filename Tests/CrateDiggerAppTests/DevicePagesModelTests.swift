import CrateDiggerCore
import XCTest
@testable import CrateDiggerApp

/// Which page of which device the browser panel shows, and which source stays
/// chosen while devices come and go.
@MainActor
final class DevicePagesModelTests: XCTestCase {
    private let iPod = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
    private let other = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
    private var pages: DevicePagesModel!
    private var folder: URL!

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DevicePagesModel.\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        self.folder = folder
        pages = DevicePagesModel(lastSeenStore: DeviceLastSeenStore(directory: folder))
    }

    private func values(_ profile: ExternalDeviceProfile, connected: Bool = true) -> DeviceOverviewValues {
        let facts = DeviceOverviewFacts(kind: profile.kind, deviceName: profile.name, isConnected: connected,
                                        isMatchedByUUID: true)
        return DeviceOverviewValues(
            profile: profile, facts: facts,
            pageFacts: DevicePageFacts(kind: profile.kind, hasRockboxFolder: false, hasFirmwareCopy: false,
                                       hasUnfinishedFirmware: false))
    }

    private func page(isCovered: Bool = false) -> DevicePage? { pages.page(isCovered: isCovered) }

    // MARK: The page

    func testNoDeviceHasNoPage() {
        XCTAssertNil(page())
        pages.handle(.chose(.browse))
        XCTAssertEqual(pages.state, DevicePageState())
    }

    func testOverviewFirst() {
        pages.show(values(iPod))
        XCTAssertEqual(page(), .overview)
    }

    func testEachEvent() {
        pages.show(values(iPod))
        for event: DevicePageEvent in [.search, .reveal, .columnsOrGallery] {
            pages.handle(.chose(.overview))
            pages.handle(event)
            XCTAssertEqual(page(), .browse, "\(event)")
        }
        for event: DevicePageEvent in [.sameSourceRefreshed, .backgroundJobEnded] {
            pages.handle(.chose(.overview))
            pages.handle(event)
            XCTAssertEqual(page(), .overview, "\(event)")
        }
    }

    func testNewValuesOfTheSameDeviceKeepThePage() {
        pages.show(values(iPod))
        pages.handle(.chose(.browse))
        pages.show(values(iPod, connected: false))
        XCTAssertEqual(page(), .browse)
        pages.show(values(iPod))
        XCTAssertEqual(page(), .browse)
    }

    func testTwoDevicesKeepTheirOwnPages() {
        pages.show(values(iPod))
        pages.handle(.chose(.browse))
        pages.show(values(other))
        XCTAssertEqual(page(), .overview)
        XCTAssertEqual(pages.overview?.profile.id, other.id)
        pages.show(values(iPod))
        XCTAssertEqual(page(), .browse)
    }

    /// Something shown in the library is not about the device left behind.
    func testAnEventWithNoDeviceOnScreenTurnsNoPage() {
        pages.show(values(iPod))
        pages.show(nil)
        pages.handle(.reveal)
        pages.show(values(iPod))
        XCTAssertEqual(page(), .overview)
    }

    func testWhatCoversThePageDoesNotForgetIt() {
        pages.show(values(iPod))
        XCTAssertEqual(page(isCovered: true), .browse)
        XCTAssertEqual(page(), .overview)
    }

    /// `openDevicePage` opens the old Preferences tab for these.
    func testAPageThatIsNotBuiltIsNoKeyAndCannotBeChosen() {
        pages.show(values(iPod))
        XCTAssertEqual(pages.keys, [.browse, .overview])
        XCTAssertFalse(pages.isBuilt(.firmware))
        pages.handle(.chose(.firmware))
        XCTAssertEqual(page(), .overview)
        XCTAssertTrue(pages.isBuilt(.browse))
    }

    func testARemovedDeviceLeavesNothing() {
        let store = DeviceLastSeenStore(directory: folder)
        store.update(profileID: iPod.id, volumeUUID: "A") {
            $0.music = .init(.init(songs: 1, videos: 0, lists: 0), at: Date(), volumeUUID: "A")
        }
        var saved = iPod
        saved.volumeUUID = "A"
        XCTAssertNotNil(pages.lastSeen(of: saved).music)
        pages.show(values(saved))
        pages.handle(.chose(.browse))
        pages.forget(profileID: iPod.id)
        XCTAssertNil(page())
        XCTAssertNil(pages.lastSeen(of: saved).music)
        pages.show(values(saved))
        XCTAssertEqual(page(), .overview)
    }

    /// Another disk in the same profile is another device.
    func testNotesOfAnotherDiskAreNotShown() {
        DeviceLastSeenStore(directory: folder).update(profileID: iPod.id, volumeUUID: "A") {
            $0.music = .init(.init(songs: 1, videos: 0, lists: 0), at: Date(), volumeUUID: "A")
        }
        var saved = iPod
        saved.volumeUUID = "A"
        XCTAssertNotNil(pages.lastSeen(of: saved).music)
        saved.volumeUUID = "B"
        XCTAssertNil(pages.lastSeen(of: saved).music)
    }

    // MARK: Which source stays chosen

    private func following(_ source: LibrarySource, _ chosen: UUID?, connected: [String: UUID],
                           saved: Set<UUID>? = nil) -> LibrarySource {
        source.following(device: chosen, connected: connected, saved: saved ?? [iPod.id, other.id])
    }

    func testAnUnpluggedDeviceStaysChosenAndComesBack() {
        let away = following(.device(volumePath: "/Volumes/IPOD"), iPod.id, connected: [:])
        XCTAssertEqual(away, .offlineDevice(profileID: iPod.id))
        XCTAssertEqual(following(away, iPod.id, connected: [:]), away)
        XCTAssertEqual(following(away, iPod.id, connected: ["/Volumes/IPOD": iPod.id]),
                       .device(volumePath: "/Volumes/IPOD"))
    }

    func testADeviceUnderAnotherPathStaysChosen() {
        let back = LibrarySource.device(volumePath: "/Volumes/IPOD 1")
        for source in [LibrarySource.device(volumePath: "/Volumes/IPOD"), .offlineDevice(profileID: iPod.id)] {
            XCTAssertEqual(following(source, iPod.id, connected: ["/Volumes/IPOD 1": iPod.id]), back)
        }
    }

    /// Two iPods, one after the other at the same path.
    func testAnotherDeviceAtItsPathIsNotTakenForIt() {
        let source = LibrarySource.device(volumePath: "/Volumes/IPOD")
        XCTAssertEqual(following(source, iPod.id, connected: ["/Volumes/IPOD": other.id]),
                       .offlineDevice(profileID: iPod.id))
        XCTAssertEqual(following(source, iPod.id, connected: ["/Volumes/IPOD": other.id, "/Volumes/IPOD 1": iPod.id]),
                       .device(volumePath: "/Volumes/IPOD 1"))
    }

    func testNothingChangesForTheOthers() {
        let source = LibrarySource.device(volumePath: "/Volumes/IPOD")
        XCTAssertEqual(following(source, iPod.id, connected: ["/Volumes/IPOD": iPod.id, "/Volumes/IPOD 1": other.id]),
                       source)
        for source in [LibrarySource.localAll, .localCrate(name: "A"), .remote, .cd(volumePath: "/Volumes/CD")] {
            XCTAssertEqual(following(source, nil, connected: ["/Volumes/IPOD": iPod.id]), source)
        }
    }

    func testARemovedDeviceGivesWayToTheLibrary() {
        XCTAssertEqual(following(.device(volumePath: "/Volumes/IPOD"), iPod.id, connected: [:], saved: [other.id]),
                       .localAll)
        XCTAssertEqual(following(.offlineDevice(profileID: iPod.id), iPod.id, connected: [:], saved: []), .localAll)
    }
}
