import CrateDiggerCore
import XCTest
@testable import CrateDiggerApp

/// The name and the music folder of a device while they are being typed.
@MainActor
final class DeviceTextFieldsTests: XCTestCase {
    private var prefs: PreferencesStore!
    private var iPod: ExternalDeviceProfile!
    private var player: ExternalDeviceProfile!

    override func setUp() async throws {
        let suite = "DeviceTextFields.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        prefs = PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        iPod = .rockboxIPod(name: "IPOD")
        player = .directFilePlayer(name: "Player")
        prefs.addExternalDeviceProfile(iPod)
        prefs.addExternalDeviceProfile(player)
    }

    private func saved(_ profile: ExternalDeviceProfile) -> ExternalDeviceProfile? {
        prefs.savedExternalDeviceProfiles.first { $0.id == profile.id }
    }

    private func fields(_ profile: ExternalDeviceProfile, isSyncing: Bool = false) -> DeviceTextFields {
        let fields = DeviceTextFields(prefs: prefs)
        fields.isSyncing = { _ in isSyncing }
        fields.show(profile)
        return fields
    }

    func testTextCountsOnceItIsTaken() {
        let fields = fields(iPod)
        XCTAssertEqual(fields.name, "IPOD")
        XCTAssertEqual(fields.musicFolder, "Music")
        fields.name = " Kitchen "
        fields.musicFolder = "/Songs/"
        XCTAssertEqual(saved(iPod)?.name, "IPOD", "not while typing")
        fields.commit()
        XCTAssertEqual(saved(iPod)?.name, "Kitchen")
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Songs")
        XCTAssertEqual(fields.name, "Kitchen")
        XCTAssertEqual(fields.musicFolder, "Songs")
    }

    func testARefusedTextGoesBack() {
        let fields = fields(iPod)
        fields.name = "  "
        fields.musicFolder = "../Other"
        fields.commit()
        XCTAssertEqual(fields.name, "IPOD")
        XCTAssertEqual(fields.musicFolder, "Music")
        XCTAssertEqual(saved(iPod), iPod)
    }

    func testEscapePutsTheOldTextBack() {
        let fields = fields(iPod)
        fields.name = "Kitchen"
        fields.restore()
        XCTAssertEqual(fields.name, "IPOD")
        fields.commit()
        XCTAssertEqual(saved(iPod), iPod)
    }

    func testAnotherDeviceChosenWritesToTheOneItWasTypedFor() {
        let fields = fields(iPod)
        fields.name = "Kitchen"
        fields.show(player)
        XCTAssertEqual(saved(iPod)?.name, "Kitchen")
        XCTAssertEqual(saved(player), player)
        XCTAssertEqual(fields.name, "Player")
        XCTAssertEqual(fields.musicFolder, "")
    }

    /// The pane shows the saved devices again as soon as one changes, which is
    /// in the middle of the write.
    func testAPaneThatFollowsEveryChangeEndsOnTheNewDevice() {
        let fields = fields(iPod)
        let token = NotificationCenter.default.addObserver(
            forName: PreferencesStore.deviceProfilesDidChange, object: nil, queue: nil) { [player] _ in
                MainActor.assumeIsolated { fields.show(player) }
            }
        defer { NotificationCenter.default.removeObserver(token) }
        fields.name = "Kitchen"
        fields.musicFolder = "Songs"
        fields.show(player)
        XCTAssertEqual(saved(iPod)?.name, "Kitchen")
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Songs")
        XCTAssertEqual(fields.name, "Player")
        XCTAssertEqual(saved(player), player)
    }

    func testTextTypedForARemovedDeviceBringsNothingBack() {
        let fields = fields(iPod)
        fields.name = "Kitchen"
        prefs.removeExternalDeviceProfile(id: iPod.id)
        fields.commit()
        fields.show(player)
        XCTAssertEqual(prefs.savedExternalDeviceProfiles, [player])
        XCTAssertEqual(fields.name, "Player")
        fields.show(nil)
        XCTAssertEqual(fields.name, "")
    }

    /// Renamed elsewhere while this pane shows it.
    func testAChangeElsewhereShowsUnlessItsFieldIsBeingTypedIn() throws {
        let fields = fields(iPod)
        fields.musicFolder = "Son"
        let changed = try XCTUnwrap(prefs.changeExternalDeviceProfile(iPod.id) {
            _ = $0.rename("Kitchen")
            _ = $0.setMusicFolder("Media")
        })
        fields.show(changed)
        XCTAssertEqual(fields.name, "Kitchen")
        XCTAssertEqual(fields.musicFolder, "Son")
        fields.restore()
        XCTAssertEqual(fields.musicFolder, "Media")
    }

    /// SYNC reads the music folder it was started with.
    func testTheMusicFolderIsNotTakenDuringASync() {
        let fields = fields(iPod, isSyncing: true)
        fields.name = "Kitchen"
        fields.musicFolder = "Songs"
        fields.commit()
        XCTAssertEqual(saved(iPod)?.name, "Kitchen")
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Music")
        XCTAssertEqual(fields.musicFolder, "Music")
    }

    // MARK: Why it was not taken

    func testARefusedTextSaysWhyUntilSomethingElseIsTyped() {
        let fields = fields(iPod)
        fields.name = "  "
        fields.musicFolder = "../Other"
        fields.commit()
        XCTAssertNotNil(fields.nameRefusal)
        XCTAssertNotNil(fields.musicFolderRefusal)
        fields.commit()
        XCTAssertNotNil(fields.nameRefusal, "leaving the field takes it a second time")
        fields.name = "K"
        XCTAssertNil(fields.nameRefusal)
        XCTAssertNotNil(fields.musicFolderRefusal)
        fields.restoreMusicFolder()
        XCTAssertNil(fields.musicFolderRefusal)
        XCTAssertEqual(fields.name, "K", "Escape in one field leaves the other")
    }

    func testAMusicFolderTypedDuringASyncSaysWhyItIsBack() {
        let fields = fields(iPod, isSyncing: true)
        fields.musicFolder = "Songs"
        fields.commit()
        XCTAssertNotNil(fields.musicFolderRefusal)
        XCTAssertNil(fields.nameRefusal)
    }

    func testAReasonIsNotShownForAnotherDevice() {
        let fields = fields(iPod)
        fields.name = ""
        fields.show(player)
        XCTAssertNil(fields.nameRefusal)
        XCTAssertEqual(saved(iPod)?.name, "IPOD")
    }
}
