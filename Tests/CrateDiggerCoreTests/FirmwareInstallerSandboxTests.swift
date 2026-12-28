import IOKit
import XCTest
@testable import CrateDiggerCore

/// The installer on a real FAT32 disk that is really unmounted and checked:
/// dates in steps of 2 s, `._` twins, clusters, renames. The folders come from
/// a `FirmwareRig`, whose Mac side is used as well.
final class FirmwareInstallerSandboxTests: FirmwareSandboxTestCase {
    private let live = ".rockbox"
    private let nov = ".rockbox-cd-podbox-20261113"
    private let dec = ".rockbox-cd-podbox-20261223"

    /// With names that macOS puts on FAT in its own way, and a locked file.
    func testUpdateGoBackPutBackAndRemove() throws {
        let rig = try FirmwareRig()
        for name in ["Loud?.cfg", "Rock: loud.cfg", "Loud .", "a <b>.txt"] {
            try rig.ipod.addFile("\(live)/eqs/\(name)", Data(name.utf8))
        }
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

        let locked = root.appendingPathComponent("\(dec)/docs/help.txt").path
        XCTAssertEqual(lchflags(locked, UInt32(UF_IMMUTABLE)), 0)
        try volume.remount()
        var info = stat()
        XCTAssertEqual(lstat(locked, &info), 0)
        XCTAssertNotEqual(info.st_flags & UInt32(UF_IMMUTABLE), 0, "FAT's read-only bit")
        try installer().remove(folderName: dec)
        try installer().removeUnfinished()
        assertTidy([live, nov])
        try assertSame(nov, old)
        try assertSame("Music", music)
        try assertSame("Playlists", playlists)
        XCTAssertEqual(try volume.checkDisk(), .clean)
        try assertOurs(root, image: image.folder.appendingPathComponent("fat.dmg"))
    }

    /// As they are published, with every name on FAT and read back from it.
    func testRealPackages() throws {
        _ = try FirmwareFixtures.realZips()
        let rig = try FirmwareRig()
        let image = try image(megabytes: 400)
        for name in try FileManager.default.contentsOfDirectory(atPath: rig.ipod.root.path) { // onto our image
            try FileManager.default.copyItem(at: rig.url(name), to: image.mountPoint.appendingPathComponent(name))
        }
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        try FirmwareFixtures.addRealZips(to: image.mountPoint, with: {
            FirmwareInstaller(volume: volume, copies: rig.copies, packages: rig.packages, records: rig.records,
                              target: "ipodvideo", deviceName: "IPOD", token: FirmwareRunToken(),
                              progress: { _, _ in })
        }, copies: { rig.copies.copies(volumeUUID: image.uuid) })
        let names = AppleDoubleSweeper.entryNames(inFolder: image.mountPoint.path) ?? ["._?"]
        XCTAssertEqual(names.filter { $0.hasPrefix("._.rockbox") || $0.hasPrefix(".rockbox-cd-new") }, [])
        XCTAssertEqual(try volume.checkDisk(), .clean)
        try assertOurs(image.mountPoint, image: image.folder.appendingPathComponent("fat.dmg"))
    }

    /// To another firmware and back, each half with a mount of its own as on the
    /// iPod. `CRATEDIGGER_FIRMWARE_FOLDER` names a real firmware folder to begin
    /// with, which is only read, and the first of the real packages is then the
    /// other one, when there are any.
    func testToAnotherFirmwareAndBackReadsLittleInDiskMode() throws {
        let rig = try FirmwareRig()
        let real = ProcessInfo.processInfo.environment["CRATEDIGGER_FIRMWARE_FOLDER"] ?? ""
        let image = try image(megabytes: real.isEmpty ? 128 : 700)
        let root = image.mountPoint
        for name in try FileManager.default.contentsOfDirectory(atPath: rig.ipod.root.path)
        where real.isEmpty || name != live { // onto our image
            try FileManager.default.copyItem(at: rig.url(name), to: root.appendingPathComponent(name))
        }
        if real.isEmpty { // too much to read in disk mode
            try Data(count: 24_000_000).write(to: root.appendingPathComponent("\(live)/fonts/all.fnt"))
        } else {
            let from = URL(fileURLWithPath: real), to = root.appendingPathComponent(live)
            let tree = try FirmwareTree.read(folder: from)
            for folder in [""] + tree.folders.sorted() { // not the Mac's `._` files beside them
                try FileManager.default.createDirectory(at: to.appendingPathComponent(folder),
                                                        withIntermediateDirectories: true)
            }
            for file in tree.files {
                try DeviceFileIO.writeFile(to.appendingPathComponent(file.path), modified: file.modified) {
                    try $0(Data(contentsOf: from.appendingPathComponent(file.path)))
                }
            }
        }
        let disk = wholeDisk(device(at: root))

        /// As after an eject: another connection, and nothing in the Mac's memory.
        func connected() throws -> MountedFirmwareVolume {
            let volume = try MountedFirmwareVolume(volumeRoot: root, uuid: image.uuid)
            try volume.remount()
            return try MountedFirmwareVolume(volumeRoot: root, uuid: image.uuid)
        }
        func installer() throws -> FirmwareInstaller {
            FirmwareInstaller(volume: try connected(), copies: rig.copies, packages: rig.packages, records: rig.records,
                              target: "ipodvideo", deviceName: "IPOD", token: FirmwareRunToken(),
                              progress: { _, _ in })
        }
        /// Runs `body` and says how much it read from the disk.
        func reading(_ name: String, _ body: (FirmwareInstaller) throws -> Void) throws -> Int {
            let installer = try installer(), before = try bytesRead(disk), start = Date()
            try body(installer)
            let bytes = try bytesRead(disk) - before
            print("\(name): \(bytes) bytes read, " + String(format: "%.1f s", Date().timeIntervalSince(start)))
            return bytes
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

        let zips = real.isEmpty ? [] : (try? FirmwareFixtures.realZips()) ?? []
        let added: FirmwareAddReport
        if let (sourceID, url) = zips.first {
            let zip = try FirmwareZip(data: Data(contentsOf: url, options: .mappedIfSafe))
            added = try installer().add(package: try FirmwarePackage(zip: zip, target: "ipodvideo"), zip: zip,
                                        sourceID: sourceID, packageSHA256: nil)
        } else {
            added = try rig.add(try installer())
        }
        XCTAssertEqual(added.notes, [])
        let other = try tree(added.folderName), music = try tree("Music")

        let whole = try reading("first half, running") {
            try $0.prepareSwitch(folderName: added.folderName, isFirmwareRunning: true)
        }
        XCTAssertGreaterThan(whole, Int(try tree(live).bytes), "the counter counts")
        // What PodBox does until it lets go.
        try Data("volume: -9\n".utf8).write(to: root.appendingPathComponent("\(live)/config.cfg"))
        try Data("at the eject".utf8).write(to: root.appendingPathComponent("\(live)/.resume.cfg.new"))

        var report: FirmwareRunReport?
        let there = try reading("second half") { report = try $0.finishSwitch(folderName: added.folderName) }
        let parked = try XCTUnwrap(report?.parkedAs)
        XCTAssertLessThan(there, 20_000_000)
        try assertSame(live, other)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("\(parked)/config.cfg"), encoding: .utf8),
                       "volume: -9\n")
        let podBox = try tree(parked)
        let copy = try XCTUnwrap(rig.copies.copies(volumeUUID: image.uuid).first { $0.info.parkedAs == parked })
        XCTAssertEqual(podBox.differences(from: copy.info.tree), [])
        XCTAssertNil(rig.copies.problems(in: copy))

