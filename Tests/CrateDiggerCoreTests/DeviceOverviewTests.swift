import XCTest
@testable import CrateDiggerCore

/// What the Overview page says is waiting on a device, worst first.
final class DeviceOverviewTests: XCTestCase {
    private typealias Level = DeviceCard.Level
    /// 24 Dec 2026 at noon UTC.
    private let seenAt = Date(timeIntervalSince1970: 1_798_113_600)
    private let dec = ".rockbox-cd-podbox-20261223"

    /// A device whose firmware was looked at and has nothing to say.
    private func facts(connected: Bool = true, matched: Bool = true,
                       kind: ExternalDeviceKind = .rockboxIPod) -> DeviceOverviewFacts {
        var facts = DeviceOverviewFacts(kind: kind, deviceName: "IPOD", isConnected: connected,
                                        isMatchedByUUID: matched)
        firmware(&facts, answer: .upToDate)
        return facts
    }

    private func lastSeen(built day: String? = nil, unfinished: Bool = false, notes: [PodBoxNote] = []) -> DeviceLastSeen {
        var seen = DeviceLastSeen()
        seen.connected = .init(.init(model: nil, firmwareName: "PodBox", firmwareBuildDay: day, otherFirmwares: [],
                                     hasRockboxFolder: true, hasFirmwareCopy: false, hasUnfinishedFirmware: unfinished,
                                     videoLimit: nil, notes: notes),
                               at: seenAt, volumeUUID: "DISK-A")
        return seen
    }

    private func note(_ kind: PodBoxNote.Kind, menuPath: String? = nil) -> PodBoxNote {
        PodBoxNote(kind: kind, text: "About \(kind.rawValue).", menuPath: menuPath)
    }

    private func firmware(_ facts: inout DeviceOverviewFacts, answer: FirmwareUpdateAnswer = .newer,
                          installs: [FirmwareInstall] = [.make()], copies: [FirmwareCopy] = [],
                          situation: FirmwareSituation? = .calm,
                          passed: Set<String> = [FirmwareActions.m16aCheck]) {
        let record = FirmwareCheckRecord(checkedAt: seenAt, installKey: installs.first?.installKey ?? "",
                                         answer: answer, release: FirmwareFixtures.release())
        facts.firmwareRecord = record
        facts.firmwareActions = FirmwareActions.available(
            installs: installs, record: record, previous: [], copies: copies, situation: situation, passed: passed,
            isMatchedByUUID: facts.isMatchedByUUID, isIPod: facts.kind == .rockboxIPod)
    }

    private var cutOff: FirmwareSituation { .decide(.init(hasLive: true, hasNew: true), record: nil) }

    private func cards(_ facts: DeviceOverviewFacts) -> [DeviceCard] { DeviceOverview(facts).cards }

    private func onlyCard(_ facts: DeviceOverviewFacts, file: StaticString = #filePath,
                          line: UInt = #line) throws -> DeviceCard {
        let found = cards(facts)
        XCTAssertEqual(found.count, 1, "\(found.map(\.id))", file: file, line: line)
        return try XCTUnwrap(found.first, file: file, line: line)
    }

    // MARK: One card per level

    func testCutOffFirmwareWork() throws {
        var facts = facts()
        firmware(&facts, situation: cutOff)
        let card = try onlyCard(facts)
        XCTAssertEqual(card.level, .cutOffFirmware)
        XCTAssertEqual(card.key, "See What Is Left to Do…")
        XCTAssertEqual(card.action, .firmware(.finish))
        XCTAssertEqual(card.text, "A firmware change on this iPod stopped before it was finished.")
        XCTAssertTrue(card.needsDevice)
    }

    /// Until its place is chosen nothing can be done about it, so the card
    /// leads there, in the words of the page.
    func testCutOffWorkOnAnIPodKnownByNameLeadsToItsPlace() throws {
        var facts = facts(matched: false)
        firmware(&facts, situation: cutOff)
        let card = try XCTUnwrap(cards(facts).first)
        XCTAssertEqual(card.level, .cutOffFirmware)
        XCTAssertEqual(card.key, "Choose…")
        XCTAssertEqual(card.action, .chooseRoot)
        XCTAssertEqual(card.text, "A firmware change on this iPod stopped before it was finished. "
                       + "Choose where it is first, then CrateDigger shows what is left to do.")
    }

