import XCTest
@testable import CrateDiggerCore

/// Trying another firmware, from the button to its end: it is added, the
/// switch is prepared, the owner restarts the iPod, and the switch is made.
final class FirmwareTryFlowTests: XCTestCase {
    private let nov = ".rockbox-cd-podbox-20261113"
    private let rockPod = ".rockbox-cd-rockpod-20260801"
    private let podBoxName = "PodBox of 13 Nov 2026"
    private let unchanged = "The firmware on IPOD has not changed."
    private let isAdded = "RockPod of 1 Aug 2026 is on IPOD now, beside the one in use. To use it, press Switch To… "
        + "beside it in Preferences > Devices."
    private let toStart = "To start it as before, eject the iPod, then hold Menu + Select until the logo shows."

    private struct NotDone: Error { let stage: FirmwareRunFlow.Stage }

    private func running(_ job: FirmwareJob, _ phases: FirmwarePhase...) -> FirmwareRunFlow {
        var flow = FirmwareRunFlow()
        flow.start(job)
        for phase in phases { flow.show(phase, nil) }
        return flow
    }

    private func added(_ notes: [String] = []) -> Result<FirmwareRunFlow.Outcome, Error> {
        .success(.added(FirmwareAddReport(folderName: rockPod, title: "RockPod", build: "build of 1 Aug 2026", notes: notes)))
    }

    private func switched(removable: [String] = [], isUnused: Bool = false) -> Result<FirmwareRunFlow.Outcome, Error> {
        .success(.switched(FirmwareRunReport(parkedAs: nov, liveTitle: "RockPod", liveBuild: "build of 1 Aug 2026",
                                             notes: [], wasWithoutLive: true, removable: removable, hasAnother: true,
                                             isUnused: isUnused)))
    }

    /// Added, and the run that follows is on.
    private func preparing(_ phases: FirmwarePhase...) -> FirmwareRunFlow {
        var flow = running(.add(sourceID: "rockpod"), .backingUp)
        flow.start(flow.end(added(["Not on this Mac yet."]), on: "IPOD", before: podBoxName)!)
        for phase in phases { flow.show(phase, nil) }
        return flow
    }

    private func atDiskMode(_ notes: [String] = []) -> FirmwareRunFlow {
        var flow = preparing(.checkingDisk, .checking, .backingUp)
        flow.end(.success(.prepared(notes)), on: "IPOD", before: podBoxName)
        return flow
    }

    private var ready: FirmwareDiskModeWait {
        var wait = FirmwareDiskModeWait(before: FirmwareUSBSighting(device: 1, product: "PodBox media player", vendor: "PodBox"))
        wait.ejected()
        wait.see(nil)
        wait.see(FirmwareUSBSighting(device: 2, product: "iPod", vendor: "Apple"))
        return wait
    }

    private func failure(_ flow: FirmwareRunFlow) -> String? {
        if case .failed(let text) = flow.stage { return text }
        return nil
    }

    private func ending(_ flow: FirmwareRunFlow) throws -> FirmwareEnding {
        guard case .done(let ending) = flow.stage else { throw NotDone(stage: flow.stage) }
        return ending
    }

    // MARK: The whole way

