import XCTest
@testable import CrateDiggerCore

/// The switch to another firmware, in its two halves: the long one while the
/// present firmware runs, and the short one in Apple's disk mode, where a long
/// read stops the iPod from answering.
final class FirmwareInstallerSwitchTests: XCTestCase {
    private let live = ".rockbox"
    private let ready = ".rockbox-cd-ready"
    private let nov = ".rockbox-cd-podbox-20261113"
    private let dec = ".rockbox-cd-podbox-20261223"
    private let rockPod = ".rockbox-cd-rockpod-20260801"
    private let aug = ".rockbox-aug"
    private let backup = ".rockbox_backup"
    private let plays = "library/user/plays.dat"

    private struct Pulled: Error {}

    /// Newest first.
    private func copies(_ rig: FirmwareRig) -> [FirmwareCopy] { rig.copies.copies(volumeUUID: rig.volume.uuid) }

    private func parkedCopy(_ rig: FirmwareRig, _ name: String) throws -> FirmwareCopy {
        try XCTUnwrap(copies(rig).first { $0.info.parkedAs == name }, name)
    }

    /// PodBox is live and RockPod parked.
    private func withRockPod() throws -> FirmwareRig {
        let rig = try FirmwareRig()
        try rig.add()
        return rig
    }

    /// RockPod is live and has not run yet, PodBox is parked.
    private func onRockPod() throws -> FirmwareRig {
        let rig = try withRockPod()
        try prepare(rig, rockPod)
        try finish(rig, rockPod)
        return rig
    }

    @discardableResult
    private func prepare(_ rig: FirmwareRig, _ folder: String, isRunning: Bool = true) throws -> [String] {
        try rig.installer().prepareSwitch(folderName: folder, isFirmwareRunning: isRunning)
    }

    @discardableResult
    private func finish(_ rig: FirmwareRig, _ folder: String) throws -> FirmwareRunReport {
        try rig.installer().finishSwitch(folderName: folder)
    }

    /// What a firmware does to its folder until it lets go of the disk.
    private func use(_ rig: FirmwareRig, _ text: String) throws {
        try rig.ipod.addFile("\(live)/\(plays)", Data(text.utf8))
        try rig.ipod.addFile("\(live)/.resume.cfg", Data("resume \(text)".utf8))
        if FileManager.default.fileExists(atPath: rig.url("\(live)/eqs/mine.cfg").path) {
            try FileManager.default.removeItem(at: rig.url("\(live)/eqs/mine.cfg"))
        }
    }

    /// Runs `body` with every file in the firmware folders locked but those
    /// that say which firmware it is and whether it starts, and `readable`:
    /// reading any other would fail the run.
    private func readingLittle<T>(_ rig: FirmwareRig, besides readable: [String] = [], _ body: () throws -> T) throws -> T {
        func setMode(_ mode: Int, _ isWanted: (String) -> Bool) throws -> Int {
            var count = 0
            for folder in rig.folders() where folder != backup {
                for file in try FirmwareTree.read(folder: rig.url(folder)).files where isWanted(file.path) {
                    try FileManager.default.setAttributes([.posixPermissions: mode],
                                                          ofItemAtPath: rig.url("\(folder)/\(file.path)").path)
                    count += 1
                }
            }
            return count
        }
        let few = ["rockbox.ipod", "rockbox-info.txt", "cratedigger.json", "library/format.dat"] + readable
        XCTAssertGreaterThan(try setMode(0) { !few.contains($0) && !$0.hasSuffix(".codec") }, 5)
        defer { _ = try? setMode(0o644) { _ in true } }
        return try body()
    }