    func testCutOffWorkIsStillSaidWhileUnplugged() throws {
        var facts = facts(connected: false)
        facts.lastSeen = lastSeen(unfinished: true)
        let card = try onlyCard(facts)
        XCTAssertEqual(card.level, .cutOffFirmware)
        XCTAssertNil(card.key)
        XCTAssertTrue(card.needsDevice)
    }

    func testAnIPodKnownByNameOnly() throws {
        let card = try onlyCard(facts(matched: false))
        XCTAssertEqual(card.level, .knownByName)
        XCTAssertEqual(card.key, "Open Setup")
        XCTAssertEqual(card.action, .openPlace)
        XCTAssertFalse(card.needsDevice)
    }

    func testSyncThatCannotRemoveGivesTheFirstReasonAndCountsTheOthers() throws {
        var facts = facts()
        facts.work.stops = [.libraryDisconnected]
        let first = DeviceKeepText.message(.libraryDisconnected, deviceName: "IPOD")
        var card = try onlyCard(facts)
        XCTAssertEqual(card.level, .syncCannotRemove)
        XCTAssertEqual(card.text, first)
        XCTAssertEqual(card.key, "Open Music")
        XCTAssertEqual(card.action, .openPage(.music))

        facts.work.stops = [.libraryDisconnected, .catalogOutOfDate]
        card = try onlyCard(facts)
        XCTAssertEqual(card.text, first + " There is 1 more reason.")
        facts.work.stops = [.libraryDisconnected, .catalogOutOfDate, .ticksIncomplete]
        card = try onlyCard(facts)
        XCTAssertEqual(card.text, first + " There are 2 more reasons.")
    }

    /// With nothing ticked, or with the device's music not read, no sync is
    /// compared, so nothing else gives this reason.
    func testTicksOfAnotherVersionAreSaidWithoutAComparison() throws {
        var facts = facts()
        facts.preferences.keptListsAreIncomplete = true
        let card = try onlyCard(facts)
        XCTAssertEqual(card.level, .syncCannotRemove)
        XCTAssertEqual(card.text, DeviceKeepText.message(.ticksIncomplete, deviceName: "IPOD"))
        XCTAssertEqual(card.action, .openPage(.music))
        XCTAssertEqual(DeviceOverview(facts).line, "1 thing on your iPod needs you.")

        facts.preferences.keptArtists = ["Air"]
        facts.preferences.passedChecks = [DeviceKeepPlanner.m15Check]
        XCTAssertEqual(try onlyCard(facts), card)

        facts.work.stops = [.ticksIncomplete]
        XCTAssertEqual(try onlyCard(facts), card, "said once")
        facts.work.stops = [.libraryDisconnected]
        XCTAssertTrue(try onlyCard(facts).text.hasSuffix(" There is 1 more reason."))
        facts.isConnected = false
        XCTAssertEqual(cards(facts), [])
    }

    func testANoteThatStopsSomething() throws {
        var facts = facts()
        facts.notes = [note(.playLogOff, menuPath: "Settings ▸ Somewhere")]
        let card = try onlyCard(facts)
        XCTAssertEqual(card.level, .featureStopped)
        XCTAssertEqual(card.text, "About playLogOff.")
        XCTAssertEqual(card.menuPath, "Settings ▸ Somewhere")
        XCTAssertEqual(card.key, "Open iPod Settings")
        XCTAssertEqual(card.action, .openSetting("play log"))
        XCTAssertFalse(card.needsDevice)
    }

    func testMacFilesAreClearedFromTheCard() throws {
        var facts = facts()
        facts.notes = [note(.macFiles)]
        let card = try onlyCard(facts)
        XCTAssertEqual(card.key, "Clear Now…")
        XCTAssertEqual(card.action, .cleanUpMacFiles)
        XCTAssertTrue(card.needsDevice)
    }

