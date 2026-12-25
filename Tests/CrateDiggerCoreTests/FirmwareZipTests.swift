import XCTest
@testable import CrateDiggerCore

final class FirmwareZipTests: XCTestCase {
    private let text = Data(String(repeating: "scrobble ", count: 500).utf8)

    private func assertRefused(_ data: Data, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try {
            let zip = try FirmwareZip(data: data)
            for entry in zip.entries { _ = try zip.contents(of: entry) }
        }(), file: file, line: line) { error in
            XCTAssertTrue(error is FirmwareZipError, "\(error)", file: file, line: line)
        }
    }

    /// The end record's field at `offset`, overwritten. These zips have no comment.
    private func patched(_ zip: Data, endField offset: Int, _ bytes: [UInt8]) -> Data {
        var copy = zip
        let at = copy.count - 22 + offset
        copy.replaceSubrange(at..<(at + bytes.count), with: bytes)
        return copy
    }

    func testReadsFromAFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: file) }
        try ZipMaker.zip([.init("a/packed", text, deflated: true)]).write(to: file)
        let zip = try FirmwareZip(contentsOf: file)
        XCTAssertEqual(try zip.contents(of: zip.entries[0]), text)
    }

    func testReadsStoredAndDeflatedEntries() throws {
        let zip = try FirmwareZip(data: ZipMaker.zip([
            .init("a/"), .init("a/stored", text), .init("a/packed", text, deflated: true),
            .init("a/empty", Data(), deflated: true),
        ]))
        XCTAssertEqual(zip.entries.map(\.path), ["a/", "a/stored", "a/packed", "a/empty"])
        XCTAssertEqual(zip.entries.map(\.isFolder), [true, false, false, false])
        XCTAssertEqual(zip.entries[2].size, text.count)
        XCTAssertLessThan(zip.entries[2].compressedSize, text.count)
        XCTAssertEqual(try zip.contents(of: zip.entries[1]), text)
        XCTAssertEqual(try zip.contents(of: zip.entries[2]), text)
        XCTAssertEqual(try zip.contents(of: zip.entries[3]), Data())
    }

    func testCRC32() {
        XCTAssertEqual(FirmwareZip.crc32(Data("123456789".utf8)), 0xCBF43926)
        XCTAssertEqual(FirmwareZip.crc32(Data()), 0)
    }

    func testACommentAtTheEndIsFine() throws {
        let zip = try FirmwareZip(data: ZipMaker.zip([.init("a", "x")], comment: "PK\u{5}\u{6} built today"))
        XCTAssertEqual(zip.entries.map(\.path), ["a"])
    }

    func testADataDescriptorEntryIsReadFromTheDirectorysSizes() throws {
        var item = ZipMaker.Item("a", text, deflated: true)
        item.dataDescriptor = true
        let zip = try FirmwareZip(data: ZipMaker.zip([item, .init("b", "y")]))
        XCTAssertEqual(try zip.contents(of: zip.entries[0]), text)
        XCTAssertEqual(try zip.contents(of: zip.entries[1]), Data("y".utf8))
    }

    func testBrokenEntriesAreRefused() {
        let changes: [(inout ZipMaker.Item) -> Void] = [
            { $0.crc = 1 },
            { $0.size = $0.data.count + 1 },          // inflates to less
            { $0.size = $0.data.count - 1 },          // inflates to more than it declares
            { $0.flags = 1 },                         // encrypted
            { $0.method = 12 },                       // bzip2
            { $0.size = Int(UInt32.max) },            // ZIP64
            { $0.compressedSize = Int(UInt32.max) },
            { $0.headerOffset = Int(UInt32.max) },
            { $0.diskStart = 1 },
            { $0.compressedSize = 100_000 },          // runs into the directory
            { $0.headerOffset = 100_000 },
            { $0.headerOffset = 1 },                  // no header there
        ]
        for (number, change) in changes.enumerated() {
            var item = ZipMaker.Item("a", text, deflated: true)
            change(&item)
            XCTContext.runActivity(named: "change \(number)") { _ in
                assertRefused(ZipMaker.zip([item]))
            }
        }
    }

    func testEntryDataThatReachesIntoTheDirectoryIsRefused() {
        var item = ZipMaker.Item("a", "abc")
        item.compressedSize = 4
        item.size = 4
        assertRefused(ZipMaker.zip([item]))
    }

    func testOverlappingEntriesAreRefused() {
        var second = ZipMaker.Item("b", text)
        second.headerOffset = 0
        assertRefused(ZipMaker.zip([.init("a", text), second]))
    }

    func testACutOffFileIsRefused() {
        let zip = ZipMaker.zip([.init("a", text)])
        assertRefused(zip.prefix(zip.count - 1))
        assertRefused(zip.prefix(100))
        assertRefused(zip.suffix(zip.count - 10))
        assertRefused(Data())
    }

    func testABrokenEndRecordIsRefused() {
        let zip = ZipMaker.zip([.init("a", "x")])
        assertRefused(patched(zip, endField: 16, [0, 0, 1, 0]))             // directory past the end
        assertRefused(patched(zip, endField: 12, [0, 0, 1, 0]))             // directory too long
        assertRefused(patched(zip, endField: 4, [1, 0]))                    // second disk
        assertRefused(patched(zip, endField: 6, [1, 0]))
        assertRefused(patched(zip, endField: 8, [2, 0]))                    // entries on another disk
        assertRefused(patched(zip, endField: 8, [0xff, 0xff, 0xff, 0xff])) // ZIP64
        assertRefused(patched(zip, endField: 16, [0xff, 0xff, 0xff, 0xff]))
        assertRefused(patched(zip, endField: 8, [2, 0, 2, 0]))              // more than are there
        assertRefused(patched(zip, endField: 8, [0, 0, 0, 0]))              // fewer than are there
    }

    func testTooManyEntriesAreRefused() throws {
        let items = (0...10_000).map { ZipMaker.Item("f\($0)") }
        XCTAssertThrowsError(try FirmwareZip(data: ZipMaker.zip(items))) {
            XCTAssertEqual($0 as? FirmwareZipError, .tooLarge)
        }
        XCTAssertEqual(try FirmwareZip(data: ZipMaker.zip(Array(items.dropLast()))).entries.count, 10_000)
    }

    /// Refused from the directory alone: nothing is inflated first.
    func testAnUnpackedTotalOverTheCapIsRefused() {
        let items = (0..<3).map { number -> ZipMaker.Item in
            var item = ZipMaker.Item("f\(number)", "x", deflated: true)
            item.size = 200 * 1024 * 1024
            return item
        }
        XCTAssertThrowsError(try FirmwareZip(data: ZipMaker.zip(items))) {
            XCTAssertEqual($0 as? FirmwareZipError, .tooLarge)
        }
    }

    func testAZipOverTheCapIsRefused() {
        let zip = ZipMaker.zip([.init("a", "x")])
        XCTAssertThrowsError(try FirmwareZip.entries(tail: zip, archiveSize: 150 * 1024 * 1024 + 1)) {
            XCTAssertEqual($0 as? FirmwareZipError, .tooLarge)
        }
    }

    func testTheTailAloneGivesTheSameEntries() throws {
        let data = ZipMaker.zip([.init("a", text), .init("b", text, deflated: true)])
        let all = try FirmwareZip(data: data).entries
        // Two 47-byte records and the 22-byte end record.
        let tail = data.suffix(47 * 2 + 22)
        XCTAssertEqual(try FirmwareZip.entries(tail: tail, archiveSize: data.count), all)
        XCTAssertThrowsError(try FirmwareZip.entries(tail: data.suffix(40), archiveSize: data.count)) {
            XCTAssertEqual($0 as? FirmwareZipError, .directoryStartsAt(data.count - tail.count))
        }
    }

    /// A tail too short to reach the end record, behind a long comment.
    func testATailShorterThanTheCommentAsksForMore() {
        let data = ZipMaker.zip([.init("a", "x")], comment: String(repeating: "c", count: 1000))
        XCTAssertThrowsError(try FirmwareZip.entries(tail: data.suffix(100), archiveSize: data.count)) {
            XCTAssertEqual($0 as? FirmwareZipError, .directoryStartsAt(0))
        }
    }
}
