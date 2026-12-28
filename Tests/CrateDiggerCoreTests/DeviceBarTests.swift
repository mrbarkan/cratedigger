import XCTest
@testable import CrateDiggerCore

/// The bar under every page of a device: how full it is, what a Sync would do
/// and which keys can be pressed.
final class DeviceBarTests: XCTestCase {
    // MARK: When the space by kind is measured again

    func testMeasuredOnceAndAgainWhenFreeSpaceChanged() {
        func isDue(_ last: Int64?, _ now: Int64, busy: Bool = false, held: Bool = false) -> Bool {
            DeviceSpaceMeasure.isDue(lastFree: last, freeNow: now, isBusy: busy, isHeld: held)
        }
        XCTAssertTrue(isDue(nil, 100))
        XCTAssertFalse(isDue(100, 100))
        XCTAssertTrue(isDue(100, 99))
        XCTAssertTrue(isDue(100, 101))
        XCTAssertFalse(isDue(nil, 100, busy: true))
        XCTAssertFalse(isDue(100, 99, busy: true))
        XCTAssertFalse(isDue(nil, 100, held: true))
        XCTAssertFalse(isDue(100, 99, held: true))
    }

    // MARK: The parts of the space bar

    private let measured = DeviceSpaceUse(
        files: [], videoBytes: 30, videos: 1, capacity: 100, free: 60)   // 10 is other

    private func parts(_ room: DeviceRoom?, _ measured: DeviceSpaceUse?) -> [String] {
        DeviceSpaceParts(room: room, measured: measured)?.parts.map { "\($0.kind) \($0.bytes)" } ?? []
    }

    func testTotalAndFreeShowBeforeAnythingWasMeasured() {
        XCTAssertEqual(parts(DeviceRoom(total: 100, free: 60), nil), ["used 40", "free 60"])
        XCTAssertNil(DeviceSpaceParts(room: nil, measured: nil))
        XCTAssertNil(DeviceSpaceParts(room: DeviceRoom(total: 0, free: 0), measured: nil))
    }

    func testTheKindsShowOnceMeasured() {
        XCTAssertEqual(parts(DeviceRoom(total: 100, free: 60), measured), ["videos 30", "other 10", "free 60"])
        // Away: all there is, is the note.
        XCTAssertEqual(parts(nil, measured), ["videos 30", "other 10", "free 60"])
    }

    /// Between a sync and the next measure the last one is not made to fit.
    func testWhatCameSinceTheLastMeasureIsSaidToBeNotCounted() {
        XCTAssertEqual(parts(DeviceRoom(total: 100, free: 45), measured), ["videos 30", "other 10", "notCounted 15", "free 45"])
        // Something went, and there is no telling what.
        XCTAssertEqual(parts(DeviceRoom(total: 100, free: 75), measured), ["used 25", "free 75"])
    }

    // MARK: What it says

    private let m15 = DeviceKeepPlanner.m15Check

    private func facts(connected: Bool = true, kind: ExternalDeviceKind = .rockboxIPod,
                       _ change: (inout DeviceOverviewFacts) -> Void = { _ in }) -> DeviceOverviewFacts {
        var facts = DeviceOverviewFacts(kind: kind, deviceName: "IPOD", isConnected: connected, isMatchedByUUID: true)
        change(&facts)
        return facts
    }

    private func ticked(_ change: (inout DeviceSyncWork) -> Void = { _ in }) -> DeviceOverviewFacts {
        facts {
            $0.preferences.keptArtists = ["Neu!"]
            $0.work.comparedRules = $0.preferences.keepRules
            change(&$0.work)
        }
    }

    private func queue(_ count: Int, missing: Int = 0, toConvert: Bool = false) -> DeviceSyncQueueSummary {
        DeviceSyncQueueSummary(stagedCount: 0, copyCount: count, stagedBytes: 0, transferBytes: 21_000_000,
                               missingSourceCount: missing, unstagedWillConvert: toConvert)
    }