    func testAFirmwareUpdate() throws {
        var facts = facts()
        firmware(&facts)
        XCTAssertEqual(try onlyCard(facts).text, "It is newer than the one on this iPod. Your settings and plays come along.")
        facts.found = lastSeen(built: "2026-11-13").connected?.value
        let card = try onlyCard(facts)
        XCTAssertEqual(card.level, .firmwareUpdate)
        XCTAssertEqual(card.title, "PodBox of 23 Dec 2026 is out")
        XCTAssertEqual(card.text, "You have the one of 13 Nov 2026. Your settings and plays come along.")
        XCTAssertEqual(card.key, "Update…")
        XCTAssertEqual(card.action, .firmware(.update))
        XCTAssertTrue(card.needsDevice)
    }

    func testAReleaseAlreadyOnTheIPodIsSwitchedTo() throws {
        var facts = facts()
        firmware(&facts, installs: [.make(), .make(dec, "-261223", receipt: .make(package: "aa11"))])
        let card = try onlyCard(facts)
        XCTAssertEqual(card.key, "Switch to 23 Dec 2026…")
        XCTAssertEqual(card.action, .firmware(.switchTo(dec)))
        XCTAssertEqual(card.text, "It is newer than the one on this iPod, and it is on it already.")
    }

    /// Its folder is away because the steps of the try say so.
    private func inFirmwareTry(isIPod: Bool = true) -> DeviceOverviewFacts {
        var facts = facts(kind: isIPod ? .rockboxIPod : .sdCard)
        let install = FirmwareInstall.make(".rockbox-away")
        let situation = FirmwareSituation.decide(.init(parked: [install.folderName]), record: nil)
        facts.firmwareActions = .available(
            installs: [install], record: nil, previous: [], copies: [], situation: situation, passed: [],
            isMatchedByUUID: true, isIPod: isIPod)
        facts.found = .init(installs: [install], firmware: nil, hasFirmwareCopy: false, situation: situation, notes: [])
        return facts
    }

    /// The iPod has no firmware to start until the steps are done.
    func testInTheMiddleOfTheFirmwareTryTheCardLeadsToItsSteps() throws {
        let facts = inFirmwareTry()
        let card = try onlyCard(facts)
        XCTAssertEqual(card.level, .cutOffFirmware)
        XCTAssertEqual(card.title, "Its firmware folder is away")
        XCTAssertEqual(card.key, "Show the Steps")
        XCTAssertEqual(card.action, .showFirmwareTry)
        XCTAssertTrue(card.needsDevice)
        XCTAssertEqual(DeviceOverview(facts).waitingPages, [.overview, .firmware])
        XCTAssertFalse(DeviceOverview(facts).line.contains("Nothing is waiting"))
    }

    /// It runs PodBox as before, once the folder is back.
    func testInTheMiddleOfTheFirmwareTryItStillRunsPodBox() {
        let glance = DeviceGlance(inFirmwareTry())
        XCTAssertEqual(glance.rows.first { $0.id == .firmware }?.value, "PodBox, 13 Nov 2026")
        XCTAssertNotEqual(glance.model, "Rockbox iPod")
        XCTAssertNil(glance.videoLimit)
    }

    /// There are no steps for it.
    func testAnotherPlayerIsNeverShownTheStepsOfTheFirmwareTry() throws {
        let away = try onlyCard(inFirmwareTry(isIPod: false))
        XCTAssertEqual(away.action, .openPage(.firmware))
        XCTAssertTrue(away.text.contains(".rockbox-away"), away.text)

        var update = facts(kind: .sdCard)
        firmware(&update, passed: [])
        let card = try onlyCard(update)
        XCTAssertNil(card.action)
        XCTAssertTrue(card.text.hasSuffix("CrateDigger does not change the firmware on this device."), card.text)
    }

    func testBeforeTheFirmwareTryTheKeyShowsHow() throws {
        var facts = facts()
        firmware(&facts, passed: [])
        let card = try onlyCard(facts)
        XCTAssertEqual(card.key, "Show Me How")
        XCTAssertEqual(card.action, .showFirmwareTry)
        XCTAssertTrue(card.text.hasSuffix(try XCTUnwrap(facts.firmwareActions?.caption)), card.text)
    }

