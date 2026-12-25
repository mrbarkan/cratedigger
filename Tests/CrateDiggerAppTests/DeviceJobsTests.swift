import XCTest
@testable import CrateDiggerApp
@testable import CrateDiggerCore

/// What the bar under a device's pages is told: what runs, whose space it
/// shows, and when that is looked at again.
final class DeviceJobsTests: XCTestCase {
    private let one = ExternalDeviceProfile.rockboxIPod(name: "ONE")
    private let two = ExternalDeviceProfile.rockboxIPod(name: "TWO")
    private let first = MountedDevice(name: "ONE", volumeURL: URL(fileURLWithPath: "/nowhere/ONE"), volumeUUID: "1")
    private let second = MountedDevice(name: "TWO", volumeURL: URL(fileURLWithPath: "/nowhere/TWO"), volumeUUID: "2")

    private func sync(done: Int, of total: Int, isRunning: Bool = true, isRemoving: Bool = false) -> DeviceSyncProgressSnapshot {
        DeviceSyncProgressSnapshot(profileName: "ONE", completed: done, total: total, failed: 0, isRunning: isRunning,
                                   isRemoving: isRemoving)
    }

    private func converting(_ kind: BusyJobKind?, sending: Bool = false) -> DeviceJobs {
        DeviceJobs(conversion: ConversionProgressSnapshot(jobsCompleted: 3, jobsTotal: 10, isRunning: true),
                   conversionKind: kind, isTransferring: sending)
    }

    func testNothingRuns() {
        XCTAssertNil(DeviceJobs().job(for: one.id))
        XCTAssertNil(DeviceJobs(syncProgress: sync(done: 4, of: 4, isRunning: false)).job(for: one.id))
    }

    func testEachStageOfASync() {
        func job(_ progress: DeviceSyncProgressSnapshot?) -> DeviceJob? {
            DeviceJobs(syncing: (one.id, "ONE"), syncProgress: progress, isTransferring: true).job(for: one.id)
        }
        XCTAssertEqual(job(nil), .sync(of: nil, .starting))
        XCTAssertEqual(job(sync(done: 4, of: 4, isRunning: false)), .sync(of: nil, .starting), "that was the last one")
        XCTAssertEqual(job(sync(done: 1, of: 4)), .sync(of: nil, .copying(.init(done: 1, total: 4))))
        XCTAssertEqual(job(sync(done: 3, of: 4, isRemoving: true)), .sync(of: nil, .removing(.init(done: 3, total: 4))))
        XCTAssertEqual(job(sync(done: 4, of: 4)), .sync(of: nil, .ending))
    }

    func testTheSyncOfTheOtherDeviceHasItsName() {
        XCTAssertEqual(DeviceJobs(syncing: (one.id, "ONE")).job(for: two.id), .sync(of: "ONE", .starting))
    }

    /// A rip, a download and a send report through the conversion's progress.
    func testWhatTheConversionReallyIs() {
        let progress = DeviceJob.Progress(done: 3, total: 10)
        XCTAssertEqual(converting(.convert).job(for: one.id), .convert(progress))
        XCTAssertEqual(converting(nil).job(for: one.id), .convert(progress))
        XCTAssertEqual(converting(.convert, sending: true).job(for: one.id), .send(progress))
        XCTAssertEqual(converting(.transfer).job(for: one.id), .send(progress))
        XCTAssertEqual(converting(.secureRead).job(for: one.id), .rip)
        XCTAssertEqual(converting(.download).job(for: one.id), .download)
    }

    func testTheShortJobs() {
        XCTAssertEqual(DeviceJobs(isTransferring: true).job(for: one.id), .send(nil))
        XCTAssertEqual(DeviceJobs(isClearingMacFiles: true).job(for: one.id), .clearingMacFiles)
        XCTAssertEqual(DeviceJobs(isAddingCovers: true).job(for: one.id), .addingCovers)
        XCTAssertEqual(DeviceJobs(isWritingExtras: true).job(for: one.id), .writingExtras)
        XCTAssertEqual(DeviceJobs(isReading: true).job(for: one.id), .reading)
    }

    // MARK: Whose bar it is