    /// The run throws `expected` and not one byte, date or name on the iPod is another.
    private func assertRefused<E: Error & Equatable>(_ rig: FirmwareRig, _ expected: E, line: UInt = #line,
                                                     _ run: () throws -> Void) throws {
        let before = try rig.contents("")
        XCTAssertThrowsError(try run(), line: line) { XCTAssertEqual($0 as? E, expected, "\($0)", line: line) }
        XCTAssertEqual(try rig.contents(""), before, line: line)
        XCTAssertEqual(rig.steps.all.filter { $0 != .flush }, [], line: line)
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid), line: line)
    }

    // MARK: There and back

    func testToAnotherFirmwareAndBack() throws {
        let rig = try withRockPod()
        let podBox = try rig.contents(live), added = try rig.contents(rockPod), outside = try rig.outside()
        let before = try rig.contents("")

        XCTAssertEqual(try prepare(rig, rockPod), [])
        XCTAssertEqual(try rig.contents(""), before, "the first half changes nothing")
        XCTAssertEqual(rig.steps.all, [])
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .checking, .backingUp])
        XCTAssertFalse(try rig.situation().isUnfinished)
        let checks = rig.volume.checks

        let there = try finish(rig, rockPod)
        XCTAssertEqual(there, FirmwareRunReport(parkedAs: nov, liveTitle: "RockPod", liveBuild: "build of 1 Aug 2026",
                                                notes: [], wasWithoutLive: true, removable: [],
                                                hasAnother: true, isUnused: true))
        XCTAssertEqual(rig.steps.all, [.flush, .rename(from: live, to: nov), .flush, .rename(from: rockPod, to: live),
                                       .flush])
        XCTAssertEqual(rig.steps.phases, [.checking, .backingUp, .switching])
        XCTAssertEqual(rig.volume.checks, checks, "no disk check in disk mode")
        XCTAssertEqual(rig.folders(), [live, nov, backup].sorted())
        XCTAssertEqual(try rig.contents(live), added)
        XCTAssertEqual(try rig.contents(nov), podBox)
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))
        XCTAssertFalse(try rig.situation().isUnfinished)

        try use(rig, "played on RockPod")
        let used = try rig.contents(live)
        try prepare(rig, nov)
        let back = try finish(rig, nov)
        XCTAssertEqual(back.parkedAs, rockPod)
        XCTAssertEqual(back.liveTitle, "PodBox")
        XCTAssertEqual(try rig.contents(live), podBox, "as it was parked, to the byte and the date")
        XCTAssertEqual(try rig.contents(rockPod), used)
        XCTAssertEqual(try rig.outside(), outside)
        XCTAssertNil(rig.copies.problems(in: try parkedCopy(rig, rockPod)))
    }

    /// The halves say what they do before they do it, for the cut-off tests.
    func testEveryChangeIsAnnounced() throws {
        let rig = try withAugust()
        XCTAssertEqual(try rig.changesNobodyAnnounced {
            try $0.prepareSwitch(folderName: aug, acceptsUnproven: true, isFirmwareRunning: true)
        }, [])
        XCTAssertEqual(rig.steps.all, [.write("\(aug)/database.ignore")])
        XCTAssertEqual(try rig.changesNobodyAnnounced { try $0.finishSwitch(folderName: self.aug) }, [])
    }

    func testEachPhaseReportsHowFarItIs() throws {
        let rig = try withRockPod()
        func assertComplete(_ phases: [FirmwarePhase], line: UInt = #line) {
            for phase in phases {
                let fractions = rig.steps.fractions(phase)
                XCTAssertEqual(fractions.last, 1, "\(phase)", line: line)
                XCTAssertGreaterThan(fractions.count, 5, "\(phase)", line: line)
                XCTAssertEqual(fractions, fractions.sorted(), "\(phase)", line: line)
            }
        }
        try prepare(rig, rockPod)
        assertComplete([.checking, .backingUp])
        try finish(rig, rockPod)
        assertComplete([.checking, .backingUp])
    }

    // MARK: The new firmware does not start (Review Focus 1)

    /// The iPod is in Apple's disk mode from the first half on. What is needed
    /// is on the Mac, also after CrateDigger was closed.
    func testTheWayBackFromAFirmwareThatDoesNotStart() throws {
        let rig = try withRockPod()
        try prepare(rig, rockPod)
        try use(rig, "until the eject")
        let podBox = try rig.contents(live)
        try finish(rig, rockPod)
        let count = copies(rig).count, before = try rig.contents("")

        XCTAssertEqual(try readingLittle(rig) { try prepare(rig, nov, isRunning: false) }, [])
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .checking], "nothing is copied")
        XCTAssertEqual(copies(rig).count, count)
        XCTAssertEqual(try rig.contents(""), before)

        let report = try readingLittle(rig) { try finish(rig, nov) }
        XCTAssertEqual(report.parkedAs, rockPod)
        XCTAssertEqual(try rig.contents(live), podBox)
        XCTAssertFalse(try rig.situation().isUnfinished)
    }

    /// The first half of a switch while the firmware runs still reads all of both.
    func testWhileTheFirmwareRunsAllIsRead() throws {
        let rig = try withRockPod()
        try prepare(rig, rockPod)
        for path in ["\(rockPod)/docs/rockpod.txt", "\(live)/fonts/big.fnt"] {
            let file = rig.url(path)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
            XCTAssertThrowsError(try prepare(rig, rockPod), path)
            XCTAssertNoThrow(try prepare(rig, rockPod, isRunning: false), path)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
    }

    /// RockWheel gives Apple's own name, so nobody can tell that it runs, and
    /// it may have written for months: then the first half has to copy that, or
    /// the second would refuse it each time.
    func testWhatWasWrittenSinceIsCopiedWhenNobodyKnowsWhatRuns() throws {
        let rig = try onRockPod()
        try rig.ipod.addFile("\(live)/library/art.dat", Data(count: 21_000_000))
        try assertRefused(rig, FirmwareInstallError.changedTooMuch(device: "IPOD")) { try finish(rig, nov) }

        try readingLittle(rig, besides: ["library/art.dat"]) { try prepare(rig, nov, isRunning: false) }
        try readingLittle(rig) { try finish(rig, nov) }
        XCTAssertEqual(try Data(contentsOf: rig.url("\(rockPod)/library/art.dat")).count, 21_000_000)
        XCTAssertNil(rig.copies.problems(in: try parkedCopy(rig, rockPod)))
    }

    /// The Mac's disk damaged the copy of the live folder. The second half
    /// would refuse it each time.
    func testACopyThatIsNoLongerWholeIsMadeAgain() throws {
        let rig = try onRockPod()
        let file = copies(rig).first { $0.info.sourceID == "rockpod" }?.firmwareFolder.appendingPathComponent("docs/rockpod.txt")
        try Data("about iT".utf8).write(to: try XCTUnwrap(file))
        try assertRefused(rig, FirmwareCopyError.mismatch(["docs/rockpod.txt"])) { try finish(rig, nov) }
        try prepare(rig, nov, isRunning: false)
        XCTAssertNoThrow(try finish(rig, nov))
    }

    // MARK: What the firmware wrote between the halves (Review Focus 3)

    func testWhatPodBoxWritesAtTheEjectIsOnTheMacBeforeTheRename() throws {
        let rig = try withRockPod()
        try prepare(rig, rockPod)
        try use(rig, "one more play")
        try rig.ipod.addFile("\(live)/logs/new/shutdown.txt", Data("off".utf8))
        let podBox = try rig.contents(live)

        var found: FirmwareTree?
        let report = try rig.installer { step in
            guard step == .rename(from: self.live, to: self.nov) else { return }
            let copy = try self.parkedCopy(rig, self.nov)
            XCTAssertNil(rig.copies.problems(in: copy))
            XCTAssertTrue(copy.info.tree.hasSameListing(as: try FirmwareTree.read(folder: rig.url(self.live))))
            XCTAssertEqual(try String(contentsOf: copy.firmwareFolder.appendingPathComponent(self.plays), encoding: .utf8),
                           "one more play")
            found = copy.info.tree
        }.finishSwitch(folderName: rockPod)

        XCTAssertNotNil(found)
        XCTAssertEqual(report.parkedAs, nov)
        XCTAssertEqual(try rig.contents(nov), podBox)
        XCTAssertNil(try rig.contents(nov)["eqs/mine.cfg"], "one that PodBox removed")
    }

    func testMoreThan20MBSinceTheCopyIsRefused() throws {
        let rig = try withRockPod()
        try prepare(rig, rockPod)
        try rig.ipod.addFile("\(live)/library/art.dat", Data(count: 20_000_001))
        let count = copies(rig).count
        try assertRefused(rig, FirmwareInstallError.changedTooMuch(device: "IPOD")) { try finish(rig, rockPod) }
        XCTAssertEqual(copies(rig).count, count)
        // From the beginning, as the text says.
        try prepare(rig, rockPod)
        XCTAssertEqual(try finish(rig, rockPod).parkedAs, nov)
    }

    /// Something writes while the second half runs.
    func testAChangeDuringTheSecondHalfStartsItOverOnce() throws {
        for changes in 1...2 {
            let rig = try withRockPod()
            try prepare(rig, rockPod)
            var left = changes
            let installer = rig.installer(onProgress: { phase, _ in
                guard phase == .switching, left > 0 else { return }
                left -= 1
                try? Data("play \(left)".utf8).write(to: rig.url("\(self.live)/\(self.plays)"))
            })
            if changes == 1 {
                XCTAssertEqual(try installer.finishSwitch(folderName: rockPod).parkedAs, nov)
                XCTAssertEqual(try rig.text("\(nov)/\(plays)"), "play 0")
                XCTAssertNil(rig.copies.problems(in: try parkedCopy(rig, nov)))
            } else {
                XCTAssertThrowsError(try installer.finishSwitch(folderName: rockPod)) {
                    XCTAssertEqual($0 as? FirmwareCopyError, .changed(device: "IPOD"))
                }
                XCTAssertTrue(rig.folders().contains(rockPod))
                XCTAssertEqual(rig.steps.all, [.flush, .flush])
            }
        }
    }

    // MARK: Another Mac, another time zone

    /// An installer of a Mac that never saw this iPod.
    private func otherMac(_ rig: FirmwareRig) -> FirmwareInstaller {
        let root = rig.mac.appendingPathComponent("Other")
        return FirmwareInstaller(volume: rig.volume, copies: FirmwareCopyStore(root: root.appendingPathComponent("Copies")),
                                 packages: FirmwarePackageStore(root: root.appendingPathComponent("Packages")),
                                 records: FirmwareRunRecordStore(folder: root.appendingPathComponent("Runs")),
                                 target: "ipodvideo", deviceName: "IPOD", token: FirmwareRunToken(), progress: { _, _ in })
    }

    /// Parked by this Mac, made live by another one, used, and parked again
    /// under the same name: it is not damaged, and its receipt vouches for it.
    func testAFolderThatAnotherMacParkedSinceIsNotCalledDamaged() throws {
        let rig = try onRockPod()
        try switchOver(rig, nov)
        let old = try parkedCopy(rig, rockPod)
        try otherMac(rig).prepareSwitch(folderName: rockPod, isFirmwareRunning: true)
        _ = try otherMac(rig).finishSwitch(folderName: rockPod)
        try use(rig, "two months of plays")
        try otherMac(rig).prepareSwitch(folderName: nov, acceptsUnproven: true, isFirmwareRunning: true)
        _ = try otherMac(rig).finishSwitch(folderName: nov)

        // The second half does not go by a copy that is out of date.
        try assertRefused(rig, FirmwareInstallError.notPrepared(device: "IPOD")) { try finish(rig, rockPod) }
        // Known to be in disk mode, the names and sizes tell, and then all is read.
        for isRunning in [true, false] {
            let notes = try prepare(rig, rockPod, isRunning: isRunning)
            if isRunning { XCTAssertTrue(notes.first?.contains("used since") == true, "\(notes)") }
        }
        let new = try parkedCopy(rig, rockPod)
        XCTAssertNotEqual(new.folder, old.folder)
        XCTAssertEqual(try String(contentsOf: new.firmwareFolder.appendingPathComponent(plays), encoding: .utf8),
                       "two months of plays")
        XCTAssertNil(rig.copies.problems(in: old), "the older copy stays, whatever was wrong")
        XCTAssertEqual(try finish(rig, rockPod).liveTitle, "RockPod")
        XCTAssertEqual(try rig.text("\(live)/\(plays)"), "two months of plays")
        for round in 0..<4 { try switchOver(rig, round % 2 == 0 ? nov : rockPod) }
        XCTAssertNil(rig.copies.problems(in: old))
    }

    /// Between two builds of one firmware, where the older one has no receipt:
    /// nothing vouches for it, so the owner is asked.
    func testGoingBackAfterAnotherMacUsedThePair() throws {
        let rig = try FirmwareRig()
        try rig.update()
        _ = try otherMac(rig).switchTo(folderName: nov, acceptsUnproven: true)
        try use(rig, "played on the older one")
        _ = try otherMac(rig).switchTo(folderName: dec)
        try assertRefused(rig, FirmwareInstallError.unproven(nov)) { _ = try rig.installer().switchTo(folderName: nov) }
        let report = try rig.installer().switchTo(folderName: nov, acceptsUnproven: true)
        XCTAssertTrue(report.notes.first?.contains("used since") == true, "\(report.notes)")
        XCTAssertEqual(try rig.text("\(live)/\(plays)"), "played on the older one")
    }

    /// Both halves of a switch.
    private func switchOver(_ rig: FirmwareRig, _ folder: String) throws {
        try prepare(rig, folder)
        try finish(rig, folder)
    }

    /// FAT keeps local time: after a change of time zone every date on the disk
    /// reads shifted by the same hours.
    private func shiftDates(_ rig: FirmwareRig, hours: Double) throws {
        for folder in rig.folders() {
            for file in try FirmwareTree.read(folder: rig.url(folder)).files {
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSince1970: file.modified.timeIntervalSince1970.rounded() + hours * 3600)],
                    ofItemAtPath: rig.url("\(folder)/\(file.path)").path)
            }
        }
    }

    /// RockPod does not start, so the iPod is in Apple's disk mode.
    func testTheWayBackInAnotherTimeZoneReadsLittle() throws {
        let rig = try FirmwareRig()
        try shiftDates(rig, hours: 0) // whole seconds, as on FAT
        try rig.add()
        try shiftDates(rig, hours: 0)
        try prepare(rig, rockPod)
        try finish(rig, rockPod)
        try rig.ipod.addFile("\(live)/docs/large.txt", Data(count: 21_000_000))
        try shiftDates(rig, hours: 0)
        try prepare(rig, nov, isRunning: false)
        try shiftDates(rig, hours: -9.5)
        XCTAssertNoThrow(try readingLittle(rig) { try prepare(rig, nov, isRunning: false) })
        XCTAssertNoThrow(try readingLittle(rig) { try finish(rig, nov) })
        XCTAssertNil(rig.copies.problems(in: try parkedCopy(rig, rockPod)))
    }

    /// A file that was written since is one that was, in any time zone.
    func testTheSecondHalfInAnotherTimeZone() throws {
        let rig = try FirmwareRig()
        try rig.ipod.addFile("\(live)/library/cache/art/all.dat", Data(count: 21_000_000))
        try shiftDates(rig, hours: 0)
        try rig.add()
        try prepare(rig, rockPod)
        try shiftDates(rig, hours: 1)
        try rig.ipod.addFile("\(live)/eqs/mine.cfg", Data("eQ".utf8)) // of the same size
        XCTAssertNoThrow(try finish(rig, rockPod))
        let copy = try parkedCopy(rig, nov)
        XCTAssertEqual(try String(contentsOf: copy.firmwareFolder.appendingPathComponent("eqs/mine.cfg"), encoding: .utf8), "eQ")
    }

    // MARK: Pulled between the renames (Review Focus 4)

    /// It comes back in disk mode without a live folder, where nothing long can
    /// be read either. Each button gives a complete firmware.
    func testPulledBetweenTheRenames() throws {
        for (folder, title) in [(rockPod, "RockPod"), (nov, "PodBox")] {
            let rig = try withRockPod()
            let whole = [rockPod: try rig.contents(rockPod), nov: try rig.contents(live)]
            try prepare(rig, rockPod)
            XCTAssertThrowsError(try rig.installer { step in
                if step == .rename(from: self.rockPod, to: self.live) {
                    rig.volume.isGone = true
                    throw Pulled()
                }
            }.finishSwitch(folderName: rockPod)) {
                XCTAssertEqual($0 as? FirmwareInstallError, .unconfirmed(device: "IPOD"))
            }
            rig.volume.isGone = false
            XCTAssertEqual(try rig.situation().offers, [.finish(rockPod), .putBack(nov), .putBackCopy])

            let report = try readingLittle(rig) { try rig.installer().switchTo(folderName: folder) }
            XCTAssertEqual(report.liveTitle, title)
            XCTAssertTrue(report.wasWithoutLive)
            XCTAssertEqual(try rig.contents(live), whole[folder])
            XCTAssertEqual(rig.folders().count, 3)
            XCTAssertFalse(try rig.situation().isUnfinished)
            XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))
        }
    }

    /// The second rename fails on an iPod that answers.
    func testAFailedSecondRenameIsUndoneAndCanBeTriedAgain() throws {
        let rig = try withRockPod()
        let podBox = try rig.contents(live)
        try prepare(rig, rockPod)
        XCTAssertThrowsError(try rig.installer { step in
            if step == .rename(from: self.rockPod, to: self.live) { throw Pulled() }
        }.finishSwitch(folderName: rockPod)) { XCTAssertTrue($0 is Pulled) }
        XCTAssertEqual(try rig.contents(live), podBox)
        XCTAssertFalse(try rig.situation().isUnfinished)
        XCTAssertEqual(try readingLittle(rig) { try finish(rig, rockPod) }.parkedAs, nov)
    }

    // MARK: Another iPod at Continue (Review Focus 5)

    func testAnotherIPodIsRefused() throws {
        let rig = try withRockPod()
        try prepare(rig, rockPod)
        rig.volume.isAnother = true
        try assertRefused(rig, FirmwareVolumeError.otherVolume) { try finish(rig, rockPod) }
        rig.volume.isAnother = false

        // One with the same firmwares, and an ID of its own.
        let place = rig.volume.place
        let other = FakeFirmwareVolume(at: place, uuid: "0F0F0F0F-1111-2222-3333-555555555555")
        let before = try rig.contents("")
        let installer = FirmwareInstaller(volume: other, copies: rig.copies, packages: rig.packages, records: rig.records,
                                          target: "ipodvideo", deviceName: "IPOD", token: FirmwareRunToken(),
                                          progress: { _, _ in })
        XCTAssertThrowsError(try installer.finishSwitch(folderName: rockPod)) {
            XCTAssertEqual($0 as? FirmwareInstallError, .notPrepared(device: "IPOD"))
        }
        XCTAssertEqual(try rig.contents(""), before)
        // Swapped for another one in the middle of it.
        XCTAssertThrowsError(try rig.installer(onProgress: { phase, _ in
            if phase == .switching { rig.volume.isAnother = true }
        }).finishSwitch(folderName: rockPod)) { XCTAssertEqual($0 as? FirmwareVolumeError, .otherVolume) }
        XCTAssertEqual(try rig.contents(""), before)
    }

    // MARK: The parked August build

    /// The owner's own, of an unknown maker, from before `database.ignore`.
    private func withAugust() throws -> FirmwareRig {
        let rig = try FirmwareRig()
        try rig.ipod.addFirmware(aug)
        try rig.ipod.addFile("\(aug)/rockbox.ipod", RockboxImageTests.image(code: [8, 8, 8, 8]))
        try rig.ipod.addFile("\(aug)/rockbox-info.txt", Data("Target: ipodvideo\nVersion: fd8d6f10a1-260811\n".utf8))
        for path in ["database.ignore", "library"] { try FileManager.default.removeItem(at: rig.url("\(aug)/\(path)")) }
        return rig
    }

    func testTheAugustBuildIsAskedAboutFirst() throws {
        let rig = try withAugust()
        let august = try rig.contents(aug), podBox = try rig.contents(live)
        for isRunning in [true, false] {
            try assertRefused(rig, FirmwareInstallError.unproven(aug)) { try prepare(rig, aug, isRunning: isRunning) }
        }
        XCTAssertEqual(copies(rig), [])

        _ = try rig.installer().prepareSwitch(folderName: aug, acceptsUnproven: true, isFirmwareRunning: true)
        let marked = try rig.contents(aug)
        XCTAssertNotNil(marked["database.ignore"])
        XCTAssertEqual(marked.filter { $0.key != "database.ignore" }, august)
        XCTAssertEqual(try rig.contents(live), podBox)
        XCTAssertNil(rig.copies.problems(in: try parkedCopy(rig, aug)))
        // The copy says from now on what it has to hold.
        XCTAssertNoThrow(try prepare(rig, aug))

        XCTAssertEqual(try readingLittle(rig) { try finish(rig, aug) }.parkedAs, nov)
        XCTAssertEqual(try rig.contents(live), marked)
        try prepare(rig, nov, isRunning: false)
        let back = try finish(rig, nov)
        XCTAssertEqual(try rig.contents(live), podBox)
        XCTAssertEqual(try rig.contents(try XCTUnwrap(back.parkedAs)), marked)
    }

    /// The first rename was made, then the cable came out, and Finish is pressed.
    func testFinishTellsWhetherThereIsAWayBack() throws {
        let rig = try withRockPod()
        try FileManager.default.moveItem(at: rig.url(live), to: rig.url(nov))
        var report = try rig.installer().switchTo(folderName: rockPod)
        XCTAssertTrue(report.wasWithoutLive && report.hasAnother && report.isUnused)
        for folder in [nov, live] { try FileManager.default.removeItem(at: rig.url(folder)) }
        let copy = try XCTUnwrap(copies(rig).first { $0.info.sourceID == "podbox" || $0.info.sourceID == "rockpod" })
        report = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        XCTAssertFalse(report.hasAnother || report.isUnused)
    }

    // MARK: A copy of another firmware

    /// "So it can be put back": also while another firmware is in use.
    func testARemovedAugustBuildCanBePutBack() throws {
        let rig = try withAugust()
        let august = try rig.contents(aug), podBox = try rig.contents(live), outside = try rig.outside()
        try rig.installer().remove(folderName: aug)
        let copy = try XCTUnwrap(copies(rig).first { $0.info.sourceID == nil })
        let found = FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root).first(where: \.isLive)
        XCTAssertEqual(FirmwareJob.puttingBack(copy, live: found), .putBackBeside(copy.info.folderName))

        let report = try rig.installer().putBackBeside(copy)
        XCTAssertEqual(report.title, "Unknown Rockbox build")
        XCTAssertEqual(report.notes, [])
        XCTAssertEqual(rig.steps.phases, FirmwareJob.putBackBeside("").phases)
        XCTAssertEqual(rig.steps.all.filter { if case .remove = $0 { return true } else { return false } }, [])
        XCTAssertEqual(try rig.contents(live), podBox)
        XCTAssertEqual(try rig.outside(), outside)
        XCTAssertFalse(try rig.situation().isUnfinished)
        func essence(_ contents: [String: String]) -> [String: String] {
            contents.filter { !["cratedigger.json", "database.ignore", "rockbox.ipod"].contains($0.key) }
        }
        XCTAssertEqual(essence(try rig.contents(report.folderName)), essence(august), "with its dates")

        // As after any other that was added: no question, it is proven.
        try switchOver(rig, report.folderName)
        XCTAssertEqual(essence(try rig.contents(live)), essence(august))
        XCTAssertEqual(try rig.contents(nov), podBox)
        XCTAssertNil(rig.copies.problems(in: copy))
    }

    /// The parked PodBox was damaged: its copy goes beside it while RockPod runs,
    /// and the damaged one can be removed at any time.
    func testADamagedOneIsReplacedByItsCopy() throws {
        let rig = try FirmwareRig()
        try use(rig, "a month of plays")
        try rig.add()
        try switchOver(rig, rockPod)
        let good = try parkedCopy(rig, nov)
        try rig.ipod.spoil("\(nov)/\(plays)", Data("a month of plAys".utf8))
        XCTAssertThrowsError(try prepare(rig, nov))
        let folder = try rig.installer().putBackBeside(good).folderName
        XCTAssertEqual(folder, nov + "-2")
        try switchOver(rig, folder)
        XCTAssertEqual(try rig.text("\(live)/\(plays)"), "a month of plays")
        try rig.installer().remove(folderName: nov)
        XCTAssertNil(rig.copies.problems(in: good))
    }

    func testPuttingBackBesideIsRefusedLikeAnAdd() throws {
        let rig = try withRockPod()
        let copy = try parkedCopy(rig, rockPod)
        rig.volume.free = 40_000_000
        XCTAssertThrowsError(try rig.installer().putBackBeside(copy)) {
            guard case .noRoom(device: "IPOD", _)? = $0 as? FirmwareInstallError else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(rig.steps.all, [])
        rig.volume.free = 10_000_000_000
        try Data("about iT".utf8).write(to: copy.firmwareFolder.appendingPathComponent("docs/rockpod.txt"))
        try assertRefused(rig, FirmwareInstallError.copyDamaged(["docs/rockpod.txt"])) {
            _ = try rig.installer().putBackBeside(copy)
        }
        try FileManager.default.removeItem(at: rig.url(live))
        try assertRefused(rig, FirmwareInstallError.noFirmware(device: "IPOD")) {
            _ = try rig.installer().putBackBeside(copy)
        }
    }

    // MARK: Refusals

    func testTheSecondHalfNeedsTheFirst() throws {
        let rig = try withRockPod() // whose copy is there
        try assertRefused(rig, FirmwareInstallError.notPrepared(device: "IPOD")) { try finish(rig, rockPod) }
        try prepare(rig, rockPod)
        // Another Mac.
        try FileManager.default.removeItem(at: rig.copies.root)
        try assertRefused(rig, FirmwareInstallError.notPrepared(device: "IPOD")) { try finish(rig, rockPod) }
    }

    /// A copy of the August build does not become one of the live folder
    /// because both have the same `rockbox.ipod`.
    func testACopyOfAParkedFolderIsNotOneOfTheLiveOne() throws {
        let rig = try withRockPod()
        try FileManager.default.copyItem(at: rig.url(live), to: rig.url(aug))
        try rig.installer().prepareSwitch(folderName: aug, acceptsUnproven: true, isFirmwareRunning: true)
        for copy in copies(rig) where copy.info.parkedAs == nil { try rig.copies.remove(copy) }
        try assertRefused(rig, FirmwareInstallError.notPrepared(device: "IPOD")) { try finish(rig, rockPod) }
    }

    func testAFolderThatIsNoLongerItsCopyIsRefused() throws {
        let rig = try withRockPod()
        try prepare(rig, rockPod)
        let file = "\(rockPod)/docs/rockpod.txt"
        try rig.ipod.spoil(file, Data("about it, longer".utf8))
        try assertRefused(rig, FirmwareFolderProblem.differsFromCopy(["docs/rockpod.txt"])) { try finish(rig, rockPod) }
        try rig.ipod.addFile(file, Data("about it".utf8))
        try rig.ipod.addFile("\(rockPod)/.DS_Store", Data("Finder".utf8))

        // Of the same size, but these are read.
        let codec = "\(rockPod)/codecs/mpa.codec", good = try Data(contentsOf: rig.url(codec))
        try rig.ipod.addFile(codec, good.dropLast() + [good.last! ^ 1])
        XCTAssertThrowsError(try finish(rig, rockPod))
        try rig.ipod.addFile(codec, good)
        let image = "\(rockPod)/rockbox.ipod", whole = try Data(contentsOf: rig.url(image))
        try rig.ipod.addFile(image, whole.dropLast() + [whole.last! ^ 1])
        try assertRefused(rig, FirmwareInstallError.notPrepared(device: "IPOD")) { try finish(rig, rockPod) }
        try assertRefused(rig, FirmwareFolderProblem.damagedImage) { try prepare(rig, rockPod) }
        try rig.ipod.addFile(image, whole)
        XCTAssertEqual(try finish(rig, rockPod).parkedAs, nov, "Finder's file does not count")
    }

    func testRefusals() throws {
        let rig = try withRockPod()
        try prepare(rig, rockPod)
        try rig.ipod.addFirmware(ready)
        for name in [live, ready, ".rockbox-cd-new", ".rockbox-cd-trash", "Music", ".rockbox-none", "../x", ""] {
            try assertRefused(rig, FirmwareInstallError.notAnInstall(name)) { try prepare(rig, name) }
            try assertRefused(rig, FirmwareInstallError.notAnInstall(name)) { try finish(rig, name) }
        }
        rig.volume.verdict = .faulty("cross-linked")
        try assertRefused(rig, FirmwareInstallError.diskFault(device: "IPOD")) { try prepare(rig, rockPod) }
        rig.volume.verdict = .clean

        try FileManager.default.removeItem(at: rig.url("\(live)/rockbox.ipod"))
        try assertRefused(rig, FirmwareFolderProblem.noImage) { try prepare(rig, rockPod) }
        try assertRefused(rig, FirmwareFolderProblem.noImage) { try finish(rig, rockPod) }
        try FileManager.default.removeItem(at: rig.url(live))
        try assertRefused(rig, FirmwareInstallError.noFirmware(device: "IPOD")) { try prepare(rig, rockPod) }
        try assertRefused(rig, FirmwareInstallError.noFirmware(device: "IPOD")) { try finish(rig, rockPod) }
    }

    /// The second half makes a copy too, and disk mode is no place to find out
    /// that the Mac is full.
    func testRoomOnTheMacIsSaidFirst() throws {
        let rig = try withAugust()
        let live = try FirmwareTree.read(folder: rig.url(self.live)).bytes
        let august = try FirmwareTree.read(folder: rig.url(aug)).bytes
        let needed = live * 2 + august + 500_000_000
        try assertRefused(rig, FirmwareInstallError.noRoomOnMac(missing: 1)) {
            try rig.installer(freeOnMac: needed - 1).prepareSwitch(folderName: aug, acceptsUnproven: true,
                                                                   isFirmwareRunning: true)
        }
        XCTAssertEqual(copies(rig), [])
        _ = try rig.installer(freeOnMac: needed).prepareSwitch(folderName: aug, acceptsUnproven: true,
                                                               isFirmwareRunning: true)
        try assertRefused(rig, FirmwareInstallError.noRoomOnMac(missing: live + 500_000_000 - 1000)) {
            _ = try rig.installer(freeOnMac: 1000).finishSwitch(folderName: aug)
        }
    }

    /// Cancel, Quit and sleep, at every place where the first half asks.
    func testTheFirstHalfCanBeStoppedAnywhere() throws {
        let rig = try withRockPod()
        let before = try rig.contents("")
        var reports = 0
        try rig.installer(onProgress: { _, _ in reports += 1 }).prepareSwitch(folderName: rockPod, isFirmwareRunning: true)
        guard reports > 20 else { return XCTFail("\(reports) places") }
        for stop in 1..<reports {
            let token = FirmwareRunToken()
            var count = 0
            XCTAssertThrowsError(try rig.installer(token: token, onProgress: { _, _ in
                count += 1
                if count == stop { token.stop() }
            }).prepareSwitch(folderName: rockPod, isFirmwareRunning: true), "\(stop)") {
                XCTAssertTrue($0 is CancellationError, "\($0)")
            }
        }
        XCTAssertEqual(try rig.contents(""), before)
        XCTAssertFalse(try rig.situation().isUnfinished)
        XCTAssertNoThrow(try finish(rig, rockPod))
    }

    // MARK: What it says at the end

    func testSmallDiskFaultsAndChangedFilesAreTold() throws {
        let rig = try onRockPod()
        try FileManager.default.removeItem(at: rig.copies.root) // as on another Mac
        try rig.ipod.addFile("\(live)/docs/rockpod.txt", Data("my own".utf8))
        rig.volume.verdict = .harmless(["dirty"])
        _ = try rig.installer().prepareSwitch(folderName: nov, acceptsUnproven: true, isFirmwareRunning: true)
        try finish(rig, nov)
        let notes = try prepare(rig, rockPod)
        XCTAssertEqual(notes.first, "Changed since CrateDigger installed them: docs/rockpod.txt.")
        XCTAssertEqual(notes.count, 2)
        XCTAssertTrue(notes.last?.contains("First Aid") == true)
    }

    /// An old PodBox is not an older RockPod.
    func testOnlyOlderOnesOfTheSameSourceAreOffered() throws {
        let rig = try FirmwareRig()
        try rig.update()
        _ = try rig.installer().putBack(try XCTUnwrap(copies(rig).last), acceptsDamagedLive: false) // 13 Nov, with a receipt
        _ = try rig.installer().switchTo(folderName: dec)
        let (zip, package) = try FirmwareRig.package(info: "Target: ipodvideo\nVersion: abc-270801\n")
        let new = try rig.installer().add(package: package, zip: zip, sourceID: "rockpod", packageSHA256: nil).folderName
        try prepare(rig, new)
        XCTAssertEqual(try finish(rig, new).removable, [])
        try prepare(rig, dec)
        XCTAssertEqual(try finish(rig, dec).removable, [])
    }

    // MARK: Without a live folder

    /// With nothing that says what a folder should hold all of it is read, and
    /// between two builds of one firmware, with one in use, always.
    func testOnlyWithProofIsAFolderCheckedQuickly() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let locked = rig.url("\(nov)/fonts/big.fnt")
        func setMode(_ mode: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: locked.path)
        }
        func assertRead() {
            XCTAssertThrowsError(try rig.installer().switchTo(folderName: nov)) {
                XCTAssertEqual($0 as? FirmwareFolderProblem, .unreadable(["fonts/big.fnt"]))
            }
        }
        try setMode(0)
        assertRead()
        try FileManager.default.moveItem(at: rig.url(live), to: rig.url(dec))
        let kept = rig.mac.appendingPathComponent("kept")
        try FileManager.default.moveItem(at: rig.copies.root, to: kept)
        assertRead()
        try FileManager.default.moveItem(at: kept, to: rig.copies.root)
        XCTAssertEqual(try rig.installer().switchTo(folderName: nov).liveBuild, "build of 13 Nov 2026")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: rig.url("\(live)/fonts/big.fnt").path)
    }

    /// The iPod is in Apple's disk mode then too, and what is there does not
    /// start. The other files are the owner's, and only what this Mac has no
    /// copy of is read.
    func testWithADamagedLiveOneLittleIsRead() throws {
        let rig = try FirmwareRig()
        try rig.update()
        _ = try rig.installer().switchTo(folderName: nov)
        try use(rig, "last plays")
        try FileManager.default.removeItem(at: rig.url("\(live)/rockbox.ipod"))
        let damaged = try rig.contents(live)
        let report = try readingLittle(rig, besides: [plays, ".resume.cfg"]) { try rig.installer().switchTo(folderName: dec) }
        XCTAssertEqual(report.liveBuild, "build of 23 Dec 2026")
        let parked = try XCTUnwrap(report.parkedAs)
        XCTAssertEqual(try rig.contents(parked), damaged)
        let copy = try parkedCopy(rig, parked)
        XCTAssertNil(rig.copies.problems(in: copy))
        XCTAssertEqual(copy.info.imageSHA256, "")
        XCTAssertNil(copy.info.installID)
    }

    /// Go Back is the way out of an update that does not start, and the iPod is
    /// in Apple's disk mode. All of both firmwares is on this Mac.
    func testGoingBackFromAnUpdateThatDoesNotStartReadsLittle() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try rig.update()
        let new = try rig.contents(live)
        let report = try readingLittle(rig) { try rig.installer().switchTo(folderName: nov, isFirmwareRunning: false) }
        XCTAssertTrue(report.wasWithoutLive, "it does not start by itself")
        XCTAssertEqual(try rig.contents(live), old)
        XCTAssertEqual(try rig.contents(dec), new)
        XCTAssertNil(rig.copies.problems(in: try parkedCopy(rig, dec)))
        // What was written since is copied, however much it is.
        try rig.ipod.addFile("\(live)/library/art.dat", Data(count: 21_000_000))
        _ = try readingLittle(rig, besides: ["library/art.dat"]) {
            try rig.installer().switchTo(folderName: dec, isFirmwareRunning: false)
        }
        XCTAssertNil(rig.copies.problems(in: try parkedCopy(rig, nov)))
    }

    /// It was read back whole before it got its name.
    func testAReadyOneIsCheckedByItsReceipt() throws {
        let rig = try FirmwareRig()
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) || step == .undoRename(from: self.nov, to: self.live) {
                throw Pulled()
            }
        }))
        let codec = "\(ready)/codecs/mpa.codec", good = try Data(contentsOf: rig.url(codec))
        try rig.ipod.addFile(codec, good + [0])
        try assertRefusedReady(rig)
        try rig.ipod.addFile(codec, good)
        XCTAssertEqual(try readingLittle(rig) { try rig.installer().switchTo(folderName: ready) }.liveBuild,
                       "build of 23 Dec 2026")
    }

    private func assertRefusedReady(_ rig: FirmwareRig) throws {
        let before = try rig.contents("")
        XCTAssertThrowsError(try rig.installer().switchTo(folderName: ready)) {
            XCTAssertEqual($0 as? FirmwareFolderProblem, .differsFromReceipt(["codecs/mpa.codec"]), "\($0)")
        }
        XCTAssertEqual(try rig.contents(""), before)
        XCTAssertEqual(rig.steps.all, [])
    }
}
