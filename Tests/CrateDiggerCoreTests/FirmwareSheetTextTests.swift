import XCTest
@testable import CrateDiggerCore

/// Every sentence of the firmware sheet.
final class FirmwareSheetTextTests: XCTestCase {
    private let nov = ".rockbox-cd-podbox-20261113"
    private let live = FirmwareInstall.make(".rockbox", "-261223")
    private var installs: [FirmwareInstall] { [live, .make(nov), .make(".rockbox_old", "-260811", flavour: .unknownRockbox)] }

    private func asking(_ action: FirmwareAction, installs: [FirmwareInstall]? = nil,
                        situation: FirmwareSituation? = .calm) -> FirmwareSheetText.Asking {
        FirmwareSheetText.asking(action, installs: installs ?? self.installs, copies: [], situation: situation,
                                 deviceName: "IPOD")
    }

    // MARK: Names

    func testNames() {
        XCTAssertEqual(FirmwareText.name(of: live), "PodBox of 23 Dec 2026")
        XCTAssertEqual(FirmwareText.name(of: .make(".rockbox", "3.0.1")), "PodBox 3.0.1")
        XCTAssertEqual(FirmwareText.name(of: .make(".rockbox", nil)), "PodBox")
        XCTAssertEqual(FirmwareText.name(of: installs[2]), "Unknown Rockbox build of 11 Aug 2026")
        XCTAssertEqual(FirmwareText.name(of: FirmwareCopy.make()), "PodBox of 13 Nov 2026")
        XCTAssertEqual(FirmwareText.name(of: FirmwareCopy.make(day: nil)), "PodBox")
        XCTAssertEqual(FirmwareText.mark(of: live), "23 Dec 2026")
        XCTAssertNil(FirmwareText.mark(of: .make(".rockbox", nil)))
        XCTAssertEqual(FirmwareText.mark(of: FirmwareFixtures.release()), "23 Dec 2026")
        XCTAssertEqual(FirmwareText.name(of: FirmwareFixtures.release()), "PodBox of 23 Dec 2026")
    }

    // MARK: What is asked

    func testUpdate() {
        let text = asking(.update)
        XCTAssertEqual(text.title, "Update PodBox on IPOD?")
        XCTAssertEqual(text.lines, ["Music and playlists are not touched. Keep the iPod plugged in."])
        XCTAssertEqual(text.button, "Back Up and Update")
    }

    func testGoBack() {
        let text = asking(.goBack(nov))
        XCTAssertEqual(text.title, "Go back to PodBox of 13 Nov 2026?")
        XCTAssertEqual(text.lines, ["Settings and plays made since the update stay with the newer version, and are "
                                    + "there again when you switch to it.",
                                    "A full copy of what is in use goes to this Mac first.",
                                    "Music and playlists are not touched. Keep the iPod plugged in."])
        XCTAssertEqual(text.button, "Go Back")
    }

    /// After an older copy was put back, the one before is the newer build.
    func testGoBackToANewerOneSpeaksOfNoUpdate() {
        let older = FirmwareInstall.make(".rockbox", "-261010")
        for target in [FirmwareInstall.make(nov), .make(nov, "3.0.1")] {
            let text = asking(.goBack(nov), installs: [older, target])
            XCTAssertEqual(text.lines[0], "It has the settings and plays it had when it was last in use. Those of "
                           + "PodBox of 10 Oct 2026 stay with that one, and are there again when you switch back.")
            XCTAssertEqual(text.button, "Go Back")
        }
    }

    /// An iPod that could not be looked at is not one without a firmware.
    func testWithoutALookNothingIsSaidOfTheFirmware() {
        for action in [FirmwareAction.finish, .putBackACopy] {
            let text = asking(action, installs: [], situation: nil)
            XCTAssertTrue(text.lines[0].contains("could not look"), "\(text)")
            XCTAssertFalse(text.lines.joined().contains("has no firmware"), "\(text)")
            XCTAssertFalse(text.title.contains("not finished"), "\(text)")
        }
    }

