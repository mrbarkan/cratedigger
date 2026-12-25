import XCTest
@testable import CrateDiggerCore

final class FirmwareRunTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("FirmwareRun-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: The token

    func testAStoppedRunGoesNoFurther() {
        let token = FirmwareRunToken()
        XCTAssertNoThrow(try token.checkpoint())
        token.stop()
        XCTAssertThrowsError(try token.checkpoint()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertFalse(token.beginSwitching())
        token.endSwitching()
        XCTAssertThrowsError(try token.checkpoint(), "ending what never began changes nothing")
    }

    func testAStopWaitsForTheSwitch() {
        let token = FirmwareRunToken()
        XCTAssertTrue(token.beginSwitching())
        XCTAssertFalse(token.beginSwitching(), "once")
        token.stop()
        XCTAssertNoThrow(try token.checkpoint())
        token.endSwitching()
        XCTAssertThrowsError(try token.checkpoint())
    }

    func testOnlyOneSwitchForEachRun() {
        let token = FirmwareRunToken()
        XCTAssertTrue(token.beginSwitching())
        token.endSwitching()
        XCTAssertNoThrow(try token.checkpoint())
        XCTAssertFalse(token.beginSwitching())
    }

    /// Cancel in the instant SWITCHING begins: one of the two wins, never both.
    func testStopAndBeginAtTheSameTime() {
        for _ in 0..<500 {
            let token = FirmwareRunToken()
            let began = LockedFlag()
            DispatchQueue.concurrentPerform(iterations: 2) { index in
                if index == 0 { token.stop() } else if token.beginSwitching() { began.set() }
            }
            XCTAssertEqual((try? token.checkpoint()) != nil, began.isSet)
        }
    }

    private final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    func testSilenceIsNoAnswerOnlyWhereAnAnswerIsDue() {
        let token = FirmwareRunToken()
        func isWithoutAnswer(after seconds: TimeInterval) -> Bool {
            token.isWithoutAnswer(at: token.lastActivity.addingTimeInterval(seconds))
        }
        XCTAssertFalse(isWithoutAnswer(after: 1000), "nothing was asked yet")
        for phase in [FirmwarePhase.backingUp, .preparing, .checking, .switching, .removing] {
            token.enter(phase)
            XCTAssertFalse(isWithoutAnswer(after: 19))
            XCTAssertTrue(isWithoutAnswer(after: 21), "\(phase)")
        }
        // The check has 10 minutes and says nothing on the way.
        token.enter(.checkingDisk)
        XCTAssertFalse(isWithoutAnswer(after: 600))
        XCTAssertTrue(isWithoutAnswer(after: 700))
        token.enter(.downloading)
        XCTAssertFalse(isWithoutAnswer(after: 5000))
    }

    /// One call that may take longer than the rest of its phase.
    func testAFlushAndAMountHaveTheirOwnTime() throws {
        let token = FirmwareRunToken()
        func isWithoutAnswer(after seconds: TimeInterval) -> Bool {
            token.isWithoutAnswer(at: token.lastActivity.addingTimeInterval(seconds))
        }
        token.enter(.checking)
        token.begin(.remount)
        XCTAssertFalse(isWithoutAnswer(after: 119))
        XCTAssertTrue(isWithoutAnswer(after: 121))
        try token.checkpoint()
        XCTAssertTrue(isWithoutAnswer(after: 21), "it is over")
        token.begin(.flush)
        XCTAssertFalse(isWithoutAnswer(after: 29))
        token.enter(.switching)
        XCTAssertTrue(isWithoutAnswer(after: 21))
        token.begin(.write("a"))
        XCTAssertTrue(isWithoutAnswer(after: 21))
    }

    func testWhereAStopHasToWait() {
        let all: [FirmwarePhase] = [.downloading, .checkingDisk, .backingUp, .preparing, .checking, .switching, .removing]
        XCTAssertEqual(all.filter(\.makesAStopWait), [.checkingDisk, .switching])
    }

    func testACheckpointIsASignOfLife() throws {
        let token = FirmwareRunToken()
        let before = token.lastActivity
        Thread.sleep(forTimeInterval: 0.01)
        try token.checkpoint()
        XCTAssertGreaterThan(token.lastActivity, before)
    }

    // MARK: The record

    func testOneRecordForEachIPod() throws {
        let store = FirmwareRunRecordStore(folder: folder)
        XCTAssertNil(store.record(volumeUUID: "UUID-1"))
        store.close(volumeUUID: "UUID-1")
        let started = Date(timeIntervalSince1970: 1_798_113_600)
        let record = FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: started, kind: .update,
                                       goesLive: ".rockbox-cd-ready", livesOnAs: ".rockbox-cd-podbox-20261113")
        let other = FirmwareRunRecord(volumeUUID: "UUID-2", startedAt: started, kind: .putBack,
                                      goesLive: ".rockbox-cd-ready", livesOnAs: nil)
        try store.save(record)
        try store.save(other)
        XCTAssertEqual(store.record(volumeUUID: "uuid-1"), record)
        store.close(volumeUUID: "UUID-1")
        XCTAssertNil(store.record(volumeUUID: "UUID-1"))
        XCTAssertEqual(store.record(volumeUUID: "UUID-2"), other)
    }

    // MARK: Downloads

    func testOnlyOurOwnDownloadsOfNoInstallAreRemoved() throws {
        let kept = String(repeating: "a", count: 64), old = String(repeating: "b", count: 64)
        let names = ["\(kept).zip", "\(old).zip", "\(old).zip.part", "rockbox.zip", "\(old).txt", ".DS_Store"]
        XCTAssertEqual(FirmwarePackageStore.removable(names, installed: [kept.uppercased()]),
                       ["\(old).zip", "\(old).zip.part"])

        let store = FirmwarePackageStore(root: folder)
        for uuid in ["UUID-1", "UUID-2"] {
            let place = store.folder(volumeUUID: uuid)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            for name in names { try Data().write(to: place.appendingPathComponent(name)) }
        }
        store.removeUnused(volumeUUID: "uuid-1", installed: [kept])
        store.removeUnused(volumeUUID: "UUID-3", installed: [])
        func left(_ uuid: String) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: store.folder(volumeUUID: uuid).path).sorted()
        }
        XCTAssertEqual(try left("UUID-1"), [".DS_Store", "\(kept).zip", "\(old).txt", "rockbox.zip"])
        XCTAssertEqual(try left("UUID-2"), names.sorted(), "another iPod's")
    }

    // MARK: Texts

    func testMessagesSayWhatToDo() {
        let expected: [(FirmwareInstallError, String)] = [
            (.noRoom(device: "IPOD", missing: 40_000_000),
             "IPOD needs 40 MB more for a second copy of the firmware. Remove an older firmware or some music, "
             + "then try again."),
            (.diskFault(device: "IPOD"),
             "The disk of IPOD has a fault, often from a pulled cable. Repair it with First Aid in Disk Utility, "
             + "then try again."),
            (.writtenWrongly, "What was written does not match. Try another cable or port."),
            (.unproven(".rockbox-old"),
             ".rockbox-old was not made by CrateDigger. It looks complete, but that cannot be proven. "
             + "Switch to it only if you want to try it all the same."),
            (.unproven(".rockbox-cd-podbox-20261113"),
             "This Mac has no copy of .rockbox-cd-podbox-20261113 to compare it with. It looks complete, but that "
             + "cannot be proven. Switch to it only if you want to try it all the same."),
            (.alreadyThere(".rockbox-cd-rockpod-20260801"),
             "This firmware is on the iPod already, in .rockbox-cd-rockpod-20260801. Switch to that one, or remove it "
             + "first to put it there anew."),
            (.changedTooMuch(device: "IPOD"),
             "IPOD wrote too much since its firmware was copied to this Mac. Restart it, connect it again and start "
             + "the switch from its beginning."),
            (.notPrepared(device: "IPOD"),
             "This Mac does not have the copies that a switch on IPOD needs, or they are of something else. "
             + "Press Switch To… again, so that they are made first."),
            (.otherFirmware, "This is another firmware, so the switch is made in Apple's disk mode. "
             + "Press Switch To… beside it."),
        ]
        for (error, text) in expected { XCTAssertEqual(error.localizedDescription, text) }
    }
}
