import CryptoKit
import XCTest
@testable import CrateDiggerCore

final class FirmwareCopyStoreTests: XCTestCase {
    private var base: URL!
    private var ipod: FakeIPod!
    private var store: FirmwareCopyStore!
    private var live: URL { ipod.root.appendingPathComponent(".rockbox", isDirectory: true) }

    private let about = FirmwareCopy.About(volumeUUID: "UUID-1", deviceName: "IPOD", title: "PodBox",
                                           sourceID: "podbox", build: "-261113", buildDay: "2026-11-13",
                                           installID: nil)
    private let noon = Date(timeIntervalSince1970: 1_798_113_600)

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Copies-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // Not made yet: the store makes it.
        store = FirmwareCopyStore(root: base.appendingPathComponent("Firmware", isDirectory: true))
        ipod = try FakeIPod(flavour: .noRockbox)
        try ipod.addFirmware()
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: base) }

    @discardableResult
    private func make(_ about: FirmwareCopy.About? = nil, at now: Date? = nil,
                      checkpoint: () throws -> Void = {}) throws -> FirmwareCopy {
        try store.makeCopy(of: live, about: about ?? self.about, now: now ?? noon,
                           progress: { _, _ in }, checkpoint: checkpoint)
    }

    private func namesInStore() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? []).sorted()
    }

    private func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Show in Finder leaves one in the copy, or in any folder of it.
    func testAFileOfFindersIsNoDifference() throws {
        let copy = try make()
        for name in [".DS_Store", "codecs/.DS_Store"] {
            try Data("Finder".utf8).write(to: copy.firmwareFolder.appendingPathComponent(name))
        }
        XCTAssertNil(store.problems(in: copy))
        try Data().write(to: copy.firmwareFolder.appendingPathComponent("codecs/other"))
        XCTAssertEqual(store.problems(in: copy), ["codecs/other"])
    }

    /// One that was on the iPod is a file like any other.
    func testAFileOfFindersThatWasCopiedCounts() throws {
        try ipod.addFile(".rockbox/.DS_Store", Data("iPod".utf8))
        let copy = try make()
        try Data("Mac".utf8).write(to: copy.firmwareFolder.appendingPathComponent(".DS_Store"))
        XCTAssertEqual(store.problems(in: copy), [".DS_Store"])
    }

    func testTheNameItWasParkedUnderIsNoted() throws {
        let copy = try make()
        XCTAssertNil(copy.info.parkedAs)
        try store.note(parkedAs: ".rockbox-cd-podbox-20261113", of: copy, volumeUUID: "UUID-1")
        let read = try XCTUnwrap(store.copies(volumeUUID: "UUID-1").first)
        XCTAssertEqual(read.info.parkedAs, ".rockbox-cd-podbox-20261113")
        XCTAssertEqual(read.info.tree, copy.info.tree)
        XCTAssertNil(store.problems(in: read))
    }

    /// A name is free again once its folder went live, and the next one gets it.
    func testOnlyTheLastCopyOfAParkedFolderHasItsName() throws {
        let nov = ".rockbox-cd-podbox-20261113", dec = ".rockbox-cd-podbox-20261223"
        func parkedAs() -> [String?] { store.copies(volumeUUID: "UUID-1").map(\.info.parkedAs) } // newest first
        try store.note(parkedAs: nov, of: try make(at: noon + 1), volumeUUID: "UUID-1")
        try store.note(parkedAs: dec, of: try make(at: noon + 2), volumeUUID: "UUID-1")
        XCTAssertEqual(parkedAs(), [dec, nov])
        try store.note(parkedAs: nov, of: try make(at: noon + 3), volumeUUID: "UUID-1")
        XCTAssertEqual(parkedAs(), [nov, dec, nil])
        // Parked without a copy: nothing on the Mac is what is in it.
        try store.note(parkedAs: nov, of: nil, volumeUUID: "UUID-1")
        XCTAssertEqual(parkedAs(), [nil, dec, nil])
        // A copy that is gone cannot be noted, and that is not kept quiet.
        let gone = try make(at: noon + 4)
        try store.remove(gone)
        XCTAssertThrowsError(try store.note(parkedAs: dec, of: gone, volumeUUID: "UUID-1"))
        XCTAssertEqual(parkedAs(), [nil, dec, nil])
    }

    func testACopyIsByteForByteWithItsDates() throws {
        try ipod.addFile(".rockbox/._config.cfg", FakeIPod.appleDoubleBytes())
        try ipod.addFile(".rockbox/fonts/big.fnt", Data((0..<(3 << 20)).map { UInt8($0 % 251) }))
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: old], ofItemAtPath: live.appendingPathComponent("config.cfg").path)
        let before = try ipod.manifest()
        var done: [Int64] = []
        var total: Int64 = 0

        let copy = try store.makeCopy(of: live, about: about, now: noon,
                                      progress: { done.append($0); total = $1 }, checkpoint: {})

        XCTAssertEqual(try ipod.manifest(), before)
        let source = try FirmwareTree.read(folder: live)
        XCTAssertTrue(copy.info.tree.hasSameListing(as: source))
        let copied = try FirmwareTree.read(folder: copy.firmwareFolder)
        XCTAssertEqual(copied.files.map(\.path), source.files.map(\.path))
        XCTAssertEqual(copied.folders, source.folders)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: copy.firmwareFolder.appendingPathComponent("._config.cfg").path))
        for file in copy.info.tree.files {
            let data = try Data(contentsOf: copy.firmwareFolder.appendingPathComponent(file.path))
            XCTAssertEqual(data, try Data(contentsOf: live.appendingPathComponent(file.path)), file.path)
            XCTAssertEqual(file.sha256, hash(data), file.path)
            let date = try XCTUnwrap(copied.files.first { $0.path == file.path }).modified
            XCTAssertEqual(date.timeIntervalSince1970, file.modified.timeIntervalSince1970, accuracy: 0.001)
        }
        XCTAssertEqual(done, done.sorted())
        XCTAssertEqual(done.last, total)
        XCTAssertGreaterThan(total, source.bytes)
    }

    func testWhatIsNotedAboutACopy() throws {
        let first = try make()

        XCTAssertEqual(first.info.folderName, first.folder.lastPathComponent)
        XCTAssertEqual(first.info.volumeUUID, "UUID-1")
        XCTAssertEqual(first.info.title, "PodBox")
        XCTAssertEqual(first.info.sourceID, "podbox")
        XCTAssertEqual(first.info.build, "-261113")
        XCTAssertEqual(first.info.imageSHA256, hash(RockboxImageTests.image()))
        XCTAssertEqual(first.info.createdAt, noon)
        XCTAssertTrue(first.info.isFirst)
        XCTAssertTrue(first.folder.lastPathComponent.hasPrefix("IPOD PodBox 2026-11-13 2026-12-"),
                      first.folder.lastPathComponent)
        XCTAssertEqual(first.folder.deletingLastPathComponent().path, store.root.path)

        // In the same second, so the name is taken.
        let second = try make()
        XCTAssertEqual(second.folder.lastPathComponent, first.folder.lastPathComponent + " 2")
        XCTAssertFalse(second.info.isFirst)
        let later = try make(at: noon.addingTimeInterval(60))

        let listed = store.copies(volumeUUID: "UUID-1")
        XCTAssertEqual(listed.map(\.folder.lastPathComponent),
                       [later, second, first].map(\.folder.lastPathComponent))
        XCTAssertEqual(listed.last?.info, first.info)
        XCTAssertTrue(try XCTUnwrap(listed.last).info.tree.hasSameListing(as: FirmwareTree.read(folder: live)),
                      "the dates survive copy.json")
        XCTAssertEqual(store.copies(volumeUUID: "UUID-2"), [])
    }

    func testAnotherIPodHasItsOwnFirstCopy() throws {
        try make()
        let other = FirmwareCopy.About(volumeUUID: "UUID-2", deviceName: "A/B: iPod?", title: "Unknown",
                                       sourceID: nil, build: nil, buildDay: nil, installID: nil)
        let copy = try make(other)
        XCTAssertTrue(copy.info.isFirst)
        XCTAssertTrue(copy.folder.lastPathComponent.hasPrefix("A-B- iPod Unknown 2026-"),
                      copy.folder.lastPathComponent)
    }

    /// Whether the unfinished copy has this file yet, to act at a point of the copy.
    private func isBeingCopied(_ path: String) -> Bool {
        guard let part = namesInStore().first(where: { $0.hasSuffix(".part") }) else { return false }
        return FileManager.default.fileExists(atPath: store.root.appendingPathComponent("\(part)/.rockbox/\(path)").path)
    }

    private func assertRefusedAsChanged(checkpoint: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try make(checkpoint: checkpoint), line: line) {
            XCTAssertEqual($0 as? FirmwareCopyError, .changed(device: "IPOD"), line: line)
            XCTAssertEqual($0.localizedDescription,
                           "Something else is writing to IPOD. Close it and try again.", line: line)
        }
        XCTAssertEqual(namesInStore(), [], line: line)
    }

    func testAFileWrittenToTheSourceDuringTheCopyLeavesNoCopy() throws {
        var added = false
        assertRefusedAsChanged {
            guard !added, isBeingCopied("config.cfg") else { return }
            try ipod.addFile(".rockbox/config.cfg.new", Data("volume: -30\n".utf8))
            added = true
        }
        XCTAssertTrue(added)
    }

    /// The listing is the same before and after, but what was copied was not that.
    func testAFileThatWasLongerWhileItWasCopiedLeavesNoCopy() throws {
        let config = live.appendingPathComponent("config.cfg")
        let original = try Data(contentsOf: config)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func write(_ data: Data) throws {
            try data.write(to: config)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: config.path)
        }
        try write(original)
        var longer = false
        assertRefusedAsChanged {
            if !longer, isBeingCopied("codecs/vorbis.codec") {
                try write(original + original)
                longer = true
            } else if longer, isBeingCopied("rockbox.ipod") {
                try write(original)
            }
        }
        XCTAssertTrue(longer)
    }

    func testACopyThatReadsBackDifferentlyGetsNoName() throws {
        var spoilt = false
        XCTAssertThrowsError(try make(checkpoint: {
            guard !spoilt, let part = namesInStore().first(where: { $0.hasSuffix(".part") }) else { return }
            // The first file of the copy, once all of it is written.
            let file = store.root.appendingPathComponent(part + "/.rockbox/codecs/aac.codec")
            guard (try? Data(contentsOf: file))?.count == 12 else { return }
            try Data("not the same".utf8).write(to: file)
            spoilt = true
        })) { XCTAssertEqual($0 as? FirmwareCopyError, .mismatch(["codecs/aac.codec"])) }
        XCTAssertTrue(spoilt)
        XCTAssertEqual(namesInStore(), [])
    }

    func testCancellingLeavesNoCopyAndKeepsTheOlderOnes() throws {
        let older = try make()
        var asked = 0
        XCTAssertThrowsError(try make(at: noon.addingTimeInterval(60), checkpoint: {
            asked += 1
            if asked == 25 { throw CancellationError() }
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(namesInStore(), [older.folder.lastPathComponent])
        XCTAssertNil(store.problems(in: older))
    }

    func testOnlyOurOwnFoldersAreListedOrRemoved() throws {
        let fm = FileManager.default
        func add(_ path: String, _ text: String = "x") throws {
            let url = store.root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try add("IPOD PodBox 2026-11-13/.rockbox/rockbox.ipod") // made by hand
        try add("manifest.json")
        try add("half.part/part.json", "{}")
        try add("half.part/.rockbox/rockbox.ipod")
        try add("someone.part/.rockbox/rockbox.ipod")

        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [])
        let copy = try make()

        XCTAssertEqual(namesInStore(), ["IPOD PodBox 2026-11-13", copy.folder.lastPathComponent,
                                        "manifest.json", "someone.part"].sorted())
        XCTAssertFalse(fm.fileExists(atPath: copy.folder.appendingPathComponent("part.json").path))
        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [copy])
        XCTAssertTrue(copy.info.isFirst, "a copy made by hand is not one of ours")

        let byHand = FirmwareCopy(folder: store.root.appendingPathComponent("IPOD PodBox 2026-11-13"),
                                  info: copy.info)
        XCTAssertThrowsError(try store.remove(byHand))
        // Not even with a copy.json in it: it is not in the store.
        try ipod.addFile("copy.json", Data("{}".utf8))
        let outside = FirmwareCopy(folder: ipod.root, info: copy.info)
        XCTAssertThrowsError(try store.remove(outside))
        XCTAssertTrue(fm.fileExists(atPath: byHand.firmwareFolder.appendingPathComponent("rockbox.ipod").path))
        XCTAssertTrue(fm.fileExists(atPath: ipod.root.path))

        try store.remove(copy)
        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [])
        XCTAssertFalse(fm.fileExists(atPath: copy.folder.path))
    }

    /// It carries our copy.json along, and still it is the owner's.
    func testACopyTheOwnerDuplicatedOrRenamedIsTheirs() throws {
        let copy = try make()
        let duplicate = store.root.appendingPathComponent("KEEP THIS", isDirectory: true)
        try FileManager.default.copyItem(at: copy.folder, to: duplicate)
        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [copy])
        XCTAssertThrowsError(try store.remove(FirmwareCopy(folder: duplicate, info: copy.info))) {
            XCTAssertEqual($0 as? FirmwareCopyError, .notOurs("KEEP THIS"))
        }

        try FileManager.default.moveItem(at: copy.folder, to: store.root.appendingPathComponent("Mine"))
        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [])
        try make(at: noon.addingTimeInterval(60))
        XCTAssertTrue(FileManager.default.fileExists(atPath: duplicate.appendingPathComponent(".rockbox").path))
    }

    func testALinkInTheStoreIsNotACopy() throws {
        let copy = try make()
        let elsewhere = base.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.moveItem(at: copy.folder, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: copy.folder, withDestinationURL: elsewhere)

        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [])
        XCTAssertThrowsError(try store.remove(copy))
        XCTAssertNil(store.problems(in: FirmwareCopy(folder: elsewhere, info: copy.info)))
    }

    func testAnUnfinishedFolderThatIsNotOursKeepsItsName() throws {
        let first = try make()
        try store.remove(first)
        let theirs = store.root.appendingPathComponent(first.folder.lastPathComponent + ".part", isDirectory: true)
        try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
        try Data("theirs".utf8).write(to: theirs.appendingPathComponent("a"))

        let copy = try make()

        XCTAssertEqual(copy.folder.lastPathComponent, first.folder.lastPathComponent + " 2")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: theirs.path), ["a"])
    }

    func testARemovalThatWasCutOffIsFinishedByTheNextCopy() throws {
        let copy = try make()
        let part = store.root.appendingPathComponent(copy.folder.lastPathComponent + ".part", isDirectory: true)
        func lock(_ folder: URL, _ mode: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: folder.path)
        }
        // A folder that will not go stops the removal halfway.
        try lock(copy.firmwareFolder.appendingPathComponent("library/user"), 0o555)
        XCTAssertThrowsError(try store.remove(copy))
        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [])
        XCTAssertEqual(namesInStore(), [part.lastPathComponent])
        XCTAssertTrue(FileManager.default.fileExists(atPath: part.appendingPathComponent("part.json").path))

        try lock(part.appendingPathComponent(".rockbox/library/user"), 0o755)
        let next = try make(at: noon.addingTimeInterval(60))
        XCTAssertEqual(namesInStore(), [next.folder.lastPathComponent])
    }

    func testProblemsNamesAChangedAMissingAndAnExtraFile() throws {
        let copy = try make()
        XCTAssertNil(store.problems(in: copy))

        let folder = copy.firmwareFolder
        try Data("volume: -99\n".utf8).write(to: folder.appendingPathComponent("config.cfg"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("library/user/plays.dat"))
        try Data("new".utf8).write(to: folder.appendingPathComponent("extra"))
        XCTAssertEqual(store.problems(in: copy), ["config.cfg", "extra", "library/user/plays.dat"])

        try FileManager.default.removeItem(at: folder)
        XCTAssertEqual(store.problems(in: copy), [".rockbox"])
    }

    // MARK: A copy made of an older one

    private func lock(_ paths: [String], _ mode: Int = 0) throws {
        for path in paths {
            try FileManager.default.setAttributes([.posixPermissions: mode],
                                                  ofItemAtPath: live.appendingPathComponent(path).path)
        }
    }

    /// As the store reads it from the disk, dates and all.
    private func madeAndUsed() throws -> FirmwareCopy {
        try ipod.addFile(".rockbox/docs/old.txt", Data("old".utf8))
        try ipod.addFile(".rockbox/notes/b.txt", Data("b".utf8))
        try make()
        return try XCTUnwrap(store.copies(volumeUUID: "UUID-1").first)
    }

    /// The old copy is as it was and nothing else is in the store.
    private func assertOnlyTheOldOne(_ copy: FirmwareCopy, line: UInt = #line) {
        XCTAssertEqual(namesInStore(), [copy.folder.lastPathComponent], line: line)
        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [copy], line: line)
        XCTAssertNil(store.problems(in: copy), line: line)
    }

    private func refresh(_ copy: FirmwareCopy, limit: Int64 = 1000,
                         checkpoint: () throws -> Void = {}) throws -> FirmwareCopy {
        try store.refreshed(copy, from: live, about: about, limit: limit, now: noon.addingTimeInterval(60),
                            progress: { _, _ in }, checkpoint: checkpoint)
    }

    func testARefreshedCopyReadsOnlyWhatDiffers() throws {
        let old = try madeAndUsed()
        try store.note(parkedAs: ".rockbox-cd-podbox-20261113", of: old, volumeUUID: "UUID-1")
        let noted = try XCTUnwrap(store.copies(volumeUUID: "UUID-1").first)
        try ipod.addFile(".rockbox/library/user/plays.dat", Data("PLYS, one more".utf8))
        try ipod.addFile(".rockbox/library/user/new/list.dat", Data("new".utf8))
        try FileManager.default.removeItem(at: live.appendingPathComponent("docs"))
        try FileManager.default.moveItem(at: live.appendingPathComponent("notes/b.txt"),
                                         to: live.appendingPathComponent("notes/B.txt"))
        let same = old.info.tree.files.map(\.path)
            .filter { !["library/user/plays.dat", "docs/old.txt", "notes/b.txt"].contains($0) }
        XCTAssertTrue(same.contains("rockbox.ipod"))
        try lock(same) // reading one of them would fail

        let new = try refresh(noted)

        try lock(same, 0o644)
        let now = try FirmwareTree.read(folder: live)
        XCTAssertTrue(new.info.tree.hasSameListing(as: now))
        XCTAssertEqual(try now.hashed(folder: live, checkpoint: {}).differences(from: new.info.tree), [])
        XCTAssertNil(store.problems(in: new))
        for file in new.info.tree.files {
            XCTAssertEqual(try Data(contentsOf: new.firmwareFolder.appendingPathComponent(file.path)),
                           try Data(contentsOf: live.appendingPathComponent(file.path)), file.path)
        }
        XCTAssertEqual(new.install, noted.install)
        XCTAssertEqual([new.info.title, new.info.sourceID, new.info.build, new.info.buildDay, new.info.deviceName],
                       [old.info.title, old.info.sourceID, old.info.build, old.info.buildDay, old.info.deviceName])
        XCTAssertFalse(new.info.isFirst)
        XCTAssertNil(new.info.parkedAs)
        XCTAssertEqual(store.copies(volumeUUID: "UUID-1"), [new, noted], "the old one is not removed here")
        XCTAssertNil(store.problems(in: noted))
    }

    /// What is over it is not even begun with.
    /// In another time zone all dates are off by the same hours. A file whose
    /// date is off by anything else was written.
    func testARefreshInAnotherTimeZoneReadsOnlyWhatDiffers() throws {
        func setDates(_ date: (FirmwareTree.File) -> Date) throws {
            for file in try FirmwareTree.read(folder: live).files {
                try FileManager.default.setAttributes([.modificationDate: date(file)],
                                                      ofItemAtPath: live.appendingPathComponent(file.path).path)
            }
        }
        try ipod.addFile(".rockbox/docs/old.txt", Data("old".utf8))
        try setDates { _ in noon }
        let old = try make()
        for shift in [3.0, -9.5, 5.75, 26].map({ $0 * 3600 }) {
            try setDates { _ in noon + shift }
            let listed = try FirmwareTree.read(folder: live)
            XCTAssertEqual(listed.timeShift(from: old.info.tree), shift)
            XCTAssertEqual(old.bytesChanged(in: listed), 0)
        }
        for shift in [2, 899, 27 * 3600.0] {
            try setDates { _ in noon + shift }
            let listed = try FirmwareTree.read(folder: live)
            XCTAssertEqual(old.bytesChanged(in: listed), listed.bytes, "\(shift)")
        }
        try setDates { $0.path == "docs/old.txt" ? noon : noon + 3600 }
        XCTAssertEqual(old.bytesChanged(in: try FirmwareTree.read(folder: live)), 3, "as if written since")

        let new = try refresh(old, limit: 3)
        XCTAssertTrue(new.info.tree.hasSameListing(as: try FirmwareTree.read(folder: live)), "with the dates of now")
        XCTAssertNil(store.problems(in: new))
    }

    func testARefreshOverTheLimitIsRefused() throws {
        let old = try madeAndUsed()
        try ipod.addFile(".rockbox/library/user/plays.dat", Data(count: 60))
        try ipod.addFile(".rockbox/library/user/more.dat", Data(count: 41))
        XCTAssertNoThrow(try store.remove(refresh(old, limit: 101)))
        try lock(["library/user/plays.dat", "library/user/more.dat"])
        XCTAssertThrowsError(try refresh(old, limit: 100)) {
            XCTAssertEqual($0 as? FirmwareInstallError, .changedTooMuch(device: "IPOD"))
        }
        assertOnlyTheOldOne(old)
    }

    func testAFileThatChangesDuringTheRefreshLeavesTheOldCopy() throws {
        let old = try madeAndUsed()
        try ipod.addFile(".rockbox/library/user/plays.dat", Data("PLYS, one more".utf8))
        // While it is read: its listing is another one afterwards.
        var isWritten = false
        XCTAssertThrowsError(try refresh(old) {
            guard !isWritten, isBeingCopied("library/user/plays.dat") else { return }
            try ipod.addFile(".rockbox/library/user/plays.dat", Data("PLYS, and another".utf8))
            isWritten = true
        }) { XCTAssertEqual($0 as? FirmwareCopyError, .changed(device: "IPOD")) }
        XCTAssertTrue(isWritten)
        assertOnlyTheOldOne(old)
        // One that did not differ before is seen as well.
        isWritten = false
        XCTAssertThrowsError(try refresh(old) {
            guard !isWritten, isBeingCopied("library/user/plays.dat") else { return }
            try ipod.addFile(".rockbox/config.cfg", Data("volume: -30\n".utf8))
            isWritten = true
        }) { XCTAssertEqual($0 as? FirmwareCopyError, .changed(device: "IPOD")) }
        assertOnlyTheOldOne(old)
    }

    /// It would hand its damage on as proven.
    func testADamagedCopyIsNotRefreshed() throws {
        let old = try madeAndUsed()
        let file = old.firmwareFolder.appendingPathComponent("config.cfg")
        let good = try Data(contentsOf: file)
        for bad in [Data("volume: -99\n".utf8), Data("volume".utf8), nil] {
            if let bad { try bad.write(to: file) } else { try FileManager.default.removeItem(at: file) }
            XCTAssertThrowsError(try refresh(old)) {
                XCTAssertEqual($0 as? FirmwareCopyError, .mismatch(["config.cfg"]), "\($0)")
            }
            XCTAssertEqual(namesInStore(), [old.folder.lastPathComponent])
            try good.write(to: file)
        }
        assertOnlyTheOldOne(old)
    }

    func testARefreshThatFailsLeavesTheOldCopy() throws {
        let old = try madeAndUsed()
        try ipod.addFile(".rockbox/library/user/plays.dat", Data("PLYS, one more".utf8))
        var asked = 0
        _ = try store.remove(refresh(old) { asked += 1 })
        for stop in 1...asked { // at every point of it
            var count = 0
            XCTAssertThrowsError(try refresh(old) {
                count += 1
                if count >= stop { throw CancellationError() }
            }) { XCTAssertTrue($0 is CancellationError, "\($0)") }
            assertOnlyTheOldOne(old)
        }
        try lock(["library/user/plays.dat"])
        XCTAssertThrowsError(try refresh(old))
        assertOnlyTheOldOne(old)
    }

    private func copy(_ name: String, day: Int, image: String, install: UUID? = nil, volume: String = "UUID-1",
                      isFirst: Bool = false, parkedAs: String? = nil) -> FirmwareCopy {
        var info = FirmwareCopy.Info(
            folderName: name, volumeUUID: volume, deviceName: "IPOD", title: "PodBox", sourceID: "podbox",
            build: nil, buildDay: nil, installID: install, imageSHA256: image,
            createdAt: noon.addingTimeInterval(Double(day) * 86_400), isFirst: isFirst,
            tree: FirmwareTree(files: [], folders: []))
        info.parkedAs = parkedAs
        return FirmwareCopy(folder: URL(fileURLWithPath: "/copies/\(name)", isDirectory: true), info: info)
    }

    private func names(_ copies: [FirmwareCopy]) -> [String] { copies.map(\.folder.lastPathComponent).sorted() }

    func testWhatMayBeRemoved() {
        let copies = [
            copy("first", day: 1, image: "a", isFirst: true),
            copy("parked-older", day: 2, image: "parked"),
            copy("parked-newest", day: 3, image: "parked"),
            copy("old", day: 4, image: "b"),
            copy("being-put-back", day: 5, image: "c"),
            copy("older", day: 6, image: "d"),
            copy("recent", day: 7, image: "e"),
            copy("latest", day: 8, image: "f"),
            copy("other-first", day: 1, image: "g", volume: "UUID-2", isFirst: true),
            copy("other-old", day: 2, image: "h", volume: "UUID-2"),
        ]

        let removable = FirmwareCopyStore.removable(
            copies.shuffled(), stillThere: [.init(installID: nil, imageSHA256: "PARKED")],
            inUse: [URL(fileURLWithPath: "/copies/being-put-back", isDirectory: true)])

        XCTAssertEqual(names(removable), ["parked-older"], "all others are the only one of an install")
        XCTAssertEqual(FirmwareCopyStore.removable([], stillThere: [], inUse: []), [])
        XCTAssertEqual(names(FirmwareCopyStore.removable(Array(copies.prefix(3)), stillThere: [], inUse: [])), [])
    }

    /// The owner removed two installs from the iPod: the only copies of those
    /// outlive older copies of the live one, however new these are.
    func testTheOnlyCopyOfARemovedInstallOutlivesOlderOnesOfAnother() {
        let copies = [
            copy("first", day: 1, image: "aug", isFirst: true), copy("removed 1", day: 2, image: "sep"),
            copy("removed 2", day: 3, image: "oct"), copy("live 1", day: 4, image: "dec"),
            copy("live 2", day: 5, image: "dec"), copy("live 3", day: 6, image: "dec"),
        ]
        XCTAssertEqual(names(FirmwareCopyStore.removable(
            copies, stillThere: [.init(installID: nil, imageSHA256: "dec")], inUse: [])), ["live 1", "live 2"])
    }

    /// A build may not be downloaded again, so the last copy of one is never tidied away.
    func testTheOnlyCopyOfAnInstallNeverGoes() {
        let removed = (1...5).map { copy("removed \($0)", day: $0 + 1, image: "\($0)") }
        let live = [copy("live 1", day: 8, image: "dec"), copy("live 2", day: 9, image: "dec")]
        XCTAssertEqual(names(FirmwareCopyStore.removable(
            [copy("first", day: 1, image: "aug", isFirst: true)] + removed + live,
            stillThere: [.init(installID: nil, imageSHA256: "dec")], inUse: [])), ["live 1"])
    }

    /// A folder that was damaged no longer says which install it is.
    func testTheCopyOfAFolderThatIsStillParkedStays() {
        let nov = ".rockbox-cd-podbox-20261113"
        let copies = [copy("first", day: 1, image: "aug", isFirst: true), copy("parked", day: 2, image: "nov", parkedAs: nov),
                      copy("a", day: 3, image: "nov"), copy("b", day: 4, image: "nov"), copy("c", day: 5, image: "nov")]
        XCTAssertEqual(names(FirmwareCopyStore.removable(copies, stillThere: [], parkedAs: [nov],
                                                         inUse: [])), ["a"])
        XCTAssertEqual(names(FirmwareCopyStore.removable(copies, stillThere: [], inUse: [])),
                       ["a", "parked"])
    }

    /// One of a folder that was no longer what the copy says.
    func testAKeptCopyStaysForGood() throws {
        let old = try make()
        try make(at: noon + 60)
        let middle = store.copies(volumeUUID: "UUID-1")[0]
        try store.keep(middle)
        for minute in 2...6 { try make(at: noon + Double(minute) * 60) }
        let all = store.copies(volumeUUID: "UUID-1")
        XCTAssertEqual(all.filter { $0.info.isKept == true }.map(\.folder), [middle.folder])
        let removable = FirmwareCopyStore.removable(all, stillThere: [old.install], inUse: []).map(\.folder)
        XCTAssertEqual(removable.count, 2, "of five others the newest and two more stay")
        XCTAssertFalse(removable.contains(middle.folder))
        try store.note(parkedAs: ".rockbox-cd-a", of: middle, volumeUUID: "UUID-1")
        XCTAssertEqual(store.copies(volumeUUID: "UUID-1").first { $0.folder == middle.folder }?.info.isKept, true)
    }

    /// Put Back a Copy leaves two installs of one build on the iPod.
    func testTwoInstallsOfOneBuildEachKeepTheirNewestCopy() {
        let parked = UUID(), live = UUID()
        let copies = [
            copy("first", day: 1, image: "nov", isFirst: true),
            copy("parked", day: 2, image: "dec", install: parked),
            copy("live 1", day: 3, image: "dec", install: live),
            copy("live 2", day: 4, image: "dec", install: live),
            copy("live 3", day: 5, image: "dec", install: live),
            copy("live 4", day: 6, image: "dec", install: live),
        ]
        XCTAssertEqual(names(FirmwareCopyStore.removable(
            copies, stillThere: [.init(installID: parked, imageSHA256: "dec"),
                                 .init(installID: live, imageSHA256: "dec")], inUse: [])), ["live 1"])

        // Without a receipt nothing tells the two apart, so no copy of either goes.
        let unknown = copies.map { copy($0.info.folderName, day: Int($0.info.createdAt.timeIntervalSince(noon) / 86_400),
                                        image: $0.info.imageSHA256, isFirst: $0.info.isFirst) }
        let build = FirmwareCopy.Install(installID: nil, imageSHA256: "dec")
        XCTAssertEqual(names(FirmwareCopyStore.removable(unknown, stillThere: [build, build], inUse: [])), [])
        XCTAssertEqual(names(FirmwareCopyStore.removable(unknown, stillThere: [build], inUse: [])),
                       ["live 1", "parked"])
    }
}