    /// Put Back a Copy leaves two installs of one build on the iPod.
    func testTwoOfOneBuildAreToldApart() {
        let live = FirmwareInstall.make(), two = [nov, nov + "-2"]
        let all = [live] + two.map { .make($0) }
        let text = FirmwareSheetText.asking(.remove(two), installs: all, copies: [.make("a", parkedAs: nov)],
                                            situation: .calm, deviceName: "IPOD")
        XCTAssertTrue(text.lines[0].hasPrefix("PodBox of 13 Nov 2026 (used until 25 Dec 2026, "), text.lines[0])
        XCTAssertTrue(text.lines[0].hasSuffix(", PodBox of 13 Nov 2026 (1)"), text.lines[0])
        let turn = FirmwareSheetText.asking(.switchTo(nov), installs: all, copies: [], situation: .calm, deviceName: "IPOD")
        XCTAssertTrue(turn.lines[0].contains("PodBox of 13 Nov 2026 (in use now)"), turn.lines[0])
    }

    func testSwitchTo() {
        let text = asking(.switchTo(nov))
        XCTAssertEqual(text.title, "Switch to PodBox of 13 Nov 2026?")
        XCTAssertEqual(text.lines[0], "It has the settings and plays it had when it was last in use. Those of PodBox "
                       + "of 23 Dec 2026 stay with that one, and are there again when you switch back.")
        XCTAssertEqual(text.button, "Switch")
    }

    // MARK: Another firmware

    private let rockPod = ".rockbox-cd-rockpod-20260801"

    private func rockPodInstall(_ files: [String] = ["rockbox.ipod"], source: String? = "rockpod") -> FirmwareInstall {
        let receipt = FirmwareReceipt(
            installID: UUID(), sourceID: source, build: "0a3446e729-260801", packageSHA256: "ef", imageSHA256: "00",
            builtFrom: nil, builtFromImageSHA256: nil, files: files.map { .init(path: $0, size: 1, sha256: "00") })
        return .make(rockPod, "0a3446e729-260801", flavour: .stockRockbox, receipt: receipt)
    }

    func testTryAnother() {
        let text = asking(.tryAnother)
        XCTAssertEqual(text.title, "Try another firmware on IPOD?")
        XCTAssertEqual(text.lines, [
            "It starts with its own settings and an empty library of its own.",
            "Your music and playlists are shared by every firmware.",
            "PodBox stays on the iPod as it is. Switch back at any time.",
            "It is put on the iPod beside PodBox first. Then CrateDigger ejects the iPod, and this sheet shows how to "
                + "restart it for the switch.",
            "If it does not start: hold Menu + Select until the logo shows, then hold Select + Play. Connect the iPod and "
                + "press Switch To… beside PodBox of 23 Dec 2026 in Preferences > Devices.",
            "Keep the iPod plugged in.",
        ])
        XCTAssertEqual(text.button, "Add and Switch")
        let unknown = asking(.tryAnother, installs: [.make(".rockbox", "-260811", flavour: .unknownRockbox)])
        XCTAssertEqual(unknown.lines[2], "What is in use now stays on the iPod as it is. Switch back at any time.")
        XCTAssertTrue(unknown.lines[3].hasPrefix("It is put on the iPod beside what is in use now first."), unknown.lines[3])
    }

    /// It says that the iPod has to be restarted before the owner says yes.
    func testSwitchToAnotherFirmware() {
        let text = asking(.switchTo(".rockbox_old"))
        XCTAssertEqual(text.title, "Switch to Unknown Rockbox build of 11 Aug 2026?")
        XCTAssertEqual(text.lines, [
            "It has the settings and plays it had when it was last in use. Those of PodBox of 23 Dec 2026 stay with that "
                + "one, and are there again when you switch back.",
            "A full copy of what is in use goes to this Mac first.",
            "Then CrateDigger ejects the iPod, and this sheet shows how to restart it for the switch.",
            "Music and playlists are not touched. Keep the iPod plugged in.",
        ])
        XCTAssertEqual(asking(.switchTo(nov)).lines.count, 3, "another build of the same firmware needs no restart by hand")
    }

    /// One that was only added has never been in use.
    func testSwitchToAFirmwareThatWasNeverUsed() {
        func first(_ install: FirmwareInstall, holding files: [String]) -> String {
            let copy = FirmwareCopy.make("a", source: install.sourceID, parkedAs: rockPod, installID: install.receipt?.installID,
                                         files: files)
            return FirmwareSheetText.asking(.switchTo(rockPod), installs: [live, install], copies: [copy], situation: .calm,
                                            deviceName: "IPOD").lines[0]
        }
        let stays = "Settings and plays of PodBox of 23 Dec 2026 stay with that one, and are there again when you switch back."
        let added = ["rockbox.ipod", "database.ignore", "cratedigger.json"]
        XCTAssertEqual(first(rockPodInstall(), holding: added),
                       "It starts with its own settings. " + FirmwareFixtures.source("rockpod").musicNote + " " + stays)
        XCTAssertEqual(first(rockPodInstall(source: nil), holding: added),
                       "It starts with its own settings and an empty library of its own. " + stays)
        XCTAssertTrue(first(rockPodInstall(), holding: added + ["config.cfg"]).hasPrefix("It has the settings and plays"))
    }

