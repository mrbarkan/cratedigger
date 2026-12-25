import XCTest
@testable import CrateDiggerCore

/// The installer on a real FAT32 disk that is really unmounted and checked:
/// dates in steps of 2 s, `._` twins, clusters, renames. The folders come from
/// a `FirmwareRig`, whose Mac side is used as well.
final class FirmwareInstallerSandboxTests: FirmwareSandboxTestCase {
    private let live = ".rockbox"
    private let nov = ".rockbox-cd-podbox-20261113"
    private let dec = ".rockbox-cd-podbox-20261223"

    func testUpdateGoBackPutBackAndRemove() throws {
        let rig = try FirmwareRig()
        let image = try image()
        let root = image.mountPoint
        for name in try FileManager.default.contentsOfDirectory(atPath: rig.ipod.root.path) { // onto our image
            try FileManager.default.copyItem(at: rig.url(name), to: root.appendingPathComponent(name))
        }
        let volume = try MountedFirmwareVolume(volumeRoot: root, uuid: image.uuid)
        func installer() -> FirmwareInstaller {
            FirmwareInstaller(volume: volume, copies: rig.copies, packages: rig.packages, records: rig.records,
                              target: "ipodvideo", deviceName: "IPOD", token: FirmwareRunToken(),
                              progress: { _, _ in })
        }
        func tree(_ folder: String) throws -> FirmwareTree {
            let url = root.appendingPathComponent(folder, isDirectory: true)
            return try FirmwareTree.read(folder: url).hashed(folder: url, checkpoint: {})
        }
        func assertSame(_ folder: String, _ expected: FirmwareTree, line: UInt = #line) throws {
            let found = try tree(folder)
            XCTAssertEqual(found.differences(from: expected), [], line: line)
            XCTAssertTrue(found.hasSameListing(as: expected), "dates and sizes too", line: line)
        }
        /// No `._` file of ours, and no folder but these.
        func assertTidy(_ expected: [String], line: UInt = #line) {
            let names = (AppleDoubleSweeper.entryNames(inFolder: root.path) ?? [])
            XCTAssertEqual(names.filter { $0.hasPrefix(".rockbox") }.sorted(), (expected + [".rockbox_backup"]).sorted(),
                           line: line)
            XCTAssertEqual(names.filter { $0.hasPrefix("._.rockbox") }, [], line: line)
        }
        let old = try tree(live), music = try tree("Music"), playlists = try tree("Playlists")

        let updated = try installer().update(package: rig.package, zip: rig.zip, release: rig.release, themes: [],
                                             keepsDefaults: true)
        XCTAssertEqual(updated.parkedAs, nov)
        XCTAssertEqual(updated.notes, [], "a clean disk, nothing lost")
        try assertSame(nov, old)
        let new = try tree(live)
        assertTidy([live, nov])
        for folder in [""] + new.folders { // not with Foundation, which hides them
            let path = root.appendingPathComponent(live).appendingPathComponent(folder).path
            XCTAssertEqual((AppleDoubleSweeper.entryNames(inFolder: path) ?? ["?"]).filter { $0.hasPrefix("._") }, [],
                           folder)
        }

        XCTAssertEqual(try installer().switchTo(folderName: nov).notes, [], "the copy still proves it")
        try assertSame(live, old)
        try assertSame(dec, new)

        let copy = try XCTUnwrap(rig.copies.copies(volumeUUID: image.uuid).first { $0.info.parkedAs == dec })
        _ = try installer().putBack(copy, acceptsDamagedLive: false)
        let restored = try tree(live)
        XCTAssertEqual(restored.differences(from: new), ["cratedigger.json"])
        assertTidy([live, nov, dec])

        try installer().remove(folderName: dec)
        try installer().removeUnfinished()
        assertTidy([live, nov])
        try assertSame(nov, old)
        try assertSame("Music", music)
        try assertSame("Playlists", playlists)
        XCTAssertEqual(try volume.checkDisk(), .clean)
        try assertOurs(root, image: image.folder.appendingPathComponent("fat.dmg"))
    }
}