        // It does not start. The disk check, which worked in disk mode, reads too.
        let volume = try connected(), beforeCheck = try bytesRead(disk)
        XCTAssertEqual(try volume.checkDisk(), .clean)
        let check = try bytesRead(disk) - beforeCheck
        let back = try reading("first half, disk mode") {
            try $0.prepareSwitch(folderName: parked, isFirmwareRunning: false)
        } + reading("second half, back") { report = try $0.finishSwitch(folderName: parked) }
        print("the disk check alone: \(check) bytes")
        XCTAssertLessThan(back - check, 20_000_000)
        XCTAssertEqual(report?.parkedAs, added.folderName)
        try assertSame(live, podBox)
        try assertSame(added.folderName, other)
        try assertSame("Music", music)
        let names = AppleDoubleSweeper.entryNames(inFolder: root.path) ?? ["._.rockbox"]
        XCTAssertEqual(names.filter { $0.hasPrefix("._.rockbox") }, [])
        XCTAssertEqual(try connected().checkDisk(), .clean)
        try assertOurs(root, image: image.folder.appendingPathComponent("fat.dmg"))
    }

    /// "disk7" of "disk7s1"
    private func wholeDisk(_ device: String) -> String {
        "disk" + device.dropFirst("disk".count).prefix { $0.isNumber }
    }

    /// All that was read from a disk since it was attached, as macOS counts it.
    private func bytesRead(_ disk: String) throws -> Int {
        let media = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, disk))
        defer { IOObjectRelease(media) }
        var driver: io_registry_entry_t = 0
        XCTAssertEqual(IORegistryEntryGetParentEntry(media, kIOServicePlane, &driver), KERN_SUCCESS)
        defer { IOObjectRelease(driver) }
        let statistics = IORegistryEntryCreateCFProperty(driver, "Statistics" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
        return try XCTUnwrap(statistics?["Bytes (Read)"] as? Int, disk)
    }

    /// The iPod is unplugged during the backup, and another one with the same
    /// ID is connected: nothing is written to that one.
    func testARunNeverGoesOnWithAnotherIPodOfTheSameID() throws {
        let rig = try FirmwareRig()
        let first = try image()
        for name in try FileManager.default.contentsOfDirectory(atPath: rig.ipod.root.path) { // onto our image
            try FileManager.default.copyItem(at: rig.url(name), to: first.mountPoint.appendingPathComponent(name))
        }
        let volume = try MountedFirmwareVolume(volumeRoot: first.mountPoint, uuid: first.uuid)
        let second = try clone(first, of: volume)
        let before = try FirmwareTree.read(folder: second.mountPoint)

        let disk = "/dev/" + device(at: first.mountPoint)
        /// The run is on this thread, so nothing is shared.
        final class Once: @unchecked Sendable { var isDone = false }
        let pulled = Once()
        let installer = FirmwareInstaller(
            volume: volume, copies: rig.copies, packages: rig.packages, records: rig.records, target: "ipodvideo",
            deviceName: "IPOD", token: FirmwareRunToken(), progress: { phase, fraction in
                guard phase == .backingUp, let fraction, fraction > 0.5, !pulled.isDone else { return }
                pulled.isDone = true
                _ = try? ProcessCommandRunner(timeoutSeconds: 60).run(
                    executableURL: URL(fileURLWithPath: "/usr/bin/hdiutil"), arguments: ["detach", "-force", disk])
            })
        XCTAssertThrowsError(try installer.update(package: rig.package, zip: rig.zip, release: rig.release, themes: [],
                                                  keepsDefaults: true)) {
            XCTAssertEqual($0 as? FirmwareVolumeError, .gone)
        }
        XCTAssertTrue(pulled.isDone)
        XCTAssertTrue(try FirmwareTree.read(folder: second.mountPoint).hasSameListing(as: before))
    }
}