    func testFromTheButtonToTheEnd() throws {
        var flow = running(.add(sourceID: "rockpod"), .downloading, .checkingDisk, .preparing, .checking, .backingUp)
        XCTAssertEqual(flow.end(added(), on: "IPOD", before: podBoxName), .prepareSwitch(rockPod))
        XCTAssertTrue(flow.isRunning, "the next one is started at once")
        flow.start(.prepareSwitch(rockPod))
        flow.show(.checking, 0.5)
        XCTAssertNil(flow.end(.success(.prepared(["Small faults."])), on: "IPOD", before: podBoxName))
        XCTAssertEqual(flow.stage, .diskMode(rockPod))

        let next = try XCTUnwrap(flow.goOn(after: ready))
        XCTAssertEqual(next, .finishSwitch(rockPod))
        flow.start(next)
        flow.show(.switching, nil)
        XCTAssertNil(flow.end(switched(removable: ["a"], isUnused: true), on: "IPOD", before: podBoxName))
        let end = try ending(flow)
        XCTAssertEqual(end.title, "IPOD starts RockPod of 1 Aug 2026 from now on")
        XCTAssertEqual(end.lines, [
            "Press Eject, then hold Menu + Select until the logo shows.",
            "PodBox of 13 Nov 2026 is still on the iPod, as it was.",
            "RockPod has a music library of its own. Open Database on the iPod and answer Yes to build it. Your files are "
                + "not touched.",
            "If it does not start: hold Menu + Select until the logo shows, then hold Select + Play. Connect the iPod "
                + "and press Switch To… beside PodBox of 13 Nov 2026 in Preferences > Devices.",
        ])
        XCTAssertEqual(end.notes, ["Small faults."], "what the first half had to say")
        XCTAssertTrue(end.offersEject)
        XCTAssertEqual(end.removable, [], "a removal copies for a minute, which disk mode does not stand")
    }

    /// The owner reads how to come back when the new one does not start, and by
    /// then the iPod is ejected.
    func testTheWayBackStaysAfterTheEject() throws {
        var flow = atDiskMode()
        flow.start(.finishSwitch(rockPod))
        flow.end(switched(), on: "IPOD", before: podBoxName)
        let lines = try ending(flow).lines
        XCTAssertFalse(try ending(flow).afterEject.isEmpty)
        flow.ejected()
        let after = try ending(flow)
        XCTAssertEqual(after.title, "IPOD starts RockPod of 1 Aug 2026 from now on")
        XCTAssertEqual(after.lines, ["Hold Menu + Select until the logo shows."] + lines.dropFirst())
        XCTAssertFalse(after.offersEject)
        XCTAssertTrue(after.afterEject.isEmpty)
        flow.ejected()
        XCTAssertEqual(try ending(flow), after)
    }

    /// The cable came out between the two renames, and the owner pressed Finish.
    /// Or a copy was put back on an iPod that did not start.
    func testAFinishInDiskModeSaysHowToComeBack() throws {
        func end(hasAnother: Bool, isUnused: Bool = false, wasWithoutLive: Bool = true) throws -> FirmwareEnding {
            var flow = running(.switchTo(rockPod))
            flow.end(.success(.installed(FirmwareRunReport(
                parkedAs: nil, liveTitle: "RockPod", liveBuild: "build of 1 Aug 2026", notes: [], wasWithoutLive: wasWithoutLive,
                removable: [], hasAnother: hasAnother, isUnused: isUnused))), on: "IPOD", before: nil)
            return try ending(flow)
        }
        let back = "If it does not start: hold Menu + Select until the logo shows, then hold Select + Play. Connect the iPod "
            + "and press Switch To… beside another one in Preferences > Devices."
        var found = try end(hasAnother: true, isUnused: true)
        XCTAssertEqual(found.lines, ["Press Eject, then hold Menu + Select until the logo shows.",
                                     FirmwareFixtures.source("rockpod").musicNote, back])
        XCTAssertEqual(found.afterEject.first, "Hold Menu + Select until the logo shows.")
        found = try end(hasAnother: true)
        XCTAssertEqual(found.lines.count, 2)
        XCTAssertEqual(try end(hasAnother: false).lines.count, 1, "there is no other")
        XCTAssertTrue(try end(hasAnother: false).afterEject.isEmpty)
        XCTAssertFalse(try end(hasAnother: true, wasWithoutLive: false).lines.contains(back), "an update restarts by itself")
    }

    /// PodBox has its library: it must not read as if that were gone.
    func testSwitchingBackDoesNotSpeakOfANewLibrary() throws {
        var flow = running(.prepareSwitch(nov))
        flow.end(.success(.prepared([])), on: "IPOD", before: "RockPod of 1 Aug 2026")
        flow.start(try XCTUnwrap(flow.goOn(after: ready)))
        flow.end(.success(.switched(FirmwareRunReport(
            parkedAs: rockPod, liveTitle: "PodBox", liveBuild: "build of 13 Nov 2026", notes: [], wasWithoutLive: true,
            removable: [], hasAnother: true, isUnused: false))), on: "IPOD", before: "RockPod of 1 Aug 2026")
        XCTAssertFalse(try ending(flow).lines.joined().contains("library"))
        XCTAssertTrue(try XCTUnwrap(ending(flow).lines.last).contains("beside RockPod of 1 Aug 2026"))
    }

