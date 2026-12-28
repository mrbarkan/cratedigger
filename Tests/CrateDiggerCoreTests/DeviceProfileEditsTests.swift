import XCTest
@testable import CrateDiggerCore

/// Every change to a saved device is made on the device as it is saved at that
/// moment, one field at a time.
@MainActor
final class DeviceProfileEditsTests: XCTestCase {
    private let key = "cratedigger.externalDevices.profiles"

    private func store(_ profiles: ExternalDeviceProfile...) -> PreferencesStore {
        let prefs = PreferencesStore(defaults: makeScratchDefaults())
        prefs.savedExternalDeviceProfiles = profiles
        return prefs
    }

    /// How many times `deviceProfilesDidChange` is posted while `body` runs.
    private func posts(during body: () -> Void) -> Int {
        var count = 0
        let token = NotificationCenter.default.addObserver(
            forName: PreferencesStore.deviceProfilesDidChange, object: nil, queue: nil) { _ in count += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        body()
        return count
    }

    // MARK: Changing what is saved now

    func testAChangeKeepsWhatAnotherChangeMade() throws {
        let iPod = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        let prefs = store(iPod)
        let jazz = KeptPlaylist(kind: .crate, name: "Jazz")
        // `iPod` is the copy both places opened with.
        prefs.changeExternalDeviceProfile(iPod.id) { XCTAssertTrue($0.rename("Kitchen")) }
        prefs.changeExternalDeviceProfile(iPod.id) { $0.changePodBox { $0.keptPlaylists.append(jazz) } }

        let saved = try XCTUnwrap(prefs.savedExternalDeviceProfiles.first)
        XCTAssertEqual(saved.name, "Kitchen")
        XCTAssertEqual(saved.podBoxPreferences.keptPlaylists, [jazz])
        XCTAssertGreaterThan(saved.updatedAt, iPod.updatedAt)
    }

    func testAChangeAfterRemovalBringsNothingBack() {
        let iPod = ExternalDeviceProfile.rockboxIPod()
        let prefs = store(iPod)
        prefs.removeExternalDeviceProfile(id: iPod.id)
        let count = posts {
            XCTAssertNil(prefs.changeExternalDeviceProfile(iPod.id) { _ = $0.rename("Kitchen") })
        }
        XCTAssertEqual(count, 0)
        XCTAssertEqual(prefs.savedExternalDeviceProfiles, [])
    }

    func testNothingChangedPostsNothing() {
        let iPod = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        let prefs = store(iPod)
        let unchanged = posts {
            let answer = prefs.changeExternalDeviceProfile(iPod.id) {
                _ = $0.rename("IPOD")
                $0.changePodBox { $0.importsPlaysOnSync = false }
            }
            XCTAssertEqual(answer, iPod)
        }
        XCTAssertEqual(unchanged, 0)
        XCTAssertEqual(prefs.savedExternalDeviceProfiles, [iPod], "its date and its missing PodBox settings too")
        XCTAssertEqual(posts { prefs.changeExternalDeviceProfile(iPod.id) { _ = $0.rename("Kitchen") } }, 1)
    }

    /// Its reminder to rebuild the covers goes with it.
    func testARemovedDeviceLeavesNoPreferenceOfItsOwn() {
        let defaults = makeScratchDefaults(), prefs = PreferencesStore(defaults: defaults)
        let one = ExternalDeviceProfile.rockboxIPod(name: "One"), two = ExternalDeviceProfile.rockboxIPod(name: "Two")
        prefs.savedExternalDeviceProfiles = [one, two]
        let mark = PodBoxNextSteps.ArtCacheMark(wroteAt: Date(timeIntervalSince1970: 5), stampAtWrite: nil, recordedStamp: true)
        prefs.setPodBoxArtCacheMark(mark, profileID: one.id)
        prefs.setPodBoxArtCacheMark(mark, profileID: two.id)
        defaults.set(Date(), forKey: PreferencesStore.podBoxLastArtWriteKey(one.id))
        prefs.removeExternalDeviceProfile(id: one.id)
        XCTAssertEqual(defaults.dictionaryRepresentation().keys.filter { $0.contains(one.id.uuidString) }, [])
        XCTAssertEqual(prefs.podBoxArtCacheMark(profileID: two.id), mark)
    }

    func testChangingKeepsProfilesThisBuildCannotRead() throws {
        let defaults = makeScratchDefaults()
        let prefs = PreferencesStore(defaults: defaults)
        let iPod = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        func object(_ profile: ExternalDeviceProfile) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
        }
        var newer = try object(ExternalDeviceProfile(name: "Future"))
        newer["kind"] = "stock_ipod"
        defaults.set(try JSONSerialization.data(withJSONObject: [try object(iPod), newer]), forKey: key)

        prefs.changeExternalDeviceProfile(iPod.id) { _ = $0.rename("Kitchen") }

        let data = try XCTUnwrap(defaults.data(forKey: key))
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(stored.map { $0["name"] as? String }, ["Kitchen", "Future"])
    }

