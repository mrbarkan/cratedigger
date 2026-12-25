import XCTest
@testable import CrateDiggerCore

/// What is left, kept and said when a run does not go as planned, and what a
/// later run makes of it.
final class FirmwareInstallerTroubleTests: XCTestCase {
    private let live = ".rockbox"
    private let new = ".rockbox-cd-new"
    private let ready = ".rockbox-cd-ready"
    private let trash = ".rockbox-cd-trash"
    private let nov = ".rockbox-cd-podbox-20261113"
    private let dec = ".rockbox-cd-podbox-20261223"

    private struct Pulled: Error {}

    /// Newest first.
    private func copies(_ rig: FirmwareRig) -> [FirmwareCopy] { rig.copies.copies(volumeUUID: rig.volume.uuid) }

    private func use(_ rig: FirmwareRig, _ text: String) throws {
        try rig.ipod.addFile("\(live)/library/user/plays.dat", Data(text.utf8))
    }

    private func remove(_ names: [String], _ rig: FirmwareRig) throws {
        for name in names { try FileManager.default.removeItem(at: rig.url(name)) }
    }

    private func setMode(_ mode: Int, _ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    /// Of the live folder, without a run.
    private func makeCopy(_ rig: FirmwareRig) throws -> FirmwareCopy {
        let about = FirmwareCopy.About(volumeUUID: rig.volume.uuid, deviceName: "IPOD", title: "PodBox",
                                       sourceID: "podbox", build: nil, buildDay: nil, installID: nil)
        return try rig.copies.makeCopy(of: rig.url(live), about: about, progress: { _, _ in }, checkpoint: {})
    }

    /// Updated, gone back, and the older one used for a month.
    private func usedAfterGoingBack() throws -> FirmwareRig {
        let rig = try FirmwareRig()
        try rig.update()
        _ = try rig.installer().switchTo(folderName: nov)
        try use(rig, "a month of plays")
        return rig
    }

    // MARK: Which copy a parked folder is compared with

    func testGoingBackAfterASwitchThatWasNotConfirmed() throws {
        let rig = try usedAfterGoingBack()
        XCTAssertThrowsError(try rig.installer { step in
            if step == .flush, rig.folders().contains(self.nov), !rig.folders().contains(self.dec) {
                rig.volume.isGone = true
            }
        }.switchTo(folderName: dec)) { XCTAssertEqual($0 as? FirmwareInstallError, .unconfirmed(device: "IPOD")) }
        rig.volume.isGone = false
        XCTAssertTrue(try rig.situation().hasSwitched)
        XCTAssertNoThrow(try rig.installer().switchTo(folderName: nov))
        XCTAssertEqual(try rig.text("\(live)/library/user/plays.dat"), "a month of plays")
    }

    func testPuttingBackTheOldOneBetweenTheRenames() throws {
        let rig = try usedAfterGoingBack()
        try remove([dec], rig)
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) {
                rig.volume.isGone = true
                throw Pulled()
            }
        }))
        rig.volume.isGone = false
        XCTAssertEqual(try rig.situation().offers, [.finish(ready), .putBack(nov), .putBackCopy])
        XCTAssertNoThrow(try rig.installer().switchTo(folderName: nov))
        XCTAssertEqual(try rig.text("\(live)/library/user/plays.dat"), "a month of plays")
    }

    /// A full disk on the Mac.
    func testNoSwitchWhenTheCopyCannotBeNoted() throws {
        let rig = try usedAfterGoingBack()
        let before = try rig.contents(live)
        var locked: URL?
        XCTAssertThrowsError(try rig.installer { step in
            if step == .flush, locked == nil {
                locked = self.copies(rig)[0].folder
                try self.setMode(0o555, locked!)
            }
        }.switchTo(folderName: dec)) {
            guard case .noRecord = $0 as? FirmwareInstallError else { return XCTFail("\($0)") }
        }
        try setMode(0o755, try XCTUnwrap(locked))
        XCTAssertEqual(try rig.contents(live), before)
        XCTAssertNoThrow(try rig.installer().switchTo(folderName: dec))
        XCTAssertNoThrow(try rig.installer().switchTo(folderName: nov))
    }

    func testFinishingKeepsTheProofOfTheParkedOne() throws {
        let rig = try FirmwareRig()
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) || step == .undoRename(from: self.nov, to: self.live) {
                throw Pulled()
            }
        }))
        _ = try rig.installer().switchTo(folderName: ready)
        try rig.ipod.spoil("\(nov)/eqs/mine.cfg", Data("eQ".utf8))
        XCTAssertThrowsError(try rig.installer().switchTo(folderName: nov)) {
            XCTAssertEqual($0 as? FirmwareFolderProblem, .differsFromCopy(["eqs/mine.cfg"]))
        }
    }

    // MARK: Renames that say one thing and do another

    /// The switch was made, so it is not undone and not reported as a failure.
    func testALastRenameThatWasMadeAndReportedAnError() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        let report = try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) {
                try FileManager.default.moveItem(at: rig.url(self.ready), to: rig.url(self.live))
                throw Pulled()
            }
        })
        XCTAssertEqual(report.parkedAs, nov)
        XCTAssertEqual(try rig.contents(nov), old)
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))
        XCTAssertEqual(try rig.installer().switchTo(folderName: nov).notes, [])
    }

    /// The old firmware is in place, so the owner is not told that there is none.
    func testAnUndoThatWasMadeAndReportedAnError() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) { throw CocoaError(.fileWriteUnknown) }
            if step == .undoRename(from: self.nov, to: self.live) {
                try FileManager.default.moveItem(at: rig.url(self.nov), to: rig.url(self.live))
                throw Pulled()
            }
        })) { XCTAssertTrue($0 is CocoaError, "\($0)") }
        XCTAssertEqual(try rig.contents(live), old)
        XCTAssertEqual(try rig.situation().offers, [.removeUnfinished, .startAgain])
    }

    /// Something else made a `.rockbox` between the renames.
    func testALiveFolderThatIsNobodysIsNotCalledTheOldOne() throws {
        let rig = try FirmwareRig()
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .rename(from: self.ready, to: self.live) {
                try rig.ipod.addFile("\(self.live)/config.cfg", Data())
            }
        })) { XCTAssertEqual($0 as? FirmwareInstallError, .unconfirmed(device: "IPOD")) }
        XCTAssertTrue(rig.folders().contains(nov))
        XCTAssertEqual(try rig.situation().offers, [.finish(ready), .putBack(nov), .putBackCopy])
    }

    /// The same in a run that began without one.
    func testALiveFolderThatAppearsDuringARunIsLeftAlone() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let copy = try XCTUnwrap(copies(rig).last)
        try remove([live, nov], rig)
        rig.volume.whileUnmounted = { _ in
            if !rig.folders().contains(self.live) { try rig.ipod.addFile("\(self.live)/config.cfg", Data("x".utf8)) }
        }
        XCTAssertThrowsError(try rig.installer().putBack(copy, acceptsDamagedLive: false)) {
            XCTAssertEqual($0 as? FirmwareCopyError, .changed(device: "IPOD"))
        }
        XCTAssertEqual(try rig.contents(live, dates: false).count, 1)
        XCTAssertFalse(rig.steps.all.contains(.rename(from: ready, to: live)))
    }

    // MARK: One read that failed

    /// `-ready` may be the only firmware that starts.
    func testNothingIsRemovedWhenTheLiveImageCannotBeRead() throws {
        let rig = try FirmwareRig()
        try rig.update()
        try rig.ipod.addFirmware(ready)
        let image = rig.url("\(live)/rockbox.ipod")
        try setMode(0, image)
        let folders = rig.folders()
        for run in [{ _ = try rig.update() }, { _ = try rig.installer().switchTo(folderName: self.nov) },
                    { _ = try rig.installer().switchTo(folderName: self.ready) }] {
            XCTAssertThrowsError(try run()) {
                XCTAssertEqual($0 as? FirmwareTreeError, .unreadable(["rockbox.ipod"]))
            }
            XCTAssertEqual(rig.steps.all, [])
        }
        XCTAssertEqual(rig.folders(), folders)
        try setMode(0o644, image)
    }

    // MARK: What was being done

    func testAPutBackIsStartedAgainWithItsCopy() throws {
        let rig = try FirmwareRig()
        try rig.update()
        _ = try rig.installer().switchTo(folderName: nov) // so that there is a newer copy too
        let first = try XCTUnwrap(copies(rig).last)
        func cutOff() throws {
            XCTAssertThrowsError(try rig.installer { step in
                if step == .write("\(self.new)/rockbox.ipod") { throw Pulled() }
            }.putBack(first, acceptsDamagedLive: false))
        }
        try cutOff()
        XCTAssertEqual(try rig.situation().offers, [.removeUnfinished, .putBackAgain(copy: first.info.folderName)])
        XCTAssertFalse(try rig.situation().closesRecord)
        try rig.installer().removeUnfinished()
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))

        // Without a firmware the unfinished folder says it itself, on any Mac.
        try remove([live, dec], rig)
        try cutOff()
        rig.records.close(volumeUUID: rig.volume.uuid)
        XCTAssertEqual(try rig.situation().offers, [.putBackAgain(copy: first.info.folderName), .putBackCopy])
        _ = try rig.installer().putBack(first, acceptsDamagedLive: false)
        XCTAssertFalse(rig.steps.all.contains(.write("\(new)/fonts/big.fnt")), "gone on with")
    }

    // MARK: Putting back

    /// Names that macOS puts on FAT in its own way. They came from the iPod, so
    /// they go back to it.
    func testTheOwnersFilesKeepTheirNames() throws {
        let names = ["eqs/Loud?.cfg", "eqs/Rock: loud.cfg", "eqs/Loud .", "notes/a <b>.txt", "notes/back\\slash"]
        let rig = try FirmwareRig()
        for name in names { try rig.ipod.addFile("\(live)/\(name)", Data(name.utf8)) }
        try rig.update()
        let copy = try XCTUnwrap(copies(rig).last)
        for name in names { XCTAssertEqual(try rig.text("\(live)/\(name)"), name) }
        try remove([live, nov], rig)
        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        for name in names { XCTAssertEqual(try rig.text("\(live)/\(name)"), name) }
    }

    /// Cut off between the last byte of a file and its date.
    func testAFileWithoutItsDateIsWrittenAgain() throws {
        let rig = try FirmwareRig()
        let plays = "library/user/plays.dat"
        let old = try rig.contents(live)[plays]
        try rig.update()
        let copy = try XCTUnwrap(copies(rig).last)
        try remove([live, nov], rig)
        XCTAssertThrowsError(try rig.installer { step in
            if step == .write("\(self.new)/\(plays)") {
                try rig.ipod.addFile("\(self.new)/\(plays)", try Data(
                    contentsOf: copy.firmwareFolder.appendingPathComponent(plays)))
                throw Pulled()
            }
        }.putBack(copy, acceptsDamagedLive: false))
        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        XCTAssertEqual(try rig.contents(live)[plays], old)
    }

    /// The disk holds two names apart that `FirmwareTree.key` does not.
    func testTwoNamesWithOneKeyComeRight() throws {
        let rig = try FirmwareRig()
        let names = ["eqs/kir.cfg", "eqs/kır.cfg"]
        for name in names { try rig.ipod.addFile("\(live)/\(name)", Data(name.utf8)) }
        XCTAssertEqual(FirmwareTree.key(names[0]), FirmwareTree.key(names[1]))
        XCTAssertThrowsError(try rig.update()) {
            XCTAssertEqual($0 as? FirmwarePlanError, .clash(names[1]), "an update takes no chance with them")
        }
        let copy = try makeCopy(rig)
        try remove([live], rig)
        XCTAssertThrowsError(try rig.installer { step in
            if step == .write("\(self.new)/\(names[1])") { throw Pulled() }
        }.putBack(copy, acceptsDamagedLive: false))
        // And one of the two reads back wrong.
        let first = rig.volume.remounts + 1
        rig.volume.whileUnmounted = { count in
            if count == first { try rig.ipod.addFile("\(self.new)/\(names[0])", Data("eqs/kIr.cfg".utf8)) }
        }
        _ = try rig.installer().putBack(copy, acceptsDamagedLive: false)
        for name in names { XCTAssertEqual(try rig.text("\(live)/\(name)"), name) }
    }

    func testTheImageGetsANewDate() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)["rockbox.ipod"]
        try rig.update()
        _ = try rig.installer().putBack(try XCTUnwrap(copies(rig).last), acceptsDamagedLive: false)
        let now = try XCTUnwrap(try rig.contents(live)["rockbox.ipod"])
        XCTAssertEqual(now.prefix(64), old?.prefix(64))
        XCTAssertNotEqual(now, old, "the player looks at the date")
    }

    /// Before the live folder is copied, which takes a minute.
    func testNoRoomIsSaidFirst() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let copy = try XCTUnwrap(copies(rig).last), count = copies(rig).count
        rig.volume.free = 40_000_000
        func assertNoRoom() {
            XCTAssertThrowsError(try rig.installer().putBack(copy, acceptsDamagedLive: false)) {
                guard case .noRoom = $0 as? FirmwareInstallError else { return XCTFail("\($0)") }
            }
            XCTAssertEqual(rig.steps.all, [])
        }
        assertNoRoom()
        XCTAssertEqual(copies(rig).count, count)
        try remove([live, nov], rig)
        assertNoRoom()
    }

    // MARK: A damaged folder that was parked

    func testAParkedFolderWithoutAnImageCanBeRemoved() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let copy = try XCTUnwrap(copies(rig).last)
        try remove(["\(live)/rockbox.ipod"], rig)
        let parked = try XCTUnwrap(try rig.installer().putBack(copy, acceptsDamagedLive: false).parkedAs)
        let listed = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root)
            .first { $0.folderName == parked })
        XCTAssertFalse(listed.hasImage)
        XCTAssertEqual(FirmwareText.installLine(listed), "PodBox · build of 23 Dec 2026 · damaged")
        XCTAssertThrowsError(try rig.installer().switchTo(folderName: parked))
        try rig.installer().remove(folderName: parked)
        XCTAssertFalse(rig.folders().contains(parked))
    }

    func testAParkedFolderThatCannotBeReadIsRemovedOnlyWhenTheOwnerSaysSo() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let copy = try XCTUnwrap(copies(rig).last)
        try setMode(0, rig.url("\(live)/eqs/mine.cfg"))
        let parked = try XCTUnwrap(try rig.installer().putBack(copy, acceptsDamagedLive: true).parkedAs)
        XCTAssertThrowsError(try rig.installer().remove(folderName: parked)) {
            XCTAssertEqual($0 as? FirmwareTreeError, .unreadable(["eqs/mine.cfg"]))
        }
        XCTAssertEqual(rig.steps.all, [])
        try rig.installer().remove(folderName: parked, acceptsNoCopy: true)
        XCTAssertFalse(rig.folders().contains(parked))
    }

    /// The read-only bit, which Finder and Windows set.
    func testLockedFilesDoNotStayBehind() throws {
        let rig = try FirmwareRig()
        try rig.ipod.addFile("\(ready)/a", Data())
        try rig.ipod.addFile("\(live)/eqs/locked.cfg", Data("eq".utf8))
        for path in ["\(ready)/a", "\(live)/eqs/locked.cfg"] {
            XCTAssertEqual(lchflags(rig.url(path).path, UInt32(UF_IMMUTABLE)), 0)
        }
        try rig.update()
        XCTAssertEqual(try rig.text("\(live)/eqs/locked.cfg"), "eq")
        try rig.installer().remove(folderName: nov)
        XCTAssertFalse(rig.folders().contains { $0.hasPrefix(".rockbox-cd") })
    }

    // MARK: What is kept on the Mac

    func testRunsThatFailDoNotPileUpCopies() throws {
        let rig = try FirmwareRig()
        rig.volume.remountError = FirmwareVolumeError.inUse
        for _ in 0..<6 { XCTAssertThrowsError(try rig.update()) }
        XCTAssertEqual(copies(rig).count, 4, "the very first, the newest, and two besides")
        XCTAssertEqual(copies(rig).filter(\.info.isFirst).count, 1)
    }

    /// The iPod's disk damaged a parked one: its copy is the only good one now.
    func testTheCopyOfAParkedFolderOutlivesItsDamage() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let (zip, package) = try FirmwareRig.package(info: "Target: ipodvideo\nVersion: -270105\n",
                                                     image: RockboxImageTests.image(code: [7, 7, 7, 7]))
        let jan = ".rockbox-cd-podbox-20270105"
        let release = FirmwareFixtures.release(sha256: String(repeating: "cd", count: 32))
        _ = try rig.installer().update(package: package, zip: zip, release: release, themes: [], keepsDefaults: true)
        let copy = try XCTUnwrap(copies(rig).first { $0.info.parkedAs == dec })
        // One bad cluster: the receipt no longer fits, so it no longer counts.
        let file = rig.url("\(dec)/rockbox.ipod")
        var image = try Data(contentsOf: file)
        image[image.count - 1] ^= 0xff
        try image.write(to: file)
        let zipOfDec = rig.packages.folder(volumeUUID: rig.volume.uuid)
            .appendingPathComponent("\(FirmwareRig.packageHash).zip")
        try FileManager.default.createDirectory(at: zipOfDec.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: zipOfDec)

        for name in [nov, jan, nov, jan] { _ = try rig.installer().switchTo(folderName: name) }

        XCTAssertThrowsError(try rig.installer().switchTo(folderName: dec))
        XCTAssertNil(rig.copies.problems(in: copy))
        XCTAssertTrue(FileManager.default.fileExists(atPath: zipOfDec.path))
    }

    /// The iPod's disk damaged the parked one, and the owner removed it and
    /// added that build anew: the copy from before the damage has the plays.
    func testTheCopyFromBeforeTheDamageOutlivesARemoval() throws {
        for damaged in ["codecs/mpa.codec", "library/user/plays.dat"] {
            let rig = try usedAfterGoingBack()
            _ = try rig.installer().switchTo(folderName: dec)
            let good = try XCTUnwrap(copies(rig).first { $0.info.parkedAs == nov })
            let data = try Data(contentsOf: rig.url("\(nov)/\(damaged)"))
            try rig.ipod.spoil("\(nov)/\(damaged)", data.dropLast() + [data.last! ^ 1])
            XCTAssertThrowsError(try rig.installer().switchTo(folderName: nov), damaged)
            try rig.installer().remove(folderName: nov)
            let (zip, package) = try FirmwareRig.package(info: "Target: ipodvideo\nVersion: -261113\n",
                                                         image: RockboxImageTests.image())
            let anew = try rig.installer().add(package: package, zip: zip, sourceID: "podbox", packageSHA256: nil).folderName
            XCTAssertEqual(anew, nov)
            for name in [nov, dec, nov, dec, nov] { _ = try rig.installer().switchTo(folderName: name) }

            XCTAssertNil(rig.copies.problems(in: good), damaged)
            _ = try rig.installer().putBack(good, acceptsDamagedLive: false)
            XCTAssertEqual(try rig.text("\(live)/library/user/plays.dat"), "a month of plays")
        }
    }

    /// A folder that cannot be read whole goes without a copy: the one from
    /// before is all there is.
    func testTheCopyOfAnUnreadableOneOutlivesItsRemoval() throws {
        let rig = try usedAfterGoingBack()
        _ = try rig.installer().switchTo(folderName: dec)
        let good = try XCTUnwrap(copies(rig).first { $0.info.parkedAs == nov })
        try setMode(0, rig.url("\(nov)/fonts/big.fnt"))
        try rig.installer().remove(folderName: nov, acceptsNoCopy: true)
        XCTAssertEqual(copies(rig).first { $0.folder == good.folder }?.info.isKept, true)
    }

    /// The copy of an update is made before the renames. One of a run that
    /// failed after it is of a folder that is gone.
    func testRunsThatFailAtTheEndDoNotPileUpCopies() throws {
        let rig = try FirmwareRig()
        for _ in 0..<5 {
            XCTAssertThrowsError(try rig.update(rig.installer { step in
                if step == .rename(from: self.live, to: self.nov) { throw Pulled() }
            }))
        }
        XCTAssertEqual(copies(rig).filter { $0.info.buildDay == "2026-12-23" }.count, 1, "of the one that is there")
        try rig.update()
        XCTAssertEqual(copies(rig).filter { $0.info.buildDay == "2026-12-23" }.count, 1)
    }

    /// The copy of a folder that never went live can be the very one that is
    /// put back, and that folder is removed on the way.
    func testTheCopyOfAnUnfinishedUpdateCanBePutBack() throws {
        for hasLive in [true, false] {
            let rig = try FirmwareRig()
            XCTAssertThrowsError(try rig.update(rig.installer { step in
                if step == .rename(from: self.ready, to: self.live) || (!hasLive && step == .undoRename(from: self.nov, to: self.live)) {
                    throw Pulled()
                }
            }))
            XCTAssertEqual(rig.folders().contains(live), hasLive)
            let copy = try XCTUnwrap(copies(rig).first)
            XCTAssertEqual(copy.info.buildDay, "2026-12-23")
            XCTAssertEqual(try rig.installer().putBack(copy, acceptsDamagedLive: false).liveBuild, "build of 23 Dec 2026")
            XCTAssertNil(rig.copies.problems(in: copy))
        }
    }

    /// The iPod is as good without it.
    func testAnUpdateWithoutRoomForItsCopyOnTheMac() throws {
        let rig = try FirmwareRig()
        let bytes = try FirmwareTree.read(folder: rig.url(live)).bytes
        // Room for the copy of the old one and not a byte more: the new folder is larger.
        let report = try rig.update(rig.installer(freeOnMac: bytes + 500_000_000))
        XCTAssertEqual(copies(rig).map(\.info.parkedAs), [nov])
        XCTAssertTrue(report.notes.last?.hasPrefix("PodBox of 23 Dec 2026 is complete on IPOD, but this Mac has no copy of it yet. ")
                      == true, "\(report.notes)")
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .backingUp, .preparing, .checking, .switching])
    }

    /// Removing an install leaves a copy of it on the Mac, which older copies
    /// of the others do not push out.
    func testTheCopyOfARemovedInstallStays() throws {
        let rig = try FirmwareRig()
        try rig.ipod.addFirmware(".rockbox-aug")
        try rig.ipod.addFile(".rockbox-aug/rockbox.ipod", RockboxImageTests.image(code: [5, 5, 5, 5]))
        try rig.update()
        try rig.installer().remove(folderName: ".rockbox-aug")
        let copy = copies(rig)[0]
        for name in [nov, dec, nov, dec, nov, dec] { _ = try rig.installer().switchTo(folderName: name) }
        XCTAssertNil(rig.copies.problems(in: copy))
    }

    /// "Remove 5 older firmwares … a full copy of each goes to this Mac first, so it can be put back."
    func testEveryOneRemovedInARowCanBePutBack() throws {
        for count in 3...5 {
            let rig = try FirmwareRig()
            let folders = (1...count).map { ".rockbox-cd-podbox-2026100\($0)" }
            var images: [String] = []
            for (index, folder) in folders.enumerated() {
                try rig.ipod.addFirmware(folder)
                try rig.ipod.addFile("\(folder)/rockbox.ipod", RockboxImageTests.image(code: [UInt8(index + 1), 5, 5, 5]))
                images.append(try DeviceFileIO.sha256(of: rig.url("\(folder)/rockbox.ipod")))
            }
            for folder in folders { try rig.installer().remove(folderName: folder) }
            try rig.update()
            let there = Set(copies(rig).map(\.info.imageSHA256))
            XCTAssertEqual(images.filter { !there.contains($0) }, [], "\(count) removed")
        }
    }

    /// "Remove Older Ones…" after going to an older build.
    func testOlderOnesAreOlderThanTheOneInUse() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let oct = ".rockbox-cd-podbox-20261010"
        try rig.ipod.addFirmware(oct)
        for (folder, day) in [(nov, "261113"), (oct, "261010")] {
            try rig.ipod.addFile("\(folder)/rockbox-info.txt", Data("Target: ipodvideo\nVersion: -\(day)\n".utf8))
            let tree = try FirmwareTree.read(folder: rig.url(folder)).hashed(folder: rig.url(folder), checkpoint: {})
            let receipt = FirmwareReceipt(
                installID: UUID(), sourceID: "podbox", build: "-\(day)", packageSHA256: nil,
                imageSHA256: try DeviceFileIO.sha256(of: rig.url("\(folder)/rockbox.ipod")), builtFrom: nil,
                builtFromImageSHA256: nil, files: tree.files.filter { FirmwareUpdateCheck.isCompared($0.path) }
                    .map { .init(path: $0.path, size: Int($0.size), sha256: $0.sha256!) })
            try rig.ipod.addFile("\(folder)/cratedigger.json", JSONEncoder().encode(receipt))
        }
        let report = try rig.installer().switchTo(folderName: oct)
        XCTAssertEqual(report.liveBuild, "build of 10 Oct 2026")
        XCTAssertEqual(report.removable, [], "13 Nov is newer than the 10 Oct in use")
    }

    /// There is no firmware in use, so no question can be about it.
    func testAnUnfinishedFolderThatCannotBeReadIsNoQuestion() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let copy = try XCTUnwrap(copies(rig).last)
        try remove([live, nov], rig)
        XCTAssertThrowsError(try rig.installer { step in
            if step == .write(self.new + "/rockbox.ipod") { throw Pulled() }
        }.putBack(copy, acceptsDamagedLive: false))
        let locked = rig.url(new + "/eqs")
        try setMode(0, locked)
        // The run renames the folder it is in.
        defer { try? setMode(0o755, rig.url(".rockbox-cd-trash/eqs")) }
        XCTAssertThrowsError(try rig.installer().putBack(copy, acceptsDamagedLive: false)) {
            XCTAssertNil(FirmwareJob.putBack(copy.info.folderName).question(in: $0), "\($0)")
        }
        XCTAssertFalse(rig.folders().contains(new), "the next run begins anew")
    }

    /// Without a firmware that starts, `-new` and `-ready` may be what brings one back.
    func testWhatIsBesideALiveOneThatDoesNotStartStays() throws {
        let rig = try FirmwareRig()
        for folder in [new, ready] { try rig.ipod.addFirmware(folder) }
        try setMode(0, rig.url(live + "/rockbox.ipod"))
        defer { try? setMode(0o644, rig.url(live + "/rockbox.ipod")) }
        try rig.installer().removeUnfinished()
        XCTAssertTrue(Set(rig.folders()).isSuperset(of: [new, ready]), "\(rig.folders())")
    }

    func testTheCopyThatIsPutBackIsNotTidiedAway() throws {
        let rig = try FirmwareRig()
        let made = try (0..<5).map { _ in try makeCopy(rig) }
        XCTAssertNoThrow(try rig.installer().putBack(made[1], acceptsDamagedLive: false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: made[1].folder.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: made[2].folder.path), "the others are tidied")
    }

    /// It may be the install that a copy is the only good one of.
    func testNothingIsTidiedWhileAnInstallCannotBeRead() throws {
        let rig = try FirmwareRig()
        try rig.ipod.addFirmware(".rockbox-aug")
        try setMode(0, rig.url(".rockbox-aug/rockbox.ipod"))
        rig.volume.remountError = FirmwareVolumeError.inUse
        for _ in 0..<6 { XCTAssertThrowsError(try rig.update()) }
        XCTAssertEqual(copies(rig).count, 6)
    }

    /// Its package may be among the downloads, and not be had again.
    func testNoDownloadIsTidiedWhileAnInstallCannotBeRead() throws {
        let rig = try FirmwareRig()
        let downloads = rig.packages.folder(volumeUUID: rig.volume.uuid)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let zip = downloads.appendingPathComponent(String(repeating: "cd", count: 32) + ".zip")
        try Data().write(to: zip)
        try rig.ipod.addFirmware(".rockbox-aug")
        try setMode(0, rig.url(".rockbox-aug/rockbox.ipod"))
        try rig.update()
        XCTAssertTrue(FileManager.default.fileExists(atPath: zip.path))
        try setMode(0o644, rig.url(".rockbox-aug/rockbox.ipod"))
        _ = try rig.installer().switchTo(folderName: nov)
        XCTAssertFalse(FileManager.default.fileExists(atPath: zip.path), "no install came from it")
    }

    func testChangedPackageFilesAreNamed() throws {
        let rig = try FirmwareRig()
        try rig.update()
        _ = try rig.installer().switchTo(folderName: nov)
        try FileManager.default.removeItem(at: rig.copies.root) // as on another Mac
        try rig.ipod.addFile("\(dec)/docs/help.txt", Data("my own".utf8))
        let report = try rig.installer().switchTo(folderName: dec)
        XCTAssertEqual(report.notes, ["Changed since CrateDigger installed them: docs/help.txt."])
    }

    // MARK: Removing

    /// The new name is on the disk before the first file goes, or a cut could
    /// leave half an install under its old name.
    func testARemovalRenamesFirst() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let count = try rig.contents(nov).count + 1
        try rig.installer().remove(folderName: nov)
        XCTAssertEqual(Array(rig.steps.all.prefix(2)), [.rename(from: nov, to: trash), .flush])
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .backingUp, .removing])
        XCTAssertEqual(rig.steps.fractions(.removing).count, count + 1)
        XCTAssertEqual(rig.steps.fractions(.removing).last, 1)
    }

    func testARemovalStartsOverOnce() throws {
        let rig = try FirmwareRig()
        try rig.update()
        var changes = 0
        let installer = rig.installer(onProgress: { phase, fraction in
            guard phase == .backingUp, fraction == 1, changes == 0 else { return }
            changes += 1
            try? Data("PLYS, one more".utf8).write(to: rig.url("\(self.nov)/library/user/plays.dat"))
        })
        try installer.remove(folderName: nov)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(try String(contentsOf: copies(rig)[0].firmwareFolder
            .appendingPathComponent("library/user/plays.dat"), encoding: .utf8), "PLYS, one more")
    }

    func testTheDisksSmallFaultsAreToldAfterARemovalToo() throws {
        let rig = try FirmwareRig()
        try rig.update()
        rig.volume.verdict = .harmless(["dirty"])
        XCTAssertEqual(try rig.installer().remove(folderName: nov).count, 1)
        XCTAssertEqual(try rig.installer().removeUnfinished().count, 1)
    }

    // MARK: What the owner reads

    func testADamagedCopyInAnUpdateIsNotTheOwnersToChoose() throws {
        let rig = try FirmwareRig()
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .makeFolder(self.new) {
                try Data("eQ".utf8).write(to: self.copies(rig)[0].firmwareFolder.appendingPathComponent("eqs/mine.cfg"))
            }
        })) { XCTAssertEqual($0 as? FirmwareCopyError, .mismatch(["eqs/mine.cfg"])) }
    }

    func testAnUnreadableParkedOneCanBePutBackFromACopy() throws {
        let rig = try FirmwareRig()
        try rig.update()
        try setMode(0, rig.url("\(nov)/eqs/mine.cfg"))
        XCTAssertThrowsError(try rig.installer().switchTo(folderName: nov)) {
            XCTAssertEqual($0.localizedDescription, "eqs/mine.cfg in this folder could not be read, so it may not "
                           + "start. If this Mac has a copy of it, press Put Back a Copy… in Preferences > Devices.")
        }
    }

    /// The cable is pulled at each place a run asks for the iPod, and in the
    /// middle of a write: the owner reads that it is gone, not what that broke.
    func testAPulledCableIsCalledThat() throws {
        func run(_ name: String, updated: Bool = true, _ body: (FirmwareRig, FirmwareInstaller) throws -> Void) throws {
            var isPulled = true, asked = 1
            while isPulled {
                let rig = try FirmwareRig()
                if updated { try rig.update() }
                let away = rig.mac.appendingPathComponent("unplugged")
                try FileManager.default.createDirectory(at: rig.mac, withIntermediateDirectories: true)
                var left = asked
                rig.volume.afterRoot = {
                    left -= 1
                    guard left == 0 else { return }
                    rig.volume.isGone = true
                    try FileManager.default.moveItem(at: rig.ipod.root, to: away)
                }
                var ended: Error?
                do { try body(rig, rig.installer()) } catch { ended = error }
                isPulled = rig.volume.isGone
                if isPulled {
                    try FileManager.default.moveItem(at: away, to: rig.ipod.root)
                    let isExpected = ended as? FirmwareVolumeError == .gone
                        || ended as? FirmwareInstallError == .unconfirmed(device: "IPOD")
                    XCTAssertTrue(isExpected, "\(name), place \(asked): \(ended.map { "\($0)" } ?? "no error")")
                } else {
                    XCTAssertNil(ended)
                }
                asked += 1
            }
            XCTAssertGreaterThan(asked, 3)
        }
        try run("update", updated: false) { rig, installer in try rig.update(installer) }
        try run("go back") { _, installer in _ = try installer.switchTo(folderName: self.nov) }
        try run("put back") { rig, installer in
            _ = try installer.putBack(try XCTUnwrap(self.copies(rig).last), acceptsDamagedLive: false)
        }
        try run("remove") { _, installer in try installer.remove(folderName: self.nov) }

        let rig = try FirmwareRig()
        XCTAssertThrowsError(try rig.update(rig.installer { step in
            if step == .write("\(self.new)/fonts/big.fnt") {
                rig.volume.isGone = true
                throw DeviceFileIOError(operation: "Write", path: "", code: ENXIO)
            }
        })) { XCTAssertEqual($0 as? FirmwareVolumeError, .gone) }
    }

    // MARK: What the sheet shows

    func testEachPhaseReportsHowFarItIs() throws {
        let rig = try FirmwareRig()
        func assertComplete(_ phases: [FirmwarePhase], line: UInt = #line) {
            for phase in phases {
                let fractions = rig.steps.fractions(phase)
                XCTAssertEqual(fractions.last, 1, "\(phase)", line: line)
                XCTAssertGreaterThan(fractions.count, 5, "\(phase)", line: line)
                XCTAssertEqual(fractions, fractions.sorted(), "\(phase)", line: line)
            }
        }
        try rig.update()
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .backingUp, .preparing, .checking, .switching])
        assertComplete([.backingUp, .preparing, .checking])
        _ = try rig.installer().switchTo(folderName: nov)
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .checking, .backingUp, .switching])
        assertComplete([.checking, .backingUp])
        _ = try rig.installer().putBack(try XCTUnwrap(copies(rig).last), acceptsDamagedLive: false)
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .backingUp, .preparing, .checking, .switching])
        assertComplete([.backingUp, .preparing, .checking])
    }

    /// The disk check may be silent for 10 minutes. What follows it may not.
    func testSilenceAfterTheDiskCheckIsNoAnswer() throws {
        let rig = try FirmwareRig()
        let token = FirmwareRunToken()
        var isWithoutAnswer: Bool?
        rig.volume.afterRoot = {
            guard isWithoutAnswer == nil else { return }
            isWithoutAnswer = token.isWithoutAnswer(at: Date().addingTimeInterval(30))
        }
        try rig.update(rig.installer(token: token))
        XCTAssertEqual(isWithoutAnswer, true)
    }

    /// Nor is a disk that takes its time to mount.
    func testASlowMountIsNotCalledNoAnswer() throws {
        let rig = try FirmwareRig()
        let token = FirmwareRunToken()
        var isWithoutAnswer: Bool?
        rig.volume.whileUnmounted = { _ in
            isWithoutAnswer = token.isWithoutAnswer(at: Date().addingTimeInterval(60))
        }
        try rig.update(rig.installer(token: token))
        XCTAssertEqual(isWithoutAnswer, false)
    }

    /// Not only between two files: one can take a minute.
    func testAStopInTheMiddleOfAPackageFile() throws {
        let rig = try FirmwareRig()
        let old = try rig.contents(live)
        let (zip, package) = try FirmwareRig.package(extra: ["big.bin": String(repeating: "x", count: 3 << 20)])
        let token = FirmwareRunToken()
        XCTAssertThrowsError(try rig.installer(token: token) { step in
            if step == .write("\(self.new)/big.bin") { token.stop() }
        }.update(package: package, zip: zip, release: rig.release, themes: [], keepsDefaults: true)) {
            XCTAssertTrue($0 is CancellationError)
        }
        let size = try FileManager.default.attributesOfItem(atPath: rig.url("\(new)/big.bin").path)[.size] as? Int
        XCTAssertEqual(size, 0)
        XCTAssertEqual(try rig.contents(live), old)
    }

    func testAStopDuringTheDiskCheckCountsRightAfterIt() throws {
        let rig = try FirmwareRig()
        let token = FirmwareRunToken()
        rig.volume.verdict = .faulty("a fault")
        rig.volume.beforeVerdict = { token.stop() }
        XCTAssertThrowsError(try rig.update(rig.installer(token: token))) { XCTAssertTrue($0 is CancellationError) }
    }
}