    func testTheWayBackHasAlwaysAName() throws {
        for before in [nil, "RockPod of 1 Aug 2026"] {
            var flow = atDiskMode()
            flow.start(.finishSwitch(rockPod))
            flow.end(switched(), on: "IPOD", before: before)
            XCTAssertTrue(try XCTUnwrap(ending(flow).lines.last).contains("beside the one you used until now in"))
        }
    }

    // MARK: The phases

    func testThePhasesOfEachJob() {
        XCTAssertEqual(FirmwareJob.add(sourceID: "rockpod").phases,
                       [.downloading, .checkingDisk, .preparing, .checking, .backingUp])
        XCTAssertEqual(FirmwareJob.add(sourceID: nil).phases, [.checkingDisk, .preparing, .checking, .backingUp],
                       "a zip the owner picked is on the Mac")
        XCTAssertEqual(FirmwareJob.prepareSwitch(nov).phases, [.checkingDisk, .checking, .backingUp])
        XCTAssertEqual(FirmwareJob.finishSwitch(nov).phases, [.checking, .backingUp, .switching])
    }

    /// The bar's order is the installer's.
    func testThePhasesAreThoseTheInstallerRuns() throws {
        let rig = try FirmwareRig()
        let report = try rig.add()
        XCTAssertEqual(rig.steps.phases, FirmwareJob.add(sourceID: nil).phases)
        try rig.installer().prepareSwitch(folderName: report.folderName, isFirmwareRunning: true)
        XCTAssertEqual(rig.steps.phases, FirmwareJob.prepareSwitch("").phases)
        _ = try rig.installer().finishSwitch(folderName: report.folderName)
        XCTAssertEqual(rig.steps.phases, FirmwareJob.finishSwitch("").phases)
    }

    // MARK: Waiting for disk mode

    func testNothingRunsWhileTheOwnerRestartsTheIPod() {
        var flow = atDiskMode()
        XCTAssertFalse(flow.isRunning)
        XCTAssertFalse(flow.canStop)
        XCTAssertTrue(flow.canClose)
        XCTAssertFalse(flow.keepsTheAppOpen)
        XCTAssertNil(flow.stopLine)
        // It is away as long as it likes, which is no silence.
        flow.noAnswer()
        XCTAssertFalse(flow.isWithoutAnswer)
        flow.show(.checking, 0.5) // a late report of the first half
        flow.cameBack(on: "IPOD", hasFirmware: true)
        flow.stop(.owner)
        flow.stop(.quit)
        XCTAssertEqual(flow.stage, .diskMode(rockPod))
        flow.askAgain()
        XCTAssertEqual(flow.stage, .asking)
    }

    func testContinueNeedsAnIPodInDiskMode() {
        let flow = atDiskMode()
        var wait = FirmwareDiskModeWait(before: nil)
        XCTAssertNil(flow.goOn(after: wait))
        wait.ejected()
        XCTAssertNil(flow.goOn(after: wait))
        XCTAssertNil(preparing().goOn(after: ready), "nothing to go on with")
        XCTAssertNil(FirmwareRunFlow().goOn(after: ready))
    }

    /// The whole restart again, for a job that ends in a second?
    func testAContinueThatCannotStartKeepsItsPlace() throws {
        var flow = atDiskMode()
        flow.refuse("Another job is still running.")
        XCTAssertEqual(flow.stage, .diskMode(rockPod))
        XCTAssertEqual(flow.refusal, "Another job is still running.")
        flow.start(try XCTUnwrap(flow.goOn(after: ready)))
        XCTAssertNil(flow.refusal)
    }

