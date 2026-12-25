import XCTest
@testable import CrateDiggerCore

/// What the sheet shows while the installer runs, and what Cancel, Quit,
/// sleep and an iPod that hangs do to a run.
final class FirmwareRunFlowTests: XCTestCase {
    private let nov = ".rockbox-cd-podbox-20261113"
    private let unchanged = " The firmware on IPOD has not changed."

    private func running(_ job: FirmwareJob = .update, _ phases: FirmwarePhase...) -> FirmwareRunFlow {
        var flow = FirmwareRunFlow()
        flow.start(job)
        for phase in phases { flow.show(phase, nil) }
        return flow
    }

    private func report(removable: [String] = []) -> FirmwareRunReport {
        FirmwareRunReport(parkedAs: nov, liveTitle: "PodBox", liveBuild: "build of 23 Dec 2026", notes: [],
                          wasWithoutLive: false, removable: removable, hasAnother: true, isUnused: false)
    }

    private func failure(_ flow: FirmwareRunFlow) -> String? {
        if case .failed(let text) = flow.stage { return text }
        return nil
    }

    // MARK: A run

    /// After Put Back a Copy both can be of one build. The same name twice says
    /// nothing about which is which.
    func testTwoOfOneBuildAreToldApartAtTheEnd() {
        var flow = running(.putBack("Copy 1"), .switching)
        flow.end(.success(.installed(report())), on: "IPOD", before: "PodBox of 23 Dec 2026")
        guard case .done(let ending) = flow.stage else { return XCTFail("\(flow.stage)") }
        XCTAssertEqual(ending.lines.last, "The one you used until now is of the same build. It is still on the iPod, as it was.")
    }

    func testARunFromTheQuestionToItsEnd() {
        var flow = FirmwareRunFlow()
        XCTAssertEqual(flow.stage, .asking)
        XCTAssertFalse(flow.isRunning)
        flow.start(.update)
        XCTAssertEqual(flow.stage, .running(nil, nil))
        XCTAssertFalse(flow.canClose)
        flow.show(.backingUp, 0.5)
        XCTAssertEqual(flow.stage, .running(.backingUp, 0.5))
        XCTAssertNil(flow.end(.success(.installed(report())), on: "IPOD", before: "PodBox of 13 Nov 2026"))
        guard case .done(let ending) = flow.stage else { return XCTFail("\(flow.stage)") }
        XCTAssertEqual(ending.title, "PodBox of 23 Dec 2026 is on IPOD")
        XCTAssertTrue(flow.canClose)
        // A report that comes late changes nothing.
        flow.show(.switching, nil)
        XCTAssertEqual(flow.stage, .done(ending))
    }

    /// 3,000 reports in a minute would redraw the sheet as often.
    func testProgressMovesInVisibleSteps() {
        var flow = running(.update, .backingUp)
        flow.show(.backingUp, 0.5)
        flow.show(.backingUp, 0.501)
        XCTAssertEqual(flow.stage, .running(.backingUp, 0.5))
        flow.show(.backingUp, 0.51)
        XCTAssertEqual(flow.stage, .running(.backingUp, 0.51))
        flow.show(.backingUp, 1)
        XCTAssertEqual(flow.stage, .running(.backingUp, 1))
        flow.show(.backingUp, 0)
        XCTAssertEqual(flow.stage, .running(.backingUp, 0), "it began again")
    }

    func testAFailureCanBeTriedAgain() {
        var flow = running(.update, .preparing)
        flow.end(.failure(FirmwareInstallError.writtenWrongly), on: "IPOD", before: nil)
        XCTAssertEqual(failure(flow), "What was written does not match. Try another cable or port." + unchanged)
        flow.askAgain()
        XCTAssertEqual(flow.stage, .asking)
        XCTAssertNil(flow.stopReason)
    }

    /// The owner said yes to one release and would get another.
    func testAnotherReleaseMeanwhileIsAskedAbout() {
        var flow = running(.update, .downloading)
        flow.end(.failure(FirmwareReleaseChanged(release: FirmwareFixtures.release())), on: "IPOD", before: nil)
        XCTAssertEqual(flow.stage, .asking)
    }