    // MARK: The wait for disk mode

    private func diskMode(_ step: FirmwareDiskModeWait.Step, live: FirmwareInstall? = .make()) -> FirmwareSheetText.DiskMode {
        FirmwareSheetText.diskMode(step, live: live, deviceName: "IPOD")
    }

    func testTheThreeSteps() {
        let text = diskMode(.restarting)
        XCTAssertEqual(text.title, "Restart IPOD for the switch")
        XCTAssertEqual(text.steps.map(\.text), [
            "CrateDigger ejects the iPod. Leave the cable in and wait until it shows its menu, or that it can be disconnected.",
            "Hold Menu + Select until the logo shows, then hold Select + Play.",
            "The iPod shows “Do not disconnect”. Press Continue.",
        ])
        XCTAssertEqual(text.closing, "The firmware on IPOD has not changed yet, so you can close this and switch another "
                       + "time. To use the iPod then, eject it if it is connected, and hold Menu + Select until the logo shows.")
    }

    func testEachStepOfTheWaitSaysWhatToDo() {
        typealias Text = FirmwareSheetText.DiskMode
        func check(_ step: FirmwareDiskModeWait.Step, _ states: [FirmwareRunFlow.Row.State], _ line: String,
                   _ press: Text.Press, _ button: String, isOn: Bool, at: UInt = #line) {
            let text = diskMode(step)
            XCTAssertEqual(text.steps.map(\.state), states, line: at)
            XCTAssertEqual(text.line, line, line: at)
            XCTAssertEqual(text.press, press, line: at)
            XCTAssertEqual(text.button, button, line: at)
            XCTAssertEqual(text.isOn, isOn, line: at)
        }
        check(.ejecting, [.now, .waiting, .waiting], "CrateDigger is ejecting IPOD.", .goOn, "Continue", isOn: false)
        check(.restarting, [.done, .now, .waiting],
              "Waiting for IPOD to come back. If nothing happens for a minute, check the cable, then do step 2 again.",
              .goOn, "Continue", isOn: false)
        check(.stillFirmware("PodBox"), [.now, .waiting, .waiting],
              "IPOD started PodBox again, so nothing was switched. Press Eject Again and go through the steps once more. "
                  + "Hold Select + Play as soon as the logo shows.", .ejectAgain, "Eject Again", isOn: true)
        check(.gaveUpEject("Another app is using the iPod. Close it and try again."), [.now, .waiting, .waiting],
              "IPOD was not ejected. Another app is using the iPod. Close it and try again.",
              .ejectAgain, "Eject Again", isOn: true)
        check(.gaveUpEject("Busy"), [.now, .waiting, .waiting], "IPOD was not ejected. Busy.",
              .ejectAgain, "Eject Again", isOn: true)
        check(.ready, [.done, .done, .now], "IPOD is connected again. Press Continue if it shows “Do not disconnect”. "
              + "If it shows anything else, do step 2 again.", .goOn, "Continue", isOn: true)
    }

    /// RockPod calls itself Rockbox on USB. The owner knows it as RockPod.
    func testAFirmwareThatStartedAgainHasTheNameTheOwnerKnows() {
        let rockPod = FirmwareInstall.make(".rockbox", flavour: .stockRockbox, receipt: .make(package: "ab", source: "rockpod"))
        let unknown = FirmwareInstall.make(".rockbox", flavour: .unknownRockbox)
        XCTAssertTrue(diskMode(.stillFirmware("Rockbox"), live: rockPod).line.hasPrefix("IPOD started RockPod again"))
        XCTAssertTrue(diskMode(.stillFirmware("Rockbox"), live: unknown).line.hasPrefix("IPOD started Rockbox again"))
        XCTAssertTrue(diskMode(.stillFirmware("Rockbox"), live: nil).line.hasPrefix("IPOD started Rockbox again"))
    }

