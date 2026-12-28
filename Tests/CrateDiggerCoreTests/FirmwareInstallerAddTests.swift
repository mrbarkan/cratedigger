import XCTest
@testable import CrateDiggerCore

/// Try Another: a second firmware is put beside the live one, and nothing else
/// on the iPod changes, wherever the run ends.
final class FirmwareInstallerAddTests: XCTestCase {
    private let live = ".rockbox"
    private let new = ".rockbox-cd-new"
    private let ready = ".rockbox-cd-ready"
    private let trash = ".rockbox-cd-trash"
    private let nov = ".rockbox-cd-podbox-20261113"
    private let aug = ".rockbox-cd-rockpod-20260801"
    private let backup = ".rockbox_backup"

    private struct Pulled: Error {}

    private func copies(_ rig: FirmwareRig) -> [FirmwareCopy] { rig.copies.copies(volumeUUID: rig.volume.uuid) }

    /// All but the installer's own folders and those that are named.
    private func others(_ rig: FirmwareRig, but added: [String] = []) throws -> [String: String] {
        try rig.contents("").filter { path, _ in
            let top = String(path.prefix { $0 != "/" })
            return ![new, ready, trash].contains(top) && !added.contains(top)
        }
    }

    /// The folder is the package, `database.ignore` and a receipt, to the byte.
    private func assertIsThePackage(_ rig: FirmwareRig, _ folder: String, file: StaticString = #filePath,
                                    line: UInt = #line) throws {
        var expected: [String: Data] = ["database.ignore": Data()]
        for item in rig.otherPackage.files { expected[item.path] = try rig.otherZip.contents(of: item.entry) }
        let tree = try FirmwareTree.read(folder: rig.url(folder))
        XCTAssertEqual(Set(tree.files.map(\.path)), Set(expected.keys).union(["cratedigger.json"]), file: file, line: line)
        XCTAssertEqual(tree.folders, ["backdrops", "codecs", "docs", "wps", "wps/a"], file: file, line: line)
        for (path, data) in expected {
            XCTAssertEqual(try Data(contentsOf: rig.url("\(folder)/\(path)")), data, path, file: file, line: line)
        }
    }

    /// It would be there twice, one of them without the owner's settings.
    func testThePackageInUseIsNotAddedASecondTime() throws {
        let rig = try FirmwareRig()
        try rig.update()
        let before = try rig.contents("")
        XCTAssertThrowsError(try rig.installer().add(package: rig.package, zip: rig.zip, sourceID: nil,
                                                     packageSHA256: FirmwareRig.packageHash.uppercased())) {
            XCTAssertEqual($0 as? FirmwareInstallError, .alreadyInUse)
        }
        XCTAssertEqual(try rig.contents(""), before)
    }