    func testWhatSyncWouldDo() {
        XCTAssertEqual(DeviceBar(ticked { $0.toAdd = 46; $0.toRemove = 12 }).headline, "46 songs to add, 12 it offers to remove")
        XCTAssertEqual(DeviceBar(ticked { $0.toAdd = 1 }).headline, "1 song to add")
        XCTAssertEqual(DeviceBar(ticked { $0.toRemove = 2 }).headline, "2 songs it offers to remove")
        XCTAssertEqual(DeviceBar(ticked()).headline, "No songs to sync", "playlists and pictures can still follow")
        XCTAssertEqual(DeviceBar(facts()).headline, "Nothing to sync")
        XCTAssertEqual(DeviceBar(ticked { $0.hasUnnotedTicks = true }).headline, "Ticks changed since the last sync")
    }

    func testWhatWaitsInTheQueueComesFirst() {
        var some = ticked { $0.toAdd = 46 }
        some.queue = queue(3)
        XCTAssertEqual(DeviceBar(some).headline, "3 songs queued (21 MB), 46 to add")
        // Not converted yet, so the size is the originals'.
        XCTAssertEqual(DeviceBar(facts { $0.queue = queue(1, toConvert: true) }).headline, "1 song queued (about 21 MB)")
        let lost = DeviceSyncQueueSummary(stagedCount: 0, copyCount: 2, stagedBytes: 0, transferBytes: 0, missingSourceCount: 2)
        XCTAssertEqual(DeviceBar(facts { $0.queue = lost }).headline, "2 songs queued")
    }

    /// Ticks no comparison was made for say so, whatever the last one found.
    func testTicksNotComparedYet() {
        var old = ticked { $0.toAdd = 46 }
        old.preferences.keptArtists = ["Can"]
        XCTAssertEqual(DeviceBar(old).headline, "Comparing…")
        XCTAssertTrue(DeviceBar(old).isComparing)
        old.queue = queue(3)
        XCTAssertEqual(DeviceBar(old).headline, "3 songs queued (21 MB), comparing…")
        XCTAssertEqual(DeviceBar(ticked { $0.isUnread = true }).headline, "Ticked music not compared yet")
        XCTAssertFalse(DeviceBar(ticked { $0.isUnread = true }).isComparing)
        XCTAssertTrue(DeviceBar(old).canSync)
    }

    func testFilesThatChangedNeedARescan() {
        var changed = ticked { $0.isUnread = true; $0.isOutOfDate = true }
        XCTAssertEqual(DeviceBar(changed).headline, "Rescan first to see what Sync would do")
        XCTAssertFalse(DeviceBar(changed).isSyncLit)
        changed.queue = queue(3)
        XCTAssertEqual(DeviceBar(changed).headline, "3 songs queued (21 MB). Rescan first to see what Sync would do")
        XCTAssertTrue(DeviceBar(changed).isSyncLit)
    }

    func testSyncIsLitOnlyForSomethingToDo() {
        func isLit(_ facts: DeviceOverviewFacts) -> Bool { DeviceBar(facts).isSyncLit }
        XCTAssertFalse(isLit(ticked()), "all there")
        XCTAssertFalse(isLit(facts()), "nothing ticked")
        XCTAssertTrue(isLit(ticked { $0.toAdd = 1 }))
        XCTAssertTrue(isLit(ticked { $0.toRemove = 1 }))
        XCTAssertTrue(isLit(ticked { $0.hasUnnotedTicks = true }), "the new ticks are written down")
        XCTAssertTrue(isLit(ticked { $0.isUnread = true }), "only Sync can tell")
        XCTAssertFalse(isLit(ticked { $0.comparedRules = nil; $0.toAdd = 1 }), "of other ticks")
        XCTAssertFalse(isLit(ticked { $0.newPlays = 3 }))
        XCTAssertTrue(isLit(ticked { $0.newPlays = 3; $0.bringsPlaysBack = true }))
        XCTAssertTrue(isLit(facts { $0.queue = queue(2, missing: 1) }))
        XCTAssertFalse(isLit(facts { $0.queue = queue(2, missing: 2) }), "none of them can be sent")
        XCTAssertFalse(isLit(facts { $0.queue = queue(2); $0.waitingSend = 1 }), "CNVRT comes first")
        XCTAssertFalse(isLit(facts { $0.queue = queue(2); $0.job = .rip }), "it is off")
    }

