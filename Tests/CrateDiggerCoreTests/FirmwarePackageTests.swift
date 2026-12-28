import XCTest
@testable import CrateDiggerCore

final class FirmwarePackageTests: XCTestCase {
    private func codec(magic: UInt32 = 0x52434F44, loadAddress: UInt32 = 0x03e00000) -> Data {
        FirmwareFixtures.codec(magic: magic, loadAddress: loadAddress)
    }

    private var good: [ZipMaker.Item] {
        [
            .init(".rockbox/"),
            .init(".rockbox/rockbox-info.txt", "Target: ipodvideo\nVersion: -261223\n", deflated: true),
            .init(".rockbox/rockbox.ipod", RockboxImageTests.image(), deflated: true),
        ] + ["mpa", "aac", "alac", "flac", "vorbis"].map { .init(".rockbox/codecs/\($0).codec", codec()) }
    }

    private func open(_ items: [ZipMaker.Item], target: String = "ipodvideo") throws -> FirmwarePackage {
        try FirmwarePackage(zip: FirmwareZip(data: ZipMaker.zip(items)), target: target)
    }

    private func assert(_ items: [ZipMaker.Item], refusedAs expected: FirmwarePackageError,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try open(items), file: file, line: line) {
            XCTAssertEqual($0 as? FirmwarePackageError, expected, file: file, line: line)
        }
    }

    private func replacing(_ path: String, with data: Data?) -> [ZipMaker.Item] {
        good.compactMap { item in
            guard item.path == path else { return item }
            return data.map { ZipMaker.Item(path, $0) }
        }
    }

    func testAGoodPackage() throws {
        let package = try open(good)
        XCTAssertEqual(package.files.map(\.path), [
            "rockbox-info.txt", "rockbox.ipod", "codecs/mpa.codec", "codecs/aac.codec",
            "codecs/alac.codec", "codecs/flac.codec", "codecs/vorbis.codec",
        ])
        XCTAssertEqual(package.files[1].entry.path, ".rockbox/rockbox.ipod")
        XCTAssertEqual(package.leftOut, [])
        XCTAssertEqual(package.build, RockboxBuildInfo(target: "ipodvideo", version: "-261223"))
    }

    /// As the folder will say it once it is on the iPod.
    func testWhoMadeIt() throws {
        XCTAssertNil(try open(good).sourceID)
        let setup = ["default-config.cfg", "trim.config", "docs/settings-help.txt"].map { ZipMaker.Item(".rockbox/\($0)", "a") }
        XCTAssertEqual(try open(good + setup).sourceID, "podbox")
        XCTAssertNil(try open(good + setup + [.init(".rockbox/rocks/a.rock", "a")]).sourceID)
        let named = good.map { item in
            item.path == ".rockbox/rockbox-info.txt"
                ? ZipMaker.Item(item.path, "Target: ipodvideo\nVersion: 3.0.1\nDistribution: RockWheel 3\n") : item
        }
        XCTAssertEqual(try open(named).sourceID, "rockwheel")
    }

    func testFilesBesideTheFolderAreLeftOut() throws {
        let package = try open(good + [.init("README.txt", "read me"), .init("extra/"), .init("extra/a", "a"),
                                       .init(".rockbox/codecs/._mpa.codec", "twin")])
        XCTAssertEqual(package.leftOut, ["README.txt", "extra/a", ".rockbox/codecs/._mpa.codec"])
        XCTAssertEqual(package.files.count, 7)
    }

    /// `cratedigger.json` is CrateDigger's own note, so a zip cannot bring one.
    func testAReceiptInTheZipIsLeftOut() throws {
        let file = try open(good + [.init(".rockbox/CrateDigger.json", "{}")])
        XCTAssertEqual(file.leftOut, [".rockbox/CrateDigger.json"])
        XCTAssertEqual(file.files.count, 7)

        let folder = try open(good + [.init(".rockbox/cratedigger.json/"), .init(".rockbox/cratedigger.json/a", "a"),
                                      .init(".rockbox/docs/cratedigger.json", "{}")])
        XCTAssertEqual(folder.leftOut, [".rockbox/cratedigger.json/a"])
        XCTAssertEqual(folder.folders, [])
        XCTAssertEqual(folder.files.last?.path, "docs/cratedigger.json")
    }

    func testDecodersElsewhereAndTwinsAreIgnored() throws {
        XCTAssertNoThrow(try open(good + [
            .init(".rockbox/tools/codecs/x.codec", codec(loadAddress: 1)),
            .init(".rockbox/codecs/._mpa.codec", "not a decoder"),
        ]))
    }

    func testABootloaderBesideIt() {
        assert(good + [.init("bootloader-ipodvideo.ipod", "boot")], refusedAs: .ownBootloader)
    }

    func testUnsafeNames() {
        for name in [".rockbox/../x", "/abs", ".rockbox\\x", ".rockbox/a:b", ".rockbox/a.", ".rockbox/a ",
                     ".rockbox//x", "./x", ".rockbox/a\u{1}", ".rockbox/a?b",
                     ".rockbox/" + String(repeating: "n", count: 256)] {
            assert(good + [.init(name, "x")], refusedAs: .unsafeName(name))
        }
    }

    func testALinkIsRefused() {
        var link = ZipMaker.Item(".rockbox/link", "/Music")
        link.unixMode = 0o120777
        assert(good + [link], refusedAs: .unsafeName(".rockbox/link"))
    }

    func testNamesThatAreOneNameOnFATAreRefused() {
        assert(good + [.init(".rockbox/A.fnt", "x"), .init(".rockbox/a.fnt", "y")],
               refusedAs: .unsafeName(".rockbox/a.fnt"))
        assert(good + [.init(".rockbox/fonts/a", "x"), .init(".rockbox/Fonts/b", "y")],
               refusedAs: .unsafeName(".rockbox/Fonts/b"))
        assert(good + [.init(".rockbox/a", "x"), .init(".rockbox/a", "y")],
               refusedAs: .unsafeName(".rockbox/a"))
        assert(good + [.init(".rockbox/codecs", "x")], refusedAs: .unsafeName(".rockbox/codecs"))
    }

    func testAnotherModel() {
        let classic = replacing(".rockbox/rockbox-info.txt", with: Data("Target: ipod6g\n".utf8))
        assert(classic, refusedAs: .wrongModel(found: "ipod6g", wanted: "ipodvideo"))
        XCTAssertEqual(FirmwarePackageError.wrongModel(found: "ipod6g", wanted: "ipodvideo").errorDescription,
                       "This firmware is for the iPod Classic. This iPod is an iPod Video.")
        XCTAssertEqual(FirmwarePackageError.ownBootloader.errorDescription,
                       "This firmware needs its own bootloader, which CrateDigger does not install.")
    }

    func testNotFirmware() {
        assert([.init("README.txt", "hello")], refusedAs: .notFirmware)
        assert(replacing(".rockbox/rockbox-info.txt", with: nil), refusedAs: .notFirmware)
        assert(replacing(".rockbox/rockbox-info.txt", with: Data("Memory: 64\n".utf8)), refusedAs: .notFirmware)
        assert(replacing(".rockbox/rockbox.ipod", with: nil), refusedAs: .notFirmware)
    }

    func testDamagedFiles() {
        assert(replacing(".rockbox/rockbox.ipod", with: RockboxImageTests.image(letters: "ip6g")),
               refusedAs: .damaged("rockbox.ipod"))
        assert(replacing(".rockbox/codecs/aac.codec", with: Data("junk".utf8)),
               refusedAs: .damaged("codecs/aac.codec"))
        // Every file taken is read, so a wrong CRC anywhere is found.
        var font = ZipMaker.Item(".rockbox/fonts/a.fnt", "glyphs")
        font.crc = 1
        assert(good + [font], refusedAs: .damaged("fonts/a.fnt"))
    }

    func testDecoders() {
        assert(replacing(".rockbox/codecs/flac.codec", with: codec(loadAddress: 0x40000000)),
               refusedAs: .decodersDisagree)
        assert(replacing(".rockbox/codecs/flac.codec", with: nil), refusedAs: .decoderMissing("flac.codec"))
        // FAT ignores letter case, so this is a decoder too.
        assert(good + [.init(".rockbox/codecs/WMA.CODEC", codec(loadAddress: 1))], refusedAs: .decodersDisagree)
    }

    /// RockPod and RockWheel can record, so they bring encoders as well.
    func testEncodersAreTakenButAreNoDecoders() throws {
        let encoder = ".rockbox/codecs/aiff_enc.codec"
        let package = try open(good + [.init(encoder, codec(magic: 0x52454E43))])
        XCTAssertEqual(package.files.count, 8)
        assert(good + [.init(encoder, codec(magic: 0x52454E43, loadAddress: 1))], refusedAs: .decodersDisagree)
        assert(replacing(".rockbox/codecs/flac.codec", with: nil) + [.init(encoder, codec(magic: 0x52454E43))],
               refusedAs: .decoderMissing("flac.codec"))
    }

    /// Nor the one that says which copy an unfinished folder is of.
    func testAMarkerInTheZipIsLeftOut() throws {
        let package = try open(good + [.init(".rockbox/CrateDigger-Copy.txt", "a copy")])
        XCTAssertEqual(package.leftOut, [".rockbox/CrateDigger-Copy.txt"])
        XCTAssertEqual(package.files.count, 7)
    }

    /// Without the limit on the whole path this one name takes twenty seconds.
    func testAVeryDeepPathIsRefusedAtOnce() {
        let deep = ".rockbox/" + String(repeating: "a/", count: 30_000) + "a"
        let start = Date()
        assert(good + [.init(deep, "x")], refusedAs: .unsafeName(deep))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertNoThrow(try open(good + [.init(".rockbox/" + String(repeating: "a/", count: 100) + "a", "x")]))
    }

    /// The package CrateDigger is written against, when one is at hand:
    /// `CRATEDIGGER_FIRMWARE_ZIP=<zip> scripts/test.sh --filter FirmwarePackageTests`.
    func testARealPackage() throws {
        guard let path = ProcessInfo.processInfo.environment["CRATEDIGGER_FIRMWARE_ZIP"], !path.isEmpty else {
            throw XCTSkip("CRATEDIGGER_FIRMWARE_ZIP names no package")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let zip = try FirmwareZip(data: data)
        let package = try FirmwarePackage(zip: zip, target: "ipodvideo")
        XCTAssertGreaterThan(package.files.count, 100)
        XCTAssertEqual(package.build.target, "ipodvideo")
        XCTAssertNotNil(package.build.version)
        XCTAssertEqual(try FirmwareZip.entries(tail: data.suffix(64 * 1024), archiveSize: data.count), zip.entries)
        print("real package: \(zip.entries.count) entries, \(package.files.count) files taken, "
              + "\(package.leftOut.count) left out, version \(package.build.version ?? "?")")
    }
}