    /// Return must not say it for the owner.
    func testOnlyTheOwnerCanTellWhetherRockWheelStarted() {
        let rockWheel = FirmwareInstall.make(".rockbox", flavour: .stockRockbox, receipt: .make(package: "ab", source: "rockwheel"))
        let text = diskMode(.unsure, live: rockWheel)
        XCTAssertEqual(text.line, "IPOD is connected again, but CrateDigger cannot tell whether RockWheel started: both show "
                       + "“Do not disconnect”. If you saw its logo or its menu, or if you are not sure, press Eject Again and "
                       + "go through the steps once more. If the iPod went straight to “Do not disconnect”, press "
                       + "It Went Straight There.")
        XCTAssertEqual(text.steps.last?.text, "The iPod shows “Do not disconnect”.", "there is no Continue to press")
        XCTAssertTrue(diskMode(.unsure, live: nil).line.hasSuffix("press It Went Straight There."))
        XCTAssertEqual(text.press, .ejectAgain)
        XCTAssertEqual(text.button, "Eject Again")
        XCTAssertTrue(text.isOn)
        XCTAssertEqual(text.didNotStart, "It Went Straight There")
        XCTAssertEqual(diskMode(.unsure, live: nil).didNotStart, "It Went Straight There")
        XCTAssertNil(diskMode(.ready).didNotStart)
    }

    // MARK: Copies of another firmware

    func testACopyOfAnotherFirmwareSaysThatItTakesARestart() {
        let copy = FirmwareCopy.make(source: "rockpod", title: "RockPod")
        func asking(_ copy: FirmwareCopy, installs: [FirmwareInstall] = [.make()]) -> FirmwareSheetText.Asking {
            FirmwareSheetText.asking(.putBackACopy, installs: installs, copies: [copy], situation: .empty, chosenCopy: copy,
                                     deviceName: "IPOD")
        }
        let text = asking(copy)
        XCTAssertEqual(text.button, "Put Back and Switch")
        XCTAssertEqual(text.lines, [
            "What is in use now is copied to this Mac first and stays on the iPod beside it, with its settings and plays.",
            "This copy is of another firmware than the one in use, so it is put on the iPod beside that one first. Then "
                + "CrateDigger ejects the iPod, and this sheet shows how to restart it for the switch.",
            "Music and playlists are not touched. Keep the iPod plugged in.",
        ])
        XCTAssertEqual(asking(.make()).button, "Put Back")
        XCTAssertEqual(asking(copy, installs: []).button, "Put Back", "with none in place nothing is in the way")
    }

    func testRemove() {
        var text = asking(.remove([nov]))
        XCTAssertEqual(text.title, "Remove PodBox of 13 Nov 2026 from IPOD?")
        XCTAssertEqual(text.lines, ["A full copy goes to this Mac first, so it can be put back. The firmware in use "
                                    + "is not touched."])
        XCTAssertEqual(text.button, "Remove")
        text = asking(.remove([nov, ".rockbox_old"]))
        XCTAssertEqual(text.title, "Remove 2 older firmwares from IPOD?")
        XCTAssertEqual(text.lines[0], "PodBox of 13 Nov 2026, Unknown Rockbox build of 11 Aug 2026")
        XCTAssertEqual(text.lines[1], "A full copy of each goes to this Mac first, so it can be put back. The "
                       + "firmware in use is not touched.")
    }

    func testPutBackACopy() {
        var text = asking(.putBackACopy)
        XCTAssertEqual(text.title, "Put back a copy on IPOD?")
        XCTAssertEqual(text.lines, ["What is in use now is copied to this Mac first and stays on the iPod beside it, "
                                    + "with its settings and plays.",
                                    "Music and playlists are not touched. Keep the iPod plugged in."])
        XCTAssertEqual(text.button, "Put Back")
        text = asking(.putBackACopy, installs: [], situation: .empty)
        XCTAssertEqual(text.lines[0], "IPOD has no firmware in place now, so nothing is replaced. If the run stops "
                       + "half way, start it again: it goes on where it was.")
    }

