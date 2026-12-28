import XCTest
@testable import CrateDiggerCore

/// The primitives for whole folders, which only the firmware installer uses.
final class DeviceFileIOFolderTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeviceFileIOFolders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    private func add(_ path: String, _ text: String = "x") throws {
        try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url(path))
    }

    private func names(_ folder: String = "") -> [String] {
        (AppleDoubleSweeper.entryNames(inFolder: url(folder).path) ?? []).sorted()
    }

    private func assert(_ code: Int32, _ work: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try work(), line: line) {
            XCTAssertEqual(($0 as? DeviceFileIOError)?.code, code, "\($0)", line: line)
        }
    }

    func testIsThere() throws {
        try add("file")
        try FileManager.default.createSymbolicLink(at: url("dangling"), withDestinationURL: url("nowhere"))
        XCTAssertTrue(try DeviceFileIO.isThere(url("file")))
        XCTAssertTrue(try DeviceFileIO.isThere(url("dangling")))
        XCTAssertFalse(try DeviceFileIO.isThere(url("other")))
        assert(ENOTDIR) { _ = try DeviceFileIO.isThere(url("file/inside")) }
    }

    func testOneNewFolder() throws {
        try DeviceFileIO.makeFolder(url("a"))
        assert(EEXIST) { try DeviceFileIO.makeFolder(url("a")) }
        assert(ENOENT) { try DeviceFileIO.makeFolder(url("b/c")) }
        XCTAssertEqual(names(), ["a"])
    }

    func testANewFileFromPieces() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try DeviceFileIO.writeFile(url("a"), modified: date) { write in
            try write(Data("one ".utf8))
            try write(Data("two".utf8))
        }
        XCTAssertEqual(try String(contentsOf: url("a"), encoding: .utf8), "one two")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url("a").path)[.modificationDate] as? Date, date)
        assert(EEXIST) { try DeviceFileIO.writeFile(url("a"), modified: nil) { _ in } }
        XCTAssertEqual(try String(contentsOf: url("a"), encoding: .utf8), "one two")

        XCTAssertThrowsError(try DeviceFileIO.writeFile(url("b"), modified: nil) { write in
            try write(Data("half".utf8))
            throw CancellationError()
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(names(), ["a", "b"], "nothing more is done after a stop")
    }

    func testARenameNeverLandsOnANameInUse() throws {
        try add("from/file")
        try DeviceFileIO.makeFolder(url("empty")) // a plain rename onto it succeeds without a word
        assert(EEXIST) { try DeviceFileIO.renameFolder(url("from"), to: url("empty")) }
        XCTAssertEqual(names("from"), ["file"])
        try DeviceFileIO.renameFolder(url("from"), to: url("to"))
        XCTAssertEqual(names(), ["empty", "to"])
        assert(ENOENT) { try DeviceFileIO.renameFolder(url("from"), to: url("other")) }
    }

    func testRemovingAFolder() throws {
        try add("gone/a/b/file")
        try add("gone/._twin")
        try add("kept/file")
        try FileManager.default.createSymbolicLink(at: url("gone/link"), withDestinationURL: url("kept"))
        var told: [String] = []
        let base = root.path + "/"
        try DeviceFileIO.removeTree(url("gone")) { told.append(String($0.path.dropFirst(base.count))) }
        XCTAssertEqual(told, ["gone/._twin", "gone/a/b/file", "gone/a/b", "gone/a", "gone/link", "gone"])
        XCTAssertEqual(names(), ["kept"])
        XCTAssertEqual(names("kept"), ["file"])
    }

    /// Locked in Finder, or read-only on Windows: FAT has one bit for both.
    func testALockedFileOrFolderIsRemovedToo() throws {
        for path in ["gone/a/file", "gone/b", "kept"] { try add(path) }
        for path in ["gone/a/file", "gone/b", "gone/a", "gone", "kept"] {
            XCTAssertEqual(lchflags(url(path).path, UInt32(UF_IMMUTABLE)), 0)
        }
        defer { _ = lchflags(url("kept").path, 0) }
        try DeviceFileIO.removeTree(url("gone")) { _ in }
        XCTAssertEqual(names(), ["kept"])
        // One file by itself is somebody's: the lock counts.
        assert(EPERM) { try DeviceFileIO.remove(url("kept")) }
    }

    func testRemovingIsStoppedBetweenTwoFiles() throws {
        try add("gone/a")
        try add("gone/b")
        XCTAssertThrowsError(try DeviceFileIO.removeTree(url("gone")) {
            if $0.lastPathComponent == "b" { throw CancellationError() }
        })
        XCTAssertEqual(names("gone"), ["b"])
    }

    func testOnlyAFolderIsRemovedAndNeverADisk() throws {
        try add("file")
        try FileManager.default.createSymbolicLink(at: url("link"), withDestinationURL: root)
        assert(ENOTDIR) { try DeviceFileIO.removeTree(url("file")) { _ in } }
        assert(ENOTDIR) { try DeviceFileIO.removeTree(url("link")) { _ in } }
        assert(ENOENT) { try DeviceFileIO.removeTree(url("other")) { _ in } }
        // A mounted disk: refused before anything in it is looked at.
        assert(EBUSY) { try DeviceFileIO.removeTree(URL(fileURLWithPath: "/dev")) { _ in XCTFail("told") } }
        XCTAssertEqual(names(), ["file", "link"])
    }
}
