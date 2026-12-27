import XCTest
@testable import CrateDiggerApp
@testable import CrateDiggerCore

/// Which page of which device the browser panel shows, and which source stays
/// chosen while devices come and go.
@MainActor
final class DevicePagesModelTests: XCTestCase {
    private let iPod = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
    private let other = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
    private var pages: DevicePagesModel!
    private var folder: URL!
    private let pathOfTwo = "/Volumes/TWO"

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
        XCTAssertEqual(pages.keys, [.browse, .overview, .music, .artwork, .firmware, .settings])
        XCTAssertFalse(pages.isBuilt(.setup))
        pages.handle(.chose(.setup))
        XCTAssertEqual(page(), .overview)
        pages.handle(.chose(.firmware))
        XCTAssertEqual(page(), .firmware)
        XCTAssertTrue(pages.isBuilt(.browse))
    }

    func testARemovedDeviceLeavesNothing() {
        let store = DeviceLastSeenStore(directory: folder)
        store.update(profileID: iPod.id, volumeUUID: "A") {
            $0.music = .init(.init(songs: 1, lists: 0), at: Date(), volumeUUID: "A")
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
            $0.music = .init(.init(songs: 1, lists: 0), at: Date(), volumeUUID: "A")
        }
        var saved = iPod
        saved.volumeUUID = "A"
        XCTAssertNotNil(pages.lastSeen(of: saved).music)
        saved.volumeUUID = "B"
        XCTAssertNil(pages.lastSeen(of: saved).music)
    }

    // MARK: What is gathered of a device

    /// Two iPods of one name, of which everything is known and nothing is alike.
    private func twoIPods() -> (one: ExternalDeviceProfile, two: ExternalDeviceProfile, known: KnownDevices) {
        var one = iPod, two = other
        one.volumeUUID = "A"
        two.volumeUUID = "B"
        two.podBox = keeping("X")
        let first = MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: "/Volumes/ONE"), volumeUUID: "A")
        let second = MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: "/Volumes/TWO"), volumeUUID: "B")
        func firmware(_ version: String, target: String) -> DeviceFirmware {
            DeviceFirmware(flavour: .podBox, layout: 5, build: RockboxBuildInfo(target: target, version: version),
                           config: PodBoxConfig(defaultConfig: nil, config: "volume limit: \(target)"))
        }
        let calm = FirmwareSituation.decide(.init(hasLive: true), record: nil)
        let cutOff = FirmwareSituation.decide(.init(hasLive: true, hasNew: true), record: nil)
        let old = firmware("-261113", target: "ipodvideo"), new = firmware("-261223", target: "ipod6g")
        var work = DeviceSyncWork()
        work.newPlays = 7
        work.toAdd = 5
        work.comparedRules = two.podBoxPreferences.keepRules
        var known = KnownDevices(mounted: [one.id: first, two.id: second])
        known.firmware = [first.id: old, second.id: new]
        known.firmwareStates = [
            one.id: FirmwareState(installs: [FirmwareInstall(folderName: ".rockbox", firmware: old, receipt: nil)], situation: calm),
            two.id: FirmwareState(installs: [FirmwareInstall(folderName: ".rockbox", firmware: new, receipt: nil)], situation: cutOff),
        ]
        known.firmwareLooks = [one.id: .init(situation: calm), two.id: .init(situation: cutOff)]
        known.notes = [first.id: [], second.id: [PodBoxNote(kind: .playLogOff, text: "The play log is off.")]]
        known.songs = [first.id: 10, second.id: 20]
        known.work = [two.id: work]
        known.queues = [two.id: DeviceSyncQueueSummary(stagedCount: 0, copyCount: 3, stagedBytes: 0,
                                                       transferBytes: 1_000_000, missingSourceCount: 0)]
        known.nextSteps = [two.id: "UPDATE ART CACHE"]
        return (one, two, known)
    }

    private func keeping(_ artist: String) -> PodBoxPreferences {
        var preferences = PodBoxPreferences()
        preferences.keptArtists = [artist]
        return preferences
    }

    private func rows(_ values: DeviceOverviewValues) -> [String] { values.glance.rows.map { [$0.value, $0.asOf].compactMap { $0 }.joined(separator: " ") } }

    func testEachOfTwoDevicesShowsItsOwnFacts() {
        let (one, two, known) = twoIPods()
        let first = known.values(of: one, lastSeen: DeviceLastSeen())
        XCTAssertEqual(first.glance.model, "iPod Video")
        XCTAssertEqual(rows(first), ["PodBox, 13 Nov 2026", "10", "Not counted yet", "0"])
        XCTAssertEqual(first.overview.cards, [])
        XCTAssertEqual(first.nextSync?.figures, [])

        let second = known.values(of: two, lastSeen: DeviceLastSeen())
        XCTAssertEqual(second.glance.model, "iPod Classic")
        XCTAssertEqual(rows(second), ["PodBox, 23 Dec 2026", "20", "Not counted yet", "1"])
        XCTAssertEqual(second.overview.cards.map(\.level),
                       [.cutOffFirmware, .featureStopped, .playsWaiting, .firstTry, .stepOnIPod])
        XCTAssertEqual(second.nextSync?.figures.first?.amount, "+5")
    }

    func testEachOfTwoDevicesShowsItsOwnSettings() throws {
        var (one, two, known) = twoIPods()
        func limit(_ profile: ExternalDeviceProfile, _ seen: DeviceLastSeen = DeviceLastSeen()) -> String? {
            known.values(of: profile, lastSeen: seen).settings?.groups.flatMap(\.rows).first { $0.id == "volume limit" }?.value
        }
        XCTAssertEqual(limit(one), "ipodvideo")
        XCTAssertEqual(limit(two), "ipod6g")
        XCTAssertEqual(known.values(of: two, lastSeen: DeviceLastSeen()).settings?.notes.map(\.kind), [.playLogOff])

        // The iPod at that path is another one now, whose settings were not read yet.
        var seen = DeviceLastSeen()
        try XCTUnwrap(known.connectionNote(of: two, at: Date()))(&seen)
        known.firmware = [:]
        XCTAssertNil(limit(two, seen))
        XCTAssertNotNil(known.values(of: two, lastSeen: seen).settings?.message)
        known.mounted[two.id] = nil
        XCTAssertEqual(limit(two, seen), "ipod6g", "it is away, so what was last seen counts")

        one = .init(id: UUID(), name: "CARD", kind: .sdCard)
        XCTAssertNil(known.values(of: one, lastSeen: DeviceLastSeen()).settings, "it has no such page")
    }

    /// The one that is held is the other one.
    func testAHeldIPodGivesItsLineAndNoLiveKey() {
        var (one, two, known) = twoIPods()
        known.held = (two.id, two.name, "Keep it plugged in")
        let held = known.values(of: two, lastSeen: DeviceLastSeen())
        XCTAssertEqual(held.overview.line, "Keep it plugged in")
        XCTAssertFalse(held.canUseDevice)
        XCTAssertFalse(held.overview.cards.isEmpty)
        XCTAssertFalse(held.overview.cards.contains(where: held.isLive))
        XCTAssertNil(held.nextSync)

        one.podBox = keeping("X")
        let free = known.values(of: one, lastSeen: DeviceLastSeen())
        XCTAssertNotEqual(free.overview.line, "Keep it plugged in")
        XCTAssertTrue(free.canUseDevice)
        XCTAssertTrue(free.overview.cards.contains(where: free.isLive))
    }

    /// A restart into disk mode can bring it back under another path.
    func testAHeldIPodIsKnownWhereverItIsMounted() {
        var (_, two, known) = twoIPods()
        known.held = (two.id, two.name, "Follow the steps")
        known.mounted[two.id] = MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: "/Volumes/TWO 1"), volumeUUID: "B")
        let held = known.values(of: two, lastSeen: DeviceLastSeen())
        XCTAssertTrue(held.isHeld)
        XCTAssertEqual(held.overview.line, "Follow the steps")
    }

    /// Its name or its path brought another disk here, one that gives no ID.
    func testADiskThatOnlySharesTheNameShowsNoNotesOfTheIPod() throws {
        var (one, _, known) = twoIPods()
        one.name = "MINE"
        var seen = DeviceLastSeen()
        try XCTUnwrap(known.musicNote(of: one, at: Date()))(&seen)
        try XCTUnwrap(known.connectionNote(of: one, at: Date()))(&seen)
        seen.lastSync = .init(.init(outcome: .finished, added: 1, removed: 0), at: Date(), volumeUUID: "A")

        let stranger = MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: "/Volumes/ONE"), volumeUUID: nil)
        known = KnownDevices(mounted: [one.id: stranger])
        let values = known.values(of: one, lastSeen: seen)
        XCTAssertEqual(values.overview.cards.map(\.level), [.knownByName])
        XCTAssertEqual(rows(values), ["Not looked at yet", "Not read yet", "Not counted yet", "0"])
        XCTAssertNil(values.bar.note)
        known.mounted = [:]
        XCTAssertEqual(rows(known.values(of: one, lastSeen: seen)).prefix(2), ["PodBox, 13 Nov 2026", "10"])
    }

    func testAnUnpluggedIPodShowsItsNotesWithTheirDates() throws {
        var (one, two, known) = twoIPods()
        /// 24 Dec 2026 at noon UTC, and four days before.
        let day = Date(timeIntervalSince1970: 1_798_113_600), before = day.addingTimeInterval(-4 * 86_400)
        var seen = DeviceLastSeen(), others = DeviceLastSeen()
        try XCTUnwrap(known.musicNote(of: two, at: before))(&seen)
        try XCTUnwrap(known.connectionNote(of: two, at: day))(&seen)
        try XCTUnwrap(known.connectionNote(of: one, at: day))(&others)
        XCTAssertEqual(others.connected?.value.notes, [])
        XCTAssertEqual(others.settings?.value.values, ["volume limit": "ipodvideo"])
        XCTAssertEqual(others.settings?.volumeUUID, "A")

        known.mounted[two.id] = nil
        let away = known.values(of: two, lastSeen: seen)
        XCTAssertFalse(away.isConnected)
        XCTAssertEqual(away.overview.line, "Your iPod is not connected. Last seen 24 Dec.")
        XCTAssertEqual(away.glance.status, "Last seen 24 Dec")
        XCTAssertEqual(rows(away), ["PodBox, 23 Dec 2026", "20 as of 20 Dec", "1 as of 20 Dec"])
        XCTAssertNil(away.nextSync)
        // A page can be opened; what needs the iPod waits.
        XCTAssertEqual(away.overview.cards.filter(away.isLive).map(\.level), [.featureStopped, .firstTry])
    }

    func testAnIPodNeverSeenSaysToConnectIt() {
        var iPod = self.iPod
        iPod.volumeUUID = "A"
        let never = KnownDevices().values(of: iPod, lastSeen: DeviceLastSeen())
        XCTAssertEqual(never.overview.line, "Your iPod is not connected. Connect it to see this.")
        XCTAssertEqual(never.glance.rows, [])
        XCTAssertFalse(never.canUseDevice)
    }

    /// Added by hand, with nothing connected to know it by.
    func testADeviceWithoutAPlaceCanBeGivenOneWhileItIsAway() throws {
        let never = KnownDevices().values(of: iPod, lastSeen: DeviceLastSeen())
        XCTAssertTrue(never.isLive(try XCTUnwrap(never.overview.cards.first { $0.action == .chooseRoot })))
    }

    // MARK: The Firmware page

    private func copy(_ volumeUUID: String) -> FirmwareCopy {
        FirmwareCopy(folder: URL(fileURLWithPath: "/copies/\(volumeUUID)"),
                     info: .init(folderName: volumeUUID, volumeUUID: volumeUUID, deviceName: "IPOD", title: "PodBox",
                                 sourceID: "podbox", build: nil, buildDay: "2026-09-28", installID: nil, imageSHA256: "aa",
                                 createdAt: Date(), isFirst: true, tree: FirmwareTree(files: [], folders: []), parkedAs: nil,
                                 isKept: nil))
    }

    private func firmware(_ profile: ExternalDeviceProfile, _ known: KnownDevices,
                          lastSeen: DeviceLastSeen = DeviceLastSeen()) throws -> FirmwarePageValues {
        try XCTUnwrap(known.values(of: profile, lastSeen: lastSeen).firmware)
    }

    func testEachOfTwoIPodsShowsItsOwnFirmware() throws {
        var (one, two, known) = twoIPods()
        two.podBox = nil
        one.changePodBox { $0.passedChecks = [FirmwareActions.m16aCheck] }
        let parked = FirmwareInstall(folderName: ".rockbox-old", firmware: DeviceFirmware(flavour: .stockRockbox, layout: nil, build: nil), receipt: nil)
        known.firmwareStates[one.id]?.installs.append(parked)
        known.firmwareStates[one.id]?.sizes = [".rockbox-old": 1_000_000]
        known.firmwareStates[one.id]?.copies = [copy("A")]
        known.held = (two.id, two.name, "Keep it plugged in")

        let first = try firmware(one, known), second = try firmware(two, known)
        XCTAssertEqual(first.state, .ready)
        XCTAssertEqual(first.inUse?.mark, "of 13 Nov 2026")
        XCTAssertNotNil(first.others.first?.size)
        XCTAssertEqual(first.copies?.rows.count, 1)
        XCTAssertEqual(first.firstTry?.isPassed, true)
        XCTAssertEqual(first.messages, [])
        XCTAssertEqual(second.state, .cutOff)
        XCTAssertEqual(second.inUse?.mark, "of 23 Dec 2026")
        XCTAssertNil(second.copies)
        XCTAssertEqual(second.messages.first?.text, "Keep it plugged in")
        known.firmwareHoldLine = "Keep it plugged in until it is done."
        XCTAssertEqual(try firmware(two, known).messages.first?.text, "Keep it plugged in until it is done.")
        XCTAssertEqual(second.messages.last?.key?.isOn, false)
    }

    func testAnotherPlayerWithoutRockboxHasNoFirmwarePage() {
        XCTAssertNil(KnownDevices().values(of: ExternalDeviceProfile(name: "CARD", kind: .sdCard), lastSeen: DeviceLastSeen()).firmware)
    }

    /// Its build says what it is, whatever it was saved as.
    func testAnIPodThatWasSavedAsAnotherKindIsAnIPod() throws {
        var (one, _, known) = twoIPods()
        one = ExternalDeviceProfile(id: one.id, name: "CARD", kind: .sdCard)
        one.volumeUUID = "A"
        let page = try firmware(one, known)
        XCTAssertEqual(page.firstTry?.canShow, true)
        XCTAssertTrue(page.guide.first?.triedHere?.contains("iPod") == true)
        var seen = DeviceLastSeen()
        try XCTUnwrap(known.connectionNote(of: one, at: Date()))(&seen)
        known.mounted = [:]
        XCTAssertEqual(try firmware(one, known, lastSeen: seen).messages.first?.text.hasPrefix("Your iPod is not connected."), true)
    }

    func testAnUnpluggedIPodShowsItsFirmwareAndTheCopiesOnTheMac() throws {
        var (one, _, known) = twoIPods()
        var seen = DeviceLastSeen()
        try XCTUnwrap(known.connectionNote(of: one, at: Date()))(&seen)
        known.mounted[one.id] = nil
        known.copiesOfThoseAway = [one.id: [copy("A")]]
        let away = try firmware(one, known, lastSeen: seen)
        XCTAssertEqual(away.state, .unplugged)
        XCTAssertEqual(away.inUse?.mark, "of 13 Nov 2026")
        XCTAssertEqual(away.copies?.rows.count, 1)
        XCTAssertNil(away.copies?.putBack)
        one.volumeUUID = nil
        XCTAssertEqual(try firmware(one, known).state, .neverSeen)
    }

    /// Another iPod in the same saved device has to be tried by itself.
    func testTheTryIsOpenedForTheDiskThatIsConnected() throws {
        var (one, _, known) = twoIPods()
        known.openedTries.open(profileID: one.id, volumeUUID: "A")
        XCTAssertEqual(try firmware(one, known).firstTry?.canPass, true)
        one.volumeUUID = "C"
        known.mounted[one.id] = MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: "/Volumes/ONE"), volumeUUID: "C")
        XCTAssertEqual(try firmware(one, known).firstTry?.canPass, false)
    }

    func testOnlyALookThatWasAskedForSaysThatItFailed() throws {
        var (one, _, known) = twoIPods()
        func fail(at date: Date) {
            let installKey = known.firmwareStates[one.id]?.live?.installKey ?? ""
            known.firmwareStates[one.id]?.record = FirmwareCheckRecord(
                checkedAt: date, installKey: installKey,
                answer: .failed("This Mac is offline."), release: nil)
        }
        one.changePodBox { $0.passedChecks = [FirmwareActions.m16aCheck] }
        let asked = Date(), later = asked.addingTimeInterval(86_400)
        fail(at: asked)
        XCTAssertNotEqual(try firmware(one, known).inUse?.line, "Could not check. This Mac is offline.")
        known.askedLooks = [one.id: asked]
        XCTAssertEqual(try firmware(one, known).inUse?.line, "Could not check. This Mac is offline.")
        fail(at: later)
        XCTAssertNotEqual(try firmware(one, known).inUse?.line, "Could not check. This Mac is offline.", "made by itself")
    }

    func testTheGuideKnowsTheNewestReleases() throws {
        let (one, _, initial) = twoIPods()
        var known = initial
        XCTAssertNil(try firmware(one, known).guide.first { $0.id == "rockpod" }?.version)
        known.releases.add(FirmwareRelease(sourceID: "rockpod", title: "", tag: "v5.5", notes: "", assetName: "a.zip",
                                           assetURL: URL(fileURLWithPath: "/a.zip"), size: 1, sha256: nil, fileDate: Date()),
                           at: Date())
        XCTAssertEqual(try firmware(one, known).guide.first { $0.id == "rockpod" }?.version?.name, "5.5")
    }

    func testARemovedDeviceForgetsWhatWasAskedOfIt() {
        var saved = iPod
        saved.volumeUUID = "A"
        pages.openedTries.open(profileID: saved.id, volumeUUID: "A")
        pages.askedLooks[saved.id] = Date()
        pages.copiesOfThoseAway[saved.id] = [copy("A")]
        pages.forget(profileID: saved.id)
        XCTAssertNil(pages.askedLooks[saved.id])
        XCTAssertNil(pages.copiesOfThoseAway[saved.id])
    }

    // MARK: Its try

    func testTheWayToTheTryBelongsToOneConnectedDevice() {
        pages.bringUpFirmwareTry(isConnected: false, profileID: iPod.id)
        XCTAssertNil(pages.boundForFirmwareTry)
        pages.bringUpFirmwareTry(isConnected: true, profileID: iPod.id)
        pages.show(values(other, connected: false))
        XCTAssertEqual(pages.boundForFirmwareTry, iPod.id)
        pages.show(values(iPod, connected: false))
        XCTAssertNil(pages.boundForFirmwareTry, "it is not to scroll there when it is plugged in again")
    }

    func testTheWayToASettingBelongsToOneDevice() {
        pages.bringUpSetting("play log", profileID: iPod.id)
        XCTAssertEqual(pages.boundForSetting, DeviceSettingPlace(profileID: iPod.id, id: "play log"))
        pages.settingIsUp(profileID: other.id)
        XCTAssertNotNil(pages.boundForSetting)
        pages.settingIsUp(profileID: iPod.id)
        XCTAssertNil(pages.boundForSetting)
        pages.bringUpSetting("play log", profileID: iPod.id)
        pages.forget(profileID: iPod.id)
        XCTAssertNil(pages.boundForSetting)
    }

    // MARK: Its links

    func testTheLinkFollowsTheScroll() {
        func part(_ offset: CGFloat, height: CGFloat = 400) -> FirmwarePart {
            // Get to know at 500, Compare at 1000, Kept safe at 1500 to 1700.
            func section(_ top: CGFloat, _ length: CGFloat) -> CGRect { CGRect(x: 0, y: top - offset, width: 1, height: length) }
            return .shown([.inUse: section(0, 500), .getToKnow: section(500, 500), .compare: section(1000, 500),
                           .keptSafe: section(1500, 200)], height: height)
        }
        XCTAssertEqual(part(0), .inUse)
        XCTAssertEqual(part(300), .inUse)
        XCTAssertEqual(part(360), .getToKnow)
        XCTAssertEqual(part(1000), .compare)
        XCTAssertEqual(part(1300), .keptSafe, "the end of the page, however short its last part is")
        // Nobody scrolled: opening the page asks for no release.
        XCTAssertEqual(part(0, height: 1300), .inUse)
        XCTAssertEqual(part(0, height: 2000), .inUse)
        XCTAssertEqual(FirmwarePart.shown([:], height: 400), .inUse)
    }

    // MARK: What is noted

    /// Known only by its name, it could be another iPod.
    func testNothingIsNotedOfADeviceKnownOnlyByItsName() {
        var (one, _, known) = twoIPods()
        one.volumeUUID = nil
        XCTAssertNil(known.connectionNote(of: one, at: Date()))
        XCTAssertNil(known.musicNote(of: one, at: Date()))
        one.volumeUUID = "C"
        XCTAssertNil(known.connectionNote(of: one, at: Date()))
        one.volumeUUID = "A"
        XCTAssertNotNil(known.connectionNote(of: one, at: Date()))
        known.firmwareLooks[one.id] = .init(situation: nil)
        XCTAssertNil(known.connectionNote(of: one, at: Date()), "it could not be looked at")
    }

    /// They come a moment after the firmware, so the old ones stay till then.
    func testNotesNotWorkedOutYetKeepTheEarlierOnes() throws {
        var (_, two, known) = twoIPods()
        var seen = DeviceLastSeen()
        try XCTUnwrap(known.connectionNote(of: two, at: Date()))(&seen)
        known.notes = [:]
        try XCTUnwrap(known.connectionNote(of: two, at: Date()))(&seen)
        XCTAssertEqual(seen.connected?.value.notes.map(\.kind), [.playLogOff])
        known.notes = [pathOfTwo: []]
        try XCTUnwrap(known.connectionNote(of: two, at: Date()))(&seen)
        XCTAssertEqual(seen.connected?.value.notes, [])
    }

    func testANoteIsKeptAndToldOf() async {
        var saved = iPod
        saved.volumeUUID = "A"
        XCTAssertNil(pages.lastSeen(of: saved).music)
        var told = 0
        let listening = pages.noted.sink { told += 1 }
        pages.note(saved) { $0.music = .init(.init(songs: 1, lists: 0), at: Date(), volumeUUID: "A") }
        pages.note(saved) { $0.lastSync = .init(.init(outcome: .finished, added: 1, removed: 0), at: Date(), volumeUUID: "A") }
        await pages.notesWritten()
        XCTAssertEqual(told, 2)
        XCTAssertEqual(pages.lastSeen(of: saved).music?.value.songs, 1)
        let stored = DeviceLastSeenStore(directory: folder).load(profileID: saved.id, volumeUUID: "A")
        XCTAssertEqual(stored, pages.lastSeen(of: saved))
        XCTAssertNotNil(stored.lastSync)
        listening.cancel()
    }

    /// A note that was on its way does not bring its file back.
    func testALateNoteOfARemovedDeviceLeavesNothing() async {
        var saved = iPod
        saved.volumeUUID = "A"
        pages.note(saved) { $0.music = .init(.init(songs: 1, lists: 0), at: Date(), volumeUUID: "A") }
        pages.forget(profileID: saved.id)
        await pages.notesWritten()
        XCTAssertEqual(DeviceLastSeenStore(directory: folder).load(profileID: saved.id, volumeUUID: "A"), DeviceLastSeen())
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