    func testARunThatCannotBeginSaysWhy() {
        var flow = FirmwareRunFlow()
        flow.refuse("IPOD is not connected.")
        XCTAssertEqual(failure(flow), "IPOD is not connected.")
    }

    /// A second press finds the iPod busy, with the run of the first.
    func testASecondPressLeavesTheRunAlone() {
        var flow = running(.removeUnfinished, .switching)
        flow.refuse("Another job is still running.")
        XCTAssertEqual(flow.stage, .running(.switching, nil))
        XCTAssertTrue(flow.keepsTheAppOpen)
    }

    // MARK: The rows of a run

    private func rows(_ flow: FirmwareRunFlow) -> [String] {
        flow.rows.map { row in
            FirmwareSheetText.word(row.phase) + (row.state == .done ? " done" : row.state == .now ? " now" : "")
        }
    }

    func testTheRowsOfARun() {
        XCTAssertEqual(rows(FirmwareRunFlow()), [])
        XCTAssertEqual(rows(running(.removeUnfinished)), ["DISK CHECK", "REMOVING"])
        XCTAssertEqual(rows(running(.switchTo(nov), .checkingDisk, .checking)),
                       ["DISK CHECK done", "CHECKING now", "BACKING UP", "SWITCHING"])
    }

    /// On an iPod without a firmware no copy is made, and none is ticked off.
    func testAPhaseThatWasSkippedIsNotTickedOff() {
        XCTAssertEqual(rows(running(.switchTo(nov), .checkingDisk, .checking, .switching)),
                       ["DISK CHECK done", "CHECKING done", "SWITCHING now"])
        // The run went back once.
        XCTAssertEqual(rows(running(.putBack("a"), .checkingDisk, .backingUp, .preparing, .checking, .backingUp)),
                       ["DISK CHECK done", "BACKING UP now", "PREPARING", "CHECKING", "SWITCHING"])
        // Each run of a row counts for itself.
        var flow = running(.remove("a", then: ["b"]), .checkingDisk, .backingUp, .removing)
        flow.start(flow.end(.success(.removed([])), on: "IPOD", before: nil)!)
        XCTAssertEqual(rows(flow), ["DISK CHECK", "BACKING UP", "REMOVING"])
    }