    func testAnUpdateOnAnIPodKnownByNameLeadsToItsPlace() throws {
        var facts = facts(matched: false)
        firmware(&facts)
        let card = try XCTUnwrap(cards(facts).first { $0.level == .firmwareUpdate })
        XCTAssertEqual(card.key, "Choose…")
        XCTAssertEqual(card.action, .chooseRoot)
        XCTAssertEqual(card.text, "It is newer than the one on this iPod. Choose where the iPod is first.")
    }

    /// "Mounted root" and "Device" are words of the old tab.
    func testNoCardSpeaksOfAPlaceThatIsNotOnThePages() {
        for situation in [FirmwareSituation.calm, cutOff] {
            var facts = everything(matched: false)
            firmware(&facts, situation: situation)
            for card in cards(facts) {
                XCTAssertFalse(card.text.contains("mounted root") || card.text.contains("under Device"), card.text)
            }
        }
    }

    func testAnIncompleteBuildIsNamedSo() throws {
        var facts = facts()
        firmware(&facts, answer: .incomplete)
        XCTAssertEqual(try onlyCard(facts).title, "Some sound files do not match")
    }

    func testNoCardForAFirmwareThatIsUpToDate() {
        var facts = facts()
        firmware(&facts, answer: .upToDate)
        XCTAssertEqual(cards(facts), [])
    }

    func testPlaysWaiting() throws {
        var facts = facts()
        facts.work.newPlays = 1
        var card = try onlyCard(facts)
        XCTAssertEqual(card.level, .playsWaiting)
        XCTAssertEqual(card.title, "1 new play on the iPod")
        XCTAssertEqual(card.text, "Import it to count what you heard in your library.")
        XCTAssertEqual(card.key, "Import…")
        XCTAssertEqual(card.action, .importPlays)
        XCTAssertTrue(card.needsDevice)
        facts.work.newPlays = 38
        card = try onlyCard(facts)
        XCTAssertEqual(card.title, "38 new plays on the iPod")
        XCTAssertEqual(card.text, "Import them to count what you heard in your library.")
    }

    func testAFirstTryOnlyForWhatIsSwitchedOn() {
        var facts = facts()
        facts.takesPlaylists = true
        facts.takesArtistPictures = true
        XCTAssertEqual(cards(facts), [])

        facts.preferences.artistPictures = .artworkFolder
        facts.preferences.keptPlaylists = [KeptPlaylist(kind: .playlist, name: "Road")]
        let all = cards(facts)
        XCTAssertEqual(all.map(\.id), ["firstTry.M5", "firstTry.M7", "firstTry.M15"])
        XCTAssertEqual(all.map(\.action), [.openPage(.artwork), .openPage(.music), .openPage(.music)])
        XCTAssertEqual(Set(all.map(\.key)), ["Show Me How"])
        XCTAssertEqual(all.map(\.title), ["Try one picture first", "Try one playlist first", "Try removing one album first"],
                       "as the cards they lead to")
        XCTAssertEqual(Set(all.map(\.level)), [.firstTry])

        facts.preferences.passedChecks = [ArtistPictureSession.m5Check, DevicePlaylistPlanner.m7Check,
                                          DeviceKeepPlanner.m15Check]
        XCTAssertEqual(cards(facts), [])
    }

    /// The Overview and the Music page offer the same ones, also while it is away.
    func testAwayTheTriesAreThoseOfTheMusicPage() {
        for isConnected in [true, false] {
            var facts = facts(connected: isConnected)
            facts.takesPlaylists = isConnected
            facts.takesArtistPictures = isConnected
            facts.preferences.keptPlaylists = [KeptPlaylist(kind: .playlist, name: "Road")]
            let music = MusicPageValues(MusicPageFacts(device: facts)).tries
            XCTAssertEqual(music.map(\.id), [.playlists, .removal])
            XCTAssertEqual(cards(facts).filter { $0.level == .firstTry }.map(\.title), music.map(\.title))
        }
    }

    func testNoPlaylistTryOnADeviceThatTakesNone() {
        var facts = facts(kind: .sdCard)
        facts.preferences.keptPlaylists = [KeptPlaylist(kind: .playlist, name: "Road")]
        XCTAssertEqual(cards(facts).map(\.id), ["firstTry.M15"])
    }