    /// A Mac that slept has lost the USB bus, so an iPod that never restarted
    /// comes back as a new connection too.
    func testSleepEndsTheWait() {
        var flow = atDiskMode()
        flow.stop(.sleep)
        XCTAssertEqual(failure(flow), "The Mac went to sleep, so CrateDigger cannot tell any more whether IPOD was "
                       + "restarted. \(unchanged) \(toStart) Press Try Again to begin the switch anew. \(isAdded)")
        XCTAssertNil(flow.goOn(after: ready))
        XCTAssertEqual(flow.again(.tryAnother, installs: []), .switchTo(rockPod))
    }

    // MARK: Cancel and sleep

    /// Its last phase only makes the copy on the Mac: stopped there, the
    /// installer has done its work, and nothing goes on by itself.
    func testAStopAfterItWasAddedEndsThere() throws {
        for reason in [FirmwareRunFlow.StopReason.owner, .quit, .sleep] {
            var flow = running(.add(sourceID: "rockpod"), .backingUp)
            flow.stop(reason)
            XCTAssertNil(flow.end(added(["No copy yet."]), on: "IPOD", before: podBoxName))
            let end = try ending(flow)
            XCTAssertEqual(end.title, "RockPod of 1 Aug 2026 is on IPOD")
            XCTAssertEqual(end.lines, ["It is not in use yet: IPOD still starts PodBox of 13 Nov 2026.",
                                       "To use it, press Switch To… beside it in Preferences > Devices."])
            XCTAssertEqual(end.notes, ["No copy yet."])
            XCTAssertFalse(end.offersEject)
        }
    }

    func testAStopWhileItIsAddedChangesNothing() {
        var flow = running(.add(sourceID: nil), .preparing)
        XCTAssertTrue(flow.canStop)
        flow.stop(.owner)
        flow.end(.failure(CancellationError()), on: "IPOD", before: podBoxName)
        XCTAssertEqual(failure(flow), "Stopped. " + unchanged)
        XCTAssertEqual(flow.again(.tryAnother, installs: []), .tryAnother)
    }

    /// Adding it once more would only say that it is there.
    func testAStopWhileTheSwitchIsPreparedSaysWhatIsThere() {
        var flow = preparing(.backingUp)
        flow.stop(.owner)
        flow.end(.failure(CancellationError()), on: "IPOD", before: podBoxName)
        XCTAssertEqual(failure(flow), "Stopped. \(unchanged) \(isAdded)")
        XCTAssertEqual(flow.again(.tryAnother, installs: []), .switchTo(rockPod))
        flow = preparing(.backingUp)
        flow.stop(.sleep)
        flow.end(.failure(CancellationError()), on: "IPOD", before: podBoxName)
        XCTAssertEqual(failure(flow), "The Mac went to sleep, so CrateDigger stopped. \(unchanged) \(isAdded)")
    }

    /// The iPod would be ejected under the hands of somebody who said stop.
    func testAStopThatCameTooLateDoesNotEject() {
        for (reason, start) in [(FirmwareRunFlow.StopReason.owner, "Stopped."),
                                (.sleep, "The Mac went to sleep, so CrateDigger stopped.")] {
            var flow = running(.prepareSwitch(nov), .backingUp)
            flow.stop(reason)
            flow.end(.success(.prepared([])), on: "IPOD", before: podBoxName)
            XCTAssertEqual(failure(flow), "\(start) \(unchanged)")
        }
    }

    func testCancelInTheSecondHalfSaysHowToStartTheIPod() {
        var flow = atDiskMode()
        flow.start(.finishSwitch(rockPod))
        flow.show(.backingUp, nil)
        XCTAssertTrue(flow.canStop)
        flow.stop(.owner)
        flow.end(.failure(CancellationError()), on: "IPOD", before: podBoxName)
        XCTAssertEqual(failure(flow), "Stopped. \(unchanged) \(toStart)")
        XCTAssertEqual(flow.again(.tryAnother, installs: []), .switchTo(rockPod))
        XCTAssertEqual(flow.again(.switchTo(rockPod), installs: []), .switchTo(rockPod))
    }

