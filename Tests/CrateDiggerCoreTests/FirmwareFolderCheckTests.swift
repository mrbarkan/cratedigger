import CryptoKit
import XCTest
@testable import CrateDiggerCore

final class FirmwareFolderCheckTests: XCTestCase {
    private let parkedName = ".rockbox-cd-podbox-20261113"
    private var ipod: FakeIPod!
    private var folder: URL { ipod.root.appendingPathComponent(parkedName, isDirectory: true) }

    override func setUpWithError() throws {
        ipod = try FakeIPod(flavour: .noRockbox)
        try ipod.addFirmware(parkedName)
    }

    private func check(copy: FirmwareCopy? = nil) throws -> FirmwareFolderCheck {
        try FirmwareFolderCheck.check(folder: folder, target: "ipodvideo", copy: copy, checkpoint: {})
    }

    private func assert(_ expected: FirmwareFolderProblem, copy: FirmwareCopy? = nil,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try check(copy: copy), file: file, line: line) {
            XCTAssertEqual($0 as? FirmwareFolderProblem, expected, file: file, line: line)
        }
    }

    private func add(_ path: String, _ data: Data) throws { try ipod.addFile("\(parkedName)/\(path)", data) }

    private func remove(_ path: String) throws {
        try FileManager.default.removeItem(at: folder.appendingPathComponent(path))
    }

    private func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// A receipt for the folder as it is, with these files as what the package brought.
    private func writeReceipt(files paths: [String], imageSHA256: String? = nil) throws {
        let files = try paths.map { path in
            let data = try Data(contentsOf: folder.appendingPathComponent(path))
            return FirmwareReceipt.File(path: path, size: data.count, sha256: hash(data))
        }
        let image = try Data(contentsOf: folder.appendingPathComponent("rockbox.ipod"))
        let receipt = FirmwareReceipt(installID: UUID(), sourceID: "podbox", build: "-261113",
                                      packageSHA256: nil, imageSHA256: imageSHA256 ?? hash(image),
                                      builtFrom: nil, builtFromImageSHA256: nil, files: files)
        try add(FirmwareReceipt.fileName, JSONEncoder().encode(receipt))
    }

    private let brought = ["rockbox.ipod", "rockbox-info.txt", "codecs/mpa.codec", "codecs/aac.codec",
                           "codecs/alac.codec", "codecs/flac.codec", "codecs/vorbis.codec", "config.cfg"]

    func testAFolderWithoutReceiptOrCopyPassesButIsNotProven() throws {
        try add("._config.cfg", FakeIPod.appleDoubleBytes())
        let before = try FirmwareTree.read(folder: folder)

        let result = try check()

        XCTAssertFalse(result.isProven)
        XCTAssertEqual(result.changedPackageFiles, [])
        XCTAssertTrue(result.tree.hasSameListing(as: before))
        let image = try XCTUnwrap(result.tree.files.first { $0.path == "rockbox.ipod" })
        XCTAssertEqual(image.sha256, hash(RockboxImageTests.image()))
        XCTAssertFalse(result.tree.files.contains { $0.sha256 == nil })
    }

    func testNoImageAndADamagedOne() throws {
        var broken = RockboxImageTests.image()
        broken[broken.count - 1] ^= 1
        try add("rockbox.ipod", broken)
        assert(.damagedImage)
        try remove("rockbox.ipod")
        assert(.noImage)
    }

    func testAnotherModel() throws {
        try add("rockbox-info.txt", Data("Target: ipod6g\n".utf8))
        try add("rockbox.ipod", RockboxImageTests.image(letters: "ip6g", number: 71))
        assert(.otherModel("ipod6g"))
        try remove("rockbox-info.txt")
        assert(.otherModel(""))
    }

    func testDecoders() throws {
        try add("codecs/flac.codec", FirmwareFixtures.codec(loadAddress: 1))
        assert(.decoders)
        try add("codecs/flac.codec", Data("junk".utf8))
        assert(.decoders)
        try remove("codecs/flac.codec")
        assert(.decoders)
    }

    /// Read in pieces of 1 MB, and only the first begins with the header.
    func testALargeDecoder() throws {
        try add("codecs/flac.codec", FirmwareFixtures.codec() + Data(count: 3 << 20))
        XCTAssertNoThrow(try check())
    }

    func testAFileThatCannotBeReadIsNamed() throws {
        let locked = folder.appendingPathComponent("config.cfg")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        assert(.unreadable(["config.cfg"]))
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link"), withDestinationURL: ipod.root)
        assert(.unreadable(["link"]))
    }

    func testAReceiptThatAgreesProvesTheFolder() throws {
        try writeReceipt(files: brought)
        let result = try check()
        XCTAssertTrue(result.isProven)
        XCTAssertEqual(result.changedPackageFiles, [])
    }

    func testPackageFilesChangedByHandAreOnlyNamed() throws {
        try writeReceipt(files: brought + ["database.ignore"])
        try add("config.cfg", Data("volume: -1\n".utf8))
        try remove("database.ignore")
        let result = try check()
        XCTAssertTrue(result.isProven)
        XCTAssertEqual(result.changedPackageFiles, ["config.cfg", "database.ignore"])
    }

    func testDecodersMustBeThoseOfTheReceipt() throws {
        try writeReceipt(files: brought)
        // Intact and of one build with each other, but not what was installed.
        for name in ["mpa", "aac", "alac", "flac", "vorbis"] {
            try add("codecs/\(name).codec", FirmwareFixtures.codec(loadAddress: 1))
        }
        try add("codecs/wma.codec", FirmwareFixtures.codec(loadAddress: 1))
        assert(.differsFromReceipt(["codecs/aac.codec", "codecs/alac.codec", "codecs/flac.codec",
                                    "codecs/mpa.codec", "codecs/vorbis.codec", "codecs/wma.codec"]))
    }

    func testAReceiptForAnotherImageDoesNotCount() throws {
        try writeReceipt(files: brought, imageSHA256: "00")
        XCTAssertFalse(try check().isProven)
    }

    func testTheCopyMadeAtParkingMustAgreeInEveryFile() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderCheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = FirmwareCopyStore(root: base)
        let about = FirmwareCopy.About(volumeUUID: "UUID-1", deviceName: "IPOD", title: "PodBox",
                                       sourceID: "podbox", build: nil, buildDay: nil, installID: nil)
        let copy = try store.makeCopy(of: folder, about: about, progress: { _, _ in }, checkpoint: {})

        XCTAssertTrue(try check(copy: copy).isProven)
        try ipod.spoil("\(parkedName)/library/user/plays.dat", Data("PLYX".utf8))
        assert(.differsFromCopy(["library/user/plays.dat"]), copy: copy)

        // Finder's file and the installer's own marker are no difference.
        try add("library/user/plays.dat", Data("PLYS".utf8))
        try add("eqs/.DS_Store", Data("Finder".utf8))
        XCTAssertTrue(try check(copy: copy).isProven)
        try remove("database.ignore")
        let without = try store.makeCopy(of: folder, about: about, progress: { _, _ in }, checkpoint: {})
        try add("database.ignore", Data())
        XCTAssertTrue(try check(copy: without).isProven)
    }

    /// A firmware and a person leave a new date on what they write: then the
    /// copy is out of date and only a receipt vouches for the folder.
    func testAFolderThatWasUsedSinceIsNotCalledDamaged() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderCheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let about = FirmwareCopy.About(volumeUUID: "UUID-1", deviceName: "IPOD", title: "PodBox",
                                       sourceID: "podbox", build: nil, buildDay: nil, installID: nil)
        func copyNow() throws -> FirmwareCopy {
            try FirmwareCopyStore(root: base).makeCopy(of: folder, about: about, progress: { _, _ in }, checkpoint: {})
        }
        var copy = try copyNow()
        XCTAssertFalse(try check(copy: copy).isCopyOutdated)

        // Gone, and nothing new: that is no use.
        try remove("eqs")
        assert(.differsFromCopy(["eqs"]), copy: copy)
        try add("library/user/plays.dat", Data("PLYS, more".utf8))
        for found in [try check(copy: copy), try quickly(copy: copy)] {
            XCTAssertTrue(found.isCopyOutdated)
            XCTAssertFalse(found.isProven, "nothing vouches for it")
        }
        // A bad file among those that were used is still a bad one.
        try ipod.spoil("\(parkedName)/config.cfg", Data("volume".utf8))
        assert(.differsFromCopy(["config.cfg", "eqs", "library/user/plays.dat"]), copy: copy)

        try writeReceipt(files: brought)
        copy = try copyNow()
        try add("library/user/new.dat", Data("new".utf8))
        XCTAssertTrue(try check(copy: copy).isCopyOutdated)
        XCTAssertTrue(try check(copy: copy).isProven)
        // Nobody takes a file of the package away.
        try remove("config.cfg")
        assert(.differsFromCopy(["config.cfg", "library/user/new.dat"]), copy: copy)
        try add("config.cfg", Data("a".utf8))
        try add("codecs/new.codec", FirmwareFixtures.codec())
        assert(.differsFromReceipt(["codecs/new.codec"]), copy: copy)
    }

    // MARK: The quick one, for Apple's disk mode

    private func quickly(copy: FirmwareCopy? = nil) throws -> FirmwareFolderCheck {
        try FirmwareFolderCheck.quickly(folder: folder, target: "ipodvideo", copy: copy, checkpoint: {})
    }

    private func assertQuickly(_ expected: FirmwareFolderProblem, copy: FirmwareCopy?, line: UInt = #line) {
        XCTAssertThrowsError(try quickly(copy: copy), line: line) {
            XCTAssertEqual($0 as? FirmwareFolderProblem, expected, line: line)
        }
    }

    func testTheQuickOneReadsOnlyWhatTheIPodStartsWith() throws {
        let read = ["rockbox.ipod", "rockbox-info.txt", "codecs/aac.codec", "codecs/alac.codec", "codecs/flac.codec",
                    "codecs/mpa.codec", "codecs/vorbis.codec"]
        try writeReceipt(files: brought)
        try add("fonts/big.fnt", Data(count: 3 << 20))
        var total: Int64 = 0
        let result = try FirmwareFolderCheck.quickly(folder: folder, target: "ipodvideo", copy: nil,
                                                     progress: { done, of in total = max(done, of) }, checkpoint: {})
        XCTAssertTrue(result.isProven)
        XCTAssertEqual(result.tree.files.filter { $0.sha256 != nil }.map(\.path).sorted(), read.sorted())
        XCTAssertTrue(result.tree.hasSameListing(as: try FirmwareTree.read(folder: folder)))
        XCTAssertEqual(total, result.tree.files.filter { $0.sha256 != nil }.reduce(0) { $0 + $1.size })
    }

    /// Everything but the content of the files it does not read.
    func testTheQuickOneRefusesWhatTheOtherDoes() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderCheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let about = FirmwareCopy.About(volumeUUID: "UUID-1", deviceName: "IPOD", title: "PodBox",
                                       sourceID: "podbox", build: nil, buildDay: nil, installID: nil)
        let copy = try FirmwareCopyStore(root: base).makeCopy(of: folder, about: about, progress: { _, _ in },
                                                              checkpoint: {})
        XCTAssertTrue(try quickly(copy: copy).isProven)
        let plays = "library/user/plays.dat", good = Data("PLYS".utf8)
        try ipod.spoil("\(parkedName)/\(plays)", Data("PLYX".utf8))
        XCTAssertTrue(try quickly(copy: copy).isProven, "not read")

        for bad in [Data("PLY".utf8), Data("PLYS2".utf8)] {
            try ipod.spoil("\(parkedName)/\(plays)", bad)
            assertQuickly(.differsFromCopy([plays]), copy: copy)
        }
        try remove(plays)
        assertQuickly(.differsFromCopy([plays]), copy: copy)
        try add(plays, good)
        try remove("eqs")
        assertQuickly(.differsFromCopy(["eqs"]), copy: copy)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("eqs"), withIntermediateDirectories: false)

        // Another build's, whole and of the same size.
        let image = try Data(contentsOf: folder.appendingPathComponent("rockbox.ipod"))
        let other = RockboxImageTests.image(code: Array(repeating: 6, count: image.count - 8))
        XCTAssertEqual(other.count, image.count)
        try add("rockbox.ipod", other)
        assertQuickly(.differsFromCopy(["rockbox.ipod"]), copy: copy)
        try add("rockbox.ipod", image.dropLast() + [image.last! ^ 1])
        assertQuickly(.damagedImage, copy: copy)
        try remove("rockbox.ipod")
        assertQuickly(.noImage, copy: copy)
        try add("rockbox.ipod", image)
        try add("codecs/flac.codec", FirmwareFixtures.codec(loadAddress: 1))
        assertQuickly(.decoders, copy: copy)
        try add("codecs/flac.codec", FirmwareFixtures.codec())
        try add("rockbox-info.txt", Data("Target: ipod6g\n".utf8))
        assertQuickly(.otherModel("ipod6g"), copy: copy)
    }

    func testTheQuickOneGoesByTheSizesInTheReceipt() throws {
        try writeReceipt(files: brought)
        try add("config.cfg", Data("volume: -99999\n".utf8))
        XCTAssertEqual(try quickly().changedPackageFiles, ["config.cfg"])
        try add("codecs/wma.codec", FirmwareFixtures.codec())
        assertQuickly(.differsFromReceipt(["codecs/wma.codec"]), copy: nil)
    }

    func testCancelling() throws {
        var asked = 0
        XCTAssertThrowsError(try FirmwareFolderCheck.check(
            folder: folder, target: "ipodvideo", copy: nil,
            checkpoint: { asked += 1; if asked == 20 { throw CancellationError() } })
        ) { XCTAssertTrue($0 is CancellationError) }
    }

    func testMessagesSayWhatToDo() {
        XCTAssertEqual(FirmwareFolderProblem.otherModel("ipod6g").errorDescription,
                       "This firmware is for the iPod Classic, not for this iPod. Choose another one.")
        XCTAssertEqual(FirmwareFolderProblem.differsFromCopy(["a", "b", "c", "d", "e"]).errorDescription,
                       "a, b, c and 2 more are not what CrateDigger copied from this folder to the Mac, so the folder "
                       + "may be damaged. Press Put Back a Copy… in Preferences > Devices to use that copy instead.")
    }
}
