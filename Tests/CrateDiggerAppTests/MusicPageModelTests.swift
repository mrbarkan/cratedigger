import XCTest
@testable import CrateDiggerApp
@testable import CrateDiggerCore

/// What is gathered for the Music page of one device: its own tries, plays and
/// playlists, and never those of another one or of another disk.
@MainActor
final class MusicPageModelTests: XCTestCase {
    private let jazz = KeptPlaylist(kind: .crate, name: "Jazz")
    private let road = DevicePlaylistFile(name: "Road", relativePath: "Playlists/Road.m3u8")

    /// Two iPods of one name with PodBox on them.
    private func twoIPods() -> (one: ExternalDeviceProfile, two: ExternalDeviceProfile, known: KnownDevices) {
        var one = ExternalDeviceProfile.rockboxIPod(name: "IPOD"), two = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        one.volumeUUID = "A"
        two.volumeUUID = "B"
        one.changePodBox { $0.keptPlaylists = [jazz] }
        two.changePodBox { $0.keptPlaylists = [jazz] }
        let first = device("/Volumes/ONE", "A"), second = device("/Volumes/TWO", "B")
        var known = KnownDevices(mounted: [one.id: first, two.id: second])
        let podBox: DeviceCapabilities = [.centralPeopleArtwork, .playlistCatalog, .playbackLogImport]
        known.capabilities = [first.id: podBox, second.id: podBox]
        known.done = [two.id: DeviceDoneNow(device: second, tried: [.playlists], playersOwn: [road])]
        known.lastImports = [two.id: .init(date: Date(), plays: 3, skips: 1)]
        return (one, two, known)
    }

