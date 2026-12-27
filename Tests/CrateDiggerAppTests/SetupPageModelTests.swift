import XCTest
@testable import CrateDiggerApp
@testable import CrateDiggerCore

/// The Setup page: what is gathered for one device, and its changes that ask
/// first or wait for a Sync.
@MainActor
final class SetupPageModelTests: XCTestCase {
    private var prefs: PreferencesStore!
    private var one: ExternalDeviceProfile!
    private var two: ExternalDeviceProfile!

    /// Stands for the app around the keys.
    private var isHeld = false
    private var isAnythingRunning = false
    private var hasAlbums = true
    private var asked: [(question: DeviceSetupChange.Question, answer: @MainActor () -> Void)] = []
    private var refused: [String] = []
    private var forgotten: [UUID] = []

    override func setUp() async throws {
        let suite = "SetupPageModel.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        prefs = PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        one = .rockboxIPod(name: "IPOD")
        two = .rockboxIPod(name: "IPOD")
        one.volumeUUID = "A"
        two.volumeUUID = "B"
        prefs.addExternalDeviceProfile(one)
        prefs.addExternalDeviceProfile(two)
    }

    private var keys: DeviceSetupKeys {
        DeviceSetupKeys(prefs: prefs, isHeld: { [self] in isHeld && $0 == one.id }, isAnythingRunning: { [self] in isAnythingRunning },
                        hasAlbums: { [self] _ in hasAlbums }, ask: { [self] in asked.append(($0, $1)) },
                        refuse: { [self] in refused.append($0) })
    }

    private func saved(_ profile: ExternalDeviceProfile) throws -> ExternalDeviceProfile {
        try XCTUnwrap(prefs.savedExternalDeviceProfiles.first { $0.id == profile.id })
    }

    // MARK: Changes

    func testAChangeIsSavedForItsOwnDevice() throws {
        keys.make(.format(.mp3), profileID: one.id)
        XCTAssertEqual(try saved(one).transferSettings.outputFormat, .mp3)
        XCTAssertEqual(try saved(two), two)
        XCTAssertTrue(asked.isEmpty && refused.isEmpty)
    }

    func testAChangeThatAsksIsSavedWithTheAnswer() throws {
        keys.make(.layout(.podBoxRecommended), profileID: one.id)
        XCTAssertEqual(try saved(one), one)
        XCTAssertEqual(asked.count, 1)
        asked[0].answer()
        XCTAssertNotEqual(try saved(one).transferSettings.templateConfig, one.transferSettings.templateConfig)
        XCTAssertEqual(try saved(two), two)
    }

    func testALayoutAsksNothingWithNoAlbumsThere() throws {
        hasAlbums = false
        keys.make(.layout(.podBoxRecommended), profileID: one.id)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertNotEqual(try saved(one).transferSettings.templateConfig, one.transferSettings.templateConfig)
    }

    /// The question can stay open while a Sync begins.
    func testAnAnswerDuringASyncChangesNothingAndSaysSo() throws {
        keys.make(.kind(.sdCard), profileID: one.id)
        XCTAssertEqual(asked.count, 1)
        isHeld = true
        asked[0].answer()
        XCTAssertEqual(try saved(one), one)
        XCTAssertEqual(refused.count, 1)
    }

    func testTheKindIsNotAskedAboutDuringASync() throws {
        isHeld = true
        keys.make(.kind(.sdCard), profileID: one.id)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(refused.count, 1)
        // What a Sync does not go by can be changed all the same.
        keys.make(.format(.mp3), profileID: one.id)
        XCTAssertEqual(try saved(one).transferSettings.outputFormat, .mp3)
        XCTAssertEqual(refused.count, 1)
    }

    /// Typed in Preferences while the question was open.
    func testAnAnswerKeepsWhatChangedMeanwhile() throws {
        keys.make(.kind(.sdCard), profileID: one.id)
        prefs.changeExternalDeviceProfile(one.id) { _ = $0.rename("Kitchen") }
        asked[0].answer()
        XCTAssertEqual(try saved(one).name, "Kitchen")
        XCTAssertEqual(try saved(one).kind, .sdCard)
    }

    func testAnAnswerForARemovedDeviceBringsNothingBack() {
        keys.make(.kind(.sdCard), profileID: one.id)
        prefs.removeExternalDeviceProfile(id: one.id)
        asked[0].answer()
        XCTAssertEqual(prefs.savedExternalDeviceProfiles, [two])
    }

    // MARK: Remove

    private func remove() {
        keys.remove(profileID: one.id, .init(title: "Remove?", message: "", key: "Remove")) { [self] in forgotten.append($0) }
    }

    func testRemoveAsksAndForgetsOnce() {
        remove()
        XCTAssertEqual(forgotten, [])
        asked[0].answer()
        XCTAssertEqual(forgotten, [one.id])
        prefs.removeExternalDeviceProfile(id: one.id)
        asked[0].answer()
        XCTAssertEqual(forgotten, [one.id])
    }

