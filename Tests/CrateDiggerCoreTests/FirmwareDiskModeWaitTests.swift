import XCTest
@testable import CrateDiggerCore

/// From the eject to Continue: only an iPod that left the bus and came back
/// without a firmware's name may have its folders renamed.
final class FirmwareDiskModeWaitTests: XCTestCase {
    private typealias Step = FirmwareDiskModeWait.Step

    private let running = FirmwareUSBSighting(device: 1, product: "PodBox media player", vendor: "PodBox")
    private let runningAgain = FirmwareUSBSighting(device: 2, product: "PodBox media player", vendor: "PodBox")
    private let diskMode = FirmwareUSBSighting(device: 3, product: "iPod", vendor: "Apple")
    /// PodBox with Identify As changed, or RockWheel.
    private let disguised = FirmwareUSBSighting(device: 1, product: "iPod", vendor: "Apple")

    /// The step after each sighting, `nil` for "not there".
    private func steps(_ wait: inout FirmwareDiskModeWait, _ sightings: [FirmwareUSBSighting?]) -> [Step] {
        sightings.map {
            wait.see($0)
            XCTAssertEqual(wait.canContinue, wait.step == .ready)
            return wait.step
        }
    }

    private func ejected(_ before: FirmwareUSBSighting?) -> FirmwareDiskModeWait {
        var wait = FirmwareDiskModeWait(before: before)
        wait.ejected()
        return wait
    }

    func testAwayAndBackInDiskModeIsReady() {
        var wait = ejected(running)
        XCTAssertEqual(wait.step, .restarting)
        XCTAssertEqual(steps(&wait, [nil, nil, diskMode, diskMode]),
                       [.restarting, .restarting, .ready, .ready])
    }

    func testNothingCountsBeforeTheEject() {
        var wait = FirmwareDiskModeWait(before: running)
        XCTAssertEqual(wait.step, .ejecting)
        XCTAssertEqual(steps(&wait, [running, nil, diskMode]), [.ejecting, .ejecting, .ejecting])
        wait.ejected()
        // The absence seen during the eject does not count either.
        XCTAssertEqual(steps(&wait, [diskMode]), [.restarting])
    }

    func testTheSameConnectionIsNeverReady() {
        // Continue pressed too early: PodBox is still there.
        var wait = ejected(running)
        XCTAssertEqual(steps(&wait, [running, running]), [.restarting, .restarting])
        // A disguised PodBox that did not leave the bus.
        wait = ejected(disguised)
        XCTAssertEqual(steps(&wait, [disguised]), [.restarting])
        // Its volume was away for a moment and is mounted again.
        XCTAssertEqual(steps(&wait, [nil, disguised]), [.restarting, .restarting])
    }

    func testAFirmwareThatHasTheDiskAgainIsSaid() {
        var wait = ejected(running)
        XCTAssertEqual(steps(&wait, [nil, running]), [.restarting, .stillFirmware("PodBox")])
    }

    func testAFirmwareThatStartedAgainBeginsTheWaitAnew() {
        var wait = ejected(running)
        XCTAssertEqual(steps(&wait, [nil, runningAgain, runningAgain]),
                       [.restarting, .stillFirmware("PodBox"), .stillFirmware("PodBox")])
        wait.ejected()
        XCTAssertEqual(wait.step, .restarting)
        // The new connection is now the one that has to be left behind.
        let sameConnection = FirmwareUSBSighting(device: 2, product: "iPod", vendor: "Apple")
        XCTAssertEqual(steps(&wait, [nil, sameConnection, nil, diskMode]),
                       [.restarting, .restarting, .restarting, .ready])
    }

    func testANewConnectionOfAFirmwareCountsWithoutHavingSeenItLeave() {
        var wait = ejected(running)
        XCTAssertEqual(steps(&wait, [runningAgain]), [.stillFirmware("PodBox")])
    }

    func testDiskModeIsNotBelievedWithoutHavingSeenItLeave() {
        var wait = ejected(running)
        XCTAssertEqual(steps(&wait, [diskMode, nil, diskMode]), [.restarting, .restarting, .ready])
    }

    func testReadyIsTakenBackWhenTheIPodLeavesOrStartsAFirmware() {
        var wait = ejected(running)
        XCTAssertEqual(steps(&wait, [nil, diskMode, nil, diskMode]),
                       [.restarting, .ready, .restarting, .ready])
        XCTAssertEqual(steps(&wait, [nil, runningAgain]), [.restarting, .stillFirmware("PodBox")])
    }

    /// Nothing tells whether the first one seen is a new connection, so it is
    /// the one to be left behind: a disguised PodBox that only mounted again
    /// would pass for disk mode.
    func testAnIPodThatWasNotSightedBeforeTheEjectHasToLeaveOnceItIs() {
        var wait = ejected(nil)
        XCTAssertEqual(steps(&wait, [nil, disguised, nil, disguised]), [.restarting, .restarting, .restarting, .restarting])
        XCTAssertEqual(steps(&wait, [nil, diskMode]), [.restarting, .ready])
        wait = ejected(nil)
        XCTAssertEqual(steps(&wait, [nil, runningAgain]), [.restarting, .stillFirmware("PodBox")])
    }

    func testARefusedEjectIsSaidAndAnEjectByHandStillCounts() {
        var wait = FirmwareDiskModeWait(before: running)
        wait.ejectFailed("Another app is using it.")
        XCTAssertEqual(wait.step, .gaveUpEject("Another app is using it."))
        XCTAssertEqual(steps(&wait, [running]), [.gaveUpEject("Another app is using it.")])
        XCTAssertEqual(steps(&wait, [nil, diskMode]), [.restarting, .ready])
    }

    func testAnEjectThatWorksOnTheSecondTryGoesOn() {
        var wait = FirmwareDiskModeWait(before: running)
        wait.ejectFailed("Another app is using it.")
        wait.ejected()
        XCTAssertEqual(wait.step, .restarting)
    }
}
