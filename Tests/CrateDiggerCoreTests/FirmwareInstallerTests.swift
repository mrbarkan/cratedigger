import XCTest
@testable import CrateDiggerCore

/// Runs of the installer on a `FakeIPod`. What every single cut-off leaves is
/// another test's matter; here are the runs that end well and each refusal.
final class FirmwareInstallerTests: XCTestCase {
    private let live = ".rockbox"
    private let new = ".rockbox-cd-new"
    private let ready = ".rockbox-cd-ready"
    private let trash = ".rockbox-cd-trash"
    private let nov = ".rockbox-cd-podbox-20261113"
    private let dec = ".rockbox-cd-podbox-20261223"
    /// The fake iPod's own, which merely begins with the same letters.
    private let backup = ".rockbox_backup"

    private struct Pulled: Error, Equatable {}

    /// The run throws this error and not one byte, date or name on the iPod is another.
    private func assertRefused<E: Error & Equatable>(_ rig: FirmwareRig, _ expected: E, stepsMayRun: Bool = false,
                                                     file: StaticString = #filePath, line: UInt = #line,
                                                     _ run: () throws -> Void) throws {
        let before = try rig.contents("")
        XCTAssertThrowsError(try run(), file: file, line: line) {
            XCTAssertEqual($0 as? E, expected, "\($0)", file: file, line: line)
        }
        XCTAssertEqual(try rig.contents(""), before, file: file, line: line)
        if !stepsMayRun { XCTAssertEqual(rig.steps.all, [], file: file, line: line) }
    }

    private func remove(_ path: String, _ rig: FirmwareRig) throws {
        try FileManager.default.removeItem(at: rig.url(path))
    }