    /// The installer says so itself: nothing is backed up where nothing is live.
    func testPuttingBackWithoutALiveOneBacksNothingUp() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let copy = try XCTUnwrap(rig.copies.copies(volumeUUID: rig.volume.uuid).first)
        try FileManager.default.removeItem(at: rig.url(".rockbox"))
        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .preparing, .checking, .switching])
    }

    // MARK: Cancel

    func testCancel() {
        var flow = running(.update, .preparing)
        XCTAssertTrue(flow.canStop)
        flow.stop(.owner)
        XCTAssertFalse(flow.canStop, "once is enough")
        XCTAssertEqual(flow.stopLine, "Stopping…")
        flow.end(.failure(CancellationError()), on: "IPOD", before: nil)
        XCTAssertEqual(failure(flow), "Stopped." + unchanged)
    }

    /// Up to ten minutes: silence would look like a button that does nothing.
    func testCancelDuringTheDiskCheckSaysThatItWaits() {
        var flow = running(.update, .checkingDisk)
        XCTAssertTrue(flow.canStop)
        flow.stop(.owner)
        XCTAssertEqual(flow.stopLine, "This stops when the disk check is over. That can take up to 10 minutes.")
    }

    /// The run may go back to backing up once, and can be stopped again then.
    func testCancelIsLockedOnlyWhileSwitching() {
        var flow = running(.update, .switching)
        XCTAssertFalse(flow.canStop)
        flow.show(.backingUp, 0)
        XCTAssertTrue(flow.canStop)
        flow.stop(.quit)
        flow.show(.switching, nil)
        XCTAssertEqual(flow.stopLine, "The switch is finished first. That takes seconds.")
    }

    // MARK: Sleep and Quit

    func testSleepIsNamed() {
        var flow = running(.update, .preparing)
        flow.stop(.sleep)
        flow.end(.failure(CancellationError()), on: "IPOD", before: nil)
        XCTAssertEqual(failure(flow), "The Mac went to sleep, so CrateDigger stopped." + unchanged)
    }

    func testARunThatEndedWellBeforeItCouldBeStoppedIsDone() {
        var flow = running(.update, .switching)
        flow.stop(.sleep)
        flow.end(.success(.installed(report())), on: "IPOD", before: nil)
        guard case .done = flow.stage else { return XCTFail("\(flow.stage)") }
    }

    func testQuitWaitsForARunButNotForAnIPodThatHangs() {
        XCTAssertFalse(FirmwareRunFlow().keepsTheAppOpen)
        var flow = running(.update, .preparing)
        XCTAssertTrue(flow.keepsTheAppOpen)
        flow.noAnswer()
        XCTAssertFalse(flow.keepsTheAppOpen)
        flow = running()
        flow.end(.failure(CancellationError()), on: "IPOD", before: nil)
        XCTAssertFalse(flow.keepsTheAppOpen)
    }

    // MARK: An iPod that hangs

    func testAnIPodThatHangsCanBeLeft() {
        var flow = running(.update, .preparing)
        flow.noAnswer()
        XCTAssertTrue(flow.isWithoutAnswer)
        XCTAssertTrue(flow.canClose)
        XCTAssertFalse(flow.canStop)
        XCTAssertTrue(flow.isRunning)
        // It answers after all.
        flow.show(.preparing, 0.4)
        XCTAssertFalse(flow.isWithoutAnswer)
        XCTAssertFalse(flow.canClose)
        // Nothing runs any more.
        flow.end(.failure(CancellationError()), on: "IPOD", before: nil)
        flow.noAnswer()
        XCTAssertFalse(flow.isWithoutAnswer)
    }

    func testWhatIsSaidOfTheFirmwareOnAnIPodThatHangs() {
        var flow = running(.update, .preparing)
        flow.noAnswer()
        let advice = "The iPod stopped answering. Unplug it, hold Menu + Select until the logo shows, and connect it again."
        XCTAssertEqual(flow.noAnswerLine(on: "IPOD"), advice + unchanged)
        flow = running(.update, .switching)
        flow.noAnswer()
        XCTAssertEqual(flow.noAnswerLine(on: "IPOD"), advice + " CrateDigger will show what is left to do.")
    }

    // MARK: Questions

    func testAnErrorThatIsAQuestion() {
        let files = FirmwareTreeError.unreadable(["fonts/a.fnt"])
        let asked: [(FirmwareJob, Error, FirmwareQuestion, FirmwareJob)] = [
            (.switchTo(nov), FirmwareInstallError.unproven(nov), .unproven(nov), .switchTo(nov, acceptsUnproven: true)),
            (.putBack("Copy 1"), files, .damagedLive(["fonts/a.fnt"]), .putBack("Copy 1", acceptsDamagedLive: true)),
            (.remove(nov, then: ["b"]), files, .noCopy(nov, ["fonts/a.fnt"]),
             .remove(nov, then: ["b"], acceptsNoCopy: true)),
        ]
        for (job, error, question, accepted) in asked {
            var flow = running(job, .checking)
            XCTAssertNil(flow.end(.failure(error), on: "IPOD", before: nil))
            XCTAssertEqual(flow.stage, .question(question))
            XCTAssertTrue(flow.canClose)
            var no = flow
            XCTAssertNil(no.answer(goesOn: false))
            XCTAssertEqual(no.stage, .asking)
            XCTAssertEqual(flow.answer(goesOn: true), accepted)
            // Asked once: the same error after a yes is a failure.
            flow.start(accepted)
            flow.end(.failure(error), on: "IPOD", before: nil)
            XCTAssertNotNil(failure(flow))
        }
    }

    func testTheSameErrorsElsewhereAreNoQuestion() {
        for (job, error) in [(FirmwareJob.update, FirmwareTreeError.unreadable(["a"]) as Error),
                             (.switchTo(nov), FirmwareTreeError.unreadable(["a"])),
                             (.update, FirmwareInstallError.unproven(nov))] {
            var flow = running(job)
            flow.end(.failure(error), on: "IPOD", before: nil)
            XCTAssertNotNil(failure(flow))
        }
        // Nobody is asked who has just pressed Cancel, or closed the lid.
        var flow = running(.switchTo(nov))
        flow.stop(.sleep)
        flow.end(.failure(FirmwareInstallError.unproven(nov)), on: "IPOD", before: nil)
        XCTAssertNotNil(failure(flow))
    }

    // MARK: Several to remove

    func testOneAfterAnotherIsRemoved() {
        var flow = running(.remove("a", then: ["b", "c"], acceptsNoCopy: true), .removing)
        let next = flow.end(.success(.removed(["Small faults."])), on: "IPOD", before: nil)
        XCTAssertEqual(next, .remove("b", then: ["c"]), "each is asked about on its own")
        flow.start(next!)
        XCTAssertEqual(flow.end(.success(.removed(["Small faults."])), on: "IPOD", before: nil), .remove("c"))
        flow.start(.remove("c"))
        XCTAssertNil(flow.end(.success(.removed([])), on: "IPOD", before: nil))
        guard case .done(let ending) = flow.stage else { return XCTFail("\(flow.stage)") }
        XCTAssertEqual(ending.title, "3 older firmwares were removed from IPOD")
        XCTAssertEqual(ending.notes, ["Small faults."])
        XCTAssertFalse(ending.offersEject)
    }

    func testAStopEndsTheRowToo() {
        var flow = running(.remove("a", then: ["b"]))
        flow.stop(.owner)
        XCTAssertNil(flow.end(.success(.removed([])), on: "IPOD", before: nil))
        guard case .done(let ending) = flow.stage else { return XCTFail("\(flow.stage)") }
        XCTAssertEqual(ending.title, "The firmware was removed from IPOD")
    }

    /// The ones before are gone from the iPod, and the owner has to know.
    func testAFailureInARowSaysWhatWasRemoved() {
        for (error, start) in [(CancellationError() as Error, "Stopped."),
                               (FirmwareVolumeError.inUse, "Another app is using the iPod. Close it and try again.")] {
            var flow = running(.remove("a", then: ["b", "c"]), .removing)
            flow.start(flow.end(.success(.removed(["Small faults."])), on: "IPOD", before: nil)!)
            flow.end(.failure(error), on: "IPOD", before: nil)
            XCTAssertEqual(failure(flow), start + " 1 older firmware was removed from IPOD before that. The one in use "
                           + "was not touched. Small faults.")
        }
        var flow = running(.remove("a", then: ["b", "c"]))
        flow.start(flow.end(.success(.removed([])), on: "IPOD", before: nil)!)
        flow.start(flow.end(.success(.removed([])), on: "IPOD", before: nil)!)
        flow.stop(.sleep)
        flow.end(.failure(CancellationError()), on: "IPOD", before: nil)
        XCTAssertEqual(failure(flow), "The Mac went to sleep, so CrateDigger stopped. 2 older firmwares were removed "
                       + "from IPOD before that. The one in use was not touched.")
    }

    /// Also when the owner was asked about one of them in between.
    func testAQuestionInARowKeepsTheCount() {
        var flow = running(.remove("a", then: ["b"]))
        flow.start(flow.end(.success(.removed([])), on: "IPOD", before: nil)!)
        flow.end(.failure(FirmwareTreeError.unreadable(["x"])), on: "IPOD", before: nil)
        flow.start(flow.answer(goesOn: true)!)
        flow.end(.success(.removed([])), on: "IPOD", before: nil)
        guard case .done(let ending) = flow.stage else { return XCTFail("\(flow.stage)") }
        XCTAssertEqual(ending.title, "2 older firmwares were removed from IPOD")
    }

    /// Only what is still there can be removed.
    func testTryAgainAsksForWhatIsLeft() {
        let action = FirmwareAction.remove([nov, "b", "c"])
        var flow = running(.remove(nov, then: ["b", "c"]))
        flow.start(flow.end(.success(.removed([])), on: "IPOD", before: nil)!)
        flow.end(.failure(CancellationError()), on: "IPOD", before: nil)
        // The look at the iPod may not have come yet.
        XCTAssertEqual(flow.again(action, installs: [.make(), .make(nov), .make("b"), .make("c")]), .remove(["b", "c"]))
        XCTAssertEqual(flow.again(action, installs: [.make(), .make("c")]), .remove(["c"]))
        XCTAssertEqual(flow.again(action, installs: [.make()]), .finish, "it is half removed")
        XCTAssertEqual(flow.again(.update, installs: [.make()]), .update)
        XCTAssertEqual(FirmwareRunFlow().again(action, installs: [.make(nov), .make("b"), .make("c")]), action)
    }

    func testARunIsNotAskedAboutAgain() {
        var flow = running(.update, .preparing)
        flow.askAgain()
        XCTAssertEqual(flow.stage, .running(.preparing, nil))
    }

    // MARK: After Close on an iPod that hung

    /// It may still finish a switch, and nobody sees the sheet any more.
    func testWhatIsToldOfARunThatWasGivenUp() {
        func news(_ result: Result<FirmwareRunFlow.Outcome, Error>) -> FirmwareEnding? {
            FirmwareEnding.afterClose(result, deviceName: "IPOD", before: nil)
        }
        XCTAssertEqual(news(.success(.installed(report())))?.title, "PodBox of 23 Dec 2026 is on IPOD")
        let lost = FirmwareInstallError.withoutFirmware(device: "IPOD")
        XCTAssertEqual(news(.failure(lost))?.lines, [lost.localizedDescription])
        XCTAssertNil(news(.failure(CancellationError())))
        XCTAssertNil(news(.failure(FirmwareVolumeError.gone)))
        XCTAssertNil(news(.success(.removed([]))))
    }

    // MARK: Who may read the iPod

    func testNothingElseReadsAnIPodThatMayHang() {
        func isHeld(running: Bool = false, waiting: Bool = false, mounted: Bool = true) -> Bool {
            FirmwareRunFlow.holdsTheIPod(isRunning: running, isWaitedFor: waiting, isMounted: { mounted })
        }
        XCTAssertFalse(isHeld())
        XCTAssertTrue(isHeld(running: true))
        XCTAssertTrue(isHeld(running: true, mounted: false), "it mounts the iPod anew itself")
        XCTAssertTrue(isHeld(waiting: true))
        XCTAssertFalse(isHeld(waiting: true, mounted: false), "unplugged")
    }

    // MARK: After a look

    /// The iPod did not confirm the switch, and a look found that it was made.
    func testAFailureThatTurnedOutWell() {
        var flow = running(.update, .switching)
        flow.end(.failure(FirmwareInstallError.unconfirmed(device: "IPOD")), on: "IPOD", before: nil)
        XCTAssertTrue(flow.wasSwitched("It was made."))
        guard case .done(let ending) = flow.stage else { return XCTFail("\(flow.stage)") }
        XCTAssertEqual(ending.lines, ["It was made."])
        XCTAssertTrue(ending.offersEject)
        var asking = FirmwareRunFlow()
        XCTAssertFalse(asking.wasSwitched("It was made."))
        XCTAssertEqual(asking.stage, .asking)
    }

    /// "Connect it again" stood there while the iPod was connected again.
    func testAFailedRunWhoseIPodIsBack() {
        var flow = running(.update, .preparing)
        flow.end(.failure(FirmwareVolumeError.gone), on: "IPOD", before: nil)
        flow.cameBack(on: "IPOD", hasFirmware: true)
        XCTAssertEqual(failure(flow), "IPOD is connected again. Its firmware is in place and nothing is unfinished.")
        flow.cameBack(on: "IPOD", hasFirmware: false)
        XCTAssertEqual(failure(flow), "IPOD is connected again. It has no firmware in place.")

        // What went before it is still said.
        flow = running(.remove("a", then: ["b"]))
        flow.start(flow.end(.success(.removed(["Small faults."])), on: "IPOD", before: nil)!)
        flow.end(.failure(FirmwareVolumeError.gone), on: "IPOD", before: nil)
        flow.cameBack(on: "IPOD", hasFirmware: true)
        XCTAssertEqual(failure(flow)?.hasSuffix(" 1 older firmware was removed from IPOD before that. The one in use was "
                                                + "not touched. Small faults."), true)

        // Only a failure tells of it.
        flow = running(.update, .preparing)
        flow.cameBack(on: "IPOD", hasFirmware: true)
        XCTAssertTrue(flow.isRunning)
    }

    // MARK: Whether one may start

    func testWhyARunCannotStart() {
        func problem(hangs: Bool = false, busy: Bool = false, mounted: Bool = true, known: Bool = true) -> String? {
            FirmwareRunFlow.startProblem(.update, lastRunHangs: hangs, isBusy: busy, isConnected: mounted,
                                         isKnown: known, hasLive: true, isInDiskMode: false, deviceName: "IPOD")
        }
        XCTAssertNil(problem())
        XCTAssertEqual(problem(hangs: true, busy: true, mounted: false),
                       "The last run is still waiting for the iPod. Unplug it.")
        XCTAssertEqual(problem(mounted: false), "IPOD is not connected. Connect it and try again.")
        XCTAssertEqual(problem(known: false), "CrateDigger is not certain that this is the right iPod. "
                       + "Choose its mounted root again in Preferences > Devices, then press Save.")
        XCTAssertEqual(problem(busy: true), "Another job is still running. Try again once it has finished.")
    }

    /// Update, Remove and the others read some hundred megabytes, which an iPod
    /// does not stand in Apple's disk mode. The way back from a firmware that
    /// does not start reads little, and without one there is only disk mode.
    func testALongRunIsNotStartedInDiskMode() {
        func problem(_ job: FirmwareJob, hasLive: Bool = true, isInDiskMode: Bool = true) -> String? {
            FirmwareRunFlow.startProblem(job, lastRunHangs: false, isBusy: false, isConnected: true, isKnown: true,
                                         hasLive: hasLive, isInDiskMode: isInDiskMode, deviceName: "IPOD")
        }
        let long: [FirmwareJob] = [.update, .add(sourceID: "rockpod"), .add(sourceID: nil), .putBack("a"),
                                   .putBackBeside("a"), .remove(nov)]
        for job in long {
            XCTAssertEqual(problem(job), "IPOD is still in disk mode, where it cannot be read for long. Eject it, hold "
                           + "Menu + Select until the logo shows, connect it again and try once more.", "\(job)")
            XCTAssertNil(problem(job, isInDiskMode: false), "\(job)")
        }
        XCTAssertNil(problem(.putBack("a"), hasLive: false))
        for job in [FirmwareJob.switchTo(nov), .prepareSwitch(nov), .finishSwitch(nov), .removeUnfinished] {
            XCTAssertNil(problem(job), "\(job)")
        }
    }

    func testThePhasesOfEachJob() {
        XCTAssertEqual(FirmwareJob.update.phases,
                       [.downloading, .checkingDisk, .backingUp, .preparing, .checking, .switching])
        XCTAssertEqual(FirmwareJob.switchTo(nov).phases, [.checkingDisk, .checking, .backingUp, .switching])
        XCTAssertEqual(FirmwareJob.putBack("a").phases, [.checkingDisk, .backingUp, .preparing, .checking, .switching])
        XCTAssertEqual(FirmwareJob.remove("a").phases, [.checkingDisk, .backingUp, .removing])
        XCTAssertEqual(FirmwareJob.removeUnfinished.phases, [.checkingDisk, .removing])
    }

    /// The bar's order is the installer's.
    func testThePhasesAreThoseTheInstallerRuns() throws {
        let rig = try FirmwareRig()
        let report = try rig.update()
        XCTAssertEqual([.downloading] + rig.steps.phases, FirmwareJob.update.phases)
        _ = try rig.installer().switchTo(folderName: try XCTUnwrap(report.parkedAs))
        XCTAssertEqual(rig.steps.phases, FirmwareJob.switchTo("").phases)
        let copy = try XCTUnwrap(rig.copies.copies(volumeUUID: rig.volume.uuid).first)
        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        XCTAssertEqual(rig.steps.phases, FirmwareJob.putBack("").phases)
        try rig.installer().remove(folderName: ".rockbox-cd-podbox-20261223")
        XCTAssertEqual(rig.steps.phases, FirmwareJob.remove("").phases)
        try rig.installer().removeUnfinished()
        XCTAssertEqual(rig.steps.phases, FirmwareJob.removeUnfinished.phases)
    }
}