    func testAddingADeviceThatIsSavedLeavesItAsItIs() {
        let iPod = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        let prefs = store()
        XCTAssertEqual(posts { prefs.addExternalDeviceProfile(iPod) }, 1)
        var old = iPod
        old.name = "Old"
        XCTAssertEqual(posts { prefs.addExternalDeviceProfile(old) }, 0)
        XCTAssertEqual(prefs.savedExternalDeviceProfiles, [iPod])
        prefs.addExternalDeviceProfile(.genericStorage(name: "Drive"))
        XCTAssertEqual(prefs.savedExternalDeviceProfiles.map(\.name), ["Drive", "IPOD"], "by name")
    }

    // MARK: Edits with rules

    func testABlankNameIsNotTaken() {
        var iPod = ExternalDeviceProfile(name: "IPOD")
        XCTAssertFalse(iPod.rename("  \n"))
        XCTAssertEqual(iPod.name, "IPOD")
        XCTAssertTrue(iPod.rename("  Kitchen "))
        XCTAssertEqual(iPod.name, "Kitchen")
    }

    func testABlankMusicFolderIsTheTopOfTheDisk() {
        let iPod = ExternalDeviceProfile(name: "IPOD")
        XCTAssertEqual(iPod.musicFolder(typed: " /Media/ Songs / "), .folder("Media/Songs", isRenamed: false))
        for blank in ["", "  ", "/", " / ", "."] {
            XCTAssertEqual(iPod.musicFolder(typed: blank), .folder("", isRenamed: false), blank)
        }
    }

    func testDotDotIsNotTaken() {
        var iPod = ExternalDeviceProfile(name: "IPOD")
        for path in ["..", "../Other", "Music/../..", "Music/ .. "] {
            XCTAssertEqual(iPod.musicFolder(typed: path), .refused(
                "It has to be on the disk itself, so \"..\" cannot be part of it. Music is still used."), path)
        }
        iPod.musicDirectorySubpath = ""
        XCTAssertEqual(iPod.musicFolder(typed: ".."), .refused(
            "It has to be on the disk itself, so \"..\" cannot be part of it. The top of the disk is still used."))
        XCTAssertEqual(iPod.musicFolder(typed: "B..Sides"), .folder("B..Sides", isRenamed: false))
    }

    /// The write policy would refuse every song sent there.
    func testAFolderCrateDiggerNeverWritesToIsNotTaken() {
        let iPod = ExternalDeviceProfile(name: "IPOD")
        for folder in [".rockbox", "ROCKBOX/.Rockbox", ".rockbox_backup", ".rockbox.old", "iPod_Control", "ipod_control/Music",
                       ".Trashes", ".fseventsd", "iPod_Control."] {
            guard case .refused(let why) = iPod.musicFolder(typed: folder) else {
                XCTFail("\(folder) was taken")
                continue
            }
            XCTAssertTrue(why.contains("CrateDigger never writes"), why)
            XCTAssertTrue(why.hasSuffix("Music is still used."), why)
        }
    }

