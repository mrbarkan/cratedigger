import XCTest
@testable import CrateDiggerCore

final class FirmwareSituationTests: XCTestCase {
    private typealias Found = FirmwareSituation.Found
    private let ready = ".rockbox-cd-ready"
    private let nov = ".rockbox-cd-podbox-20261113"
    private let dec = ".rockbox-cd-podbox-20261223"

    private func record(goesLive: String, livesOnAs: String?) -> FirmwareRunRecord {
        FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: Date(), kind: .update, goesLive: goesLive,
                          livesOnAs: livesOnAs)
    }

    private func assert(_ found: Found, _ record: FirmwareRunRecord? = nil,
                        offers expected: [FirmwareSituation.Offer], closesRecord: Bool = false,
                        hasSwitched: Bool = false,
                        file: StaticString = #filePath, line: UInt = #line) {
        let situation = FirmwareSituation.decide(found, record: record)
        XCTAssertEqual(situation.offers, expected, file: file, line: line)
        XCTAssertEqual(situation.isUnfinished, !expected.isEmpty, file: file, line: line)
        XCTAssertEqual(situation.closesRecord, closesRecord, file: file, line: line)
        XCTAssertEqual(situation.hasSwitched, hasSwitched, file: file, line: line)
    }

    // MARK: The spec's table

    func testALiveOneAndNothingUnfinished() {
        assert(Found(hasLive: true), offers: [])
        assert(Found(hasLive: true, parked: [nov, dec]), offers: [])
        assert(Found(hasLive: true, parked: [nov]), record(goesLive: ready, livesOnAs: nov), offers: [],
               closesRecord: true, hasSwitched: true)
    }

    /// Never Finish: the iPod may have been used since.
    func testALiveOneAndAnUnfinishedOne() {
        let expected: [FirmwareSituation.Offer] = [.removeUnfinished, .startAgain]
        assert(Found(hasLive: true, hasNew: true), offers: expected)
        assert(Found(hasLive: true, hasReady: true, parked: [nov]), offers: expected)
        assert(Found(hasLive: true, hasNew: true, hasReady: true, hasTrash: true),
               record(goesLive: ready, livesOnAs: nov), offers: expected)
    }

    /// The last rename got no answer. The folders tell whether it was made.
    func testWhetherASwitchWasMade() {
        let back = record(goesLive: nov, livesOnAs: dec)
        assert(Found(hasLive: true, parked: [dec]), back, offers: [], closesRecord: true, hasSwitched: true)
        assert(Found(hasLive: true, parked: [nov]), back, offers: [], closesRecord: true)
        assert(Found(hasLive: true), record(goesLive: ready, livesOnAs: nil), offers: [], closesRecord: true,
               hasSwitched: true)
        // Nothing was parked, so it was undone or never begun, and `-ready` removed since.
        assert(Found(hasLive: true), record(goesLive: ready, livesOnAs: nov), offers: [], closesRecord: true)
        // It had only begun to build.
        let building = FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: Date(), kind: .update, isSwitching: false,
                                         goesLive: ready, livesOnAs: nil)
        assert(Found(hasLive: true), building, offers: [], closesRecord: true)
    }

    /// Start Again of a Put Back a Copy is not an update.
    func testAPutBackIsBegunAgainWithItsOwnCopy() {
        let putBack = FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: Date(), kind: .putBack, copy: "Copy 1",
                                        isSwitching: false, goesLive: ready, livesOnAs: nil)
        assert(Found(hasLive: true, hasNew: true), putBack, offers: [.removeUnfinished, .putBackAgain(copy: "Copy 1")])
        assert(Found(hasNew: true), putBack, offers: [.putBackAgain(copy: "Copy 1"), .putBackCopy])
        // What the iPod says of the unfinished folder counts more.
        assert(Found(hasNew: true, newIsOfCopy: "Copy 2"), putBack,
               offers: [.putBackAgain(copy: "Copy 2"), .putBackCopy])
        assert(Found(hasNew: true, newIsOfCopy: "Copy 2"), offers: [.putBackAgain(copy: "Copy 2"), .putBackCopy])
    }

    /// Start Again is an update of the firmware in use, which nobody asked for.
    func testAnUnfinishedAddIsTriedAgain() {
        let add = FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: Date(), kind: .add, isSwitching: false,
                                    goesLive: ready, livesOnAs: nil)
        assert(Found(hasLive: true, hasNew: true), add, offers: [.removeUnfinished, .tryAgain])
        assert(Found(hasLive: true, hasReady: true, parked: [nov]), add, offers: [.removeUnfinished, .tryAgain])
        // It was parked and the iPod did not confirm it: nothing went live.
        assert(Found(hasLive: true, parked: [".rockbox-cd-rockpod-20260801"]), add, offers: [], closesRecord: true)
        // The folder says that a copy was put back in it since.
        assert(Found(hasLive: true, hasNew: true, newIsOfCopy: "Copy 1"), add,
               offers: [.removeUnfinished, .putBackAgain(copy: "Copy 1")])
    }

    func testNoLiveOneAndTheNextReady() {
        assert(Found(hasReady: true, parked: [nov]), record(goesLive: ready, livesOnAs: nov),
               offers: [.finish(ready), .putBack(nov), .putBackCopy])
        // Without a record, as on another Mac.
        assert(Found(hasReady: true, parked: [nov]), offers: [.finish(ready), .putBack(nov), .putBackCopy])
        assert(Found(hasReady: true, parked: [nov, dec]),
               offers: [.finish(ready), .choose([nov, dec]), .putBackCopy])
        assert(Found(hasReady: true), offers: [.finish(ready), .putBackCopy])
    }

    func testNoLiveOneInTheMiddleOfASwitch() {
        assert(Found(parked: [nov, dec, ".rockbox_backup"]), record(goesLive: nov, livesOnAs: dec),
               offers: [.finish(nov), .putBack(dec), .putBackCopy])
        // An older `-ready` is not what was meant.
        assert(Found(hasReady: true, parked: [nov, dec]), record(goesLive: nov, livesOnAs: dec),
               offers: [.finish(nov), .putBack(dec), .putBackCopy])
        // What was meant is not there any more.
        assert(Found(parked: [dec]), record(goesLive: nov, livesOnAs: dec), offers: [.putBack(dec), .putBackCopy])
    }

    func testNoLiveOneAndNoRecord() {
        assert(Found(parked: [nov, ".rockbox_backup"]), offers: [.choose([nov, ".rockbox_backup"]), .putBackCopy])
        assert(Found(parked: [nov]), offers: [.choose([nov]), .putBackCopy])
    }

    func testNothingThatCouldGoLive() {
        assert(Found(hasNew: true), offers: [.putBackCopy])
        assert(Found(hasDamagedLive: true), offers: [.putBackCopy])
        assert(Found(), record(goesLive: ready, livesOnAs: nil), offers: [.putBackCopy])
    }

    /// `.rockbox` without a `rockbox.ipod` does not start, so it is as if there were none.
    func testADamagedLiveOne() {
        assert(Found(hasDamagedLive: true, hasReady: true, parked: [nov]),
               offers: [.finish(ready), .putBack(nov), .putBackCopy])
    }

    func testARemovalThatWasCutOff() {
        assert(Found(hasLive: true, hasTrash: true, parked: [nov]), offers: [.finishRemoving])
        assert(Found(hasTrash: true, parked: [nov]), offers: [.choose([nov]), .putBackCopy, .finishRemoving])
    }

    func testAnImageInTheRootIsANoteOnly() {
        let situation = FirmwareSituation.decide(Found(hasLive: true, hasRootImage: true), record: nil)
        XCTAssertTrue(situation.hasRootImage)
        XCTAssertFalse(situation.isUnfinished)
    }

    func testAnIPodThatNeverHadSuchAFirmware() {
        assert(Found(), offers: [])
    }

    // MARK: The first try

    /// The owner gave the folder the name of `FirmwareSheetText.checkSteps`.
    func testInTheMiddleOfTheFirstTryNothingWasCutOff() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try ipod.addFirmware(FirmwareFolderName.away.name)
        for others in [[], [nov]] {
            for other in others { try ipod.addFirmware(other) }
            let situation = FirmwareSituation.decide(try FirmwareSituation.look(volumeRoot: ipod.root), record: nil)
            XCTAssertTrue(situation.isInFirstTry, "\(others)")
            XCTAssertFalse(situation.isUnfinished)
            XCTAssertEqual(situation.offers, [])
        }
        try ipod.addFirmware()
        XCTAssertFalse(FirmwareSituation.decide(try FirmwareSituation.look(volumeRoot: ipod.root), record: nil).isInFirstTry, "it is back")
    }

    func testARunThatWasCutOffIsNoFirstTry() {
        let away = FirmwareFolderName.away.name
        let cutOff: [(Found, FirmwareRunRecord?)] = [
            (Found(parked: [nov]), nil), (Found(parked: [away]), record(goesLive: ready, livesOnAs: away)),
            (Found(hasReady: true, parked: [away]), nil), (Found(hasNew: true, parked: [away]), nil),
            (Found(hasTrash: true, parked: [away]), nil), (Found(hasDamagedLive: true, parked: [away]), nil),
        ]
        for (found, record) in cutOff {
            let situation = FirmwareSituation.decide(found, record: record)
            XCTAssertFalse(situation.isInFirstTry, "\(found)")
            XCTAssertTrue(situation.isUnfinished, "\(found)")
        }
    }

    // MARK: Looking

    func testWhichCopyWasBegunIsRead() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try ipod.addFile(".rockbox-cd-new/\(FirmwareInstaller.marker)", Data("Copy 1".utf8))
        XCTAssertEqual(try FirmwareSituation.look(volumeRoot: ipod.root).newIsOfCopy, "Copy 1")
        try ipod.addFile(".rockbox-cd-new/\(FirmwareInstaller.marker)", Data()) // cut off in the middle
        XCTAssertNil(try FirmwareSituation.look(volumeRoot: ipod.root).newIsOfCopy)
    }

    func testLookingReadsNamesOnly() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        XCTAssertEqual(try FirmwareSituation.look(volumeRoot: ipod.root), Found())
        try ipod.addFirmware()
        try ipod.addFirmware(nov)
        try ipod.addFirmware(".rockbox-cd-NEW")
        try ipod.addFirmware(ready)
        try ipod.addFile(".rockbox-cd-trash/a", Data())
        try ipod.addFile(".rockbox-old/config.cfg", Data()) // no image: not an install
        try ipod.addFile(".rockbox-file", Data())
        try ipod.addFile("rockbox.ipod", Data())
        let before = try ipod.manifest()

        XCTAssertEqual(try FirmwareSituation.look(volumeRoot: ipod.root),
                       Found(hasLive: true, hasNew: true, hasReady: true, hasTrash: true, parked: [nov],
                             hasRootImage: true))

        try FileManager.default.removeItem(at: ipod.root.appendingPathComponent(".rockbox/rockbox.ipod"))
        let damaged = try FirmwareSituation.look(volumeRoot: ipod.root)
        XCTAssertFalse(damaged.hasLive)
        XCTAssertTrue(damaged.hasDamagedLive)
        XCTAssertEqual(try ipod.manifest().count, before.count - 1)
        let gone = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        XCTAssertThrowsError(try FirmwareSituation.look(volumeRoot: gone))
    }
}