    // MARK: An iPod that hangs

    func testAnIPodThatHangsCanBeLeftInEveryRun() {
        let advice = "The iPod stopped answering. Unplug it, hold Menu + Select until the logo shows, and connect it again. "
        var second = atDiskMode()
        second.start(.finishSwitch(rockPod))
        second.show(.checking, nil)
        for var flow in [running(.add(sourceID: "rockpod"), .preparing), preparing(.checking), second] {
            flow.noAnswer()
            XCTAssertTrue(flow.canClose)
            XCTAssertFalse(flow.canStop)
            XCTAssertFalse(flow.keepsTheAppOpen)
            XCTAssertEqual(flow.noAnswerLine(on: "IPOD"), advice + unchanged)
        }
        second.show(.switching, nil)
        XCTAssertFalse(second.canStop)
        second.noAnswer()
        XCTAssertEqual(second.noAnswerLine(on: "IPOD"), advice + "CrateDigger will show what is left to do.")
    }

    /// The sheet is closed, and the run ended all the same.
    func testWhatIsToldOfARunThatWasGivenUp() {
        func news(_ result: Result<FirmwareRunFlow.Outcome, Error>) -> FirmwareEnding? {
            FirmwareEnding.afterClose(result, deviceName: "IPOD", before: podBoxName)
        }
        XCTAssertEqual(news(added())?.title, "RockPod of 1 Aug 2026 is on IPOD")
        XCTAssertEqual(news(switched())?.title, "IPOD starts RockPod of 1 Aug 2026 from now on")
        XCTAssertNil(news(.success(.prepared(["A note."]))))
    }

    // MARK: Failures and the question

    func testAFolderNothingVouchesForIsAskedAbout() {
        let unproven = FirmwareInstallError.unproven(".rockbox_backup")
        var flow = running(.prepareSwitch(".rockbox_backup"), .checking)
        flow.end(.failure(unproven), on: "IPOD", before: podBoxName)
        XCTAssertEqual(flow.stage, .question(.unproven(".rockbox_backup")))
        XCTAssertEqual(flow.answer(goesOn: true), .prepareSwitch(".rockbox_backup", acceptsUnproven: true))
        flow.start(.prepareSwitch(".rockbox_backup", acceptsUnproven: true))
        flow.end(.failure(unproven), on: "IPOD", before: podBoxName)
        XCTAssertNotNil(failure(flow), "asked once")
    }

    /// Never to remove the only one there is, nor that a copy exists when
    /// nobody knows of one.
    func testADamagedFolderIsSentToItsCopy() {
        let ifAny = "If this Mac has a copy of it, press Put Back a Copy… in Preferences > Devices."
        let use = "Press Put Back a Copy… in Preferences > Devices to use that copy instead."
        for (problem, reason, advice) in [
            (FirmwareFolderProblem.damagedImage, "rockbox.ipod in this folder is damaged, so the iPod could not start it.", ifAny),
            (.differsFromCopy(["a"]), "a is not what CrateDigger copied from this folder to the Mac, so the folder may be damaged.", use),
        ] {
            for (job, state) in [(FirmwareJob.prepareSwitch(nov), unchanged), (.switchTo(nov), unchanged)] {
                var flow = running(job, .checking)
                flow.end(.failure(problem), on: "IPOD", before: "RockPod of 1 Aug 2026")
                XCTAssertEqual(failure(flow), "\(reason) \(advice) \(state)")
            }
            var flow = atDiskMode()
            flow.start(.finishSwitch(rockPod))
            flow.end(.failure(problem), on: "IPOD", before: podBoxName)
            XCTAssertEqual(failure(flow), "\(reason) \(advice) \(unchanged) \(toStart)")
        }
        var flow = running(.prepareSwitch(nov), .checking)
        flow.end(.failure(FirmwareFolderProblem.otherModel("ipod6g")), on: "IPOD", before: nil)
        XCTAssertEqual(failure(flow), "This firmware is for the iPod Classic, not for this iPod. Choose another one. " + unchanged)
    }