    /// Else each song would be refused on the way, or land beside the folder shown.
    func testANameTheDiskCannotHoldBecomesOneItCan() {
        let iPod = ExternalDeviceProfile(name: "IPOD")
        for (typed, folder) in ["What?": "What", "R.E.M.": "R.E.M", "Music~1": "Music-1", "A:B/C": "A-B/C", "AUX": "AUX_",
                                ".hidden": "hidden", "A  B": "A B"] {
            XCTAssertEqual(iPod.musicFolder(typed: typed), .folder(folder, isRenamed: true), typed)
            XCTAssertNoThrow(try DeviceWritePolicy(musicSubpath: folder).checkWrite(folder + "/One.mp3", role: .audio), folder)
            XCTAssertEqual(iPod.musicFolder(typed: folder), .folder(folder, isRenamed: false), "it stays that name")
        }
        guard case .refused = iPod.musicFolder(typed: "Music/???") else { return XCTFail("there is nothing left of it") }
        // As it is written on another keyboard, it is the same name.
        XCTAssertEqual(iPod.musicFolder(typed: "Mu\u{308}sik"), .folder("M\u{FC}sik", isRenamed: false))
    }

    func testAKindMovesTheCoverChoicesAndSaysSoFirst() {
        var device = ExternalDeviceProfile.genericStorage()
        XCTAssertFalse(device.changesCovers(ifKind: .genericExternalStorage))
        XCTAssertFalse(device.changesCovers(ifKind: .sdCard))
        XCTAssertTrue(device.changesCovers(ifKind: .rockboxIPod))
        device.setKind(.rockboxIPod)
        XCTAssertEqual(device.kind, .rockboxIPod)
        XCTAssertEqual(device.transferSettings.artworkMode, ArtworkMode.none)
        XCTAssertTrue(device.usesFolderCoverArt)
        XCTAssertTrue(device.changesCovers(ifKind: .sdCard))
    }

    /// Choose… accepts only the disk itself, so a device saved at a folder of
    /// it must still mean the same music folder afterwards.
    func testMovingToTheTopOfTheSameDiskKeepsTheMusicFolder() {
        func music(_ old: String, _ new: String, _ subpath: String, disk: String? = "1111") -> String {
            var device = ExternalDeviceProfile(name: "Car", volumeUUID: "1111")
            device.rootDisplayPath = old
            device.musicDirectorySubpath = subpath
            device.bind(bookmark: nil, path: new, volumeUUID: disk)
            return device.musicDirectorySubpath
        }
        XCTAssertEqual(music("/Volumes/SD/Player", "/Volumes/SD 1", "Music"), "Player/Music")
        XCTAssertEqual(music("/Volumes/SD/Player/Car", "/Volumes/SD", ""), "Player/Car")
        XCTAssertEqual(music("/Volumes/SD/Player", "/Volumes/SD/Player", "Music"), "Music", "nothing moved")
        XCTAssertEqual(music("/Volumes/SD", "/Volumes/SD 1", "Music"), "Music", "it was the disk already")
        XCTAssertEqual(music("/Volumes/SD/Player", "/Volumes/SD 1", "Music", disk: "2222"), "Music", "another disk")
        XCTAssertEqual(music("/Users/me/Player", "/Volumes/SD", "Music"), "Music", "it was never on this disk")
    }

