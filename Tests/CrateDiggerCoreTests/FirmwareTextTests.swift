import XCTest
@testable import CrateDiggerCore

final class FirmwareTextTests: XCTestCase {
    private func install(_ version: String? = "-261113", target: String? = "ipodvideo",
                         flavour: RockboxFlavour = .podBox, folder: String = ".rockbox") -> FirmwareInstall {
        FirmwareInstall(folderName: folder,
                        firmware: DeviceFirmware(flavour: flavour, layout: nil,
                                                 build: RockboxBuildInfo(target: target, version: version)),
                        receipt: nil)
    }

    private func answer(_ answer: FirmwareUpdateAnswer,
                        release: FirmwareRelease? = FirmwareFixtures.release()) -> String {
        FirmwareText.answerLine(answer, sourceName: "PodBox", release: release)
    }

    // MARK: The install

    func testTheInstallLineGivesTheBuildsDay() {
        XCTAssertEqual(FirmwareText.installLine(install()), "PodBox · build of 13 Nov 2026")
    }

    /// Put Back a Copy leaves two installs of one build on the iPod.
    func testInstallsOfOneNameAreToldApart() {
        let two = [".rockbox-cd-podbox-20261113", ".rockbox-cd-podbox-20261113-2"], old = ".rockbox_old"
        let copies = [FirmwareCopy.make("b", createdAt: Date(timeIntervalSince1970: 1_798_300_000), parkedAs: two[1]),
                      .make("a", parkedAs: two[0])]
        let utc = TimeZone(identifier: "UTC")!
        let parked = two.map { install(folder: $0) }
        XCTAssertEqual(FirmwareText.marks(parked + [install("-260811", folder: old)], copies: copies, timeZone: utc),
                       [two[0]: "used until 25 Dec 2026, 12:00", two[1]: "used until 26 Dec 2026, 15:46"])
        XCTAssertEqual(FirmwareText.marks([install()] + parked, copies: [copies[1]], timeZone: utc),
                       [".rockbox": "in use now", two[0]: "used until 25 Dec 2026, 12:00", two[1]: "1"])
        XCTAssertEqual(FirmwareText.marks(parked, copies: []), [two[0]: "1", two[1]: "2"])
        XCTAssertEqual(FirmwareText.marks([install(), install("-260811", folder: old)], copies: copies), [:])
    }