    private func device(_ path: String, _ uuid: String?) -> MountedDevice {
        MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: path, isDirectory: true), volumeUUID: uuid)
    }

    private func music(_ profile: ExternalDeviceProfile, _ known: KnownDevices) throws -> MusicPageValues {
        try XCTUnwrap(known.values(of: profile, lastSeen: DeviceLastSeen()).music)
    }

    private func canPass(_ first: DeviceFirstTry, _ values: MusicPageValues) -> Bool? {
        values.tries.first { $0.id == first }?.passed.isOn
    }

    func testEachOfTwoIPodsShowsItsOwnMusic() throws {
        let (one, two, known) = twoIPods()
        let first = try music(one, known), second = try music(two, known)
        XCTAssertEqual(canPass(.playlists, first), false)
        XCTAssertEqual(canPass(.playlists, second), true)
        XCTAssertEqual(canPass(.removal, second), false)
        XCTAssertEqual(first.playlists?.made, [])
        XCTAssertEqual(second.playlists?.made.map(\.name), ["Road"])
        XCTAssertNil(first.plays?.lastImport)
        XCTAssertNotNil(second.plays?.lastImport)
        XCTAssertEqual(first.plays?.importPlays.isOn, true)
    }

    /// Another disk came to its place before the next look.
    func testWhatWasDoneOnAnotherDiskDoesNotCount() throws {
        var (_, two, known) = twoIPods()
        two.volumeUUID = "C"
        known.mounted[two.id] = device("/Volumes/TWO", "C")
        let values = try music(two, known)
        XCTAssertEqual(canPass(.playlists, values), false)
        XCTAssertEqual(values.playlists?.made, [])
    }

    func testAnUnpluggedIPodCanPassNothing() throws {
        var (_, two, known) = twoIPods()
        known.mounted[two.id] = nil
        let values = try music(two, known)
        XCTAssertEqual(canPass(.playlists, values), false)
        XCTAssertEqual(values.playlists?.made, [])
        XCTAssertFalse(values.isLocked, "the ticks can still be changed")
        XCTAssertEqual(values.plays?.undo?.isOn, true)
    }

    func testAListOfTheOwnersProvesNothingOnThatDisk() throws {
        var (one, two, known) = twoIPods()
        known.done = [:]
        known.unproven.note(.playlists, true, profileID: one.id, volumeUUID: "A")
        func whyNot(_ profile: ExternalDeviceProfile) throws -> String? {
            try music(profile, known).tries.first { $0.id == .playlists }?.whyNot
        }
        XCTAssertEqual(canPass(.playlists, try music(one, known)), false)
        XCTAssertEqual(try whyNot(one)?.contains("not written by CrateDigger"), true)
        XCTAssertEqual(try whyNot(two)?.contains("not written by CrateDigger"), false)
    }

    func testTheLibraryAwayIsSaid() throws {
        var (one, _, known) = twoIPods()
        known.isLibraryConnected = false
        let values = try music(one, known)
        XCTAssertEqual(values.plays?.importPlays.isOn, false)
        XCTAssertFalse(values.nextSync.stops.isEmpty)
    }

    func testEveryDeviceHasAMusicPage() throws {
        let card = try music(ExternalDeviceProfile(name: "CARD", kind: .sdCard), KnownDevices())
        XCTAssertNil(card.plays)
        XCTAssertNil(card.playlists)
    }

    // MARK: When to look at what was done

    func testWhatWasDoneIsLookedAtAgainWhenItCanHaveChanged() {
        let (one, _, known) = twoIPods()
        func values(_ change: (inout KnownDevices) -> Void = { _ in }) -> DeviceOverviewValues {
            var known = known
            change(&known)
            return known.values(of: one, lastSeen: DeviceLastSeen())
        }
        let now = values()
        XCTAssertTrue(now.isDoneDue(after: nil))
        XCTAssertFalse(now.isDoneDue(after: now))
        XCTAssertTrue(now.isDoneDue(after: values { $0.mounted = [:] }))
        XCTAssertTrue(now.isDoneDue(after: values { $0.jobs.isWritingExtras = true }), "a job ended")
        XCTAssertTrue(now.isDoneDue(after: values { $0.capabilities = [:] }), "PodBox was found on it")
        XCTAssertFalse(values { $0.mounted = [:] }.isDoneDue(after: now))
        XCTAssertFalse(values { $0.jobs.isWritingExtras = true }.isDoneDue(after: nil))
        XCTAssertFalse(values { $0.held = (one.id, "IPOD", "Wait.") }.isDoneDue(after: nil))
    }

    /// With nothing ticked, what was copied before is only said when it was.
    func testWhatWasCopiedBeforeBelongsToOneDevice() throws {
        var (one, two, known) = twoIPods()
        func hasCopied(_ profile: ExternalDeviceProfile) throws -> Bool? {
            known.doneNow(on: try XCTUnwrap(known.mounted[profile.id]), of: profile)?.hasCopiedForTicks
        }
        known.done[two.id]?.hasCopiedForTicks = true
        XCTAssertNil(try hasCopied(one))
        XCTAssertEqual(try hasCopied(two), true)
        two.volumeUUID = "C"
        known.mounted[two.id] = device("/Volumes/TWO", "C")
        XCTAssertNil(try hasCopied(two), "another disk")
    }

    /// Overview offers tries the Music page does not show, and asks about one
    /// of them before it waits again.
    func testATryIsFoundWhetherThePageShowsItOrNot() throws {
        var (one, _, known) = twoIPods()
        one.changePodBox { $0.keptPlaylists = [] }
        let values = known.values(of: one, lastSeen: DeviceLastSeen()), music = try XCTUnwrap(values.music)
        XCTAssertFalse(music.otherTries.isEmpty)
        for card in music.tries + music.otherTries { XCTAssertEqual(values.tryCard(card.id), card) }
    }

    func testARemovedDeviceLeavesNothing() {
        let (_, two, known) = twoIPods()
        let pages = DevicePagesModel(lastSeenStore: DeviceLastSeenStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicPageModel.\(UUID().uuidString)", isDirectory: true)))
        pages.done = known.done
        pages.forget(profileID: two.id)
        XCTAssertNil(pages.done[two.id])
    }

    // MARK: The lists of the library

    func testTheListsCarryTheirCounts() {
        let lists = MusicLists(
            playlists: [Playlist(name: "Party", trackURLs: [URL(fileURLWithPath: "/a.mp3"), URL(fileURLWithPath: "/b.mp3")])],
            crates: ["Party", "New"], crateCounts: ["Party": 7], smartCrates: ["Party", "Unplayed"], smartCounts: ["Party": 9],
            artists: [.init(name: "Air", songs: 4)], isLibraryConnected: true)
        let rows = lists.choices(DeviceKeepRules(), filter: "", onlyTicked: false).groups.flatMap(\.rows)
        XCTAssertEqual(rows.map(\.source.name), ["Party", "Party", "New", "Party", "Unplayed", "Air"])
        XCTAssertEqual(rows.map(\.songs), [2, 7, nil, 9, nil, 4], "one name, three kinds")
    }

    func testArtistsStillBeingReadAreNotMissing() {
        var lists = MusicLists()
        XCTAssertNil(lists.artists)
        let rules = DeviceKeepRules(artists: ["Air"])
        XCTAssertEqual(lists.choices(rules, filter: "", onlyTicked: false).groups.map(\.title), ["Artists"])
        lists.artists = []
        XCTAssertEqual(lists.choices(rules, filter: "", onlyTicked: false).groups.map(\.title), ["Not in the library"])
    }

    // MARK: Ticks

    /// Each press works on the row as it was drawn and on the device as it is saved.
    func testManyTicksInARowAllStay() throws {
        let suite = "MusicPageModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = PreferencesStore(defaults: defaults)
        let iPod = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        prefs.addExternalDeviceProfile(iPod)
        let lists = MusicLists(artists: (0..<300).map { .init(name: "Artist \($0)", songs: 1) })
        let drawn = lists.choices(DeviceKeepRules(), filter: "", onlyTicked: false).groups.flatMap(\.rows)
        for row in drawn { prefs.setKeeps(row, true, profileID: iPod.id) }
        XCTAssertEqual(prefs.savedExternalDeviceProfiles.first?.podBoxPreferences.keptArtists, drawn.map(\.source.name))
    }
}