    func testAnotherDiskForgetsTheTries() {
        func passed() -> ExternalDeviceProfile {
            var preferences = PodBoxPreferences()
            preferences.passedChecks = ["M5", "M16a"]
            preferences.importsPlaysOnSync = true
            preferences.appleDoubleCleanup = true
            return ExternalDeviceProfile(name: "IPOD", kind: .rockboxIPod, volumeUUID: "1111", podBox: preferences)
        }
        var same = passed()
        XCTAssertFalse(same.forgetsTries(ifVolume: "1111"))
        same.bind(bookmark: Data([1]), path: "/Volumes/IPOD 1", volumeUUID: "1111")
        XCTAssertEqual(same.podBoxPreferences.passedChecks, ["M5", "M16a"])
        XCTAssertTrue(same.podBoxPreferences.appleDoubleCleanup)
        XCTAssertEqual(same.rootDisplayPath, "/Volumes/IPOD 1")
        XCTAssertEqual(same.rootBookmark, Data([1]))

        for other in ["2222", nil] {
            var profile = passed()
            XCTAssertTrue(profile.forgetsTries(ifVolume: other))
            profile.bind(bookmark: nil, path: "/Volumes/IPOD", volumeUUID: other)
            XCTAssertEqual(profile.volumeUUID, other)
            XCTAssertEqual(profile.podBoxPreferences.passedChecks, [])
            XCTAssertFalse(profile.podBoxPreferences.appleDoubleCleanup, "nobody looked at what is cleared there")
            XCTAssertTrue(profile.podBoxPreferences.importsPlaysOnSync, "only what was tried is forgotten")
        }

        var untried = ExternalDeviceProfile(name: "IPOD", volumeUUID: "1111")
        XCTAssertFalse(untried.forgetsTries(ifVolume: "2222"), "there is nothing to forget")
        untried.bind(bookmark: nil, path: "/Volumes/IPOD", volumeUUID: "2222")
        XCTAssertNil(untried.podBox)
    }

    func testOnlyADiskWithoutAnIDLosesTheID() {
        let known = ExternalDeviceProfile(name: "IPOD", volumeUUID: "1111")
        XCTAssertTrue(known.losesDiskID(ifVolume: nil))
        XCTAssertFalse(known.losesDiskID(ifVolume: "1111"))
        XCTAssertFalse(known.losesDiskID(ifVolume: "2222"))
        XCTAssertFalse(ExternalDeviceProfile(name: "IPOD").losesDiskID(ifVolume: nil))
    }

    // MARK: Settings changed in two places

    func testApplyingWritesBackOnlyWhatChanged() throws {
        var opened = ExternalDeviceTransferSettings(outputFormat: .aac, bitrateKbps: 192, artworkMaxDimension: 1024)
        opened.templateConfig = try XCTUnwrap(RockboxLayoutPreset.podBoxRecommended.template)
        XCTAssertTrue(opened.templateConfig.omitsMissingYear)
        var saved = opened
        saved.artworkMaxDimension = 600
        saved.mode = .copyOriginals
        var edited = opened
        edited.outputFormat = .flac

        var expected = saved
        expected.outputFormat = .flac
        XCTAssertEqual(saved.applying(from: opened, to: edited), expected)
        XCTAssertEqual(saved.applying(from: opened, to: opened), saved)
    }

    /// Fails when a new setting is left out of `applying`.
    func testApplyingCarriesEverySetting() {
        let opened = ExternalDeviceTransferSettings()
        let edited = ExternalDeviceTransferSettings(
            mode: .copyOriginals, outputFormat: .mp3, bitrateKbps: 320, sampleRateHz: 48_000,
            artworkMaxDimension: nil, artworkMode: .none, writesFolderCoverArt: true,
            deviceProfile: .ipodLegacySafe, folderStructureMode: .flat,
            templateConfig: FolderTemplateConfig(preset: .custom, tokenOrder: [.album]))
        let names = Mirror(reflecting: opened).children.compactMap(\.label)
        for (name, (one, other)) in zip(names, zip(Mirror(reflecting: opened).children, Mirror(reflecting: edited).children)) {
            XCTAssertNotEqual("\(one.value)", "\(other.value)", "\(name) must differ here to be tested")
        }
        XCTAssertEqual(opened.applying(from: opened, to: edited), edited)
    }
}
