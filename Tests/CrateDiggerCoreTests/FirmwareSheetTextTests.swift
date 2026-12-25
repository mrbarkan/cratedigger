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
                                     removable: removable),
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
        XCTAssertEqual(ending(withoutLive: true).lines, ["Press Eject, then hold Menu + Select until the logo shows."])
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
                                    "If it does not start: hold Menu + Select until the logo shows, connect the iPod, "
                                    + "and press Switch To… beside the one you have now in Preferences > Devices."])
        XCTAssertEqual([text.no, text.yes], ["Keep the One in Use", "Switch All the Same"])

        // Nothing is in use on an iPod without a live one.
        text = FirmwareSheetText.question(.unproven(nov), installs: [.make(nov)], copies: [], deviceName: "IPOD")
        XCTAssertEqual(text.title, "Use it without proof?")
        XCTAssertEqual([text.no, text.yes], ["Do Not Use It", "Use It All the Same"])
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
        var all = [FirmwareAction.update, .goBack(nov), .switchTo(nov), .remove([nov]), .putBackACopy, .finish]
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
        for text in all {
            for word in ["hash", "receipt", "token", "volume", "uuid", "sha", ".rockbox", "parked"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word): \(text)")
            }
        }
    }

    /// An iPod that hangs has to be unplugged, any other must not be.
    func testThePaneSaysWhatToDoWithTheCable() {
        XCTAssertEqual(FirmwareSheetText.paneLine(isSilent: false), "Keep it plugged in")
        XCTAssertTrue(FirmwareSheetText.paneLine(isSilent: true).hasPrefix("Unplug it"))
    }
}
