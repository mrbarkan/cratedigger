import XCTest
@testable import CrateDiggerCore

/// What the Overview says beside the picture, and of the next Sync.
final class DeviceGlanceTests: XCTestCase {
    /// 24 and 20 Dec 2026 at noon UTC.
    private let seenAt = Date(timeIntervalSince1970: 1_798_113_600)
    private var before: Date { seenAt.addingTimeInterval(-4 * 86_400) }

    private func connection(firmware: String? = "PodBox", day: String? = "2026-11-13",
                            videoLimit: String? = nil) -> DeviceLastSeen.Connection {
        .init(model: "iPod Video", firmwareName: firmware, firmwareBuildDay: day, otherFirmwares: [],
              hasRockboxFolder: true, hasFirmwareCopy: false, hasUnfinishedFirmware: false, videoLimit: videoLimit, notes: [])
    }

    private func facts(connected: Bool = true, kind: ExternalDeviceKind = .rockboxIPod) -> DeviceOverviewFacts {
        DeviceOverviewFacts(kind: kind, deviceName: "IPOD", isConnected: connected, isMatchedByUUID: true)
    }

    private func value(_ id: DeviceGlance.Row.ID, _ facts: DeviceOverviewFacts, on day: Date? = nil) -> String? {
        DeviceGlance(facts, now: day ?? seenAt).rows.first { $0.id == id }?.value
    }

    private func asOf(_ id: DeviceGlance.Row.ID, _ facts: DeviceOverviewFacts, on day: Date? = nil) -> String? {
        DeviceGlance(facts, now: day ?? seenAt).rows.first { $0.id == id }?.asOf
    }

    // MARK: Connected

    func testAConnectedIPodShowsWhatIsOnItNow() {
        var facts = facts()
        facts.found = connection()
        facts.songs = 3_862
        facts.preferences.keptArtists = ["A", "B"]
        facts.lastSeen.space = .init(DeviceSpaceUse(files: [], videoBytes: 10, videos: 14, capacity: 100, free: 40),
                                     at: seenAt, volumeUUID: "A")
        let glance = DeviceGlance(facts)
        XCTAssertEqual(glance.model, "iPod Video")
        XCTAssertEqual(glance.status, "Connected")
        XCTAssertNil(glance.note)
        XCTAssertEqual(glance.rows.map(\.id), [.firmware, .songs, .videos, .lists])
        XCTAssertEqual(value(.firmware, facts), "PodBox, 13 Nov 2026")
        XCTAssertEqual(value(.songs, facts), 3_862.formatted())
        XCTAssertEqual(value(.videos, facts), "14")
        XCTAssertNil(asOf(.videos, facts), "counted today")
        // Apart from the value, or it reads like a second number.
        XCTAssertEqual(value(.videos, facts, on: seenAt.addingTimeInterval(86_400)), "14")
        XCTAssertEqual(asOf(.videos, facts, on: seenAt.addingTimeInterval(86_400)), "as of 24 Dec")
        XCTAssertEqual(value(.lists, facts), "2")
        facts.measuredSpace = DeviceSpaceUse(files: [], videoBytes: 10, videos: 15, capacity: 100, free: 40)
        XCTAssertEqual(value(.videos, facts), "15", "what was measured now comes before the note")
    }

    func testAConnectedDeviceSaysWhatWasNotReadYet() {
        XCTAssertEqual(value(.firmware, facts()), "Not looked at yet")
        XCTAssertEqual(value(.songs, facts()), "Not read yet")
        XCTAssertEqual(value(.videos, facts()), "Not counted yet")
        XCTAssertEqual(value(.lists, facts()), "0")
    }

    /// What was noted earlier stands in, and says from when it is.
    func testAConnectedDeviceShowsANoteWithItsDate() {
        var facts = facts()
        facts.lastSeen.music = .init(.init(songs: 12, lists: 1), at: before, volumeUUID: "A")
        XCTAssertEqual(value(.songs, facts), "12")
        XCTAssertEqual(asOf(.songs, facts), "as of 20 Dec")
    }

    func testABuildWithNoDayIsNamedByItsVersion() {
        var facts = facts()
        facts.found = connection(firmware: "RockPod 3.0.1", day: nil)
        XCTAssertEqual(value(.firmware, facts), "RockPod 3.0.1")
        facts.found = connection(firmware: nil, day: nil)
        XCTAssertEqual(value(.firmware, facts), "None")
    }

    /// Videos are offered where a Rockbox can be; a card has no firmware row.
    func testACardHasNoFirmwareAndSendsNoVideos() {
        let glance = DeviceGlance(facts(kind: .sdCard))
        XCTAssertEqual(glance.rows.map(\.id), [.songs, .lists])
        XCTAssertFalse(glance.sendsVideos)
        XCTAssertEqual(glance.model, "SD Card Player")
        var player = facts(kind: .directFilePlayer)
        player.found = connection()
        XCTAssertTrue(DeviceGlance(player).sendsVideos)
    }