    func testPlaysOnlyWhenSyncBringsThemBack() {
        XCTAssertEqual(DeviceBar(facts { $0.work.newPlays = 84 }).headline, "Nothing to sync")
        XCTAssertEqual(DeviceBar(facts { $0.work.newPlays = 84; $0.work.bringsPlaysBack = true }).headline,
                       "84 new plays to import")
    }

    func testTheLastSync() {
        /// 24 Dec 2026 at noon UTC.
        let day = Date(timeIntervalSince1970: 1_798_113_600)
        func note(_ outcome: DeviceLastSeen.SyncEnd.Outcome?) -> String? {
            DeviceBar(facts {
                $0.lastSeen.lastSync = outcome.map { .init(.init(outcome: $0, added: 1, removed: 0), at: day, volumeUUID: nil) }
            }).note?.replacingOccurrences(of: "\u{00A0}", with: " ")
        }
        XCTAssertEqual(note(.finished), "Last sync 24 Dec")
        XCTAssertEqual(note(.stopped), "Last sync stopped on 24 Dec")
        XCTAssertEqual(note(.failed), "Last sync failed on 24 Dec")
        XCTAssertNil(note(nil))
    }

    // MARK: The strip it replaces

    func testASendWaitingInCNVRTComesBeforeTheQueue() {
        let bar = DeviceBar(facts { $0.waitingSend = 12; $0.queue = queue(3) })
        XCTAssertEqual(bar.headline, "12 songs ready to send")
        XCTAssertEqual(bar.note, "Choose the format in CNVRT, then press SEND there. 3 more are queued.")
        XCTAssertTrue(bar.hasWaitingSend)
        XCTAssertEqual(DeviceBar(facts { $0.waitingSend = 1 }).headline, "1 song ready to send")
    }

    func testWarnings() {
        XCTAssertEqual(DeviceBar(facts { $0.queue = queue(3, missing: 2) }).warnings, ["2 WILL FAIL"])
        XCTAssertEqual(DeviceBar(facts(connected: false) { $0.queue = queue(3, missing: 2) }).warnings,
                       ["2 WILL FAIL", "NOT CONNECTED"])
        XCTAssertEqual(DeviceBar(facts(connected: false) { $0.waitingSend = 2 }).warnings, ["NOT CONNECTED"])
        // The line says it already.
        XCTAssertEqual(DeviceBar(facts(connected: false)).warnings, [])
    }

    func testAwayItSaysWhatIsQueuedAndGuessesNothing() {
        var away = ticked { $0.toAdd = 46 }
        away.isConnected = false
        XCTAssertEqual(DeviceBar(away).headline, "Connect the iPod to sync")
        away.queue = queue(3)
        XCTAssertEqual(DeviceBar(away).headline, "3 songs queued (21 MB)")
        XCTAssertFalse(DeviceBar(away).canSync)
        XCTAssertTrue(DeviceBar(away).canClearQueue)
        XCTAssertEqual(DeviceBar(facts(connected: false, kind: .sdCard)).headline, "Connect the device to sync")
    }

    func testAwayTheSpaceHasItsDate() {
        let day = Date(timeIntervalSince1970: 1_798_113_600)
        var away = facts(connected: false) { $0.lastSeen.space = .init(measured, at: day, volumeUUID: nil) }
        XCTAssertEqual(DeviceBar(away).note, "Space\u{00A0}as\u{00A0}of\u{00A0}24\u{00A0}Dec")
        away.lastSeen.lastSync = .init(.init(outcome: .finished, added: 1, removed: 0), at: day, volumeUUID: nil)
        XCTAssertEqual(DeviceBar(away).note?.split(separator: " ").map { $0.replacingOccurrences(of: "\u{00A0}", with: " ") },
                       ["Last sync 24 Dec ·", "Space as of 24 Dec"], "it wraps between the two")
        XCTAssertEqual(DeviceBar(away).space?.parts.count, 3)
    }

