import Darwin
import XCTest
@testable import CrateDiggerCore

/// Unmount, mount and the disk check on real FAT32 disk images. Skipped unless
/// `CRATEDIGGER_FAT_SANDBOX` is set (see `scripts/fat-sandbox.sh`). The volume
/// named there only says where to work: each test makes images of its own in
/// that sandbox's folder with the script, because it unmounts them, moves them
/// and takes them away. Before a volume is handed to a test, hdiutil has to
/// say that its disk is the one that image is attached as.
final class FirmwareVolumeSandboxTests: XCTestCase {
    private var sandbox: URL!
    private var folders: [URL] = []

    override func setUpWithError() throws {
        guard let raw = ProcessInfo.processInfo.environment["CRATEDIGGER_FAT_SANDBOX"], !raw.isEmpty else {
            throw XCTSkip("CRATEDIGGER_FAT_SANDBOX is not set; see scripts/fat-sandbox.sh")
        }
        sandbox = URL(fileURLWithPath: try Self.realPath(raw)).deletingLastPathComponent()
        guard sandbox.path != "/Volumes", !sandbox.path.hasPrefix("/Volumes/") else {
            throw XCTSkip("CRATEDIGGER_FAT_SANDBOX is under /Volumes; the sandbox never runs there")
        }
    }

    /// Newest first: a later image may be mounted at an earlier one's place.
    override func tearDownWithError() throws {
        for folder in folders.reversed() {
            try script("down", folder)
            try FileManager.default.removeItem(at: folder) // our own empty folder on the Mac
        }
        folders = []
    }

    // MARK: Images

    private struct Image {
        let folder: URL
        let mountPoint: URL
        let uuid: String
    }

    private static func realPath(_ path: String) throws -> String {
        guard let real = realpath(path, nil) else { throw XCTSkip("\(path) does not exist") }
        defer { free(real) }
        return String(cString: real)
    }

    private func output(_ tool: String, _ arguments: [String]) throws -> String {
        let result = try ProcessCommandRunner(timeoutSeconds: 120)
            .run(executableURL: URL(fileURLWithPath: tool), arguments: arguments)
        XCTAssertEqual(result.terminationStatus, 0, "\(tool) \(arguments): \(result.standardError)")
        return result.standardOutput
    }

    private func script(_ command: String, _ folder: URL) throws {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/fat-sandbox.sh")
        _ = try output("/bin/bash", [script.path, command, folder.path])
    }

    private func image() throws -> Image {
        let folder = sandbox.appendingPathComponent("volume-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        folders.append(folder)
        try script("up", folder)
        let mountPoint = folder.appendingPathComponent("mnt", isDirectory: true)
        try assertOurs(mountPoint, image: folder.appendingPathComponent("fat.dmg"))
        let uuid = try XCTUnwrap(URL(fileURLWithPath: mountPoint.path)
            .resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
        return Image(folder: folder, mountPoint: mountPoint, uuid: uuid)
    }

    /// Stops the test unless the disk mounted there is one `image` is attached as.
    private func assertOurs(_ mountPoint: URL, image: URL) throws {
        var info = statfs()
        XCTAssertEqual(statfs(mountPoint.path, &info), 0)
        let device = withUnsafeBytes(of: info.f_mntfromname) {
            String(cString: $0.bindMemory(to: CChar.self).baseAddress!)
        }
        var ours = false
        var disks: [String] = []
        for line in try output("/usr/bin/hdiutil", ["info"]).components(separatedBy: "\n") {
            if line.hasPrefix("=====") {
                ours = false
            } else if line.hasPrefix("image-path") {
                ours = line.hasSuffix(": " + image.path)
            } else if ours, line.hasPrefix("/dev/disk") {
                disks.append(String(line.prefix { !$0.isWhitespace }))
            }
        }
        struct NotOurs: Error {}
        guard disks.contains(device) else {
            XCTFail("\(device) at \(mountPoint.path) is not \(image.path); refusing to go on")
            throw NotOurs()
        }
    }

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
        assert(.notMounted) { _ = try MountedFirmwareVolume(volumeRoot: inside, uuid: image.uuid) }
    }

    func testSizesAreTheVolumesOwn() throws {
        let image = try image()
        let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
        let cluster = try volume.clusterSize()
        XCTAssertEqual(cluster, 512, "a 64 MB FAT32 has one sector to a cluster")

        let before = try volume.freeBytes()
        XCTAssertGreaterThan(before, 60_000_000)
        try Data(count: 1_000_000).write(to: image.mountPoint.appendingPathComponent("a.bin")) // on our image
        try volume.flush()
        XCTAssertLessThanOrEqual(try volume.freeBytes(), before - 1_000_000)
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

        try ours.unmount()
        assert(.notMounted) { _ = try ours.root() }

        try other.unmount()
        try other.mount(at: first.mountPoint.path, hidden: true)

        assert(.otherVolume) { _ = try ours.root() }
        assert(.otherVolume) { _ = try ours.freeBytes() }
        XCTAssertEqual(try other.root().path, first.mountPoint.path, "found by its UUID, wherever it is")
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
            try volume.unmount()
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