    func testWhyVideosCannotPlay() {
        var facts = facts()
        facts.found = connection(videoLimit: "Too old for videos.")
        XCTAssertEqual(DeviceGlance(facts).videoLimit, "Too old for videos.")
        facts.isConnected = false
        XCTAssertNil(DeviceGlance(facts).videoLimit)
        facts.lastSeen.connected = .init(connection(videoLimit: "Noted."), at: seenAt, volumeUUID: "A")
        XCTAssertEqual(DeviceGlance(facts).videoLimit, "Noted.")
    }

    // MARK: Not connected

    func testAnUnpluggedIPodShowsItsNotes() {
        var facts = facts(connected: false)
        facts.lastSeen.connected = .init(connection(), at: seenAt, volumeUUID: "A")
        facts.lastSeen.music = .init(.init(songs: 12, lists: 3), at: before, volumeUUID: "A")
        facts.lastSeen.space = .init(DeviceSpaceUse(files: [], videoBytes: 10, videos: 14, capacity: 100, free: 40),
                                     at: seenAt, volumeUUID: "A")
        let glance = DeviceGlance(facts)
        XCTAssertEqual(glance.status, "Last seen 24 Dec")
        XCTAssertEqual(glance.model, "iPod Video")
        XCTAssertEqual(glance.note, "Keys that need the iPod are off until you connect it.")
        // A date only where it is not the day it was last seen.
        XCTAssertEqual(glance.rows.map(\.value), ["PodBox, 13 Nov 2026", "12", "14", "3"])
        XCTAssertEqual(glance.rows.map(\.asOf), [nil, "as of 20 Dec", nil, "as of 20 Dec"])
    }

    func testAHeldIPodSaysWhyTheKeysAreOff() {
        var facts = facts()
        facts.firmwareHoldLine = "Keep it plugged in"
        XCTAssertEqual(DeviceGlance(facts).note, "Its firmware is being worked on. The keys here are off until that is done.")
    }

    func testNeverSeenHasNoRows() {
        let glance = DeviceGlance(facts(connected: false))
        XCTAssertEqual(glance.status, "Not connected")
        XCTAssertEqual(glance.rows, [])
        XCTAssertEqual(glance.model, "Rockbox iPod")
    }

    // MARK: Next Sync

    private func work(_ change: (inout DeviceSyncWork) -> Void = { _ in }) -> DeviceOverviewFacts {
        var facts = facts()
        facts.preferences.keptArtists = ["A"]
        facts.work.comparedRules = facts.preferences.keepRules
        change(&facts.work)
        return facts
    }

    func testWhatTheNextSyncAddsAndRemoves() throws {
        var facts = work {
            $0.toAdd = 46
            $0.toRemove = 1
            $0.queued = 2
            $0.bytesToAdd = 400_000_000
        }
        facts.queue = DeviceSyncQueueSummary(stagedCount: 0, copyCount: 2, stagedBytes: 0, transferBytes: 12_000_000,
                                             missingSourceCount: 0)
        let next = try XCTUnwrap(DeviceNextSync(facts))
        XCTAssertNil(next.line)
        XCTAssertEqual(next.figures.map(\.amount), ["+46", "+2", "\u{2212}1", DeviceSyncQueueSummary.byteLabel(412_000_000)])
        XCTAssertEqual(next.figures.map(\.text), ["songs to add", "songs you sent", "song it offers to remove", "to copy"])
    }

    func testWhyThereIsNoTellingYet() {
        func line(_ facts: DeviceOverviewFacts) -> String? { DeviceNextSync(facts)?.line }
        XCTAssertEqual(line(facts()), "Nothing is ticked for this iPod, so Sync adds and removes no songs.")
        XCTAssertEqual(line(work()), "Every song you ticked is on it. Sync has no songs to add or remove.")
        XCTAssertEqual(line(work { $0.comparedRules = nil }), "CrateDigger has not compared this iPod with your ticks yet.")
        XCTAssertEqual(line(work { $0.isUnread = true }),
                       "CrateDigger has not read what is on this iPod yet. Sync reads it first.")
        // With a reason nothing is removed, everything is not said to be fine.
        XCTAssertEqual(line(work { $0.stops = [.libraryDisconnected] }), "Sync has no songs to add.")
        XCTAssertEqual(line(work { $0.isUnread = true; $0.isLeftToSync = true }),
                       "CrateDigger leaves this iPod alone until you press Sync, which compares it with your ticks first.")
        XCTAssertEqual(line(work { $0.unsent.missingOnMac = 1 }),
                       "Sync has no songs to add or remove. 1 ticked song cannot be sent. The Music page says why.")
        XCTAssertEqual(line(work { $0.unsent.missingOnMac = 2; $0.toAdd = 1 }),
                       "2 ticked songs cannot be sent. The Music page says why.", "beside what can")
    }

    /// What was sent by hand goes whatever the ticks do.
    func testTheQueueIsShownBesideTheLine() throws {
        let next = try XCTUnwrap(DeviceNextSync(work { $0.comparedRules = nil; $0.queued = 1 }))
        XCTAssertEqual(next.figures.map(\.amount), ["+1"])
        XCTAssertNotNil(next.line)
    }