    // MARK: The keys

    func testSyncIsOnWhenPressingItDoesSomething() {
        XCTAssertFalse(DeviceBar(facts()).canSync, "nothing ticked, queued or to bring back")
        XCTAssertTrue(DeviceBar(facts { $0.queue = queue(1) }).canSync)
        XCTAssertTrue(DeviceBar(ticked()).canSync)
        XCTAssertTrue(DeviceBar(facts { $0.preferences.importsPlaysOnSync = true }).canSync)
        XCTAssertFalse(DeviceBar(facts { $0.queue = queue(1); $0.job = .rip }).canSync)
        XCTAssertFalse(DeviceBar(facts { $0.queue = queue(1); $0.firmwareHoldLine = "Keep it plugged in" }).canSync)
    }

    func testTheQueueCannotBeClearedDuringItsOwnSync() {
        func bar(_ job: DeviceJob?) -> DeviceBar { DeviceBar(facts { $0.queue = queue(1); $0.job = job }) }
        XCTAssertTrue(bar(nil).canClearQueue)
        XCTAssertFalse(bar(.sync(of: nil, .starting)).canClearQueue)
        XCTAssertTrue(bar(.sync(of: "Nano", .starting)).canClearQueue)
        XCTAssertTrue(bar(.reading).canClearQueue)
        XCTAssertFalse(DeviceBar(facts()).hasQueue)
        XCTAssertFalse(DeviceBar(facts()).canClearQueue)
    }

    // MARK: While something runs

    func testWhatRunsIsSaid() {
        func line(_ job: DeviceJob) -> String { DeviceBar(facts { $0.waitingSend = 2; $0.job = job }).headline }
        XCTAssertEqual(line(.sync(of: nil, .starting)), "Getting ready to sync")
        XCTAssertEqual(line(.sync(of: "Nano", .starting)), "Getting ready to sync Nano")
        XCTAssertEqual(line(.sync(of: nil, .copying(.init(done: 12, total: 46)))), "Syncing, 12 of 46 done")
        XCTAssertEqual(line(.sync(of: "Nano", .copying(.init(done: 12, total: 46)))), "Syncing Nano, 12 of 46 done")
        XCTAssertEqual(line(.sync(of: nil, .removing(.init(done: 40, total: 46)))), "Removing music, 40 of 46 done")
        XCTAssertEqual(line(.sync(of: nil, .ending)), "Finishing the sync")
        XCTAssertEqual(line(.convert(.init(done: 3, total: 10))), "Converting, 3 of 10 done")
        XCTAssertEqual(line(.send(nil)), "Sending to a device")
        XCTAssertEqual(line(.rip), "Ripping a disc")
        XCTAssertEqual(line(.clearingMacFiles), "Clearing Mac leftovers")
        XCTAssertEqual(line(.firmware(of: "Nano")), "Working on the firmware of Nano")
    }

    func testAnotherJobSaysThatSyncWaits() {
        XCTAssertEqual(DeviceBar(facts { $0.job = .download }).note, "Sync can start when this is done.")
        XCTAssertNil(DeviceBar(facts { $0.job = .sync(of: nil, .starting) }).note)
        XCTAssertEqual(DeviceBar(facts { $0.job = .sync(of: "Nano", .starting) }).note, "Sync can start when this is done.")
    }

    func testTheFirmwareLineComesBeforeEverything() {
        let bar = DeviceBar(facts {
            $0.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false)
            $0.job = .reading
            $0.queue = queue(3, missing: 1)
        })
        XCTAssertEqual(bar.headline, "Sync waits for the firmware")
        XCTAssertNil(bar.note)
        XCTAssertFalse(bar.canSync)
    }
}