    /// Adding one makes a copy too, of a folder nobody has used.
    func testAnInstallThatWasOnlyAddedWasNotUsedUntilThen() throws {
        let rig = try FirmwareRig()
        let added = try rig.add().folderName
        func mark() throws -> String? {
            let installs = FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root)
            let one = try XCTUnwrap(installs.first { $0.folderName == added })
            // Another of the same name, as after Put Back a Copy.
            let other = FirmwareInstall(folderName: added + "-2", firmware: one.firmware, receipt: nil, distribution: "RockPod")
            return FirmwareText.marks([one, other], copies: rig.copies.copies(volumeUUID: rig.volume.uuid))[added]
        }
        XCTAssertEqual(try mark(), "not used yet")
        // Used, and parked again under the name it had.
        try rig.installer().prepareSwitch(folderName: added, isFirmwareRunning: true)
        let podBox = try XCTUnwrap(try rig.installer().finishSwitch(folderName: added).parkedAs)
        try rig.ipod.addFile(".rockbox/.resume.cfg", Data("resume".utf8))
        try rig.installer().prepareSwitch(folderName: podBox, isFirmwareRunning: true)
        XCTAssertEqual(try rig.installer().finishSwitch(folderName: podBox).parkedAs, added)
        XCTAssertEqual(try mark()?.hasPrefix("used until "), true)
    }

    func testAVersionWithoutADateIsShownAsItIs() {
        XCTAssertEqual(FirmwareText.installLine(install("3.0.1")), "PodBox · version 3.0.1")
    }

    func testAnUnknownBuildHasNoDate() {
        XCTAssertEqual(FirmwareText.installLine(install(nil, flavour: .unknownRockbox)), "Unknown Rockbox build")
        XCTAssertNil(FirmwareText.buildText(install(nil)))
        XCTAssertEqual(FirmwareText.installLine(install("-260811", flavour: .unknownRockbox)),
                       "Unknown Rockbox build · 11 Aug 2026")
    }

    // MARK: A run that failed

    func testAFailureSaysWhatStateTheFirmwareIsIn() {
        func failure(_ error: Error) -> String { FirmwareText.failure(error, deviceName: "IPOD") }
        let unchanged = " The firmware on IPOD has not changed."
        XCTAssertEqual(failure(FirmwareVolumeError.gone),
                       "The iPod was disconnected. Connect it again. CrateDigger will show what is left to do." + unchanged)
        XCTAssertEqual(failure(CancellationError()), "Stopped." + unchanged)
        struct Bare: LocalizedError { let errorDescription: String? = "No room" }
        XCTAssertEqual(failure(Bare()), "No room." + unchanged)
        // These say it themselves, and it may have changed.
        for error in [FirmwareInstallError.withoutFirmware(device: "IPOD"), .unconfirmed(device: "IPOD"),
                      .noFirmware(device: "IPOD")] {
            XCTAssertEqual(failure(error), error.localizedDescription)
        }
    }

    /// In disk mode an eject alone starts nothing.
    func testASwitchTheIPodDidNotConfirm() {
        XCTAssertEqual(FirmwareText.hasSwitchedLine(install()),
                       "The switch was made, though the iPod did not confirm it: PodBox · build of 13 Nov 2026 is in place "
                       + "now. Eject the iPod to start it. If it does not start by itself, hold Menu + Select until the logo "
                       + "shows.")
    }

    // MARK: The answers

    func testEveryAnswer() {
        XCTAssertEqual(answer(.upToDate), "PodBox is up to date.")
        XCTAssertEqual(answer(.incomplete),
                       "Some of PodBox's audio decoders are not those of the newest release, so some music may not play. "
                       + "An update puts them right.")
        XCTAssertEqual(answer(.newer), "A newer PodBox is available: 23 Dec 2026.")
        XCTAssertEqual(answer(.cannotTell),
                       "There may be a newer build of PodBox. Its newest release is from 23 Dec 2026.")
        XCTAssertEqual(answer(.ahead), "This build is newer than PodBox's newest release, from 23 Dec 2026.")
        XCTAssertEqual(answer(.failed("This Mac is offline.")), "Could not check. This Mac is offline.")
    }

    func testAnAnswerWithoutAReleaseNamesNoDate() {
        XCTAssertEqual(answer(.newer, release: nil), "A newer PodBox is available.")
        XCTAssertEqual(answer(.cannotTell, release: nil), "There may be a newer build of PodBox.")
        XCTAssertEqual(answer(.ahead, release: nil), "This build is newer than PodBox's newest release.")
    }

    /// A version firmware is named by its number, not by the file's day.
    func testAVersionReleaseIsNamedByItsNumber() {
        let release = FirmwareFixtures.release(sourceID: "rockwheel", tag: "v3.0.1")
        XCTAssertEqual(FirmwareText.answerLine(.newer, sourceName: "RockWheel", release: release),
                       "A newer RockWheel is available: 3.0.1.")
        XCTAssertEqual(FirmwareText.ticker(.newer, release: release), "ROCKWHEEL 3.0.1 AVAILABLE")
    }

    // MARK: The ticker

    func testOnlyANewerReleaseReachesTheTicker() {
        let release = FirmwareFixtures.release()
        XCTAssertEqual(FirmwareText.ticker(.newer, release: release), "PODBOX 23 DEC AVAILABLE")
        for quiet: FirmwareUpdateAnswer in [.upToDate, .incomplete, .ahead, .cannotTell, .failed("No.")] {
            XCTAssertNil(FirmwareText.ticker(quiet, release: release))
        }
        XCTAssertNil(FirmwareText.ticker(.newer, release: nil))
    }

    /// The release's day is its day in UTC.
    func testDatesAreInUTC() {
        let late = FirmwareFixtures.release(fileDate: "2026-12-31T23:50:00Z")
        XCTAssertEqual(FirmwareText.ticker(.newer, release: late), "PODBOX 31 DEC AVAILABLE")
    }

    // MARK: What can be checked

    func testOnlyAKnownSourceWithAFileForTheModelIsChecked() {
        XCTAssertEqual(install().updateSource?.id, "podbox")
        XCTAssertNil(install(target: "ipod6g").updateSource)
        XCTAssertNil(install(target: nil).updateSource)
        XCTAssertNil(install(flavour: .unknownRockbox).updateSource)
    }

    func testAnInstallThatCannotBeCheckedSaysWhy() {
        XCTAssertNil(FirmwareText.notCheckedLine(install()))
        XCTAssertEqual(FirmwareText.notCheckedLine(install(target: "ipod6g")),
                       "CrateDigger cannot look for new firmware for this iPod model yet.")
        XCTAssertEqual(FirmwareText.notCheckedLine(install(flavour: .unknownRockbox)),
                       "CrateDigger does not know who made this build, so it cannot look for a newer one.")
    }

    // MARK: Release notes

    func testNotesReadAsPlainText() {
        let notes = "## What's New\r\n\r\n- **Fixed** a crash in `iap_getc`,\r\n  see [#64](https://example.com/64).\r\n* Second.\r\n\r\n\r\n\r\nTested on\r\nan Oppo.\r\n"
        XCTAssertEqual(FirmwareText.readableNotes(notes, sourceID: "rockpod"),
                       "What's New\n\n• Fixed a crash in iap_getc, see #64.\n• Second.\n\nTested on an Oppo.")
    }

    func testNotesDropTheTableOfFiles() {
        let notes = "Installing\n\n| File | Target |\n|---|---|\n| `a.zip` | iPod |\n\nEnd."
        XCTAssertEqual(FirmwareText.readableNotes(notes, sourceID: "rockpod"), "Installing\n\nEnd.")
    }

    func testPodBoxNotesBeginAtWhatChanged() {
        let notes = "Built from `2a37`.\n\nUnzip onto the root.\n\n### Before you update\n\n- New radio menu."
        XCTAssertEqual(FirmwareText.readableNotes(notes, sourceID: "podbox"), "Before you update\n\n• New radio menu.")
        // The heading is gone in some later release: all of it, never nothing.
        XCTAssertEqual(FirmwareText.readableNotes("Unzip onto the root.", sourceID: "podbox"), "Unzip onto the root.")
    }

    // MARK: The first of the notes

    func testOnlyWholeParagraphsAreShownFirst() {
        let long = String(repeating: "word ", count: 60).trimmingCharacters(in: .whitespaces)
        let notes = ["Before you update", "", "• " + long, "• " + long, "• " + long].joined(separator: "\n")
        XCTAssertEqual(FirmwareText.opening(ofNotes: notes, limit: 700),
                       ["Before you update", "", "• " + long, "• " + long].joined(separator: "\n"))
        XCTAssertEqual(FirmwareText.opening(ofNotes: notes, limit: 10), "Before you update\n\n• " + long,
                       "never only the heading")
    }

    func testNotesThatFitHaveNothingMoreToShow() {
        XCTAssertNil(FirmwareText.opening(ofNotes: ""))
        XCTAssertNil(FirmwareText.opening(ofNotes: "One\n\n• Two"))
        XCTAssertNil(FirmwareText.opening(ofNotes: "One\n" + String(repeating: "a", count: 5000)))
    }
}