    /// Old numbers are not those of the ticks as they are now.
    func testNumbersOfOtherTicksAreNotShown() throws {
        var facts = work { $0.toAdd = 46 }
        facts.preferences.keptArtists = ["A", "B"]
        XCTAssertEqual(try XCTUnwrap(DeviceNextSync(facts)).figures, [])
    }

    func testNothingIsGuessedWhileItIsAwayOrHeld() {
        var away = work { $0.toAdd = 1 }
        away.isConnected = false
        XCTAssertNil(DeviceNextSync(away))
        // The bar counts what it does; what was planned before is no longer next.
        var syncing = work { $0.toAdd = 1 }
        syncing.job = .sync(of: nil, .starting)
        XCTAssertNil(DeviceNextSync(syncing))
        syncing.job = .sync(of: "Nano", .starting)
        XCTAssertNotNil(DeviceNextSync(syncing))
        var held = work { $0.toAdd = 1 }
        held.firmwareHoldLine = "Keep it plugged in"
        XCTAssertNil(DeviceNextSync(held))
    }

    // MARK: What is noted

    private func install(_ folder: String = ".rockbox", version: String = "-261113",
                         target: String = "ipodvideo") -> FirmwareInstall {
        FirmwareInstall(folderName: folder, firmware: DeviceFirmware(
            flavour: .podBox, layout: 5, build: RockboxBuildInfo(target: target, version: version)), receipt: nil)
    }

    func testWhatAConnectionIsNotedAs() {
        let found = DeviceLastSeen.Connection(
            installs: [install(), install(".rockbox-old", version: "-261001")], firmware: nil,
            hasFirmwareCopy: true, situation: .calm, notes: [])
        XCTAssertEqual(found.model, "iPod Video")
        XCTAssertEqual(found.firmwareName, "PodBox")
        XCTAssertEqual(found.firmwareBuildDay, "2026-11-13")
        XCTAssertEqual(found.otherFirmwares, ["PodBox of 1 Oct 2026"])
        XCTAssertTrue(found.hasRockboxFolder)
        XCTAssertTrue(found.hasFirmwareCopy)
        XCTAssertFalse(found.hasUnfinishedFirmware)
        XCTAssertEqual(found.videoLimit, install().firmware.videoNotice)
        let version = DeviceLastSeen.Connection(installs: [install(version: "v4.0")], firmware: nil, hasFirmwareCopy: false,
                                                situation: .decide(.init(hasLive: true, hasNew: true), record: nil), notes: [])
        XCTAssertEqual(version.firmwareName, "PodBox v4.0")
        XCTAssertTrue(version.hasUnfinishedFirmware)
        let nothing = DeviceLastSeen.Connection(installs: [], firmware: nil, hasFirmwareCopy: false, situation: .calm, notes: [])
        XCTAssertNil(nothing.firmwareName)
        XCTAssertFalse(nothing.hasRockboxFolder)
        XCTAssertEqual(nothing.videoLimit, DeviceFirmware.videoNotice(for: nil))
    }

    /// Preferences names the same firmware (`FirmwareText.probeLine`).
    func testAFirmwareThatCannotStartIsNamedAndCalledDamaged() {
        let firmware = install().firmware
        let damaged = FirmwareSituation.decide(.init(hasDamagedLive: true), record: nil)
        let found = DeviceLastSeen.Connection(installs: [], firmware: firmware, hasFirmwareCopy: false,
                                              situation: damaged, notes: [])
        XCTAssertEqual(found.firmwareName, "PodBox, damaged")
        XCTAssertNil(found.firmwareBuildDay)
        XCTAssertTrue(found.hasUnfinishedFirmware)
        XCTAssertEqual(FirmwareText.probeLine(firmware, situation: damaged),
                       "PodBox · iPod Video · build 13 Nov 2026 · library layout 5 · damaged")
        XCTAssertEqual(FirmwareText.probeLine(firmware, situation: .calm), firmware.summaryLine)
        XCTAssertEqual(FirmwareText.probeLine(firmware, situation: nil), firmware.summaryLine)
    }

    func testHowASyncEnded() {
        func outcome(cancelled: Bool = false, failed: Int = 0, added: Int = 0, removed: Int = 0) -> DeviceLastSeen.SyncEnd.Outcome {
            DeviceLastSeen.SyncEnd(wasCancelled: cancelled, failed: failed, added: added, removed: removed).outcome
        }
        XCTAssertEqual(outcome(added: 3), .finished)
        XCTAssertEqual(outcome(failed: 1, added: 3), .finished)
        XCTAssertEqual(outcome(failed: 1), .failed)
        XCTAssertEqual(outcome(cancelled: true, failed: 1), .stopped)
    }

    func testOnlySettingsFromAFileAreKeptApart() {
        let config = PodBoxConfig(defaultConfig: nil, config: "volume limit: -6\nplay log: off\n", fixed: "start screen: root\n")
        XCTAssertEqual(config.fromFiles, ["volume limit": "-6", "play log": "off", "start screen": "root"])
        XCTAssertEqual(config.value("database album art"), "on")
        XCTAssertEqual(PodBoxConfig(defaultConfig: nil, config: nil).fromFiles, [:])
    }
}