    func testUnfinished() {
        var text = asking(.finish, situation: .decide(.init(hasLive: true, hasNew: true), record: nil))
        XCTAssertEqual(text.title, "The firmware on IPOD is not finished")
        XCTAssertEqual(text.lines, ["The last run was cut off. IPOD still starts the firmware it had. "
                                    + "Nothing happens until you choose."])
        XCTAssertNil(text.button)
        text = asking(.finish, installs: [.make(nov)], situation: .decide(.init(parked: [nov]), record: nil))
        XCTAssertEqual(text.lines, ["IPOD has no firmware in place now, so it does not start. Your music is not "
                                    + "touched. Nothing happens until you choose."])
        text = asking(.finish, situation: .decide(.init(hasLive: true, hasNew: true, hasRootImage: true), record: nil))
        XCTAssertEqual(text.lines.last, FirmwareText.rootImageNote)
        text = asking(.finish)
        XCTAssertEqual(text.title, "The firmware on IPOD is in order")
        XCTAssertEqual(text.lines, ["There is nothing left to do."])
    }

    // MARK: The update's rows

    /// The owner: "I'd like EQ and other custom presets never overwritten or lost".
    func testWhatStaysTheOwners() {
        for word in ["EQ", "sound profiles", "themes and their options", "settings", "menus", "plays", "bookmarks",
                     "game scores", "never overwritten or lost"] {
            XCTAssertTrue(FirmwareSheetText.staysYours.contains(word), word)
        }
    }

    func testTheOtherRows() {
        XCTAssertEqual(FirmwareSheetText.firstRow(bytes: 166_000_000), "A full copy goes to this Mac (166 MB).")
        XCTAssertEqual(FirmwareSheetText.replacedRow("PodBox"), "PodBox's own files.")
        XCTAssertEqual(FirmwareSheetText.editedLine(nil, sourceName: "PodBox"),
                       "If you changed one of PodBox's own files, your change stays with the version you have now.")
        XCTAssertNil(FirmwareSheetText.editedLine([], sourceName: "PodBox"))
        XCTAssertEqual(FirmwareSheetText.editedLine(["tagnavi.config"], sourceName: "PodBox"),
                       "You changed tagnavi.config. Your change stays with the version you have now.")
        XCTAssertEqual(FirmwareSheetText.editedLine(["a", "b", "c", "d", "e"], sourceName: "PodBox"),
                       "You changed a, b, c and 2 more. Your changes stay with the version you have now.")
    }

    /// With a box ticked, a theme's own files are replaced too.
    func testChangesInAThemeAreNamed() {
        XCTAssertNil(FirmwareSheetText.editedThemesLine([]))
        XCTAssertEqual(FirmwareSheetText.editedThemesLine(["wps/jive.wps"]), "You changed wps/jive.wps. If its theme "
                       + "gets its newest version, your change stays with the version you have now.")
        XCTAssertEqual(FirmwareSheetText.editedThemesLine(nil), "If you changed a file of a theme that gets its newest "
                       + "version, your change stays with the version you have now.")
    }

    func testThemesFromElsewhere() {
        XCTAssertNil(FirmwareSheetText.otherThemesLine([], source: FirmwareFixtures.source("podbox")))
        XCTAssertEqual(FirmwareSheetText.otherThemesLine(["Mine"], source: FirmwareFixtures.source("podbox")),
                       "Mine: made for an older PodBox. If it looks wrong, choose Scrim.")
        XCTAssertEqual(FirmwareSheetText.otherThemesLine(["Mine", "Yours"], source: FirmwareFixtures.source("rockpod")),
                       "Mine, Yours: made for an older RockPod. If one looks wrong, choose another theme.")
    }

    func testAThemeThatStays() {
        XCTAssertEqual(FirmwareSheetText.themeStays("Jive", FirmwareDownloadError.damaged),
                       "Jive stays as it was. The download is damaged or was replaced. Try again.")
    }

    func testAnotherReleaseMeanwhile() {
        XCTAssertEqual(FirmwareSheetText.releaseChanged(FirmwareFixtures.release()),
                       "PodBox published another build just now, of 23 Dec 2026. Look it over, then press again.")
    }

    func testPlaysThatWaitOnTheIPod() {
        XCTAssertNil(FirmwareSheetText.playsLine(0))
        XCTAssertEqual(FirmwareSheetText.playsLine(1), "1 play on the iPod is not in your library yet. Import it first: "
                       + "it stays with the version in use now.")
        XCTAssertEqual(FirmwareSheetText.playsLine(38), "38 plays on the iPod are not in your library yet. Import them "
                       + "first: they stay with the version in use now.")
    }