    /// The setting stays when PodBox gives way to another firmware.
    func testNoPictureTryOnADeviceThatTakesNone() {
        var facts = facts()
        facts.preferences.artistPictures = .artworkFolder
        XCTAssertEqual(cards(facts), [])
    }

    func testAStepLeftOnTheIPodHasNoKey() throws {
        var facts = facts()
        facts.nextStep = "Settings ▸ Library ▸ Maintenance ▸ Update Art Cache"
        let card = try onlyCard(facts)
        XCTAssertEqual(card.level, .stepOnIPod)
        XCTAssertEqual(card.title, "Let the iPod redraw its covers")
        XCTAssertEqual(card.text, "CrateDigger sent it new pictures. This goes away by itself once it is done. On the iPod, choose:")
        XCTAssertEqual(card.menuPath, facts.nextStep)
        XCTAssertNil(card.key)
        XCTAssertNil(card.action)
    }

    // MARK: Order and the line on top

    private func everything(matched: Bool) -> DeviceOverviewFacts {
        var facts = facts(matched: matched)
        facts.nextStep = "Settings ▸ Library ▸ Maintenance ▸ Update Art Cache"
        facts.preferences.artistPictures = .artworkFolder
        facts.takesArtistPictures = true
        facts.work.newPlays = 3
        facts.notes = [note(.musicNotScanned), note(.pathTooLong), note(.playLogOff)]
        facts.work.stops = [.libraryDisconnected]
        return facts
    }

    func testWorstFirst() {
        var facts = everything(matched: false)
        firmware(&facts)
        XCTAssertEqual(cards(facts).map(\.level),
                       [.knownByName, .syncCannotRemove, .featureStopped, .featureStopped, .firmwareUpdate,
                        .playsWaiting, .firstTry, .stepOnIPod])
        XCTAssertEqual(cards(facts).filter { $0.level == .featureStopped }.map(\.id),
                       ["note.musicNotScanned", "note.playLogOff"])

        facts = everything(matched: true)
        firmware(&facts, situation: cutOff)
        XCTAssertEqual(cards(facts).map(\.level),
                       [.cutOffFirmware, .syncCannotRemove, .featureStopped, .featureStopped, .playsWaiting,
                        .firstTry, .stepOnIPod])
        XCTAssertEqual(Set(cards(facts).map(\.id)).count, cards(facts).count)
        XCTAssertEqual(cards(facts).map(\.level), cards(facts).map(\.level).sorted())
    }

    // MARK: The lamps on the keys

    func testEachCardLightsItsPageAndTheOverview() throws {
        XCTAssertEqual(DeviceOverview(facts()).waitingPages, [])

        func pages(_ change: (inout DeviceOverviewFacts) -> Void) -> Set<DevicePage> {
            var facts = facts()
            change(&facts)
            return DeviceOverview(facts).waitingPages
        }
        XCTAssertEqual(pages { firmware(&$0, situation: cutOff) }, [.overview, .firmware])
        XCTAssertEqual(pages { firmware(&$0) }, [.overview, .firmware])
        XCTAssertEqual(pages { firmware(&$0, passed: []) }, [.overview, .firmware])
        XCTAssertEqual(DeviceOverview(facts(matched: false)).waitingPages, [.overview, .setup])
        XCTAssertEqual(pages { $0.work.stops = [.libraryDisconnected] }, [.overview, .music])
        XCTAssertEqual(pages { $0.notes = [note(.macFiles)] }, [.overview, .setup])
        XCTAssertEqual(pages { $0.notes = [note(.playLogOff)] }, [.overview, .settings])
        XCTAssertEqual(pages { $0.work.newPlays = 2 }, [.overview, .music])
        XCTAssertEqual(pages { $0.nextStep = PodBoxNextSteps.artCacheMenuPath }, [.overview, .artwork])
        XCTAssertEqual(pages {
            $0.takesArtistPictures = true
            $0.preferences.artistPictures = .artworkFolder
        }, [.overview, .artwork])
    }

    /// A card with no key still says which page it is about.
    func testAnUpdateOnAnIPodKnownByNameStillLightsFirmware() {
        var facts = facts(matched: false)
        firmware(&facts)
        XCTAssertEqual(DeviceOverview(facts).waitingPages, [.overview, .setup, .firmware])
    }

