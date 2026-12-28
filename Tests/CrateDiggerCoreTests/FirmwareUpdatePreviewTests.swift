import XCTest
@testable import CrateDiggerCore

/// What the update sheet says about the owner's own folder, read before it is asked.
final class FirmwareUpdatePreviewTests: XCTestCase {
    private func read(_ rig: FirmwareRig, receipt: FirmwareReceipt? = nil, buildDay: String? = "2026-11-13",
                      brings: [String]? = nil, isCancelled: () -> Bool = { false }) throws -> FirmwareUpdatePreview {
        try FirmwareUpdatePreview.read(
            folder: rig.url(".rockbox"), buildDay: buildDay, receipt: receipt, source: FirmwareFixtures.source("podbox"),
            brings: brings ?? rig.package.files.map(\.path), isCancelled: isCancelled)
    }

    func testAFolderWithoutARecordOfItsOwn() throws {
        let rig = try FirmwareRig()
        try rig.ipod.addFile(".rockbox/themes/Jive.cfg", Data())
        try rig.ipod.addFile(".rockbox/themes/scrim.cfg", Data())
        try rig.ipod.addFile(".rockbox/games/saves/a.sus", Data())
        let preview = try read(rig, brings: ["Themes/Scrim.cfg"])
        XCTAssertEqual(preview.ownThemes, ["Jive"])
        XCTAssertEqual(preview.sentences.count, 1)
        XCTAssertNil(preview.editedFiles)
        XCTAssertEqual(preview.bytes, try FirmwareTree.read(folder: rig.url(".rockbox")).bytes)
    }

    /// Only a default the owner never set would change under them.
    func testDefaultsThatWouldChange() throws {
        let rig = try FirmwareRig()
        XCTAssertEqual(try read(rig).changedDefaults.map(\.setting),
                       ["volume limit", "volume adjustment mode", "dock and car sound", "idle poweroff"])
        try rig.ipod.addFile(".rockbox/config.cfg", Data("volume limit: 0\nvolume adjustment mode: direct\n".utf8))
        XCTAssertEqual(try read(rig).changedDefaults.map(\.setting), ["dock and car sound", "idle poweroff"])
        XCTAssertEqual(try read(rig, buildDay: "2026-12-23").changedDefaults, [])
        XCTAssertEqual(try read(rig, buildDay: nil).changedDefaults, [])
    }

    func testTheFilesTheOwnerChangedAreNamed() throws {
        let rig = try FirmwareRig()
        let first = try rig.update()
        XCTAssertNotNil(first.parkedAs)
        let live = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root).first)
        XCTAssertEqual(try read(rig, receipt: live.receipt).editedFiles, [])
        try rig.ipod.addFile(".rockbox/docs/help.txt", Data("my help!".utf8)) // as long as it was
        try rig.ipod.addFile(".rockbox/eqs/mine.cfg", Data("other".utf8))
        XCTAssertEqual(try read(rig, receipt: live.receipt).editedFiles, ["docs/help.txt"])
        try rig.ipod.addFile(".rockbox/docs/help.txt", Data("longer than it was".utf8))
        XCTAssertEqual(try read(rig, receipt: live.receipt).editedFiles, ["docs/help.txt"])
    }

    /// The box "Get its newest version too" is ticked at first.
    func testAnEditInAThemeThatWouldBeReplacedIsNamed() throws {
        let rig = try FirmwareRig()
        let zip = ZipMaker.zip([.init(".rockbox/themes/jive.cfg", "cfg"), .init(".rockbox/wps/jive.wps", "published")])
        _ = try rig.installer().update(package: rig.package, zip: rig.zip, release: rig.release,
                                       themes: [FirmwareTheme(name: "jive", zip: FirmwareZip(data: zip))],
                                       keepsDefaults: true)
        let live = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: rig.ipod.root).first)
        XCTAssertEqual(try read(rig, receipt: live.receipt).editedThemeFiles, [])
        try rig.ipod.addFile(".rockbox/wps/jive.wps", Data("the owner's look".utf8))
        let preview = try read(rig, receipt: live.receipt)
        XCTAssertEqual(preview.editedThemeFiles, ["wps/jive.wps"])
        XCTAssertEqual(preview.editedFiles, [], "the firmware itself does not replace it")
        XCTAssertNil(try read(rig).editedThemeFiles)
    }

    func testItLetsGoOfTheIPod() throws {
        let rig = try FirmwareRig()
        XCTAssertThrowsError(try read(rig, isCancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
    }
}