    func testTheCheckCountsOnceItIsSaved() {
        XCTAssertNil(FirmwareSheetText.checkCaption(isTicked: true, isSaved: true))
        XCTAssertNil(FirmwareSheetText.checkCaption(isTicked: false, isSaved: false))
        XCTAssertEqual(FirmwareSheetText.checkCaption(isTicked: true, isSaved: false), "Press Save to use it.")
        XCTAssertEqual(FirmwareSheetText.checkCaption(isTicked: false, isSaved: true), "Press Save to use it.")
    }

    // MARK: Copies

    func testCopies() {
        XCTAssertEqual(FirmwareSheetText.copiesLine([.make(), .make("b", bytes: 174_000_000)]),
                       "Copies on this Mac: 2 · 340 MB")
        XCTAssertEqual(FirmwareSheetText.copyLine(.make(), timeZone: TimeZone(identifier: "UTC")!),
                       "IPOD · copied 25 Dec 2026, 12:00")
    }

    // MARK: The run

    func testTheTitlesOfARun() {
        XCTAssertEqual(FirmwareSheetText.runningTitle(.update, deviceName: "IPOD"), "Updating the Firmware on IPOD")
        XCTAssertEqual(FirmwareSheetText.runningTitle(.switchTo(nov), deviceName: "IPOD"),
                       "Switching the Firmware on IPOD")
        XCTAssertEqual(FirmwareSheetText.runningTitle(.putBack("a"), deviceName: "IPOD"), "Putting Back a Copy on IPOD")
        XCTAssertEqual(FirmwareSheetText.runningTitle(.remove("a"), deviceName: "IPOD"),
                       "Removing a Firmware from IPOD")
        XCTAssertEqual(FirmwareSheetText.runningTitle(.removeUnfinished, deviceName: "IPOD"), "Tidying IPOD")
        XCTAssertEqual(FirmwareSheetText.runningTitle(.add(sourceID: nil), deviceName: "IPOD"), "Adding a Firmware to IPOD")
        XCTAssertEqual(FirmwareSheetText.runningTitle(.prepareSwitch(nov), deviceName: "IPOD"),
                       "Preparing the Switch on IPOD")
        XCTAssertEqual(FirmwareSheetText.runningTitle(.finishSwitch(nov), deviceName: "IPOD"),
                       "Switching the Firmware on IPOD")
    }

    func testEachPhaseHasAWordAndASentence() {
        let phases = FirmwareJob.update.phases + [.removing]
        func sentence(_ phase: FirmwarePhase) -> String { FirmwareSheetText.sentence(phase, hasLive: true) }
        XCTAssertEqual(phases.map(FirmwareSheetText.word),
                       ["DOWNLOADING", "DISK CHECK", "BACKING UP", "PREPARING", "CHECKING", "SWITCHING", "REMOVING"])
        for phase in phases { XCTAssertTrue(sentence(phase).hasSuffix("."), "\(phase)") }
        XCTAssertEqual(Set(phases.map(sentence)).count, phases.count)
        XCTAssertFalse(FirmwareSheetText.sentence(.preparing, hasLive: false).contains("in use"))
        XCTAssertEqual(FirmwareSheetText.ticker(.backingUp, 0.434), "BACKING UP · 43%")
        XCTAssertEqual(FirmwareSheetText.ticker(.switching, nil), "SWITCHING")
        XCTAssertEqual(FirmwareSheetText.ticker(nil, nil), "GETTING READY")
    }

    /// Only little is read in disk mode, and a new firmware is no new version.
    func testThePhasesOfTheNewRunsSayWhatIsDone() {
        func sentence(_ phase: FirmwarePhase, _ job: FirmwareJob) -> String {
            FirmwareSheetText.sentence(phase, hasLive: true, of: job)
        }
        let add = FirmwareJob.add(sourceID: "rockpod")
        XCTAssertEqual(sentence(.downloading, add), "The firmware comes to this Mac first.")
        XCTAssertEqual(sentence(.preparing, add), "The other firmware is put together beside the one in use.")
        XCTAssertEqual(sentence(.checking, .prepareSwitch(nov)), "The other firmware is checked before anything changes.")
        XCTAssertEqual(sentence(.checking, .finishSwitch(nov)), "The other firmware is compared with its copy on this Mac.")
        XCTAssertEqual(sentence(.backingUp, .finishSwitch(nov)), "What the iPod wrote since then goes to this Mac too.")
        XCTAssertEqual(sentence(.checking, add), FirmwareSheetText.sentence(.checking, hasLive: true))
        XCTAssertEqual(sentence(.preparing, .update), FirmwareSheetText.sentence(.preparing, hasLive: true))
    }