    func testNothingIsRemovedWhileAJobRuns() {
        remove()
        isAnythingRunning = true
        asked[0].answer()
        XCTAssertEqual(forgotten, [])
        XCTAssertEqual(refused.count, 1)
        remove()
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(refused.count, 2)
    }

    // MARK: What is gathered

    private func device(_ path: String, _ uuid: String?) -> MountedDevice {
        MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: path, isDirectory: true), volumeUUID: uuid)
    }

    private func setup(_ profile: ExternalDeviceProfile, _ known: KnownDevices) throws -> SetupPageValues {
        try XCTUnwrap(known.values(of: profile, lastSeen: DeviceLastSeen()).setup)
    }

    func testEachOfTwoIPodsShowsItsOwn() throws {
        let first = device("/Volumes/ONE", "A"), second = device("/Volumes/TWO", "B")
        var known = KnownDevices(mounted: [one.id: first, two.id: second])
        known.capabilities = [first.id: .appleDoubleSweep, second.id: .appleDoubleSweep]
        known.leftAlone = [one.id: 3]
        known.foundNoMacFiles = [one.id: first]
        XCTAssertNotNil(try setup(one, known).sending.askAgain)
        XCTAssertNil(try setup(two, known).sending.askAgain)
        XCTAssertTrue(try setup(one, known).upkeep.clears.canChange)
        XCTAssertFalse(try setup(two, known).upkeep.clears.canChange, "nothing was looked at on this one")
        // By the records of what was cleared.
        known.done = [two.id: DeviceDoneNow(device: second, tried: [], playersOwn: [], hasClearedMacFiles: true)]
        XCTAssertTrue(try setup(two, known).upkeep.clears.canChange)
    }

    func testAnotherDiskInItsPlaceWasNotLookedAt() throws {
        let first = device("/Volumes/ONE", "A"), another = device("/Volumes/ONE", "C")
        var known = KnownDevices(mounted: [one.id: another])
        known.capabilities = [another.id: .appleDoubleSweep]
        known.foundNoMacFiles = [one.id: first]
        known.done = [one.id: DeviceDoneNow(device: first, tried: [], playersOwn: [], hasClearedMacFiles: true)]
        XCTAssertFalse(try setup(one, known).upkeep.clears.canChange)
    }

    func testTheFirmwareSwitchIsTheSavedOne() throws {
        var known = KnownDevices(mounted: [one.id: device("/Volumes/ONE", "A")])
        XCTAssertEqual(try setup(one, known).upkeep.looksDaily?.isOn, true)
        known.looksDailyForFirmware = false
        XCTAssertEqual(try setup(one, known).upkeep.looksDaily?.isOn, false)
    }

    // MARK: The model of the pages

    private func pages() -> DevicePagesModel {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SetupPageModel.\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return DevicePagesModel(lastSeenStore: DeviceLastSeenStore(directory: folder), prefs: prefs)
    }

    func testWhatIsTypedForOneDeviceIsNotSavedToAnother() throws {
        let pages = pages(), known = KnownDevices()
        pages.show(known.values(of: one, lastSeen: DeviceLastSeen()))
        pages.textFields.name = "Kitchen"
        // Shown again, as after every step of a job.
        pages.show(known.values(of: one, lastSeen: DeviceLastSeen()))
        XCTAssertEqual(pages.textFields.name, "Kitchen")
        XCTAssertEqual(try saved(one).name, "IPOD")
        pages.show(known.values(of: two, lastSeen: DeviceLastSeen()))
        XCTAssertEqual(try saved(one).name, "Kitchen")
        XCTAssertEqual(try saved(two), two)
        XCTAssertEqual(pages.textFields.name, "IPOD")
        // To the library.
        pages.textFields.musicFolder = "Songs"
        pages.show(nil)
        XCTAssertEqual(try saved(two).musicDirectorySubpath, "Songs")
    }

    func testARemovedDeviceLeavesNothing() {
        let pages = pages(), known = KnownDevices()
        pages.show(known.values(of: one, lastSeen: DeviceLastSeen()))
        pages.leftAlone = [one.id: 1, two.id: 2]
        pages.foundNoMacFiles = [one.id: device("/Volumes/ONE", "A")]
        pages.bringUp(.place, profileID: one.id)
        pages.textFields.name = "Kitchen"
        prefs.removeExternalDeviceProfile(id: one.id)
        pages.forget(profileID: one.id)
        XCTAssertEqual(pages.leftAlone, [two.id: 2])
        XCTAssertTrue(pages.foundNoMacFiles.isEmpty)
        XCTAssertNil(pages.boundForSpot)
        XCTAssertEqual(prefs.savedExternalDeviceProfiles, [two])
    }

    func testAPageIsBoundForASpotUntilItIsUp() {
        let pages = pages()
        pages.bringUp(.firstTry(.picture), profileID: one.id)
        pages.spotIsUp(profileID: two.id)
        XCTAssertEqual(pages.boundForSpot, DevicePageSpot(profileID: one.id, part: .firstTry(.picture)))
        pages.spotIsUp(profileID: one.id)
        XCTAssertNil(pages.boundForSpot)
    }
}