    func testNothingWaiting() {
        XCTAssertEqual(DeviceOverview(facts()).line, "Your iPod is fine. Nothing is waiting.")
    }

    /// The bar under the page says what is queued or runs.
    func testSomethingQueuedOrRunningIsNotCalledNothing() {
        let queue = DeviceSyncQueueSummary(stagedCount: 0, copyCount: 1, stagedBytes: 0, transferBytes: 1, missingSourceCount: 0)
        for change: (inout DeviceOverviewFacts) -> Void in [
            { $0.waitingSend = 12 }, { $0.queue = queue }, { $0.job = .sync(of: nil, .starting) },
        ] {
            var facts = facts()
            change(&facts)
            XCTAssertEqual(DeviceOverview(facts).line, "Your iPod is fine.")
        }
    }

    func testWhatNeedsTheOwnerIsNeverCalledFine() {
        var cut = facts()
        firmware(&cut, answer: .upToDate, situation: cutOff)
        var stopped = facts()
        stopped.work.stops = [.libraryDisconnected]
        var noted = facts()
        noted.notes = [note(.playLogOff)]
        for facts in [cut, facts(matched: false), stopped, noted] {
            XCTAssertEqual(DeviceOverview(facts).line, "1 thing on your iPod needs you.")
        }
        noted.work.stops = [.libraryDisconnected]
        noted.work.newPlays = 2
        XCTAssertEqual(DeviceOverview(noted).line, "2 things on your iPod need you. 1 other thing can wait.")
        noted.nextStep = PodBoxNextSteps.artCacheMenuPath
        XCTAssertEqual(DeviceOverview(noted).line, "2 things on your iPod need you. 2 other things can wait.")
    }

    func testWhatCanWaitLeavesTheIPodFine() {
        var facts = facts()
        facts.work.newPlays = 2
        XCTAssertEqual(DeviceOverview(facts).line, "Your iPod is fine. 1 thing is waiting.")
        firmware(&facts)
        XCTAssertEqual(DeviceOverview(facts).line, "Your iPod is fine. 2 things are waiting.")
    }

    // MARK: A firmware that was not seen

    func testBeforeTheFirmwareWasLookedAtNothingIsCalledFine() {
        var facts = facts()
        facts.firmwareActions = nil
        XCTAssertEqual(DeviceOverview(facts).line, "CrateDigger is still looking at your iPod.")
        facts.work.newPlays = 2
        XCTAssertEqual(DeviceOverview(facts).line, "CrateDigger is still looking at your iPod. 1 thing is waiting.")
        facts.kind = .sdCard
        facts.work.newPlays = 0
        XCTAssertEqual(DeviceOverview(facts).line, "CrateDigger is still looking at your device.")
    }

    func testAFirmwareThatCouldNotBeLookedAtIsSaid() {
        var facts = facts()
        firmware(&facts, situation: nil)
        XCTAssertEqual(DeviceOverview(facts).line, "CrateDigger could not look at the firmware folders on this iPod. "
                       + "Disconnect it and connect it again.")
        XCTAssertEqual(cards(facts), [])
        facts.work.newPlays = 2
        XCTAssertTrue(DeviceOverview(facts).line.hasSuffix(" connect it again. 1 thing is waiting."))
    }

    /// What was seen the last time counts until it was looked at again.
    func testCutOffWorkStaysUntilTheIPodWasLookedAtAgain() throws {
        var facts = facts()
        facts.lastSeen = lastSeen(unfinished: true)
        XCTAssertEqual(cards(facts), [], "it was looked at, and the work is done")

        facts.firmwareActions = nil
        var card = try onlyCard(facts)
        XCTAssertEqual(card.level, .cutOffFirmware)
        XCTAssertNil(card.key)
        XCTAssertEqual(card.text, "The firmware on this iPod was not finished when it was last seen. "
                       + "CrateDigger is still looking at it.")
        XCTAssertEqual(DeviceOverview(facts).line, "1 thing on your iPod needs you.")

        firmware(&facts, situation: nil)
        card = try onlyCard(facts)
        XCTAssertEqual(card.level, .cutOffFirmware)
        XCTAssertNil(card.key)
        XCTAssertEqual(card.text, "The firmware on this iPod was not finished when it was last seen. "
                       + (try XCTUnwrap(facts.firmwareActions?.caption)))
    }