    func testTheDownloadNamesTheThemesThatComeToo() {
        XCTAssertEqual(FirmwareSheetText.sentence(.downloading, hasLive: true),
                       "The new version comes to this Mac first.")
        XCTAssertEqual(FirmwareSheetText.sentence(.downloading, hasLive: true, withThemes: true),
                       "The new version and the themes you ticked come to this Mac first.")
    }

    /// The steps were in a file that only the source code has.
    func testTheStepsOfTheCheckAreForThisVeryIPod() {
        let steps = FirmwareSheetText.checkSteps(volume: URL(fileURLWithPath: "/Volumes/Ana's iPod"), deviceName: "Ana's iPod")
            .joined(separator: "\n")
        let live = #"'/Volumes/Ana'\''s iPod/.rockbox'"#, away = #"'/Volumes/Ana'\''s iPod/.rockbox-away'"#
        XCTAssertTrue(steps.contains("mv \(live) \(away)\n"), steps)
        XCTAssertTrue(steps.contains("mv \(away) \(live)\n"), steps)
        XCTAssertFalse(steps.contains("docs/"))
    }

    func testTheNoticeWhileTheAppWaitsToQuit() {
        XCTAssertEqual(FirmwareSheetText.quitNotice(.checkingDisk), "FINISHING DISK CHECK")
        XCTAssertEqual(FirmwareSheetText.quitNotice(.switching), "FINISHING FIRMWARE")
        XCTAssertEqual(FirmwareSheetText.quitNotice(.preparing), "STOPPING FIRMWARE")
        XCTAssertEqual(FirmwareSheetText.quitNotice(nil), "STOPPING FIRMWARE")
    }

    // MARK: Its end

    private func ending(withoutLive: Bool = false, notes: [String] = [], removable: [String] = []) -> FirmwareEnding {
        .installed(FirmwareRunReport(parkedAs: withoutLive ? nil : nov, liveTitle: "PodBox",
                                     liveBuild: "build of 23 Dec 2026", notes: notes, wasWithoutLive: withoutLive,
                                     removable: removable, hasAnother: !withoutLive, isUnused: false),
                   deviceName: "IPOD", before: withoutLive ? nil : "PodBox of 13 Nov 2026")
    }

    func testAnInstallIsInPlace() {
        let done = ending(notes: ["Small faults."], removable: ["a"])
        XCTAssertEqual(done.title, "PodBox of 23 Dec 2026 is on IPOD")
        XCTAssertEqual(done.lines, ["Press Eject. The iPod asks to restart: answer Yes. It may also restart by itself. "
                                    + "Until it has, music may not play.",
                                    "PodBox of 13 Nov 2026 is still on the iPod, as it was."])
        XCTAssertEqual(done.notes, ["Small faults."])
        XCTAssertEqual(done.removable, ["a"])
        XCTAssertTrue(done.offersEject)
    }

    func testAnIPodInDiskModeIsRestartedByHand() {
        let done = ending(withoutLive: true, removable: ["a"])
        XCTAssertEqual(done.lines, ["Press Eject, then hold Menu + Select until the logo shows."])
        XCTAssertEqual(done.removable, [], "a removal reads the folder whole, and disk mode does not stand that")
    }

    func testRemoved() {
        XCTAssertEqual(FirmwareEnding.removed(1, notes: [], deviceName: "IPOD").title,
                       "The firmware was removed from IPOD")
        XCTAssertEqual(FirmwareEnding.removed(1, notes: [], deviceName: "IPOD").lines,
                       ["The one in use was not touched."])
        let tidy = FirmwareEnding.removed(0, notes: ["a"], deviceName: "IPOD")
        XCTAssertEqual(tidy.title, "What was unfinished is gone from IPOD")
        XCTAssertEqual(tidy.lines, ["Nothing else on it was touched."])
        XCTAssertEqual(tidy.notes, ["a"])
    }

    // MARK: The three questions