    func testAddingAnother() throws {
        let rig = try FirmwareRig()
        let before = try rig.contents("")

        let report = try rig.add()

        XCTAssertEqual(try others(rig, but: [aug]), before, "to the byte and the date")
        XCTAssertEqual(rig.folders(), [live, aug, backup].sorted())
        try assertIsThePackage(rig, aug)
        XCTAssertEqual(report, FirmwareAddReport(folderName: aug, title: "RockPod", build: "build of 1 Aug 2026", notes: []))

        let install = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root).first { !$0.isLive })
        let receipt = try XCTUnwrap(install.receipt)
        XCTAssertEqual(install.sourceID, "rockpod")
        XCTAssertEqual(receipt.build, "0a3446e729-260801")
        XCTAssertEqual(receipt.packageSHA256, FirmwareRig.otherHash)
        XCTAssertNil(receipt.builtFrom)
        XCTAssertNil(receipt.builtFromImageSHA256)
        XCTAssertEqual(Set(receipt.files.map(\.path)), Set(rig.otherPackage.files.map(\.path)))

        // On the Mac: a copy of the new one, and none of the live one.
        XCTAssertEqual(copies(rig).map(\.info.parkedAs), [aug])
        let copy = try XCTUnwrap(copies(rig).first)
        XCTAssertNil(rig.copies.problems(in: copy))
        XCTAssertEqual(copy.info.installID, receipt.installID)
        XCTAssertTrue(copy.info.tree.hasSameListing(as: try FirmwareTree.read(folder: rig.url(aug))))
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))
        XCTAssertFalse(try rig.situation().isUnfinished)
        XCTAssertEqual(rig.steps.phases, [.checkingDisk, .preparing, .checking, .backingUp])
        XCTAssertTrue(try FirmwareFolderCheck.check(folder: rig.url(aug), target: "ipodvideo", copy: copy,
                                                    checkpoint: {}).isProven)
    }

    /// The cut-off tests are only as good as these announcements.
    func testEveryChangeIsAnnounced() throws {
        let rig = try FirmwareRig()
        XCTAssertEqual(try rig.changesNobodyAnnounced { try rig.add($0) }, [])
        let steps = rig.steps.all
        for step in steps {
            switch step {
            case .makeFolder(let path), .write(let path), .remove(let path):
                XCTAssertTrue(path == new || path.hasPrefix(new + "/"), path)
            default: break
            }
        }
        XCTAssertEqual(Array(steps.prefix(2)), [.makeFolder(new), .write("\(new)/database.ignore")])
        XCTAssertEqual(Array(steps.suffix(7)), [
            .write("\(new)/cratedigger.json"), .write("\(new)/rockbox.ipod"), .flush, .remount,
            .rename(from: new, to: ready), .rename(from: ready, to: aug), .flush,
        ])
    }

    /// Cancel, sleep and Quit at every single step, which is made and is the
    /// last. Then each thing that is offered leads to a tidy iPod. What a pulled
    /// cable and a failing step leave is in `FirmwareCutOffTests`.
    func testStoppedAfterEverySingleStep() throws {
        func prepared() throws -> FirmwareRig {
            let rig = try FirmwareRig()
            try rig.ipod.addFile("\(live)/fonts/big.fnt", Data("a font".utf8)) // small, for some eighty runs
            for folder in [nov, ready] { try rig.ipod.addFirmware(folder) }
            for folder in [new, trash] { try rig.ipod.addFile("\(folder)/docs/a", Data("a".utf8)) }
            return rig
        }
        let whole = try prepared()
        try whole.add()
        let steps = whole.steps.all
        XCTAssertGreaterThan(steps.count, 30)

        for (n, last) in steps.enumerated() {
            for button in [FirmwareSituation.Offer.removeUnfinished, .tryAgain] {
                let rig = try prepared()
                let before = try others(rig), token = FirmwareRunToken()
                var ended: Error?
                var report: FirmwareAddReport?
                do {
                    report = try rig.add(rig.installer(token: token) { _ in
                        if rig.steps.all.count == n + 1 { token.stop() }
                    })
                } catch { ended = error }

                let name = "stopped after \(n) \(last)"
                XCTAssertEqual(rig.steps.all, Array(steps[...n]), name)
                XCTAssertEqual(try others(rig, but: [aug]), before, name)
                if n == steps.count - 1 { // it is parked, and only the Mac's copy is missing
                    XCTAssertNil(ended, name)
                    XCTAssertEqual(report?.notes, ["RockPod of 1 Aug 2026 is complete on IPOD, but this Mac has no copy "
                                                   + "of it yet."], name)
                } else {
                    XCTAssertTrue(ended is CancellationError, "\(name): \(String(describing: ended))")
                }

                let situation = try rig.situation()
                if rig.folders().contains(aug) {
                    XCTAssertEqual(situation.offers, [], name)
                    try assertIsThePackage(rig, aug)
                } else if rig.steps.all.contains(.makeFolder(new)) {
                    XCTAssertEqual(situation.offers, [.removeUnfinished, .tryAgain], name)
                }
                switch button {
                case _ where !situation.isUnfinished: break
                case .tryAgain:
                    try rig.add()
                    try assertIsThePackage(rig, aug)
                default: try rig.installer().removeUnfinished()
                }
                XCTAssertFalse(try rig.situation().isUnfinished, name)
                XCTAssertEqual(try others(rig, but: [aug]), before, name)
                XCTAssertEqual(Set(rig.folders()).subtracting([live, nov, backup, aug]), [], name)
            }
        }
    }

    func testRealPackages() throws {
        let rig = try FirmwareRig()
        try FirmwareFixtures.addRealZips(to: rig.ipod.root, with: { rig.installer() }, copies: { self.copies(rig) })
        XCTAssertFalse(try rig.situation().isUnfinished)
    }

    // MARK: Refusals

    /// The run throws `expected` and nothing on the iPod is another.
    private func assertRefused<E: Error & Equatable>(_ rig: FirmwareRig, _ expected: E, line: UInt = #line,
                                                     _ run: () throws -> Void) throws {
        let before = try rig.contents("")
        XCTAssertThrowsError(try run(), line: line) { XCTAssertEqual($0 as? E, expected, "\($0)", line: line) }
        XCTAssertEqual(try rig.contents(""), before, line: line)
        XCTAssertEqual(rig.steps.all, [], line: line)
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid), line: line)
    }

    func testRefusalsBeforeAnythingIsWritten() throws {
        let rig = try FirmwareRig()
        for name in [new, ready, trash] { try rig.ipod.addFile("\(name)/a", Data("x".utf8)) }

        rig.volume.verdict = .faulty("cross-linked")
        try assertRefused(rig, FirmwareInstallError.diskFault(device: "IPOD")) { try rig.add() }
        rig.volume.verdict = .clean

        rig.volume.isAnother = true
        try assertRefused(rig, FirmwareVolumeError.otherVolume) { try rig.add() }
        rig.volume.isAnother = false

        let bytes = try FirmwareInstallPlan.fresh(rig.otherPackage).items.reduce(0) { $0 + $1.size }
        try assertRefused(rig, FirmwareInstallError.noRoomOnMac(missing: bytes + 500_000_000 - 1000)) {
            try rig.add(rig.installer(freeOnMac: 1000))
        }
        XCTAssertEqual(copies(rig), [])

        // What an earlier run left goes first, and its room counts.
        try rig.installer().removeUnfinished()
        rig.volume.free = 50_000_000
        XCTAssertThrowsError(try rig.add()) {
            guard case .noRoom(device: "IPOD", _) = $0 as? FirmwareInstallError else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(rig.steps.all, [])
    }

    /// Without one in place the way back is Put Back a Copy, not another firmware.
    func testItNeedsAFirmwareThatStarts() throws {
        let rig = try FirmwareRig()
        try rig.ipod.addFirmware(ready)
        let image = rig.url("\(live)/rockbox.ipod")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: image.path)
        XCTAssertThrowsError(try rig.add()) {
            XCTAssertEqual($0 as? FirmwareTreeError, .unreadable(["rockbox.ipod"]))
        }
        XCTAssertEqual(rig.steps.all, [])
        try FileManager.default.removeItem(at: image)
        try assertRefused(rig, FirmwareFolderProblem.noImage) { try rig.add() }
        try FileManager.default.removeItem(at: rig.url(live))
        try assertRefused(rig, FirmwareInstallError.noFirmware(device: "IPOD")) { try rig.add() }
    }

    func testTheSamePackageIsNotAddedTwice() throws {
        let rig = try FirmwareRig()
        try rig.add()
        try assertRefused(rig, FirmwareInstallError.alreadyThere(aug)) {
            try rig.add(sha256: FirmwareRig.otherHash.uppercased())
        }
        // Another one of that day is another firmware.
        XCTAssertEqual(try rig.add(sha256: "cd").folderName, aug + "-2")
        // A damaged one is none, so it can be had again.
        try Data("x".utf8).write(to: rig.url("\(aug)/rockbox.ipod"))
        XCTAssertEqual(try rig.add().folderName, aug + "-3")
    }

    func testWhatReadsBackWrongIsNotParked() throws {
        let rig = try FirmwareRig()
        let before = try others(rig)
        rig.volume.whileUnmounted = { _ in try Data("about iT".utf8).write(to: rig.url("\(self.new)/docs/rockpod.txt")) }
        XCTAssertThrowsError(try rig.add()) { XCTAssertEqual($0 as? FirmwareInstallError, .writtenWrongly) }
        XCTAssertEqual(try others(rig), before)
        XCTAssertEqual(rig.steps.all.last, .remount)
        XCTAssertEqual(try rig.situation().offers, [.removeUnfinished, .tryAgain])
    }

    func testARenameThatWasMadeAndReportedAnErrorCounts() throws {
        let rig = try FirmwareRig()
        let report = try rig.add(rig.installer { step in
            if step == .rename(from: self.ready, to: self.aug) {
                try FileManager.default.moveItem(at: rig.url(self.ready), to: rig.url(self.aug))
                throw Pulled()
            }
        })
        XCTAssertEqual(report.folderName, aug)
        XCTAssertEqual(report.notes, [])
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))
    }

    // MARK: A zip the owner picked

    func testAPickedZip() throws {
        let rig = try FirmwareRig()
        let report = try rig.add(sourceID: nil, sha256: nil)
        XCTAssertEqual(report.folderName, ".rockbox-cd-unknown-20260801")
        XCTAssertEqual(report.title, "Unknown Rockbox build")
        let install = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root).first { !$0.isLive })
        XCTAssertNotNil(install.receipt)
        XCTAssertNil(install.sourceID)

        // It may say itself who made it.
        let (zip, package) = try FirmwareRig.package(info: "Target: ipodvideo\nVersion: 3.0.1\nDistribution: RockWheel\n")
        let named = try rig.installer().add(package: package, zip: zip, sourceID: nil, packageSHA256: nil)
        XCTAssertEqual(named, FirmwareAddReport(folderName: ".rockbox-cd-rockwheel-3.0.1", title: "RockWheel",
                                                build: "version 3.0.1", notes: []))
    }

    // MARK: The copy on the Mac

    /// The firmware is on the iPod and complete, so the run did not fail.
    func testACopyThatFailsIsOnlyANote() throws {
        let rig = try FirmwareRig()
        try FileManager.default.createDirectory(at: rig.copies.root, withIntermediateDirectories: true)
        func setMode(_ mode: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: rig.copies.root.path)
        }
        let report = try rig.add(rig.installer(onProgress: { phase, _ in
            if phase == .backingUp { try? setMode(0o555) }
        }))
        try setMode(0o755)
        XCTAssertEqual(report.folderName, aug)
        XCTAssertEqual(report.notes.count, 1)
        XCTAssertTrue(report.notes[0].hasPrefix("RockPod of 1 Aug 2026 is complete on IPOD, but this Mac has no copy "
                                                + "of it yet. "), report.notes[0])
        XCTAssertEqual(copies(rig), [])
        try assertIsThePackage(rig, aug)
        XCTAssertFalse(try rig.situation().isUnfinished)
        XCTAssertNil(rig.records.record(volumeUUID: rig.volume.uuid))
    }

    /// Such a copy would vouch for a damaged folder and refuse a good one.
    func testACopyOfSomethingElseIsNotKept() throws {
        let rig = try FirmwareRig()
        var isDone = false
        let report = try rig.add(rig.installer(onProgress: { phase, _ in
            guard phase == .backingUp, !isDone else { return }
            isDone = true
            try? Data("about iT".utf8).write(to: rig.url("\(self.aug)/docs/rockpod.txt"))
        }))
        XCTAssertEqual(report.notes.count, 1)
        XCTAssertTrue(report.notes.first?.contains("docs/rockpod.txt") == true, "\(report.notes)")
        XCTAssertEqual(copies(rig), [])
    }

    /// The name was free again, and an older copy is of what had it before.
    func testAnOlderCopyLosesTheName() throws {
        let rig = try FirmwareRig()
        try rig.add()
        try FileManager.default.removeItem(at: rig.url(aug)) // by hand
        let token = FirmwareRunToken()
        try rig.add(rig.installer(token: token, onProgress: { phase, _ in if phase == .backingUp { token.stop() } }))
        XCTAssertEqual(copies(rig).map(\.info.parkedAs), [nil])
    }

    func testTheDisksSmallFaultsAreTold() throws {
        let rig = try FirmwareRig()
        rig.volume.verdict = .harmless(["dirty"])
        let notes = try rig.add().notes
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes[0].contains("First Aid"))
    }

    // MARK: What comes after

    func testItStaysThroughAnUpdateAndCanBeRemovedAndAddedAgain() throws {
        let rig = try FirmwareRig()
        let downloads = rig.packages.folder(volumeUUID: rig.volume.uuid)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let used = FirmwareRig.otherHash + ".zip", unused = String(repeating: "cd", count: 32) + ".zip"
        for name in [used, unused] { try Data().write(to: downloads.appendingPathComponent(name)) }
        func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: downloads.path) }

        try rig.add()
        XCTAssertEqual(try left(), [used])
        let added = try rig.contents(aug)
        XCTAssertThrowsError(try rig.installer().switchTo(folderName: aug)) {
            XCTAssertEqual($0 as? FirmwareInstallError, .otherFirmware)
        }
        XCTAssertEqual(try rig.update().removable, [])
        XCTAssertEqual(try rig.contents(aug), added)
        XCTAssertEqual(try left(), [used])
        XCTAssertEqual(copies(rig).filter { $0.info.parkedAs == aug }.count, 1)

        try rig.installer().remove(folderName: aug)
        XCTAssertFalse(rig.folders().contains(aug))
        XCTAssertEqual(try rig.add().folderName, aug)
    }
}