    func testAnIPodWithoutAFirmwareIsNotCalledFine() {
        var facts = facts()
        firmware(&facts, installs: [], copies: [.make()], situation: .empty)
        XCTAssertEqual(DeviceOverview(facts).line, "This iPod has no Rockbox or PodBox in place. Nothing is waiting.")
        facts.work.newPlays = 1
        XCTAssertEqual(DeviceOverview(facts).line, "This iPod has no Rockbox or PodBox in place. 1 thing is waiting.")
        // Any other device needs none.
        facts = self.facts(kind: .sdCard)
        firmware(&facts, installs: [], situation: .empty)
        XCTAssertEqual(DeviceOverview(facts).line, "Your device is fine. Nothing is waiting.")
    }

    func testAnIPodHeldByFirmwareWorkShowsItsLine() {
        var facts = facts()
        facts.firmwareHoldLine = "Keep it plugged in"
        XCTAssertEqual(DeviceOverview(facts).line, "Keep it plugged in")
    }

    // MARK: Unplugged, and not an iPod

    func testUnpluggedLeavesOutWhatNeedsTheIPodAsItIsNow() {
        var facts = everything(matched: false)
        facts.isConnected = false
        facts.nextStep = nil
        facts.preferences = PodBoxPreferences()
        firmware(&facts)
        facts.notes = [note(.musicNotScanned)]
        facts.lastSeen = lastSeen(notes: [note(.playLogOff), note(.pathTooLong)])
        XCTAssertEqual(cards(facts).map(\.id), ["note.playLogOff"])
        XCTAssertEqual(DeviceOverview(facts).line, "Your iPod is not connected. Last seen 24 Dec.")
    }

    func testNeverSeen() {
        let overview = DeviceOverview(facts(connected: false))
        XCTAssertEqual(overview.line, "Your iPod is not connected. Connect it to see this.")
        XCTAssertEqual(overview.cards, [])
    }

    /// Added by hand it can never connect by itself.
    func testADeviceWithoutAPlaceIsGivenOne() throws {
        var facts = facts(connected: false)
        facts.hasPlace = false
        XCTAssertEqual(DeviceOverview(facts).line, "CrateDigger does not know which disk your iPod is yet.")
        let card = try onlyCard(facts)
        XCTAssertEqual(card.level, .knownByName)
        XCTAssertEqual(card.title, "Choose where it is")
        XCTAssertEqual(card.text, "Connect the iPod to this Mac, then choose its disk.")
        XCTAssertEqual(card.action, .openPlace)
        XCTAssertFalse(card.needsDevice)
        facts.isConnected = true
        XCTAssertEqual(cards(facts), [], "its name was enough, and its ID is known")
    }

    func testWhatIsNotAnIPodIsADevice() {
        XCTAssertEqual(DeviceOverview(facts(kind: .sdCard)).line, "Your device is fine. Nothing is waiting.")
        XCTAssertEqual(DeviceOverview(facts(connected: false, kind: .sdCard)).line,
                       "Your device is not connected. Connect it to see this.")
        var facts = facts(matched: false, kind: .directFilePlayer)
        facts.takesPlaylists = true
        facts.takesArtistPictures = true
        facts.work.newPlays = 1
        facts.nextStep = "Settings"
        facts.preferences.artistPictures = .artworkFolder
        facts.preferences.keptArtists = ["Air"]
        facts.preferences.keptPlaylists = [KeptPlaylist(kind: .playlist, name: "Road")]
        facts.notes = [note(.musicNotScanned), note(.playLogOff), note(.artistArtOff), note(.macFiles)]
        let overview = DeviceOverview(facts)
        XCTAssertEqual(overview.line, "5 things on your device need you. 5 other things can wait.")
        assertNoIPod(facts)
    }