    private func lock(_ path: String, _ rig: FirmwareRig) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: rig.url(path).path)
    }

    // MARK: Update

    func testAnUpdate() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live), outside = try rig.outside(), backupBefore = try rig.contents(backup)

        let report = try rig.update()

        XCTAssertEqual(rig.folders(), [live, nov, backup].sorted())
        XCTAssertEqual(try rig.contents(nov), old, "the old folder is whole under its other name")
        XCTAssertEqual(try rig.outside(), outside)
        XCTAssertEqual(try rig.contents(backup), backupBefore)

        // The new one: the package over everything the owner has.
        let now = try rig.contents(live)
        for path in ["library/user/plays.dat", "library/user/playback.log", "eqs/mine.cfg", "fonts/big.fnt", "eqs",
                     "trim.config"] {
            XCTAssertEqual(now[path], old[path], "\(path), with its date")
        }
        XCTAssertEqual(try rig.text("\(live)/docs/help.txt"), "new help")
        XCTAssertEqual(try Data(contentsOf: rig.url("\(live)/rockbox.ipod")), FirmwareRig.newImage)
        XCTAssertTrue(try rig.text("\(live)/config.cfg").contains("volume: -20"))
        XCTAssertNotNil(now["database.ignore"])
        XCTAssertNil(now[FirmwareInstaller.marker])

        // Its receipt.
        let install = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root).first(where: \.isLive))
        let receipt = try XCTUnwrap(install.receipt)
        XCTAssertEqual(install.sourceID, "podbox")
        XCTAssertEqual(receipt.packageSHA256, FirmwareRig.packageHash)
        XCTAssertNil(receipt.builtFrom, "the old one had no receipt")
        XCTAssertEqual(receipt.builtFromImageSHA256, String(try XCTUnwrap(old["rockbox.ipod"]).prefix(64)))
        XCTAssertEqual(Set(receipt.files.map(\.path)), Set(rig.package.files.map(\.path)).subtracting(["config.cfg"]),
                       "config.cfg is the owner's")

        XCTAssertEqual(report.parkedAs, nov)
        XCTAssertEqual(report.liveTitle, "PodBox")
        XCTAssertTrue(report.liveBuild.contains("23 Dec 2026"), report.liveBuild)
        XCTAssertFalse(report.wasWithoutLive)
        XCTAssertEqual(report.removable, [])

        // On the Mac.
        let copies = rig.copies.copies(volumeUUID: rig.volume.uuid)
        XCTAssertEqual(copies.map(\.info.parkedAs), [nov])
        XCTAssertNil(copies.first.flatMap(rig.copies.problems))
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))
        XCTAssertFalse(try rig.situation().isUnfinished)
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .backingUp, .preparing, .checking, .switching])
    }

    /// The cut-off test is only as good as these announcements.
    func testEveryChangeIsAnnouncedAndNoneIsInTheLiveFolder() throws {
        let rig = try FirmwareRig()
        var unannounced: [String] = []
        var known = Set(rig.ipod.allRelativePaths())
        var last: FirmwareStep?
        try rig.update(rig.installer { step in
            // What the step before this one changed is what it said.
            let now = Set(rig.ipod.allRelativePaths())
            let changed = now.symmetricDifference(known)
            known = now
            switch last {
            case .makeFolder(let path), .write(let path), .remove(let path):
                if changed != [path] { unannounced.append("\(String(describing: last)): \(changed)") }
            case .rename: break
            default: if !changed.isEmpty { unannounced.append("\(String(describing: last)): \(changed)") }
            }
            last = step
        })
        XCTAssertEqual(unannounced, [])

        let steps = rig.steps.all
        for step in steps {
            switch step {
            case .makeFolder(let path), .write(let path), .remove(let path):
                XCTAssertTrue(path == new || path.hasPrefix(new + "/"), path)
            default: break
            }
        }
        XCTAssertEqual(Array(steps.prefix(2)), [.makeFolder(new), .write("\(new)/database.ignore")])
        XCTAssertEqual(Array(steps.suffix(10)), [
            .write("\(new)/cratedigger.json"), .write("\(new)/rockbox.ipod"), .flush, .remount,
            .rename(from: new, to: ready), .flush,
            .rename(from: live, to: nov), .flush, .rename(from: ready, to: live), .flush,
        ])
    }

    func testASecondUpdateOffersTheOlderInstallAndTidiesTheMac() throws {
        let rig = try FirmwareRig()
        try rig.update()
        // Something nobody needs any more, and the package of the live one.
        let downloads = rig.packages.folder(volumeUUID: rig.volume.uuid)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let unused = String(repeating: "cd", count: 32) + ".zip", used = FirmwareRig.packageHash + ".zip"
        for name in [unused, used] { try Data().write(to: downloads.appendingPathComponent(name)) }
        // The 13 Nov one as if CrateDigger had built it.
        let image = try DeviceFileIO.sha256(of: rig.url("\(nov)/rockbox.ipod"))
        let receipt = FirmwareReceipt(installID: UUID(), sourceID: "podbox", build: "-261113", packageSHA256: "cc",
                                      imageSHA256: image, builtFrom: nil, builtFromImageSHA256: nil, files: [])
        try rig.ipod.addFile("\(nov)/cratedigger.json", JSONEncoder().encode(receipt))

        let (zip, package) = try FirmwareRig.package(info: "Target: ipodvideo\nVersion: -270105\n",
                                                     image: RockboxImageTests.image(code: [7, 7, 7, 7]))
        let report = try rig.installer().update(package: package, zip: zip, release: rig.release, themes: [],
                                                keepsDefaults: true)

        XCTAssertEqual(report.parkedAs, dec)
        XCTAssertEqual(report.removable, [nov])
        XCTAssertEqual(rig.folders(), [live, nov, dec, backup].sorted())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: downloads.path), [used])
    }

    func testTheSameBuildAgainGetsANumber() throws {
        let rig = try FirmwareRig()
        try rig.ipod.addFile("\(nov)/config.cfg", Data()) // no install, but the name is taken
        try FileManager.default.createDirectory(at: rig.url("\(nov)-2"), withIntermediateDirectories: false)
        XCTAssertEqual(try rig.update().parkedAs, "\(nov)-3")
        XCTAssertEqual(try rig.contents("\(nov)-2"), [:])
    }

    func testLeftoversOfAnOldRunAreRemovedFirst() throws {
        let rig = try FirmwareRig()
        for name in [new, ready, trash] { try rig.ipod.addFile("\(name)/a/b", Data("x".utf8)) }
        try rig.update()
        XCTAssertEqual(rig.folders(), [live, nov, backup].sorted())
        XCTAssertNil(try rig.contents(live)["a"])
    }

    func testHarmlessFaultsAreOnlyMentioned() throws {
        let rig = try FirmwareRig()
        rig.volume.verdict = .harmless(["free count"])
        let report = try rig.update()
        XCTAssertTrue(report.notes.contains { $0.contains("First Aid") }, "\(report.notes)")
    }

    // MARK: Refusals of an update

    func testRefusalsBeforeAnythingIsWritten() throws {
        let rig = try FirmwareRig()

        rig.volume.verdict = .faulty("cross-linked")
        try assertRefused(rig, FirmwareInstallError.diskFault(device: "IPOD")) { try rig.update() }
        rig.volume.verdict = .clean

        let other = FirmwareFixtures.release(sourceID: "rockbox-stable", sha256: "aa")
        try assertRefused(rig, FirmwareInstallError.otherFirmware) {
            _ = try rig.installer().update(package: rig.package, zip: rig.zip, release: other, themes: [],
                                           keepsDefaults: true)
        }

        rig.volume.isAnother = true
        try assertRefused(rig, FirmwareVolumeError.otherVolume) { try rig.update() }
        rig.volume.isAnother = false

        XCTAssertThrowsError(try rig.update(rig.installer(freeOnMac: 1000))) {
            guard case .noRoomOnMac(let missing) = $0 as? FirmwareInstallError else { return XCTFail("\($0)") }
            XCTAssertGreaterThan(missing, 500_000_000)
        }
        XCTAssertEqual(rig.steps.all, [])

        rig.volume.free = 50_000_000
        XCTAssertThrowsError(try rig.update()) {
            guard case let .noRoom(device, missing) = $0 as? FirmwareInstallError else { return XCTFail("\($0)") }
            XCTAssertEqual(device, "IPOD")
            XCTAssertGreaterThan(missing, 2_500_000)
        }
        XCTAssertEqual(rig.steps.all, [])
        XCTAssertEqual(rig.copies.copies(volumeUUID: rig.volume.uuid).count, 0, "said before the copy is made")
    }

    func testNoUpdateWithoutAFirmwareThatStarts() throws {
        let rig = try FirmwareRig()
        try remove("\(live)/rockbox.ipod", rig)
        try assertRefused(rig, FirmwareFolderProblem.noImage) { try rig.update() }
        try remove(live, rig)
        try assertRefused(rig, FirmwareInstallError.noFirmware(device: "IPOD")) { try rig.update() }
    }

    func testAFileThatCannotBeReadStopsTheUpdateByName() throws {
        let rig = try FirmwareRig()
        for path in ["eqs/mine.cfg", "docs/help.txt"] { try lock("\(live)/\(path)", rig) }
        XCTAssertThrowsError(try rig.update()) {
            XCTAssertEqual($0 as? FirmwareTreeError, .unreadable(["docs/help.txt", "eqs/mine.cfg"]), "\($0)")
        }
        XCTAssertEqual(rig.steps.all, [])
    }

    func testAStoppedRunMakesNoFurtherChange() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        let token = FirmwareRunToken()
        XCTAssertThrowsError(try rig.update(rig.installer(token: token) { step in
            if step == .write("\(self.new)/fonts/big.fnt") { token.stop() }
        })) { XCTAssertTrue($0 is CancellationError) }

        XCTAssertEqual(rig.steps.all.last, .write("\(new)/fonts/big.fnt"))
        XCTAssertEqual(try rig.contents(live), old)
        XCTAssertEqual(try rig.situation().offers, [.removeUnfinished, .startAgain])
        // Start Again.
        try rig.update()
        XCTAssertEqual(rig.folders(), [live, nov, backup].sorted())
    }

    // MARK: The check

    func testWhatReadsBackWrongNeverGoesLive() throws {
        let breaks: [(String, (FirmwareRig) throws -> Void)] = [
            ("another byte", { try Data("new helq".utf8).write(to: $0.url(".rockbox-cd-new/docs/help.txt")) }),
            ("a file more", { try $0.ipod.addFile(".rockbox-cd-new/extra", Data()) }),
            ("a file less", { try FileManager.default.removeItem(at: $0.url(".rockbox-cd-new/trim.config")) }),
            ("a folder less", { try FileManager.default.removeItem(at: $0.url(".rockbox-cd-new/backdrops")) }),
        ]
        for (name, damage) in breaks {
            let rig = try FirmwareRig()
            let old = try rig.contents(live)
            rig.volume.whileUnmounted = { _ in try damage(rig) }
            XCTAssertThrowsError(try rig.update(), name) {
                XCTAssertEqual($0 as? FirmwareInstallError, .writtenWrongly, name)
            }
            XCTAssertEqual(try rig.contents(live), old, name)
            XCTAssertEqual(rig.steps.all.last, .remount, name)
        }
    }

    func testAVolumeThatDoesNotComeBack() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        rig.volume.remountError = FirmwareVolumeError.inUse
        XCTAssertThrowsError(try rig.update()) { XCTAssertEqual($0 as? FirmwareVolumeError, .inUse) }
        XCTAssertEqual(try rig.contents(live), old)
    }

    func testAnotherVolumeAtThePathBeforeTheSwitch() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.new, to: self.ready) { rig.volume.isAnother = true }
        })) { XCTAssertEqual($0 as? FirmwareVolumeError, .otherVolume) }
        XCTAssertEqual(try rig.contents(live), old)
    }

    // MARK: The live folder changes under the run

    func testOneChangeStartsTheRunOver() throws {
        let rig = try FirmwareRig()
        rig.volume.whileUnmounted = { count in
            if count == 1 { try rig.ipod.addFile(".rockbox/library/user/plays.dat", Data("PLYS, one more".utf8)) }
        }
        try rig.update()
        XCTAssertEqual(rig.volume.remounts, 2)
        XCTAssertEqual(try rig.text("\(live)/library/user/plays.dat"), "PLYS, one more")
        XCTAssertEqual(try rig.text("\(nov)/library/user/plays.dat"), "PLYS, one more")
        XCTAssertEqual(rig.folders(), [live, nov, backup].sorted())
    }

    func testASecondChangeStopsIt() throws {
        let rig = try FirmwareRig()
        rig.volume.whileUnmounted = { count in
            try rig.ipod.addFile(".rockbox/library/user/plays.dat", Data(repeating: 1, count: 10 + count))
        }
        XCTAssertThrowsError(try rig.update()) {
            XCTAssertEqual($0 as? FirmwareCopyError, .changed(device: "IPOD"))
        }
        XCTAssertEqual(rig.volume.remounts, 2)
        XCTAssertEqual(try Data(contentsOf: rig.url("\(live)/library/user/plays.dat")).count, 12)
        XCTAssertEqual(rig.records.record(volumeUUID: rig.volume.uuid)?.isSwitching, false)
    }

    // MARK: The renames

    func testAFailedSecondRenameIsUndone() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) { throw Pulled() }
        })) { XCTAssertTrue($0 is Pulled) }
        XCTAssertEqual(Array(rig.steps.all.suffix(2)), [.undoRename(from: nov, to: live), .flush])
        XCTAssertEqual(try rig.contents(live), old)
        XCTAssertEqual(rig.records.record(volumeUUID: rig.volume.uuid)?.kind, .update, "what Start Again is")
        XCTAssertEqual(try rig.situation().offers, [.removeUnfinished, .startAgain])
    }

    func testWhenTheUndoFailsTheOwnerIsToldAndCanFinish() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) || step == .undoRename(from: self.nov, to: self.live) {
                throw Pulled()
            }
        })) { XCTAssertEqual($0 as? FirmwareInstallError, .withoutFirmware(device: "IPOD")) }
        XCTAssertEqual(rig.records.record(volumeUUID: rig.volume.uuid)?.livesOnAs, nov)
        XCTAssertEqual(try rig.situation().offers, [.finish(ready), .putBack(nov), .putBackCopy])

        let report = try rig.installer().switchTo(folderName: ready)
        XCTAssertTrue(report.wasWithoutLive)
        XCTAssertNil(report.parkedAs)
        XCTAssertEqual(try rig.contents(nov), old)
        XCTAssertEqual(try Data(contentsOf: rig.url("\(live)/rockbox.ipod")), FirmwareRig.newImage)
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))
        XCTAssertFalse(try rig.situation().isUnfinished)
    }

    func testTheIPodGoesBetweenTheRenames() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) {
                rig.volume.isGone = true
                throw Pulled()
            }
        })) { XCTAssertEqual($0 as? FirmwareInstallError, .unconfirmed(device: "IPOD")) }
        // Connected again, the old one is put back.
        rig.volume.isGone = false
        XCTAssertEqual(try rig.situation().offers, [.finish(ready), .putBack(nov), .putBackCopy])
        _ = try rig.installer().switchTo(folderName: nov)
        XCTAssertEqual(try rig.contents(live), old)
    }

    func testTheIPodGoesRightAfterTheSecondRename() throws {
        let rig = try FirmwareRig()
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .flush, !rig.folders().contains(self.ready), rig.folders().contains(self.nov) {
                rig.volume.isGone = true
            }
        })) { XCTAssertEqual($0 as? FirmwareInstallError, .unconfirmed(device: "IPOD")) }
        rig.volume.isGone = false
        XCTAssertNotNil(rig.records.record(volumeUUID: rig.volume.uuid))
        XCTAssertTrue(try rig.situation().closesRecord)
        XCTAssertFalse(try rig.situation().isUnfinished)
    }

    func testAStopDuringTheRenamesWaits() throws {
        let rig = try FirmwareRig()
        let token = FirmwareRunToken()
        let report = try rig.update(rig.installer(token: token) { step in
            if step == .rename(from: self.live, to: self.nov) { token.stop() }
        })
        XCTAssertEqual(report.parkedAs, nov)
        XCTAssertThrowsError(try token.checkpoint())
    }

    func testAStopRightBeforeTheRenamesWins() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        let token = FirmwareRunToken()
        XCTAssertThrowsError(try rig.update(rig.installer(token: token) { step in
            // The flush that begins the switch is the last change before it.
            if step == .flush, rig.folders().contains(self.ready) { token.stop() }
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(rig.steps.all.last, .flush)
        XCTAssertEqual(try rig.contents(live), old)
        XCTAssertEqual(rig.records.record(volumeUUID: rig.volume.uuid)?.isSwitching, false)
    }

    /// The renames begin only with the token's leave, whatever came before.
    func testATokenThatHasSwitchedDoesNotSwitchAgain() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        let token = FirmwareRunToken()
        XCTAssertTrue(token.beginSwitching())
        token.endSwitching()
        XCTAssertThrowsError(try rig.update(rig.installer(token: token))) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try rig.contents(live), old)
    }

    func testNoRenameWithoutARecord() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try FileManager.default.createDirectory(at: rig.mac, withIntermediateDirectories: true)
        try Data().write(to: rig.records.folder) // a file where the folder should be
        XCTAssertThrowsError(try rig.update()) {
            guard case .noRecord = $0 as? FirmwareInstallError else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(try rig.contents(live), old)
    }

    // MARK: Switch

    func testGoingBackAndForthRestoresEachExactly() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live), outside = try rig.outside()
        try rig.update()
        let updated = try rig.contents(live)

        let back = try rig.installer().switchTo(folderName: nov)
        XCTAssertEqual(back.parkedAs, dec)
        XCTAssertEqual(back.notes, [], "proven by the copy made when it was parked")
        XCTAssertEqual(try rig.contents(live), old)
        XCTAssertEqual(try rig.contents(dec), updated)
        XCTAssertEqual(rig.folders(), [live, dec, backup].sorted())

        let forth = try rig.installer().switchTo(folderName: dec)
        XCTAssertEqual(forth.parkedAs, nov)
        XCTAssertEqual(try rig.contents(live), updated)
        XCTAssertEqual(try rig.contents(nov), old)
        XCTAssertEqual(try rig.outside(), outside)
    }

    func testAParkedFolderThatChangedIsRefused() throws {
        let rig = try FirmwareRig()
        try rig.update()
        try rig.ipod.addFile("\(nov)/.DS_Store", Data("Finder".utf8))
        try rig.ipod.addFile("\(nov)/eqs/mine.cfg", Data("eQ".utf8))
        try assertRefused(rig, FirmwareFolderProblem.differsFromCopy(["eqs/mine.cfg"])) {
            _ = try rig.installer().switchTo(folderName: nov)
        }
        try rig.ipod.addFile("\(nov)/eqs/mine.cfg", Data("eq".utf8))
        XCTAssertEqual(try rig.installer().switchTo(folderName: nov).parkedAs, dec, "Finder's file does not count")
    }

    func testAFolderNobodyVouchesForIsAskedAboutAndHiddenFromTheDatabase() throws {
        let rig = try FirmwareRig()
        try rig.ipod.addFirmware(".rockbox-old")
        try remove(".rockbox-old/database.ignore", rig)
        try assertRefused(rig, FirmwareInstallError.unproven(".rockbox-old")) {
            _ = try rig.installer().switchTo(folderName: ".rockbox-old")
        }
        XCTAssertEqual(rig.copies.copies(volumeUUID: rig.volume.uuid).count, 0)
        let report = try rig.installer().switchTo(folderName: ".rockbox-old", acceptsUnproven: true)
        XCTAssertEqual(report.notes, [])
        XCTAssertNotNil(try rig.contents(live)["database.ignore"])
        XCTAssertEqual(rig.steps.all.first, .write(".rockbox-old/database.ignore"))
    }

    func testSwitchRefusals() throws {
        let rig = try FirmwareRig()
        for name in [live, new, trash, "Music", ".rockbox-none", "../x", ".rockbox-a/b", ""] {
            try assertRefused(rig, FirmwareInstallError.notAnInstall(name)) {
                _ = try rig.installer().switchTo(folderName: name)
            }
        }
        // Its receipt says it is another firmware.
        let image = RockboxImageTests.image(code: [5, 5, 5, 5])
        try rig.ipod.addFirmware(".rockbox-other")
        let file = try rig.ipod.addFile(".rockbox-other/rockbox.ipod", image)
        let receipt = FirmwareReceipt(installID: UUID(), sourceID: "rockpod", build: nil, packageSHA256: nil,
                                      imageSHA256: try DeviceFileIO.sha256(of: file), builtFrom: nil,
                                      builtFromImageSHA256: nil, files: [])
        try rig.ipod.addFile(".rockbox-other/cratedigger.json", JSONEncoder().encode(receipt))
        try assertRefused(rig, FirmwareInstallError.otherFirmware) {
            _ = try rig.installer().switchTo(folderName: ".rockbox-other")
        }
        // An unfinished update, and the iPod played on.
        try rig.ipod.addFirmware(ready)
        try assertRefused(rig, FirmwareInstallError.outdated(device: "IPOD")) {
            _ = try rig.installer().switchTo(folderName: ready)
        }
        try remove(live, rig)
        try assertRefused(rig, FirmwareFolderProblem.noImage) {
            _ = try rig.installer().switchTo(folderName: backup)
        }
    }

    // MARK: Put back a copy

    private func copy(_ rig: FirmwareRig) throws -> FirmwareCopy {
        try XCTUnwrap(rig.copies.copies(volumeUUID: rig.volume.uuid).last)
    }

    /// The live folder is the copy, but for its receipt and what was added so
    /// that the player finds no music in it.
    private func assertLive(_ rig: FirmwareRig, is old: [String: String], file: StaticString = #filePath,
                            line: UInt = #line) throws {
        func essential(_ contents: [String: String]) -> [String: String] {
            // `rockbox.ipod` always gets a new date.
            contents.filter { $0.key != "cratedigger.json" }
                .reduce(into: [:]) { $0[$1.key] = $1.key == "rockbox.ipod" ? String($1.value.prefix(64)) : $1.value }
        }
        XCTAssertEqual(essential(try rig.contents(live)), essential(old), file: file, line: line)
        let install = FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root).first(where: \.isLive)
        XCTAssertNotNil(install?.receipt, "never without an ID", file: file, line: line)
        XCTAssertFalse(try rig.situation().isUnfinished, file: file, line: line)
    }

    func testPuttingBackBesideALiveOne() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try rig.update()
        let updated = try rig.contents(live)
        let copy = try copy(rig)
        // Shown in Finder.
        try Data("Finder".utf8).write(to: copy.firmwareFolder.appendingPathComponent(".DS_Store"))

        let report = try rig.installer().putBack(copy, acceptsDamagedLive: false)

        try assertLive(rig, is: old)
        XCTAssertEqual(report.parkedAs, dec)
        XCTAssertEqual(try rig.contents(dec), updated)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.folder.path), "the copy itself stays")
        let receipt = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root)
            .first(where: \.isLive)?.receipt)
        XCTAssertNil(receipt.packageSHA256, "the package is not known")
        XCTAssertNotNil(receipt.builtFrom)
        // And it can be switched to and from like any other.
        XCTAssertEqual(try rig.installer().switchTo(folderName: dec).parkedAs, "\(nov)-2")
        XCTAssertNoThrow(try rig.installer().switchTo(folderName: "\(nov)-2"))
    }

    func testPuttingBackWithoutALiveOne() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try rig.update()
        let copy = try copy(rig)
        for name in [live, nov] { try remove(name, rig) }
        XCTAssertFalse(try rig.situation().isUnfinished)

        let report = try rig.installer().putBack(copy, acceptsDamagedLive: false)

        try assertLive(rig, is: old)
        XCTAssertTrue(report.wasWithoutLive)
        XCTAssertNil(report.parkedAs)
        XCTAssertEqual(rig.folders(), [live, backup].sorted())
    }

    func testPuttingBackOverADamagedLiveOne() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try rig.update()
        let copy = try copy(rig)
        try lock("\(live)/eqs/mine.cfg", rig)

        try XCTAssertThrowsError(rig.installer().putBack(copy, acceptsDamagedLive: false)) {
            XCTAssertEqual($0 as? FirmwareTreeError, .unreadable(["eqs/mine.cfg"]))
        }
        XCTAssertEqual(rig.steps.all, [])

        let report = try rig.installer().putBack(copy, acceptsDamagedLive: true)
        XCTAssertEqual(report.parkedAs, dec)
        try assertLive(rig, is: old)
        XCTAssertTrue(rig.ipod.allRelativePaths(under: dec).contains("\(dec)/eqs/mine.cfg"), "parked as it is")
    }

    /// Such a one does not start, whatever its name and size say.
    func testPuttingBackOverALiveOneWhoseImageCannotBeRead() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try rig.update()
        let copy = try copy(rig)
        try rig.ipod.addFirmware(ready) // what an earlier run left may still be needed
        try lock("\(live)/rockbox.ipod", rig)
        XCTAssertThrowsError(try rig.installer().putBack(copy, acceptsDamagedLive: false)) {
            XCTAssertEqual($0 as? FirmwareTreeError, .unreadable(["rockbox.ipod"]))
        }
        XCTAssertTrue(rig.folders().contains(ready))
        XCTAssertTrue(try rig.installer().putBack(copy, acceptsDamagedLive: true).wasWithoutLive)
        try assertLive(rig, is: old)
    }

    func testPuttingBackOverALiveOneWithoutAnImage() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try rig.update()
        let copy = try copy(rig)
        try remove("\(live)/rockbox.ipod", rig)
        let damaged = try rig.contents(live)

        let report = try rig.installer().putBack(copy, acceptsDamagedLive: false)

        XCTAssertTrue(report.wasWithoutLive)
        try assertLive(rig, is: old)
        XCTAssertEqual(try rig.contents(try XCTUnwrap(report.parkedAs)), damaged)
    }

    func testABuildCrateDiggerDoesNotKnow() throws {
        let rig = try FirmwareRig(live: false)
        try rig.ipod.addFirmware()
        try rig.ipod.addFile(".rockbox/rockbox-info.txt", Data("Target: ipodvideo\nVersion: abcdef\n".utf8))
        let folder = rig.url(live)
        let about = FirmwareCopy.About(volumeUUID: rig.volume.uuid, deviceName: "IPOD", title: "Rockbox",
                                       sourceID: nil, build: nil, buildDay: nil, installID: nil)
        let copy = try rig.copies.makeCopy(of: folder, about: about, progress: { _, _ in }, checkpoint: {})
        try remove(live, rig)
        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        let install = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root).first)
        XCTAssertNotNil(install.receipt)
        XCTAssertNil(install.receipt?.sourceID)
        XCTAssertNil(install.receipt?.build)
    }

    func testPutBackRefusals() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let good = try copy(rig)

        // Another firmware than the one that is live: neither a source nor the same image.
        let unknown = FirmwareCopy.About(volumeUUID: rig.volume.uuid, deviceName: "IPOD", title: "Rockbox",
                                         sourceID: nil, build: nil, buildDay: nil, installID: nil)
        let other = try rig.copies.makeCopy(of: rig.url(nov), about: unknown, progress: { _, _ in }, checkpoint: {})
        try assertRefused(rig, FirmwareInstallError.otherFirmware) {
            _ = try rig.installer().putBack(other, acceptsDamagedLive: true)
        }

        try Data("eQ".utf8).write(to: good.firmwareFolder.appendingPathComponent("eqs/mine.cfg"))
        try assertRefused(rig, FirmwareInstallError.copyDamaged(["eqs/mine.cfg"])) {
            _ = try rig.installer().putBack(good, acceptsDamagedLive: true)
        }
    }

    /// Apple's disk mode may stop answering in a long write, and then nothing
    /// else can write to this iPod.
    func testWithoutALiveOneACutOffPutBackGoesOn() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try rig.update()
        let copy = try copy(rig)
        for name in [live, nov] { try remove(name, rig) }
        XCTAssertThrowsError(try rig.installer { step in
            if step == .write("\(self.new)/library/user/plays.dat") { throw Pulled() }
        }.putBack(copy, acceptsDamagedLive: false))
        let begun = rig.steps.all
        XCTAssertTrue(begun.contains(.write("\(new)/fonts/big.fnt")))
        XCTAssertEqual(try rig.situation().offers, [.putBackAgain(copy: copy.info.folderName), .putBackCopy])
        // Cut off in the middle of a file, and one that is not in the copy.
        try rig.ipod.addFile("\(new)/eqs/mine.cfg", Data("e".utf8))
        try rig.ipod.addFile("\(new)/extra", Data("e".utf8))

        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)

        try assertLive(rig, is: old)
        XCTAssertFalse(rig.steps.all.contains(.write("\(new)/fonts/big.fnt")), "kept")
        XCTAssertTrue(rig.steps.all.contains(.write("\(new)/eqs/mine.cfg")))
        XCTAssertTrue(rig.steps.all.contains(.write("\(new)/rockbox.ipod")))
        XCTAssertNil(try rig.contents(live)[FirmwareInstaller.marker])
    }

    func testWithoutALiveOneWhatReadsBackWrongIsWrittenOnceMore() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        try rig.update()
        let copy = try copy(rig)
        for name in [live, nov] { try remove(name, rig) }
        func damage() throws { try Data("eQ".utf8).write(to: rig.url("\(new)/eqs/mine.cfg")) }

        rig.volume.whileUnmounted = { _ in try damage() }
        XCTAssertThrowsError(try rig.installer().putBack(copy, acceptsDamagedLive: false)) {
            XCTAssertEqual($0 as? FirmwareInstallError, .writtenWrongly)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.url("\(new)/\(FirmwareInstaller.marker)").path),
                       "the next run begins anew")

        let first = rig.volume.remounts + 1
        rig.volume.whileUnmounted = { count in if count == first { try damage() } }
        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        try assertLive(rig, is: old)
    }

    /// An older `-ready` may be all there is until the new folder is proven.
    func testWithoutALiveOneAnOldReadyStaysUntilTheNewOneIsProven() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let copy = try copy(rig)
        try FileManager.default.moveItem(at: rig.url(nov), to: rig.url(ready))
        try remove(live, rig)
        rig.volume.remountError = Pulled()
        XCTAssertThrowsError(try rig.installer().putBack(copy, acceptsDamagedLive: false))
        XCTAssertTrue(rig.folders().contains(ready))
        rig.volume.remountError = nil
        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        XCTAssertEqual(rig.folders(), [live, backup].sorted())
    }

    // MARK: Remove

    func testRemovingAParkedOne() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let updated = try rig.contents(live), old = try rig.contents(nov), outside = try rig.outside()

        try rig.installer().remove(folderName: nov)

        XCTAssertEqual(rig.folders(), [live, backup].sorted())
        XCTAssertEqual(try rig.contents(live), updated)
        XCTAssertEqual(try rig.outside(), outside)
        XCTAssertEqual(rig.steps.all.first, .rename(from: nov, to: trash))
        let copy = try copy(rig)
        XCTAssertEqual(copy.info.tree.files.count, old.values.filter { $0 != "dir" }.count)
        XCTAssertNil(rig.copies.problems(in: copy))
    }

    func testRemoveRefusals() throws {
        let rig = try FirmwareRig()
        for name in [live, new, ready, trash, backup, "Music", ".rockbox-none"] {
            try assertRefused(rig, FirmwareInstallError.notAnInstall(name)) {
                try rig.installer().remove(folderName: name)
            }
        }
        try rig.update()
        try remove(live, rig)
        try assertRefused(rig, FirmwareInstallError.noFirmware(device: "IPOD")) {
            try rig.installer().remove(folderName: nov)
        }
    }

    func testARemovalThatWasCutOffIsFinished() throws {
        let rig = try FirmwareRig()
        try rig.update()
        XCTAssertThrowsError(try rig.installer { step in
            if step == .remove("\(self.trash)/eqs/mine.cfg") { throw Pulled() }
        }.remove(folderName: nov))
        XCTAssertEqual(try rig.situation().offers, [.finishRemoving])
        try rig.installer().removeUnfinished()
        XCTAssertEqual(rig.folders(), [live, backup].sorted())
    }

    func testRemovingWhatIsUnfinished() throws {
        let rig = try FirmwareRig()
        for name in [new, ready, trash] { try rig.ipod.addFile("\(name)/a", Data()) }
        let before = try rig.contents(live)
        // Without a firmware that starts, the others may be what is needed.
        try FileManager.default.moveItem(at: rig.url(live), to: rig.url(nov))
        try rig.installer().removeUnfinished()
        XCTAssertEqual(rig.folders(), [nov, new, ready, backup].sorted())

        try FileManager.default.moveItem(at: rig.url(nov), to: rig.url(live))
        try rig.installer().removeUnfinished()
        XCTAssertEqual(rig.folders(), [live, backup].sorted())
        XCTAssertEqual(try rig.contents(live), before)
    }
}
