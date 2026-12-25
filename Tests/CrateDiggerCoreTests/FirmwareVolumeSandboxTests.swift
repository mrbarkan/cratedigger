import Darwin
import DiskArbitration
import XCTest
@testable import CrateDiggerCore

/// Unmount, mount and the disk check on real FAT32 disk images.
final class FirmwareVolumeSandboxTests: FirmwareSandboxTestCase {
    private func isHidden(_ url: URL) -> Bool {
        var info = statfs()
        return statfs(url.path, &info) == 0 && info.f_flags & UInt32(MNT_DONTBROWSE) != 0
    }

    private func assert(_ expected: FirmwareVolumeError, _ work: () throws -> Void,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try work(), file: file, line: line) {
            XCTAssertEqual($0 as? FirmwareVolumeError, expected, file: file, line: line)
        }
    }

    // MARK: The volume

    func testItIsTheVolumeItWasAskedFor() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid.lowercased())
        XCTAssertEqual(try volume.root().path, image.mountPoint.path)

        assert(.otherVolume) { _ = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: UUID().uuidString) }
        let inside = image.mountPoint.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: false) // on our image
        assert(.gone) { _ = try MountedFirmwareVolume(volumeRoot: inside, uuid: image.uuid) }
    }

    /// An iPod that was restarted may come back at another place.
    func testAVolumeIsFoundByItsUUIDWhereverItIsMounted() throws {
        let image = try image()
        XCTAssertEqual(MountedFirmwareVolume.place(ofVolume: image.uuid.lowercased())?.path, image.mountPoint.path)
        XCTAssertNil(MountedFirmwareVolume.place(ofVolume: UUID().uuidString))
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let device = device(at: image.mountPoint)
        try volume.unmount(device)
        XCTAssertNil(MountedFirmwareVolume.place(ofVolume: image.uuid), "unmounted")
        let elsewhere = image.folder.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: false)
        try volume.mount(device, at: elsewhere.path, hidden: true)
        XCTAssertEqual(MountedFirmwareVolume.place(ofVolume: image.uuid)?.path, elsewhere.path)
    }

    func testSizesAreTheVolumesOwn() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let before = try volume.freeBytes()
        XCTAssertGreaterThan(before, 60_000_000)
        try Data(count: 1_000_000).write(to: image.mountPoint.appendingPathComponent("a.bin")) // on our image
        try volume.flush()
        XCTAssertLessThanOrEqual(try volume.freeBytes(), before - 1_000_000)
    }

    /// An iPod's clusters are larger than its sectors, as here; on a 64 MB
    /// image both are 512 bytes.
    func testTheClusterSizeIsNotTheSectorSize() throws {
        let image = try image(megabytes: 512)
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        XCTAssertEqual(try volume.clusterSize(), 4096)

        let before = try volume.freeBytes()
        try Data([1]).write(to: image.mountPoint.appendingPathComponent("a.bin")) // on our image
        try volume.flush()
        XCTAssertEqual(before - (try volume.freeBytes()), 4096, "one byte takes a whole cluster")
    }

    /// The image file is the disk: what is not in it would be lost with a
    /// pulled cable. The new name is what counts between the two renames.
    func testAFlushBringsARenameDownToTheDisk() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let old = image.mountPoint.appendingPathComponent("BEFORE.BIN")
        let new = image.mountPoint.appendingPathComponent("RENAMED.BIN")
        let bytes = Data((0..<4096).map { UInt8(($0 * $0 + 7) % 251) })
        try bytes.write(to: old) // on our image
        XCTAssertEqual(rename(old.path, new.path), 0)
        let disk = image.folder.appendingPathComponent("fat.dmg")

        try volume.flush()

        let written = try Data(contentsOf: disk)
        XCTAssertNotNil(written.range(of: Data("RENAMED BIN".utf8)), "the name, as FAT writes it")
        XCTAssertNotNil(written.range(of: bytes))
    }

    func testRemountComesBackToTheSamePlaceAndStaysHidden() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let file = image.mountPoint.appendingPathComponent("kept.bin")
        let bytes = Data((0..<4096).map { UInt8($0 % 251) })
        try bytes.write(to: file) // on our image
        try volume.flush()
        XCTAssertTrue(isHidden(image.mountPoint), "the script attaches it hidden")

        try volume.remount()

        XCTAssertEqual(try volume.root().path, image.mountPoint.path)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertTrue(isHidden(image.mountPoint))
        try assertOurs(image.mountPoint, image: image.folder.appendingPathComponent("fat.dmg"))
    }

    func testRemountRefusesWhileAFileIsOpen() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let file = image.mountPoint.appendingPathComponent("open.bin")
        try Data("open".utf8).write(to: file) // on our image
        let held = try FileHandle(forReadingFrom: file)

        let started = Date()
        assert(.inUse) { try volume.remount() }
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 4, "it tries for 5 s first")
        XCTAssertEqual(try volume.root().path, image.mountPoint.path, "still mounted")

        try held.close()
        try volume.remount()
        XCTAssertEqual(try volume.root().path, image.mountPoint.path)
    }

    func testAnotherVolumeAtTheOldPathIsNotOurs() throws {
        let first = try image()
        let second = try image()
        let ours = try MountedFirmwareVolume(volumeRoot: first.mountPoint, uuid: first.uuid)
        let other = try MountedFirmwareVolume(volumeRoot: second.mountPoint, uuid: second.uuid)

        try ours.unmount(device(at: first.mountPoint))
        assert(.gone) { _ = try ours.root() }

        let othersDevice = device(at: second.mountPoint)
        try other.unmount(othersDevice)
        try other.mount(othersDevice, at: first.mountPoint.path, hidden: true)

        assert(.otherVolume) { _ = try ours.root() }
        assert(.otherVolume) { _ = try ours.freeBytes() }
        XCTAssertEqual(try other.root().path, first.mountPoint.path, "found by its UUID, wherever it is")
    }

    /// A disk name is given to the next disk once its own is unplugged.
    func testAnotherDiskWithTheOldNameIsLeftAlone() throws {
        let first = try image()
        let second = try image()
        let ours = try MountedFirmwareVolume(volumeRoot: first.mountPoint, uuid: first.uuid)
        let other = try MountedFirmwareVolume(volumeRoot: second.mountPoint, uuid: second.uuid)
        let name = device(at: second.mountPoint)

        assert(.gone) { try ours.unmount(name) }
        XCTAssertEqual(try other.root().path, second.mountPoint.path, "still mounted")

        try other.unmount(name)
        assert(.gone) { try ours.mount(name, at: second.mountPoint.path, hidden: true) }
        assert(.gone) { _ = try other.root() }
    }

    /// Two iPods, the card of one copied onto that of the other.
    func testTwoDisksWithOneIDAreNeverMixedUp() throws {
        let first = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: first.mountPoint, uuid: first.uuid)
        let second = try clone(first, of: volume)

        for place in [first.mountPoint, second.mountPoint] {
            assert(.twoAlike) { _ = try MountedFirmwareVolume(volumeRoot: place, uuid: first.uuid) }
        }
        // The other one was connected during a run: that goes on with its own.
        XCTAssertEqual(try volume.root().path, first.mountPoint.path)
        try volume.remount()
        XCTAssertEqual(try volume.root().path, first.mountPoint.path)
        XCTAssertEqual(try volume.checkDisk(), .clean)
        assert(.gone) { try volume.unmount(self.device(at: second.mountPoint)) }

        try script("down", first.folder)
        assert(.gone) { _ = try volume.root() }
        assert(.gone) { try volume.remount() }
        XCTAssertEqual(try MountedFirmwareVolume(volumeRoot: second.mountPoint, uuid: second.uuid).root().path,
                       second.mountPoint.path)
        try assertOurs(second.mountPoint, image: second.folder.appendingPathComponent("fat.dmg"))
    }

    /// Connected again it is a new connection, and the next run's.
    func testAVolumeThatWasPluggedInAgainIsGoneForThisRun() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let file = image.folder.appendingPathComponent("fat.dmg")
        _ = try output("/usr/bin/hdiutil", ["detach", "/dev/" + device(at: image.mountPoint)])
        _ = try output("/usr/bin/hdiutil", ["attach", "-nobrowse", "-mountpoint", image.mountPoint.path, file.path])
        try assertOurs(image.mountPoint, image: file)

        assert(.gone) { _ = try volume.root() }
        XCTAssertNoThrow(try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid))
    }

    /// A pulled cable: macOS unmounts the disk a moment before the disk itself
    /// goes. "It did not mount again" is only for our own unmount.
    func testAVolumeThatSomebodyElseUnmountedWasDisconnected() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        _ = try output("/usr/sbin/diskutil", ["unmount", "force", "/dev/" + device(at: image.mountPoint)])

        assert(.gone) { _ = try volume.root() }
        assert(.gone) { try volume.flush() }
        assert(.gone) { try volume.remount() }
    }

    func testAVolumeThatWasTakenAwayIsGone() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)

        try script("down", image.folder)

        assert(.gone) { _ = try volume.root() }
        assert(.gone) { _ = try volume.clusterSize() }
        assert(.gone) { try volume.flush() }
        assert(.gone) { try volume.remount() }
        assert(.gone) { _ = try volume.checkDisk() }
    }

    /// Another program on the Mac that is asked about each mount of `image`, and
    /// of nothing else, and refuses the first ones.
    private final class MountRefuser {
        private let session = DASessionCreate(nil)!
        private let lock = NSLock()
        private var refusals: Int
        private var count = 0
        /// How often it was asked.
        var asked: Int { lock.withLock { count } }

        init(_ image: Image, refusals: Int) {
            self.refusals = refusals
            let match = [kDADiskDescriptionVolumeUUIDKey as String: CFUUIDCreateFromString(nil, image.uuid as CFString)!]
            DARegisterDiskMountApprovalCallback(session, match as CFDictionary, { _, context in
                guard Unmanaged<MountRefuser>.fromOpaque(context!).takeUnretainedValue().refuses() else { return nil }
                return .passRetained(DADissenterCreate(nil, DAReturn(kDAReturnBusy), nil))
            }, Unmanaged.passUnretained(self).toOpaque())
            DASessionSetDispatchQueue(session, DispatchQueue(label: "mount-refuser"))
        }

        private func refuses() -> Bool {
            lock.withLock {
                count += 1
                refusals -= 1
                return refusals >= 0
            }
        }

        func stop() { DASessionSetDispatchQueue(session, nil) }
    }

    func testAMountThatIsRefusedOnceIsAskedForAgain() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let refuser = MountRefuser(image, refusals: 1)
        defer { refuser.stop() }

        try volume.remount()

        XCTAssertEqual(refuser.asked, 2)
        XCTAssertEqual(try volume.root().path, image.mountPoint.path)
        XCTAssertTrue(isHidden(image.mountPoint))
    }

    func testAMountThatStaysRefusedIsNoSuccess() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let refuser = MountRefuser(image, refusals: .max)
        defer { refuser.stop() }

        let started = Date()
        assert(.notMounted) { try volume.remount() }
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 4, "it tries for 5 s first")
        assert(.gone) { _ = try volume.root() }
    }

    // MARK: The disk check

    func testCheckingACleanVolumeLeavesItWhereItWas() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)

        XCTAssertEqual(try volume.checkDisk(), .clean)

        XCTAssertEqual(try volume.root().path, image.mountPoint.path)
        XCTAssertTrue(isHidden(image.mountPoint))
    }

    func testCheckingAVolumeWithAFileOpenSaysItIsInUse() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let file = image.mountPoint.appendingPathComponent("open.bin")
        try Data("open".utf8).write(to: file) // on our image
        let held = try FileHandle(forReadingFrom: file)
        defer { try? held.close() }

        assert(.inUse) { _ = try volume.checkDisk() }
        XCTAssertEqual(try volume.root().path, image.mountPoint.path)
    }

    /// Stands in for diskutil.
    private final class FakeCheck: CommandRunning {
        var run: () throws -> CommandOutput = { CommandOutput(terminationStatus: 0, standardOutput: "", standardError: "") }
        private(set) var arguments: [String] = []

        func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
            self.arguments = [executableURL.path] + arguments
            return try run()
        }
    }

    func testAVolumeTheCheckLeftUnmountedIsMountedAgain() throws {
        let image = try image()
        let check = FakeCheck()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid, runner: check)
        check.run = {
            try volume.unmount(self.device(at: image.mountPoint))
            return CommandOutput(terminationStatus: 0, standardOutput: "", standardError: "")
        }

        XCTAssertEqual(try volume.checkDisk(), .clean)

        XCTAssertEqual(try volume.root().path, image.mountPoint.path)
        XCTAssertEqual(Array(check.arguments.prefix(2)), ["/usr/sbin/diskutil", "verifyVolume"])
        XCTAssertTrue(check.arguments.last?.hasPrefix("/dev/disk") == true)
    }

    func testACheckThatRunsOutOfTimeIsNotAVerdict() throws {
        let image = try image()
        let check = FakeCheck()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid, runner: check,
                                               checkLimit: 0.1)
        check.run = {
            Thread.sleep(forTimeInterval: 0.2)
            return CommandOutput(terminationStatus: SIGTERM, standardOutput: "", standardError: "")
        }

        assert(.checkFailed("it did not finish in time")) { _ = try volume.checkDisk() }
    }
}
