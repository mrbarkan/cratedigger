import XCTest
@testable import CrateDiggerCore

/// What the Music page shows beside the ticks, in each state a device can be in.
final class MusicPageValuesTests: XCTestCase {
    private typealias Values = MusicPageValues
    private let utc = TimeZone(identifier: "UTC")!
    /// 24 Dec 2026, 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_798_113_600)
    private let jazz = KeptPlaylist(kind: .crate, name: "Jazz")

    /// A PodBox iPod with one crate and one artist ticked, and nothing to do.
    private func facts(kind: ExternalDeviceKind = .rockboxIPod, connected: Bool = true, matched: Bool = true,
                       lists: [KeptPlaylist]? = nil, artists: [String] = ["Air"], passed: Set<String> = []) -> MusicPageFacts {
        var device = DeviceOverviewFacts(kind: kind, deviceName: "IPOD", isConnected: connected, isMatchedByUUID: matched)
        device.preferences.keptPlaylists = lists ?? [jazz]
        device.preferences.keptArtists = artists
        device.preferences.passedChecks = passed
        let isPodBox = connected && kind == .rockboxIPod
        device.takesPlaylists = isPodBox
        device.takesArtistPictures = isPodBox
        if connected { device.work.comparedRules = device.preferences.keepRules }
        var facts = MusicPageFacts(device: device)
        facts.takesPlays = isPodBox
        return facts
    }