    func testTheSafeAnswerIsNamedToo() {
        var text = FirmwareSheetText.question(.unproven(nov), installs: installs, copies: [], deviceName: "IPOD")
        XCTAssertEqual(text.title, "Switch to it without proof?")
        XCTAssertEqual(text.lines, ["This Mac has nothing to compare PodBox of 13 Nov 2026 with. It looks complete, "
                                    + "but CrateDigger cannot tell whether it is undamaged.",
                                    "If it does not start: hold Menu + Select until the logo shows, then hold Select + "
                                    + "Play. Connect the iPod and press Switch To… beside the one you have now in "
                                    + "Preferences > Devices."])
        XCTAssertEqual([text.no, text.yes], ["Keep the One in Use", "Switch All the Same"])

        // Nothing is in use on an iPod without a live one.
        text = FirmwareSheetText.question(.unproven(nov), installs: [.make(nov)], copies: [], deviceName: "IPOD")
        XCTAssertEqual(text.title, "Use it without proof?")
        XCTAssertEqual([text.no, text.yes], ["Do Not Use It", "Use It All the Same"])
        XCTAssertEqual(text.lines[1], "If it does not start: hold Menu + Select until the logo shows, then hold Select + "
                       + "Play. Connect the iPod and choose something else in Preferences > Devices.")
        XCTAssertFalse((text.lines + [text.no]).joined().contains("in use"))

        text = FirmwareSheetText.question(.damagedLive(["fonts/a.fnt", "b"]), installs: installs, copies: [], deviceName: "IPOD")
        XCTAssertEqual(text.title, "Go on without a full copy?")
        XCTAssertEqual(text.lines[0], "These files of the firmware in use cannot be read: fonts/a.fnt, b. "
                       + "So it cannot be copied to this Mac whole.")
        XCTAssertEqual(text.lines[1], "It stays on the iPod as it is, beside the copy that is put back.")
        XCTAssertEqual([text.no, text.yes], ["Stop Here", "Put Back All the Same"])

        text = FirmwareSheetText.question(.noCopy(nov, ["b"]), installs: installs, copies: [], deviceName: "IPOD")
        XCTAssertEqual(text.title, "Remove it without a copy?")
        XCTAssertEqual(text.lines, ["This file of PodBox of 13 Nov 2026 cannot be read: b. "
                                    + "So it cannot be copied to this Mac whole.",
                                    "Once it is removed it cannot be put back."])
        XCTAssertEqual([text.no, text.yes], ["Keep It", "Remove All the Same"])
        // The unfinished run's own folder has no name to show.
        XCTAssertTrue(FirmwareSheetText.question(.unproven(".rockbox-cd-ready"), installs: installs, copies: [], deviceName: "IPOD")
            .lines[0].contains("the new firmware"))
    }

    // MARK: Words the owner reads

    func testNoJargon() {
        var all = [FirmwareAction.update, .goBack(nov), .switchTo(nov), .remove([nov]), .putBackACopy, .finish,
                   .tryAnother, .switchTo(".rockbox_old")]
            .flatMap { action -> [String] in
                let text = asking(action, situation: .decide(.init(hasLive: true, hasNew: true, hasRootImage: true), record: nil))
                return [text.title, text.button ?? ""] + text.lines
            }
        for question in [FirmwareQuestion.unproven(nov), .damagedLive(["a"]), .noCopy(nov, ["a"])] {
            let text = FirmwareSheetText.question(question, installs: installs, copies: [], deviceName: "IPOD")
            all += [text.title, text.yes, text.no] + text.lines
        }
        all += (FirmwareJob.update.phases + [.removing]).map { FirmwareSheetText.sentence($0, hasLive: false) }
        all += ending().lines + [FirmwareSheetText.staysYours]
        for step in [FirmwareDiskModeWait.Step.ejecting, .restarting, .stillFirmware("PodBox"), .gaveUpEject("No."), .ready] {
            let text = diskMode(step)
            all += [text.title, text.line, text.button, text.closing] + text.steps.map(\.text)
        }
        for text in all {
            for word in ["hash", "receipt", "token", "volume", "uuid", "sha-", "sha2", ".rockbox", "parked"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word): \(text)")
            }
        }
    }

    /// An iPod that hangs has to be unplugged, any other must not be.
    func testThePaneSaysWhatToDoWithTheCable() {
        XCTAssertEqual(FirmwareSheetText.paneLine(isSilent: false), "Keep it plugged in")
        XCTAssertTrue(FirmwareSheetText.paneLine(isSilent: true).hasPrefix("Unplug it"))
        XCTAssertFalse(FirmwareSheetText.paneLine(isSilent: false, isRestarting: true).contains("plugged"),
                       "it may be anywhere while it is restarted")
    }
}
