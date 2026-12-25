import XCTest
@testable import CrateDiggerCore

final class FirmwareFoldersTests: XCTestCase {
    private let support = URL(fileURLWithPath: "/Users/me/Library/Application Support", isDirectory: true)

    func testTheOwnersFolders() {
        let folders = FirmwareFolders(environment: [:], applicationSupport: support)
        XCTAssertEqual(folders.copies.root.path, support.path + "/CrateDigger/Firmware")
        XCTAssertEqual(folders.packages.root.path, support.path + "/CrateDigger/Firmware Downloads")
        XCTAssertEqual(folders.records.folder.path, support.path + "/CrateDigger/Firmware Runs")
        XCTAssertEqual(FirmwareFolders(environment: ["CRATEDIGGER_CRATES_DIR": ""], applicationSupport: support)
            .copies.root.path, folders.copies.root.path)
    }

    /// The owner's copies cannot be downloaded again.
    func testATestRunNeverReachesTheOwnersCopies() {
        let folders = FirmwareFolders(environment: ["CRATEDIGGER_CRATES_DIR": "/tmp/scratch"],
                                      applicationSupport: support)
        let paths = [folders.copies.root.path, folders.packages.root.path, folders.records.folder.path]
        for path in paths { XCTAssertTrue(path.hasPrefix("/tmp/scratch/"), path) }
        XCTAssertEqual(Set(paths).count, 3)
    }

    /// Each store tidies its folder, so none may be inside another's.
    func testNoFolderIsInsideAnother() {
        let folders = FirmwareFolders(environment: [:], applicationSupport: support)
        let paths = [folders.copies.root.path, folders.packages.root.path, folders.records.folder.path]
        for path in paths {
            XCTAssertFalse(paths.contains { $0 != path && ($0 + "/").hasPrefix(path + "/") }, path)
        }
    }

    /// Any other place that made a store could give it the owner's folder.
    func testTheAppMakesNoStoreOfItsOwn() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/CrateDiggerApp", isDirectory: true)
        var read = 0
        for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            read += 1
            for store in ["FirmwareCopyStore(", "FirmwarePackageStore(", "FirmwareRunRecordStore("] {
                XCTAssertFalse(source.contains(store), "\(file.lastPathComponent) makes a \(store)")
            }
        }
        XCTAssertGreaterThan(read, 100)
    }
}