    private func held() -> MusicPageFacts {
        var facts = facts()
        facts.device.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false)
        return facts
    }

    private func syncing(_ of: String? = nil) -> MusicPageFacts {
        var facts = facts()
        facts.device.job = .sync(of: of, .starting)
        return facts
    }

    private func values(_ facts: MusicPageFacts) -> Values { Values(facts, timeZone: utc) }

    private func stops(_ stops: [DeviceKeepRemovalStop], _ change: (inout MusicPageFacts) -> Void = { _ in }) -> [DevicePageMessage] {
        var facts = facts()
        facts.device.work.stops = stops
        change(&facts)
        return values(facts).nextSync.stops
    }

    // MARK: The ticks

    func testTheTicksAreOffOnlyWhileThisDeviceSyncs() {
        XCTAssertEqual(values(syncing()).message?.text,
                       "A Sync is running. The ticks, and the keys that are off, wait until it is done.")
        XCTAssertTrue(values(syncing()).isLocked)
        for facts in [facts(), syncing("OTHER"), held(), facts(connected: false, matched: false)] {
            XCTAssertFalse(values(facts).isLocked)
        }
    }

    func testTheLineOnTop() {
        XCTAssertNil(values(facts()).message)
        XCTAssertEqual(values(held()).message, DevicePageMessage(
            text: "The iPod's firmware is being changed. Keep it plugged in; this page works again afterwards.", key: nil))
        var silent = facts()
        silent.device.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: true)
        XCTAssertEqual(values(silent).message?.text, "The iPod's firmware is being changed. Unplug it, then restart it.")
        XCTAssertEqual(values(facts(connected: false, matched: false)).message?.text,
                       "Not connected. You can change the ticks now; they are used at the next Sync.")
        var noPlace = facts(connected: false, matched: false)
        noPlace.device.hasPlace = false
        XCTAssertEqual(values(noPlace).message?.key?.action, .chooseRoot)
        let byName = values(facts(matched: false)).message
        XCTAssertEqual(byName?.text, "CrateDigger knows this iPod only by its name, and another one can have the same. "
                       + "Until you choose its disk, Sync only copies to it.")
        XCTAssertEqual(byName?.key, DevicePageKey(title: "Choose…", action: .chooseRoot, isOn: true))
    }

    // MARK: The next Sync

    func testWhatEachTickAddsAndWhatGoes() {
        var facts = facts()
        facts.device.work.toAdd = 46
        facts.device.work.bytesToAdd = 412_000_000
        facts.device.work.additions = [.init(source: .list(jazz), songs: 40), .init(source: .artist("Air"), songs: 6)]
        facts.device.work.toRemove = 13
        facts.device.work.bytesToRemove = 90_000_000
        facts.device.work.removals = [
            .init(id: DeviceAlbumIdentity(artist: "beach house", album: "bloom"), artist: "Beach House", album: "Bloom",
                  trackCount: 10, albumTrackCount: 10, bytes: 1),
            .init(id: DeviceAlbumIdentity(artist: "beach house", album: "teen dream"), artist: "Beach House",
                  album: "Teen Dream", trackCount: 3, albumTrackCount: 12, bytes: 1),
        ]
        let next = values(facts).nextSync
        XCTAssertNil(next.line)
        XCTAssertEqual(next.adds.map(\.id), [.list(jazz), .artist("Air")])
        XCTAssertEqual(next.adds.map(\.songs), [40, 6])
        XCTAssertEqual(next.removals.map(\.album), ["Bloom", "Teen Dream"])
        XCTAssertEqual(next.removals.map(\.rest), [nil, "The other 9 songs stay."])
        XCTAssertEqual(Set(next.removals.map(\.why)), ["In no ticked list"])
        XCTAssertNil(next.heldBack)

        facts.device.work.heldBack = 1
        XCTAssertEqual(values(facts).nextSync.heldBack, "1 more song waits until you say that removing works.")
        facts.device.work.heldBack = 5
        XCTAssertEqual(values(facts).nextSync.heldBack, "5 more songs wait until you say that removing works.")
    }

    func testWhyNothingIsListed() {
        func line(_ change: (inout MusicPageFacts) -> Void) -> DevicePageMessage? {
            var facts = facts()
            change(&facts)
            return values(facts).nextSync.line
        }
        XCTAssertEqual(line { _ in }?.text, "Every song you ticked is on it. Sync has no songs to add or remove.")
        XCTAssertEqual(line { $0.device.work.queued = 3 }?.text, "Every song you ticked is on it. Sync copies only the songs you sent.")
        XCTAssertEqual(line { $0.device.work.queued = 3; $0.device.work.tickedInQueue = 2 }?.text,
                       "The ticked songs still missing on it are among those you sent. Sync copies only the songs you sent.")
        XCTAssertEqual(line { $0.device.work.stops = [.libraryDisconnected] }?.text, "Sync has no songs to add.")
        XCTAssertEqual(line { $0.device.work.stops = [.libraryDisconnected]; $0.device.work.queued = 3 }?.text,
                       "Sync copies only the songs you sent.")
        XCTAssertEqual(line { $0.device.work.isUnread = true; $0.device.work.isLeftToSync = true },
                       DevicePageMessage(text: "CrateDigger leaves this iPod alone until you press Sync, which compares it with your ticks first.",
                                         key: nil))
        XCTAssertEqual(line { $0.device.work.comparedRules = nil }?.text,
                       "CrateDigger is comparing this iPod with your ticks.")
        let unread = line { $0.device.work.isUnread = true }
        XCTAssertEqual(unread?.text, "CrateDigger has not read what is on this iPod yet. Sync reads it first.")
        XCTAssertEqual(unread?.key, DevicePageKey(title: "Rescan", action: .rescan, isOn: true))
        XCTAssertNil(values(facts(connected: false, matched: false)).nextSync.line, "the page and the bar say that it is away")
        XCTAssertEqual(values(held()).nextSync.line?.text, "This is worked out again once the firmware is done.")
        XCTAssertEqual(values(syncing()).nextSync.line?.text, "This is worked out again once the Sync is done.")
    }

    func testWithNothingTickedItSaysHowToBegin() {
        func line(copied: Bool, queued: Int) -> String? {
            var facts = facts(lists: [], artists: [])
            facts.hasCopiedForTicks = copied
            facts.device.work.queued = queued
            return values(facts).nextSync.line?.text
        }
        XCTAssertEqual(line(copied: false, queued: 0), "Tick something on the left to begin.")
        XCTAssertEqual(line(copied: false, queued: 2),
                       "Tick something on the left to begin. Until then Sync copies only the songs you sent.")
        XCTAssertEqual(line(copied: true, queued: 0), "Nothing is ticked. What Sync copied for your ticks before stays. "
                       + "Once you tick something again, it offers to remove the rest.")
        XCTAssertEqual(line(copied: true, queued: 2), "Nothing is ticked, so Sync copies only the songs you sent. "
                       + "What it copied for your ticks before stays. Once you tick something again, it offers to remove the rest.")
    }

    /// Sync would not say what it does either, so a rescan comes first.
    func testFilesThatChangedNeedARescan() {
        var facts = facts(passed: ["M7", "M15"])
        facts.device.work.isUnread = true
        XCTAssertNil(values(facts).mainKey, "Sync reads it just as well, and is lit")
        XCTAssertEqual(values(facts).nextSync.line?.key?.action, .rescan)
        facts.device.work.isOutOfDate = true
        XCTAssertEqual(values(facts).nextSync.line?.text, "The files on this iPod have changed since CrateDigger last read it. "
                       + "Rescan first to see what Sync would do.")
        XCTAssertEqual(values(facts).nextSync.line?.key?.action, .rescan)
        XCTAssertEqual(values(facts).mainKey, .rescan)
    }

    /// They stay ticked and off the device until the owner does something.
    func testTickedSongsThatCannotBeSent() {
        var facts = facts()
        facts.device.work.unsent.missingOnMac = 1
        facts.device.work.unsent.copyProtected = 2
        XCTAssertEqual(values(facts).nextSync.line?.text, "Sync has no songs to add or remove.")
        XCTAssertEqual(values(facts).nextSync.unsent, DeviceKeepText.unsent(facts.device.work.unsent, deviceName: "IPOD"))
        XCTAssertEqual(values(facts).nextSync.unsent.count, 2)
        facts.device.work.toAdd = 3
        XCTAssertEqual(values(facts).nextSync.unsent.count, 2, "said beside those that can")
        facts.device.preferences.keptArtists = []
        XCTAssertEqual(values(facts).nextSync.unsent, [], "of other ticks")
    }

    /// A Sync without songs still writes these, so it is not said to do nothing.
    func testPlaylistsAndPicturesThatFollow() {
        func line(_ passed: Set<String>, pictures: ArtistPictureDestination = .artworkFolder,
                  _ change: (inout MusicPageFacts) -> Void = { _ in }) -> String? {
            var facts = facts(passed: passed)
            facts.device.preferences.artistPictures = pictures
            change(&facts)
            return values(facts).nextSync.line?.text
        }
        let songs = "Every song you ticked is on it. Sync has no songs to add or remove."
        XCTAssertEqual(line([]), songs)
        XCTAssertEqual(line(["M7"]), songs + " It also brings your ticked playlists up to date.")
        XCTAssertEqual(line(["M5"]), songs + " It also brings the artist pictures up to date.")
        XCTAssertEqual(line(["M5", "M7"]), songs + " It also brings your ticked playlists and the artist pictures up to date.")
        XCTAssertEqual(line(["M5"], pictures: .off), songs)
        XCTAssertEqual(line(["M5", "M7"]) { $0.device.takesPlaylists = false; $0.device.takesArtistPictures = false }, songs)
        XCTAssertEqual(line(["M7"]) { $0.device.preferences.keptPlaylists = []; $0.device.work.comparedRules = $0.device.preferences.keepRules }, songs)
    }

    /// Unticking changes the rules before the comparison is made again.
    func testNumbersOfOtherTicksAreNotShown() {
        var facts = facts()
        facts.device.work.toAdd = 46
        facts.device.work.additions = [.init(source: .list(jazz), songs: 46)]
        facts.device.work.stops = [.sourceNotFound(.artist("Air"))]
        facts.device.preferences.keptArtists = []
        let next = values(facts).nextSync
        XCTAssertEqual(next.adds, [])
        XCTAssertEqual(next.stops, [], "that one was just unticked")
        XCTAssertNotNil(next.line)
    }

    func testEachStopSaysWhatToDo() {
        XCTAssertEqual(stops([]), [])
        XCTAssertEqual(stops([.catalogOutOfDate]).first?.key?.action, .rescan)
        XCTAssertEqual(stops([.libraryDisconnected]).first?.text,
                       "Connect the drive with your library. Until then nothing is removed from IPOD.")
        XCTAssertEqual(stops([.sourceNotFound(.list(jazz))]).first?.text,
                       "Untick “Jazz” on the left if it is gone or has a new name. It could not be found in your library, "
                           + "so nothing is removed from IPOD.")
        XCTAssertNil(stops([.sourceEmptied(.list(jazz))]).first?.key)
        XCTAssertEqual(stops([.ticksIncomplete]).first?.key,
                       DevicePageKey(title: "The Ticks Are Right", action: .ticksAreRight, isOn: true))
        XCTAssertEqual(stops([.libraryDisconnected, .memoryDamaged]).count, 2)
    }

    func testWhatIsKnownWithoutComparingIsSaidAtOnce() {
        let notCompared: (inout MusicPageFacts) -> Void = { $0.device.work.comparedRules = nil }
        XCTAssertEqual(stops([]) { notCompared(&$0); $0.device.preferences.keptListsAreIncomplete = true }.first?.key?.action,
                       .ticksAreRight)
        XCTAssertEqual(stops([]) { notCompared(&$0); $0.isLibraryConnected = false }.map(\.text),
                       ["Connect the drive with your library. Until then nothing is removed from IPOD."])
        XCTAssertEqual(stops([.libraryDisconnected]) { $0.isLibraryConnected = false }.count, 1, "said once")
        XCTAssertEqual(stops([.notMatchedByVolumeID]) { $0.device.isMatchedByUUID = false }, [], "the line on top says it")
    }

    func testTheTicksCanBeCheckedWhileItIsAway() {
        var away = facts(connected: false, matched: false)
        away.device.preferences.keptListsAreIncomplete = true
        XCTAssertTrue(values(away).hasIncompleteTicks)
        XCTAssertEqual(values(away).nextSync.stops.map(\.key?.isOn), [true])
        away.isLibraryConnected = false
        XCTAssertEqual(values(away).nextSync.stops.count, 1, "nothing is guessed for a device that is away")
        var running = syncing()
        running.device.preferences.keptListsAreIncomplete = true
        XCTAssertEqual(values(running).nextSync.stops.map(\.key?.isOn), [false])
    }

    // MARK: Plays

    func testPlays() throws {
        var facts = facts()
        facts.device.work.newPlays = 38
        var plays = try XCTUnwrap(values(facts).plays)
        XCTAssertEqual(plays.waiting, "38 new plays on the iPod.")
        XCTAssertEqual(plays.importPlays, DevicePageKey(title: "Import…", action: .importPlays, isOn: true))
        XCTAssertNil(plays.whyNot)
        XCTAssertNil(plays.lastImport)
        XCTAssertNil(plays.undo)
        XCTAssertFalse(plays.onSync.canChange)
        XCTAssertEqual(plays.onSync.title, "Bring plays back when I sync")
        XCTAssertTrue(plays.onSync.caption.hasPrefix("Import plays once by hand first"))

        facts.lastImport = .init(date: now, plays: 37, skips: 2)
        plays = try XCTUnwrap(values(facts).plays)
        XCTAssertEqual(plays.lastImport, "24 Dec 2026, 37 plays and 2 skips")
        XCTAssertEqual(plays.undo, DevicePageKey(title: "Undo…", action: .undoPlayImport, isOn: true))
        XCTAssertTrue(plays.onSync.canChange)
        facts.device.preferences.importsPlaysOnSync = true
        facts.device.work.newPlays = 0
        plays = try XCTUnwrap(values(facts).plays)
        XCTAssertTrue(plays.onSync.isOn)
        XCTAssertTrue(plays.onSync.caption.contains("without showing them first"))
        XCTAssertEqual(plays.waiting, "No new plays on the iPod.")
    }

    func testASwitchThatIsOnCanAlwaysBeTurnedOff() {
        var facts = facts()
        facts.device.preferences.importsPlaysOnSync = true
        XCTAssertEqual(values(facts).plays?.onSync.canChange, true)
    }

    func testWhyPlaysCannotBeImported() {
        func plays(_ change: (inout MusicPageFacts) -> Void) -> Values.Plays? {
            var facts = facts()
            facts.lastImport = .init(date: now, plays: 1, skips: 0)
            change(&facts)
            return values(facts).plays
        }
        let away = plays { $0.device.isConnected = false; $0.takesPlays = false }
        XCTAssertEqual(away?.importPlays.isOn, false)
        XCTAssertEqual(away?.whyNot, "Connect the iPod first.")
        XCTAssertEqual(away?.undo?.isOn, true, "that only changes the library")
        XCTAssertNil(away?.waiting)
        XCTAssertEqual(plays { $0.device.isMatchedByUUID = false }?.importPlays.isOn, false)
        XCTAssertEqual(plays { $0.device.firmwareHoldLine = "Wait." }?.importPlays.isOn, false)
        let old = plays { $0.takesPlays = false }
        XCTAssertEqual(old?.importPlays.isOn, false)
        XCTAssertEqual(old?.whyNot, "PodBox on this iPod has no plays CrateDigger can read. Start PodBox once, or update it.")
        XCTAssertNil(old?.waiting)
        let noLibrary = plays { $0.isLibraryConnected = false }
        XCTAssertEqual(noLibrary?.importPlays.isOn, false)
        XCTAssertEqual(noLibrary?.undo?.isOn, false)
        XCTAssertEqual(noLibrary?.whyNot, "Connect the drive with your library first.")
        let busy = plays { $0.device.job = .writingExtras }
        XCTAssertEqual(busy?.importPlays.isOn, false)
        XCTAssertEqual(busy?.whyNot, "Wait until the job in the bar below is done.")
        XCTAssertEqual(busy?.undo?.isOn, true)
    }

    /// Said on the board it is about, with what to do on the iPod.
    func testThePlayLogThatIsOff() throws {
        var facts = facts()
        XCTAssertNil(values(facts).plays?.logOff)
        facts.device.notes = [PodBoxNote(kind: .playLogOff, text: "Off.", menuPath: "Settings ▸ Logging"),
                              PodBoxNote(kind: .pathTooLong, text: "Long.")]
        let plays = try XCTUnwrap(values(facts).plays)
        XCTAssertEqual(plays.logOff?.text, "The iPod does not note what you play. To turn that on, choose on the iPod:")
        XCTAssertEqual(plays.logOff?.menuPath, "Settings ▸ Logging")
        XCTAssertNil(plays.waiting, "there cannot be any")
        XCTAssertEqual(values(facts).notes.map(\.kind), [.pathTooLong])
        facts.device.work.newPlays = 2
        XCTAssertEqual(values(facts).plays?.waiting, "2 new plays on the iPod.", "from before it was turned off")
    }

    // MARK: Playlists

    func testPlaylists() throws {
        XCTAssertNil(try XCTUnwrap(values(facts()).playlists).write, "the card of the first try has the key")
        var facts = facts(passed: ["M7"])
        facts.madeOnIPod = [DevicePlaylistFile(name: "Road", relativePath: "Playlists/Road.m3u8")]
        var playlists = try XCTUnwrap(values(facts).playlists)
        XCTAssertEqual(playlists.write, DevicePageKey(title: "Write Now", action: .writePlaylists, isOn: true))
        XCTAssertEqual(playlists.made.map(\.name), ["Road"])
        XCTAssertEqual(playlists.made.first?.importIt,
                       DevicePageKey(title: "Import", action: .importPlaylist(facts.madeOnIPod[0]), isOn: true))

        facts.device.takesPlaylists = false
        playlists = try XCTUnwrap(values(facts).playlists)
        XCTAssertEqual(playlists.write?.isOn, false)
        XCTAssertEqual(playlists.whyNot, "Play one song on the iPod, then connect it again. "
                       + "CrateDigger can write playlists after that.")
        XCTAssertFalse(values(facts).tries.contains { $0.id == .playlists }, "not beside a card that says they work")
        var untried = self.facts()
        untried.device.takesPlaylists = false
        XCTAssertEqual(values(untried).playlists?.whyNot, playlists.whyNot)
        XCTAssertNil(values(untried).playlists?.write)

        facts.device.takesPlaylists = true
        facts.device.job = .sync(of: nil, .starting)
        playlists = try XCTUnwrap(values(facts).playlists)
        XCTAssertEqual(playlists.write?.isOn, false)
        XCTAssertNil(playlists.whyNot, "said once, on top of the page")
        XCTAssertEqual(playlists.made.first?.importIt.isOn, false)
        XCTAssertNil(playlists.madeWhyNot)
        facts.device.job = .rip
        XCTAssertEqual(values(facts).playlists?.madeWhyNot, "Wait until the job in the bar below is done.")
        facts.device.job = nil
        XCTAssertNil(values(facts).playlists?.madeWhyNot)

        facts.device.firmwareHoldLine = "Wait."
        facts.isLibraryConnected = false
        XCTAssertEqual(values(facts).playlists?.made.first?.importIt.isOn, false)
        XCTAssertEqual(values(facts).playlists?.write?.isOn, false)
        XCTAssertNil(values(facts).playlists?.whyNot)
    }

    // MARK: The one key that matters most

    func testOnlyOneKeyIsTheMainOne() {
        func main(_ facts: MusicPageFacts) -> DevicePageAction? { values(facts).mainKey }
        var facts = facts()
        XCTAssertEqual(main(facts), .startTry(.playlists))
        facts.tried = [.playlists]
        XCTAssertEqual(main(facts), .passTry(.playlists), "written, so the owner's word is next")
        facts.device.work.newPlays = 3
        XCTAssertEqual(main(facts), .importPlays)
        facts.device.preferences.keptListsAreIncomplete = true
        facts.device.work.comparedRules = facts.device.preferences.keepRules
        XCTAssertEqual(main(facts), .ticksAreRight)
        facts.device.work.isUnread = true
        facts.device.work.isOutOfDate = true
        XCTAssertEqual(main(facts), .rescan)
        facts.device.isMatchedByUUID = false
        XCTAssertEqual(main(facts), .chooseRoot)

        XCTAssertNil(main(self.facts(passed: ["M7", "M15"])), "nothing is waiting")
        XCTAssertNil(main(held()))
        XCTAssertNil(main(self.facts(connected: false, matched: true)))
    }

    func testAComparisonOnItsWaySaysSo() {
        var facts = facts()
        XCTAssertFalse(values(facts).nextSync.isComparing)
        facts.device.work.comparedRules = nil
        XCTAssertTrue(values(facts).nextSync.isComparing)
        facts.device.preferences = PodBoxPreferences()
        XCTAssertFalse(values(facts).nextSync.isComparing, "nothing is ticked")
        XCTAssertFalse(values(self.facts(connected: false, matched: false)).nextSync.isComparing)
    }

    // MARK: Which boards

    func testOnlyPodBoxHasPlaysAndPlaylists() {
        XCTAssertEqual(values(facts()).tries.map(\.id), [.playlists, .removal])
        let card = values(facts(kind: .sdCard))
        XCTAssertNil(card.plays)
        XCTAssertNil(card.playlists)
        XCTAssertEqual(card.tries.map(\.id), [.removal])
        let away = values(facts(connected: false, matched: false))
        XCTAssertNotNil(away.plays, "it may run PodBox")
        XCTAssertEqual(away.tries.map(\.id), [.playlists, .removal])
    }

    /// Those that concern something ticked, or were begun.
    func testATryThatConcernsNothingWaitsToBeAskedFor() {
        func ids(_ facts: MusicPageFacts) -> [[DeviceFirstTry]] { [values(facts).tries, values(facts).otherTries].map { $0.map(\.id) } }
        XCTAssertEqual(ids(facts(lists: [], artists: [])), [[], [.playlists, .removal]])
        XCTAssertEqual(ids(facts(lists: [])), [[.removal], [.playlists]], "artists are not written as playlists")
        XCTAssertEqual(ids(facts(lists: [], artists: [], passed: ["M7"])), [[.playlists], [.removal]])
        var begun = facts(lists: [], artists: [])
        begun.tried = [.playlists]
        XCTAssertEqual(ids(begun), [[.playlists], [.removal]])
        XCTAssertNil(values(facts(lists: [], artists: [])).mainKey)
    }

    /// Nothing that needs the drive is offered while it is away.
    func testWithTheLibraryAwayNoPlaylistIsWritten() {
        var facts = facts()
        facts.isLibraryConnected = false
        XCTAssertEqual(values(facts).tries.first?.first?.isOn, false)
        XCTAssertEqual(values(facts).tries.first?.whyNot, "Connect the drive with your library first.")
        XCTAssertNil(values(facts).mainKey)
        facts.device.preferences.passedChecks = ["M7"]
        XCTAssertEqual(values(facts).playlists?.write?.isOn, false)
    }

    func testTheTriesFollowWhatWasDone() {
        var facts = facts()
        facts.tried = [.removal]
        XCTAssertEqual(values(facts).tries.map(\.passed.isOn), [false, true])
    }

    func testNotesOfThisPageAlsoWhileItIsAway() {
        let log = PodBoxNote(kind: .musicNotScanned, text: "Not scanned."), art = PodBoxNote(kind: .artistArtOff, text: "Off.")
        var facts = facts()
        facts.device.notes = [log, art]
        XCTAssertEqual(values(facts).notes, [log])
        var away = self.facts(connected: false, matched: false)
        away.device.lastSeen.connected = .init(.init(model: nil, firmwareName: "PodBox", firmwareBuildDay: nil, otherFirmwares: [],
                                                     hasRockboxFolder: true, hasFirmwareCopy: false,
                                                     hasUnfinishedFirmware: false, videoLimit: nil, notes: [log, art]),
                                               at: now, volumeUUID: "A")
        XCTAssertEqual(values(away).notes, [log])
    }

    // MARK: Words

    /// Said in alerts and in the window of a Sync, and seen to on this page.
    func testWhatIsSaidElsewhereLeadsHere() throws {
        let texts = [DevicePlaylistPlanner.waitsForM7, DevicePlaylistPlanner.oneFirstFooter, DevicePlaylistPlanner.checkItFooter,
                     DeviceKeepText.message(.ticksIncomplete, deviceName: "IPOD"),
                     try XCTUnwrap(DeviceKeepText.heldBackNote(3, deviceName: "IPOD", isIPod: true)),
                     DeviceKeepText.doesNotFit(short: 1, deviceName: "IPOD", canRemove: true, hasTicks: true),
                     DeviceKeepText.doesNotFit(short: 1, deviceName: "IPOD", canRemove: false, hasTicks: true)]
        for text in texts {
            XCTAssertTrue(text.contains("Music page"), text)
            XCTAssertFalse(text.contains("Preferences"), text)
            XCTAssertNil(text.range(of: #"\bM\d+\b"#, options: .regularExpression), text)
        }
    }

    func testTheWordsArePlain() {
        var all = [facts(), facts(matched: false), held(), syncing(), facts(connected: false, matched: false),
                   facts(kind: .sdCard), facts(kind: .sdCard, connected: false), facts(kind: .sdCard, matched: false)]
        all[0].device.work.stops = [.libraryDisconnected, .notMatchedByVolumeID, .ticksIncomplete, .memoryDamaged,
                                    .memoryFromNewerVersion, .catalogOutOfDate, .sourceNotFound(.artist("Air")),
                                    .sourceEmptied(.list(jazz)), .sourceIncomplete(.list(jazz))]
        all[0].device.work.heldBack = 4
        for facts in all + MusicPageSample.allCases.map(\.facts) {
            let words = PageWords.of(values(facts)) + [Values.lead]
            for text in words {
                XCTAssertFalse(text.contains("Preferences"), text)
                XCTAssertFalse(text.contains("volume ID"), text)
                XCTAssertNil(text.range(of: #"\bM\d+\b"#, options: .regularExpression), text)
                if facts.device.kind == .sdCard, text != Values.lead { XCTAssertFalse(text.contains("iPod"), text) }
            }
        }
    }
}

/// Every text in a page's values, for the rules that hold for all of them.
enum PageWords {
    static func of(_ value: Any) -> [String] {
        if let text = value as? String { return [text] }
        // Data, such as the name of a playlist or an id.
        if value is DevicePageAction || value is DeviceKeepSource || value is PodBoxNote || value is DeviceAlbumIdentity { return [] }
        return Mirror(reflecting: value).children.flatMap { of($0.value) }
    }
}