    /// PodBox also runs on players that are not iPods.
    func testTheFirmwareOfWhatIsNotAnIPodIsADevices() {
        for matched in [true, false] {
            var facts = facts(matched: matched, kind: .directFilePlayer)
            firmware(&facts, passed: [])
            XCTAssertTrue(cards(facts).contains { $0.level == .firmwareUpdate })
            assertNoIPod(facts)
            firmware(&facts, situation: cutOff)
            XCTAssertTrue(cards(facts).contains { $0.level == .cutOffFirmware })
            assertNoIPod(facts)
            firmware(&facts, situation: nil)
            assertNoIPod(facts)
            facts.lastSeen = lastSeen(unfinished: true)
            assertNoIPod(facts)
        }
    }

    private func assertNoIPod(_ facts: DeviceOverviewFacts, line: UInt = #line) {
        let overview = DeviceOverview(facts)
        for text in [overview.line] + overview.cards.flatMap({ [$0.title, $0.text] }) {
            XCTAssertFalse(text.contains("iPod"), text, line: line)
        }
    }

    // MARK: Where the notes go

    func testWhereEachNoteGoes() {
        typealias Row = (plain: Bool, switchedOn: Bool, pages: [DevicePage])
        let rows: [PodBoxNote.Kind: Row] = [
            .macFiles: (true, true, [.setup]),
            .musicNotScanned: (true, true, [.settings, .music]),
            .playLogOff: (true, true, [.settings, .music]),
            .notBooted: (true, true, [.firmware]),
            .newerLayout: (true, true, [.firmware]),
            .artistArtOff: (false, true, [.artwork]),
            .embeddedArtOnly: (false, true, [.artwork]),
            .unnameableArtists: (false, false, [.artwork]),
            .symbolNamesNeedUpdate: (false, false, [.artwork]),
            .pathTooLong: (false, false, [.music]),
            .compilationWithoutAlbumArtist: (false, false, [.music]),
        ]
        XCTAssertEqual(Set(rows.keys), Set(PodBoxNote.Kind.allCases))
        var pictures = PodBoxPreferences()
        pictures.artistPictures = .artistFolders
        for (kind, row) in rows {
            XCTAssertEqual(DeviceNotePlaces.isCard(kind, preferences: PodBoxPreferences(), writesCoverJPG: false),
                           row.plain, "\(kind)")
            XCTAssertEqual(DeviceNotePlaces.isCard(kind, preferences: pictures, writesCoverJPG: true),
                           row.switchedOn, "\(kind)")
            XCTAssertEqual(DeviceNotePlaces.pages(kind), row.pages, "\(kind)")
        }
        // Each of the two switches counts only for its own note.
        XCTAssertFalse(DeviceNotePlaces.isCard(.artistArtOff, preferences: PodBoxPreferences(), writesCoverJPG: true))
        XCTAssertFalse(DeviceNotePlaces.isCard(.embeddedArtOnly, preferences: pictures, writesCoverJPG: false))
    }

    func testKnownOnlyByNameIsSaidOnce() {
        var facts = facts(matched: false)
        facts.work.stops = [.notMatchedByVolumeID]
        XCTAssertEqual(DeviceOverview(facts).cards.map(\.level), [.knownByName])
        facts.work.stops = [.notMatchedByVolumeID, .libraryDisconnected]
        XCTAssertEqual(DeviceOverview(facts).cards.map(\.level), [.knownByName, .syncCannotRemove])
    }
}

#if DEBUG
/// The made-up states have to show what they are for.
final class DeviceOverviewSampleTests: XCTestCase {
    func testEverythingHasACardOfEachLevel() {
        XCTAssertEqual(DeviceOverviewSample.everything.overview.cards.map(\.level),
                       [.cutOffFirmware, .knownByName, .syncCannotRemove, .featureStopped, .firmwareUpdate,
                        .playsWaiting, .firstTry, .stepOnIPod])
    }

    func testTheOthers() {
        func line(_ sample: DeviceOverviewSample) -> String { sample.overview.line }
        XCTAssertEqual(line(.fine), "Your iPod is fine. Nothing is waiting.")
        XCTAssertEqual(line(.neverSeen), "Your iPod is not connected. Connect it to see this.")
        XCTAssertTrue(line(.unplugged).hasPrefix("Your iPod is not connected. Last seen "))
        XCTAssertEqual(line(.notAnIPod), "Your device is fine. Nothing is waiting.")
        XCTAssertEqual(line(.held), "Keep it plugged in")
    }
}
#endif