    private func known(_ change: (inout KnownDevices) -> Void = { _ in }) -> KnownDevices {
        var known = KnownDevices(mounted: [one.id: first, two.id: second])
        known.space = [one.id: DeviceSpaceNow(device: first, room: DeviceRoom(total: 100, free: 60))]
        change(&known)
        return known
    }

    private func values(_ profile: ExternalDeviceProfile, _ known: KnownDevices) -> DeviceOverviewValues {
        known.values(of: profile, lastSeen: DeviceLastSeen())
    }

    func testTheSpaceAndTheSendOfTheOtherDeviceAreNotShown() {
        let known = known { $0.waitingSend = (self.one.id, 12) }
        XCTAssertEqual(values(one, known).bar.space?.total, 100)
        XCTAssertTrue(values(one, known).bar.hasWaitingSend)
        XCTAssertNil(values(two, known).bar.space)
        XCTAssertFalse(values(two, known).bar.hasWaitingSend)
    }

    /// Another iPod took its place, under the same path.
    func testSpaceReadBeforeItWasUnpluggedIsNotShown() {
        let back = MountedDevice(name: "ONE", volumeURL: first.volumeURL, volumeUUID: "3")
        XCTAssertNil(values(one, known { $0.mounted[self.one.id] = back }).bar.space)
        XCTAssertNil(values(one, known { $0.mounted[self.one.id] = nil }).bar.space)
    }

    func testTheQueueOfAnUnpluggedDeviceShows() {
        let away = known {
            $0.mounted = [:]
            $0.queues = [self.one.id: DeviceSyncQueueSummary(stagedCount: 0, copyCount: 1, stagedBytes: 0,
                                                             transferBytes: 1_000_000, missingSourceCount: 0)]
        }
        XCTAssertTrue(values(one, away).bar.hasQueue)
        XCTAssertFalse(values(one, away).bar.canSync)
    }

    /// Firmware work on one iPod keeps the others from syncing too.
    func testFirmwareWorkOnTheOtherDeviceIsSaid() {
        let known = known {
            $0.held = (self.one.id, "ONE", "Keep it plugged in")
            $0.queues = [self.two.id: DeviceSyncQueueSummary(stagedCount: 0, copyCount: 1, stagedBytes: 0,
                                                             transferBytes: 1_000_000, missingSourceCount: 0)]
        }
        let other = values(two, known)
        XCTAssertFalse(other.isHeld)
        XCTAssertTrue(other.isBusy)
        XCTAssertFalse(other.bar.canSync)
        XCTAssertEqual(other.bar.headline, "Working on the firmware of ONE")
        XCTAssertFalse(other.isSpaceDue(after: nil))
        XCTAssertTrue(values(two, self.known()).isSpaceDue(after: other), "it is let go")
    }

    // MARK: When its space is looked at

    func testTheSpaceIsLookedAtWhenItMayHaveChanged() {
        let calm = values(one, known())
        let away = values(one, known { $0.mounted[self.one.id] = nil })
        let elsewhere = values(one, known { $0.mounted[self.one.id] = MountedDevice(name: "ONE", volumeURL: URL(fileURLWithPath: "/nowhere/ONE 1"), volumeUUID: "1") })
        let busy = values(one, known { $0.jobs = DeviceJobs(isTransferring: true) })
        let held = values(one, known { $0.held = (self.one.id, "ONE", "Keep it plugged in") })
        let read = values(one, known { $0.songs = [self.first.id: 10] })
        XCTAssertTrue(calm.isSpaceDue(after: nil))
        XCTAssertFalse(calm.isSpaceDue(after: calm))
        XCTAssertTrue(calm.isSpaceDue(after: values(two, known())), "another device")
        XCTAssertTrue(calm.isSpaceDue(after: away))
        XCTAssertTrue(elsewhere.isSpaceDue(after: calm))
        XCTAssertTrue(calm.isSpaceDue(after: busy), "a job ended")
        XCTAssertTrue(calm.isSpaceDue(after: held))
        XCTAssertTrue(read.isSpaceDue(after: calm), "its music can be measured now")
        for none in [away, busy, held] { XCTAssertFalse(none.isSpaceDue(after: calm)) }
    }
}
