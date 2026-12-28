import Darwin
import XCTest
@testable import CrateDiggerCore

/// FAT32 disk images of its own for each test. Skipped unless
/// `CRATEDIGGER_FAT_SANDBOX` is set (see `scripts/fat-sandbox.sh`). The volume
/// named there only says where to work: each test makes its images in that
/// sandbox's folder with the script, because it unmounts them, moves them and
/// takes them away. Before a volume is handed to a test, hdiutil has to say
/// that its disk is the one that image is attached as.
class FirmwareSandboxTestCase: XCTestCase {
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

    struct Image {
        let folder: URL
        let mountPoint: URL
        let uuid: String
    }

    private static func realPath(_ path: String) throws -> String {
        guard let real = realpath(path, nil) else { throw XCTSkip("\(path) does not exist") }
        defer { free(real) }
        return String(cString: real)
    }

    func output(_ tool: String, _ arguments: [String]) throws -> String {
        let result = try ProcessCommandRunner(timeoutSeconds: 120)
            .run(executableURL: URL(fileURLWithPath: tool), arguments: arguments)
        XCTAssertEqual(result.terminationStatus, 0, "\(tool) \(arguments): \(result.standardError)")
        return result.standardOutput
    }

    func script(_ command: String, _ folder: URL, _ options: [String] = []) throws {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/fat-sandbox.sh")
        _ = try output("/bin/bash", [script.path, command, folder.path] + options)
    }

    /// `isVisible`: CrateDigger's device detection can see it.
    func image(megabytes: Int = 64, isVisible: Bool = false) throws -> Image {
        let folder = sandbox.appendingPathComponent("volume-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        folders.append(folder)
        try script("up", folder, ["\(megabytes)"] + (isVisible ? ["browse"] : []))
        let mountPoint = folder.appendingPathComponent("mnt", isDirectory: true)
        try assertOurs(mountPoint, image: folder.appendingPathComponent("fat.dmg"))
        let uuid = try XCTUnwrap(URL(fileURLWithPath: mountPoint.path)
            .resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
        return Image(folder: folder, mountPoint: mountPoint, uuid: uuid)
    }

    /// A second disk with the bytes of this one, and so with its UUID, as when
    /// one iPod's card was copied onto another's. `volume` is of the first.
    func clone(_ image: Image, of volume: MountedFirmwareVolume) throws -> Image {
        let folder = sandbox.appendingPathComponent("clone-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let mountPoint = folder.appendingPathComponent("mnt", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        folders.append(folder)
        let name = device(at: image.mountPoint), file = folder.appendingPathComponent("fat.dmg")
        try volume.flush()
        try volume.unmount(name)
        try FileManager.default.copyItem(at: image.folder.appendingPathComponent("fat.dmg"), to: file)
        try volume.mount(name, at: image.mountPoint.path, hidden: true)
        _ = try output("/usr/bin/hdiutil", ["attach", "-nobrowse", "-mountpoint", mountPoint.path, file.path])
        try assertOurs(mountPoint, image: file)
        try assertOurs(image.mountPoint, image: image.folder.appendingPathComponent("fat.dmg"))
        return Image(folder: folder, mountPoint: mountPoint, uuid: image.uuid)
    }

    /// "disk7s1"
    func device(at mountPoint: URL) -> String {
        var info = statfs()
        XCTAssertEqual(statfs(mountPoint.path, &info), 0)
        return withUnsafeBytes(of: info.f_mntfromname) {
            String(String(cString: $0.bindMemory(to: CChar.self).baseAddress!).dropFirst("/dev/".count))
        }
    }

    /// Stops the test unless the disk mounted there is one `image` is attached as.
    func assertOurs(_ mountPoint: URL, image: URL) throws {
        let device = "/dev/" + device(at: mountPoint)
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
}