    /// An iPod that is gone, hangs or may be without a firmware has its own words.
    func testTheRestartIsOnlyToldOfAnIPodThatIsStillThere() {
        func text(_ error: Error) -> String {
            var flow = atDiskMode()
            flow.start(.finishSwitch(rockPod))
            flow.end(.failure(error), on: "IPOD", before: podBoxName)
            return failure(flow) ?? ""
        }
        XCTAssertTrue(text(FirmwareVolumeError.inUse).hasSuffix(toStart))
        XCTAssertTrue(text(FirmwareInstallError.changedTooMuch(device: "IPOD")).hasSuffix(toStart))
        for error in [FirmwareVolumeError.gone, .notMounted, .otherVolume, .noAnswer] {
            XCTAssertTrue(text(error).hasSuffix(unchanged), "\(error)")
        }
        for error in [FirmwareInstallError.withoutFirmware(device: "IPOD"), .unconfirmed(device: "IPOD")] {
            XCTAssertEqual(text(error), error.localizedDescription)
        }
    }

    // MARK: Which way a folder goes live

    /// A copy of another firmware goes the way of one that is added.
    func testACopyOfAnotherFirmwareGoesBesideTheOneInUse() throws {
        let podBox = FirmwareInstall.make(), unknown = FirmwareInstall.make(".rockbox", "-260811", flavour: .unknownRockbox)
        func job(_ copy: FirmwareCopy, _ live: FirmwareInstall?) -> FirmwareJob { .puttingBack(copy, live: live) }
        XCTAssertEqual(job(.make("a"), podBox), .putBack("a"))
        XCTAssertEqual(job(.make("a", source: "rockpod"), nil), .putBack("a"))
        XCTAssertEqual(job(.make("a", source: "rockpod"), podBox), .putBackBeside("a"))
        XCTAssertEqual(job(.make("a", source: nil), podBox), .putBackBeside("a"))
        XCTAssertEqual(job(.make("a"), unknown), .putBackBeside("a"))
        XCTAssertEqual(job(.make("a", source: nil, build: "-260811"), unknown), .putBackBeside("a"),
                       "two of unknown makers need not be one")

        var flow = running(.putBackBeside("a"), .checkingDisk, .preparing, .checking, .backingUp)
        XCTAssertEqual(flow.end(added(), on: "IPOD", before: podBoxName), .prepareSwitch(rockPod))
        flow.start(.prepareSwitch(rockPod))
        XCTAssertEqual(flow.again(.putBackACopy, installs: []), .switchTo(rockPod), "it is there now")
        flow.end(.success(.prepared([])), on: "IPOD", before: podBoxName)
        flow.start(try XCTUnwrap(flow.goOn(after: ready)))
        flow.end(switched(), on: "IPOD", before: podBoxName)
        XCTAssertFalse(try ending(flow).lines.joined().contains("library"), "it has the one it had")
    }

    func testAnotherFirmwareGoesByWayOfDiskMode() {
        let podBox = FirmwareInstall.make(), older = FirmwareInstall.make(nov)
        let august = FirmwareInstall.make(".rockbox_backup", "fd8d6f10a1-260811", flavour: .unknownRockbox)
        let all = [podBox, older, august]
        XCTAssertEqual(FirmwareJob.switching(to: nov, installs: all), .switchTo(nov))
        XCTAssertEqual(FirmwareJob.switching(to: august.folderName, installs: all), .prepareSwitch(august.folderName))
        XCTAssertEqual(FirmwareJob.switching(to: rockPod, installs: all), .prepareSwitch(rockPod), "it was only just added")
        // Two whose maker nobody knows are not of one maker.
        let unknown = FirmwareInstall.make(".rockbox", "-260811", flavour: .unknownRockbox)
        XCTAssertEqual(FirmwareJob.switching(to: august.folderName, installs: [unknown, august]),
                       .prepareSwitch(august.folderName))
        // Without one in use the iPod is in disk mode already.
        XCTAssertEqual(FirmwareJob.switching(to: august.folderName, installs: [older, august]), .switchTo(august.folderName))
    }
}
