@testable import CrateDiggerCore
import XCTest
@testable import CrateDiggerApp

/// The name and the music folder of a device while they are being typed.
@MainActor
final class DeviceTextFieldsTests: XCTestCase {
    private var prefs: PreferencesStore!
    private var iPod: ExternalDeviceProfile!
    private var player: ExternalDeviceProfile!
    private var asked: [(question: DeviceSetupChange.Question, yes: @MainActor () -> Void)] = []
    private var isSyncing = false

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

    /// Every other folder has to be asked about.
    private func askingFields(_ profile: ExternalDeviceProfile, canShow: Bool = true) -> DeviceTextFields {
        let fields = fields(profile)
        fields.isSyncing = { [self] _ in isSyncing }
        fields.question = { .init(title: $0.name, message: $1, key: "Change Folder") }
        fields.ask = { [self] question, yes in
            if canShow { asked.append((question, yes)) }
            return canShow
        }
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

    func testARefusedFolderStaysToBeCorrected() {
        let fields = fields(iPod)
        fields.name = "  "
        fields.musicFolder = ".rockbox"
        XCTAssertFalse(fields.commit())
        XCTAssertEqual(fields.name, "IPOD")
        XCTAssertEqual(fields.musicFolder, ".rockbox")
        XCTAssertNotNil(fields.musicFolderSays)
        // Shown again, as after every step of a job.
        fields.show(iPod)
        XCTAssertEqual(fields.musicFolder, ".rockbox")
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
            $0.musicDirectorySubpath = "Media"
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
        XCTAssertNotNil(fields.musicFolderSays)
        fields.commit()
        XCTAssertNotNil(fields.nameRefusal, "leaving the field takes it a second time")
        fields.name = "K"
        XCTAssertNil(fields.nameRefusal)
        XCTAssertNotNil(fields.musicFolderSays)
        fields.restoreMusicFolder()
        XCTAssertNil(fields.musicFolderSays)
        XCTAssertEqual(fields.name, "K", "Escape in one field leaves the other")
    }

    func testAMusicFolderTypedDuringASyncSaysWhyItIsBack() {
        let fields = fields(iPod, isSyncing: true)
        fields.musicFolder = "Songs"
        fields.commit()
        XCTAssertNotNil(fields.musicFolderSays)
        XCTAssertNil(fields.nameRefusal)
    }

    func testANameTheDiskCannotHoldSaysWhatItIsNow() {
        let fields = fields(iPod)
        fields.musicFolder = "What?"
        fields.commit()
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "What")
        XCTAssertEqual(fields.musicFolder, "What")
        XCTAssertTrue(fields.musicFolderSays?.contains("What") == true)
        fields.musicFolder = "What n"
        XCTAssertNil(fields.musicFolderSays)
    }

    // MARK: Asking about the music folder

    func testTheFolderIsSavedWithTheAnswer() {
        let fields = askingFields(iPod)
        fields.name = "Kitchen"
        fields.musicFolder = "Songs"
        XCTAssertTrue(fields.commit())
        XCTAssertEqual(saved(iPod)?.name, "Kitchen")
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Music")
        XCTAssertEqual(fields.musicFolder, "Music", "no answer is a no")
        XCTAssertEqual(asked.map(\.question.message), ["Songs"])
        XCTAssertFalse(fields.commit(), "leaving the field after Return")
        XCTAssertEqual(asked.count, 1)
        asked[0].yes()
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Songs")
        XCTAssertEqual(fields.musicFolder, "Songs")
        XCTAssertFalse(fields.commit())
        XCTAssertEqual(asked.count, 1)
    }

    func testTheSameFolderIsNotAskedAbout() {
        let fields = askingFields(iPod)
        fields.musicFolder = " /Music/ "
        fields.commit()
        XCTAssertEqual(asked.count, 0)
        XCTAssertEqual(fields.musicFolder, "Music")
    }

    /// The window went to the back, or the app quits.
    func testWhereNothingCanBeAskedTheOldFolderStays() {
        let fields = askingFields(iPod)
        fields.name = "Kitchen"
        fields.musicFolder = "Songs"
        XCTAssertFalse(fields.commit(asks: false))
        XCTAssertEqual(asked.count, 0)
        XCTAssertEqual(saved(iPod)?.name, "Kitchen")
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Music")
        XCTAssertEqual(fields.musicFolder, "Songs", "and is asked about when the field is left")
        fields.commit()
        XCTAssertEqual(asked.count, 1)

        let hidden = askingFields(player, canShow: false)
        hidden.musicFolder = "Songs"
        XCTAssertFalse(hidden.commit())
        XCTAssertEqual(saved(player)?.musicDirectorySubpath, "")
        XCTAssertEqual(hidden.musicFolder, "Songs")
    }

    func testAnotherDeviceChosenAsksAboutTheOneItWasTypedFor() {
        let fields = askingFields(iPod)
        fields.musicFolder = "Songs"
        fields.show(player)
        XCTAssertEqual(asked.map(\.question.title), ["IPOD"])
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Music")
        asked[0].yes()
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Songs")
        XCTAssertEqual(saved(player), player)
        XCTAssertEqual(fields.musicFolder, "")
    }

    func testAnAnswerDuringASyncChangesNothingAndSaysSo() {
        let fields = askingFields(iPod)
        fields.musicFolder = "Songs"
        fields.commit()
        isSyncing = true
        asked[0].yes()
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Music")
        XCTAssertNotNil(fields.musicFolderSays)
    }

    func testAnAnswerThatCameTooLateChangesNothing() {
        let fields = askingFields(iPod)
        fields.musicFolder = "Songs"
        fields.commit()
        prefs.changeExternalDeviceProfile(iPod.id) { $0.musicDirectorySubpath = "Media" }
        asked[0].yes()
        XCTAssertEqual(saved(iPod)?.musicDirectorySubpath, "Media")
        prefs.removeExternalDeviceProfile(id: iPod.id)
        asked[0].yes()
        XCTAssertEqual(prefs.savedExternalDeviceProfiles, [player])
    }

    func testAReasonIsNotShownForAnotherDevice() {
        let fields = fields(iPod)
        fields.name = ""
        fields.show(player)
        XCTAssertNil(fields.nameRefusal)
        XCTAssertEqual(saved(iPod)?.name, "IPOD")
    }
}
