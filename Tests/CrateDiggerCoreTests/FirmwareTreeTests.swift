import XCTest
@testable import CrateDiggerCore

final class FirmwareTreeTests: XCTestCase {
    private func ipodWithFirmware() throws -> (ipod: FakeIPod, folder: URL) {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try ipod.addFirmware()
        return (ipod, ipod.root.appendingPathComponent(".rockbox", isDirectory: true))
    }

    func testListsFilesAndFoldersWithoutMacTwins() throws {
        let (ipod, folder) = try ipodWithFirmware()
        try ipod.addFile(".rockbox/.DS_Store", Data("finder".utf8))
        try ipod.addFile(".rockbox/._config.cfg", FakeIPod.appleDoubleBytes())
        try ipod.addFile(".rockbox/._codecs", FakeIPod.appleDoubleBytes())
        let before = try ipod.manifest()

        let tree = try FirmwareTree.read(folder: folder)

        XCTAssertEqual(tree.files.map(\.path), [
            ".DS_Store", "codecs/aac.codec", "codecs/alac.codec", "codecs/flac.codec", "codecs/mpa.codec",
            "codecs/vorbis.codec", "config.cfg", "database.ignore", "library/user/plays.dat",
            "rockbox-info.txt", "rockbox.ipod",
        ])
        XCTAssertEqual(tree.folders, ["codecs", "eqs", "library", "library/user"])
        let config = try XCTUnwrap(tree.files.first { $0.path == "config.cfg" })
        XCTAssertEqual(config.size, 12)
        XCTAssertNil(config.sha256)
        let date = try FileManager.default.attributesOfItem(
            atPath: folder.appendingPathComponent("config.cfg").path)[.modificationDate] as? Date
        XCTAssertEqual(config.modified.timeIntervalSince1970,
                       try XCTUnwrap(date).timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(tree.bytes, tree.files.reduce(0) { $0 + $1.size })
        XCTAssertEqual(try ipod.manifest(), before)
    }

    func testALinkAndAnUnreadableFolderAreNamed() throws {
        let (ipod, folder) = try ipodWithFirmware()
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link"), withDestinationURL: ipod.root)
        let locked = folder.appendingPathComponent("library")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        XCTAssertThrowsError(try FirmwareTree.read(folder: folder)) {
            XCTAssertEqual($0 as? FirmwareTreeError, .unreadable(["library", "link"]))
            XCTAssertEqual($0.localizedDescription,
                           "library, link could not be read, and CrateDigger only goes on after a complete copy. "
                           + "Check the iPod's disk with First Aid in Disk Utility, then try again.")
        }
    }

    func testAFolderThatIsNotThereIsNotAnEmptyOne() {
        let gone = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/.rockbox", isDirectory: true)
        XCTAssertThrowsError(try FirmwareTree.read(folder: gone)) {
            XCTAssertEqual($0 as? FirmwareTreeError, .unreadable([".rockbox"]))
        }
    }

    func testCancelling() throws {
        let (ipod, folder) = try ipodWithFirmware()
        var asked = 0
        // The FakeIPod removes its folder when it goes.
        try withExtendedLifetime(ipod) {
            XCTAssertThrowsError(try FirmwareTree.read(folder: folder, isCancelled: { asked += 1; return asked > 3 })) {
                XCTAssertTrue($0 is CancellationError, "\($0)")
            }
        }
    }

    func testTheSameListing() throws {
        let (ipod, folder) = try ipodWithFirmware()
        let config = folder.appendingPathComponent("config.cfg")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func setDate(_ date: Date, of url: URL) throws {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try setDate(date, of: config)
        let first = try FirmwareTree.read(folder: folder)
        XCTAssertTrue(first.hasSameListing(as: try FirmwareTree.read(folder: folder)))
        func assertChanged(_ what: String, line: UInt = #line) throws {
            XCTAssertFalse(first.hasSameListing(as: try FirmwareTree.read(folder: folder)), what, line: line)
        }

        try Data("volume: -200\n".utf8).write(to: config)
        try setDate(date, of: config)
        try assertChanged("another size")
        try Data("volume: -21\n".utf8).write(to: config)
        try setDate(date.addingTimeInterval(2), of: config)
        try assertChanged("another date")
        try setDate(date, of: config)
        XCTAssertTrue(first.hasSameListing(as: try FirmwareTree.read(folder: folder)), "sizes and dates, not bytes")

        XCTAssertEqual(rename(config.path, folder.appendingPathComponent("Config.cfg").path), 0)
        try assertChanged("another letter case")
        XCTAssertEqual(rename(folder.appendingPathComponent("Config.cfg").path, config.path), 0)

        try ipod.addFile(".rockbox/._new", FakeIPod.appleDoubleBytes())
        XCTAssertTrue(first.hasSameListing(as: try FirmwareTree.read(folder: folder)), "a Mac's twin")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("notes"), withIntermediateDirectories: false)
        try assertChanged("an added empty folder")
    }

    func testDifferences() {
        func tree(_ files: [(String, Int64, String?)], folders: [String] = []) -> FirmwareTree {
            FirmwareTree(files: files.map { .init(path: $0.0, size: $0.1, modified: Date(), sha256: $0.2) },
                         folders: folders)
        }
        let one = tree([("same", 1, "aa"), ("Case", 1, "aa"), ("changed", 1, "aa"), ("longer", 1, "aa"),
                        ("gone", 1, "aa"), ("unhashed", 1, nil)], folders: ["kept", "emptied"])
        let other = tree([("same", 1, "aa"), ("case", 1, "aa"), ("changed", 1, "bb"), ("longer", 2, "aa"),
                          ("added", 1, "aa"), ("unhashed", 1, nil)], folders: ["Kept", "new"])
        // Names as FAT compares them; dates are not part of it; a file without
        // a hash is not proven to be the same.
        XCTAssertEqual(one.differences(from: other),
                       ["added", "changed", "emptied", "gone", "longer", "new", "unhashed"])
        XCTAssertEqual(tree([("a", 1, "aa")]).differences(from: tree([("a", 1, "aa")])), [])

        // We compare names more loosely than FAT does. Files it holds apart
        // are each compared with their own namesake.
        let pair = tree([("k\u{131}r", 1, "aa"), ("kir", 1, "bb")], folders: ["s\u{131}r", "sir"])
        XCTAssertEqual(pair.differences(from: pair), [])
        XCTAssertEqual(tree([("k\u{131}r", 1, "aa"), ("kir", 1, "cc")], folders: ["s\u{131}r", "sir"])
            .differences(from: pair), ["kir"])
        XCTAssertEqual(tree([("k\u{131}r", 1, "cc"), ("kir", 1, "bb")], folders: ["s\u{131}r", "sir"])
            .differences(from: pair), ["k\u{131}r"])
        let single = tree([("k\u{131}r", 1, "aa")], folders: ["s\u{131}r"])
        XCTAssertEqual(single.differences(from: pair), ["kir", "sir"])
        XCTAssertEqual(pair.differences(from: single), ["kir", "sir"])
    }

    /// The disk may name two such files in another order the next time.
    func testTheOrderOfTheListingDoesNotDependOnTheDisk() {
        func tree(_ paths: [String]) -> FirmwareTree {
            FirmwareTree(files: paths.map { .init(path: $0, size: 1, modified: Date(timeIntervalSince1970: 0)) },
                         folders: paths.map { "in " + $0 })
        }
        XCTAssertTrue(tree(["k\u{131}r", "kir"]).hasSameListing(as: tree(["kir", "k\u{131}r"])))
    }

    /// As from an iPod pulled out while it is read.
    func testAFileThatIsNotAsLongAsListedIsUnreadable() throws {
        let (ipod, folder) = try ipodWithFirmware()
        let tree = try FirmwareTree.read(folder: folder)
        try ipod.addFile(".rockbox/config.cfg", Data("vol".utf8))
        XCTAssertThrowsError(try tree.hashed(folder: folder, checkpoint: {})) {
            XCTAssertEqual($0 as? FirmwareTreeError, .unreadable(["config.cfg"]))
        }
    }

    /// A theme's backdrops or a voice file: one piece at a time is in memory.
    func testALargeFileIsNotHeldInMemory() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Large-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        for number in 0..<120 {
            try autoreleasepool { try handle.write(contentsOf: Data(repeating: UInt8(number), count: 1 << 20)) }
        }
        try handle.close()
        var peak: Int64 = 0, pieces = 0
        let before = footprint()
        let size = try FirmwareTree.readFile(file, checkpoint: {}) { _ in
            pieces += 1
            peak = max(peak, footprint())
        }.size
        XCTAssertEqual(size, 120 << 20)
        XCTAssertEqual(pieces, 120)
        XCTAssertLessThan(peak - before, 50 << 20)
    }

    private func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Int64(info.phys_footprint)
    }

    func testRoomIsInWholeClusters() {
        let tree = FirmwareTree(
            files: [0, 1, 4096, 4097].enumerated().map {
                .init(path: "f\($0.offset)", size: Int64($0.element), modified: Date(), sha256: nil)
            },
            folders: ["a", "a/b"])
        // 0 + 1 + 1 + 2 clusters of files, and one for each of the two folders and the folder itself.
        XCTAssertEqual(tree.room(clusterSize: 4096), 7 * 4096)
        XCTAssertEqual(tree.bytes, 8194)
    }
}
