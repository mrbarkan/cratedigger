import XCTest
@testable import CrateDiggerApp
@testable import CrateDiggerCore

/// What is gathered for the Artwork page of one device: its own choices, the
/// picture that was sent to it, and never those of another one.
@MainActor
final class ArtworkPageModelTests: XCTestCase {
    private func device(_ path: String, _ uuid: String?) -> MountedDevice {
        MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: path, isDirectory: true), volumeUUID: uuid)
    }

    /// Two iPods of one name with PodBox. Air's picture was sent to the second.
    private func twoIPods() -> (one: ExternalDeviceProfile, two: ExternalDeviceProfile, known: KnownDevices) {
        var one = ExternalDeviceProfile.rockboxIPod(name: "IPOD"), two = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        one.volumeUUID = "A"
        two.volumeUUID = "B"
        one.apply(.pictures(.artworkFolder))
        two.apply(.pictures(.artistFolders))
        let first = device("/Volumes/ONE", "A"), second = device("/Volumes/TWO", "B")
        var known = KnownDevices(mounted: [one.id: first, two.id: second])
        known.capabilities = [first.id: .centralPeopleArtwork, second.id: .centralPeopleArtwork]
        known.done = [two.id: DeviceDoneNow(device: second, tried: [.picture], lastPicture: "Air", playersOwn: [])]
        return (one, two, known)
    }

    private func artwork(_ profile: ExternalDeviceProfile, _ known: KnownDevices) throws -> ArtworkPageValues {
        try XCTUnwrap(known.values(of: profile, lastSeen: DeviceLastSeen()).artwork)
    }

    func testEachOfTwoIPodsShowsItsOwn() throws {
        let (one, two, known) = twoIPods()
        let first = try artwork(one, known), second = try artwork(two, known)
        XCTAssertEqual(first.pictures?.chosen, .artworkFolder)
        XCTAssertEqual(second.pictures?.chosen, .artistFolders)
        XCTAssertEqual(first.mainKey, .startTry(.picture))
        XCTAssertEqual(second.mainKey, .passTry(.picture))
        XCTAssertEqual(first.firstTry?.steps.last?.text, "Open that artist on the iPod. Is the picture there?")
        XCTAssertEqual(second.firstTry?.steps.last?.text, "Open Air on the iPod. Is the picture there?", "by CrateDigger's records")
    }

    func testTheOneThatIsAskedAboutIsNamed() throws {
        var (one, two, known) = twoIPods()
        let first = try XCTUnwrap(known.mounted[one.id])
        known.pictureArtists = [one.id: DevicePictureArtist(device: first, name: "Björk")]
        XCTAssertEqual(try artwork(one, known).firstTry?.steps.first?.text, "CrateDigger sends the picture of Björk.")
        XCTAssertEqual(try artwork(two, known).firstTry?.steps.first?.text, "CrateDigger sends the picture of Air.")
        // Another disk came to its place.
        one.volumeUUID = "C"
        known.mounted[one.id] = device("/Volumes/ONE", "C")
        XCTAssertEqual(try artwork(one, known).firstTry?.steps.first?.text, "CrateDigger sends the picture of one artist.")
    }

    func testOnlyWhatWasTriedOnItCanBePassed() {
        let (one, two, known) = twoIPods()
        func values(_ profile: ExternalDeviceProfile) -> DeviceOverviewValues { known.values(of: profile, lastSeen: DeviceLastSeen()) }
        XCTAssertFalse(values(one).canPass(.picture))
        XCTAssertTrue(values(two).canPass(.picture))
        XCTAssertFalse(values(two).canPass(.playlists))
        XCTAssertFalse(values(two).canPass(.removal))
    }

    func testTheOwnersPictureProvesNothingOnThatDisk() throws {
        var (one, two, known) = twoIPods()
        known.done = [:]
        known.unproven.note(.picture, true, profileID: one.id, volumeUUID: "A")
        XCTAssertEqual(try artwork(one, known).mainKey, .startTry(.picture))
        XCTAssertEqual(try artwork(one, known).firstTry?.whyNot?.contains("your own"), true)
        XCTAssertEqual(try artwork(two, known).firstTry?.whyNot?.contains("your own"), false)
        XCTAssertEqual(try artwork(two, known).mainKey, .startTry(.picture))
        one.volumeUUID = nil
        two.volumeUUID = nil
        XCTAssertEqual(try artwork(two, known).mainKey, .chooseRoot)
    }

    func testAJobOnAnyDeviceTurnsTheKeysOff() throws {
        var (one, two, known) = twoIPods()
        known.jobs.syncing = (one.id, "IPOD")
        XCTAssertEqual(try artwork(one, known).pictures?.whyNot, "Wait until the Sync is done.")
        XCTAssertEqual(try artwork(two, known).pictures?.whyNot, "Wait until the job in the bar below is done.")
        XCTAssertEqual(try artwork(two, known).pictures?.remove.isOn, false)
    }

    func testEveryDeviceHasAnArtworkPage() throws {
        let values = try artwork(ExternalDeviceProfile(name: "CARD", kind: .sdCard), KnownDevices())
        XCTAssertNil(values.pictures)
        XCTAssertFalse(values.example.isEmpty)
    }

    /// The old copy a view holds never goes back over another change.
    func testAChoiceIsMadeOnTheDeviceAsItIsSaved() throws {
        let suite = "ArtworkPageModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = PreferencesStore(defaults: defaults)
        let iPod = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        prefs.addExternalDeviceProfile(iPod)
        for change in [ArtworkPageChange.coverMode(.compatReembed), .coverSize(300), .coverFile(false), .pictures(.artistFolders),
                       .finds(true)] {
            prefs.changeExternalDeviceProfile(iPod.id) { $0.apply(change) }
        }
        let saved = try XCTUnwrap(prefs.savedExternalDeviceProfiles.first)
        XCTAssertEqual(saved.transferSettings.artworkMode, .compatReembed)
        XCTAssertEqual(saved.transferSettings.artworkMaxDimension, 300)
        XCTAssertFalse(saved.transferSettings.writesFolderCoverArt)
        XCTAssertEqual(saved.podBoxPreferences.artistPictures, .artistFolders)
        XCTAssertTrue(saved.podBoxPreferences.findsArtistPicturesAutomatically)
    }

    func testARemovedDeviceLeavesNothing() {
        let (one, _, known) = twoIPods()
        let pages = DevicePagesModel(lastSeenStore: DeviceLastSeenStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("ArtworkPageModel.\(UUID().uuidString)", isDirectory: true)))
        pages.pictureArtists = [one.id: DevicePictureArtist(device: known.mounted[one.id]!, name: "Air")]
        pages.forget(profileID: one.id)
        XCTAssertNil(pages.pictureArtists[one.id])
    }
}
