import Foundation
import zlib

public enum FirmwareZipError: Error, Equatable, LocalizedError {
    case notAZip
    case damaged(String)
    case unsupported(String)
    case tooLarge
    /// The bytes given do not reach back far enough: read the archive again
    /// from this offset to its end.
    case directoryStartsAt(Int)

    public var errorDescription: String? {
        switch self {
        case .notAZip: return "This file is not a complete zip. Download it again."
        case .damaged(let what): return "The zip is damaged (\(what)). Download it again."
        case .unsupported(let what): return "CrateDigger cannot read this zip (\(what)). Choose another one."
        case .tooLarge: return "This zip is too large to be a firmware. Choose another one."
        case .directoryStartsAt: return "Only part of the zip was read. Try again."
        }
    }
}

/// A small zip reader for firmware packages: the central directory, stored and
/// deflated entries, and nothing else. It writes no files, so a package can be
/// checked whole before any of it goes anywhere. Encrypted, ZIP64 and
/// multi-part zips are refused.
public struct FirmwareZip: Sendable {
    public struct Entry: Hashable, Sendable {
        /// As the zip names it; a folder's name ends in "/".
        public let path: String
        public let isFolder: Bool
        public let crc32: UInt32
        public let size: Int
        public let compressedSize: Int
        /// A Unix symbolic link.
        let isLink: Bool
        let headerOffset: Int
    }

    static let maximumArchiveSize = 150 * 1024 * 1024
    static let maximumUnpackedSize = 500 * 1024 * 1024
    static let maximumEntries = 10_000

    private static let localHeaderSize = 30
    private static let recordSize = 46
    private static let endSize = 22
    /// The end record and the longest comment it can carry.
    private static let longestEnd = endSize + 0xFFFF

    public let entries: [Entry]
    private let data: Data

    public init(data: Data) throws {
        entries = try Self.entries(tail: data, archiveSize: data.count)
        self.data = data
        // No entry's bytes may be another's, or a small zip could unpack to anything.
        var end = 0
        for entry in entries.sorted(by: { $0.headerOffset < $1.headerOffset }) {
            guard entry.headerOffset >= end else { throw FirmwareZipError.damaged("entries overlap") }
            end = try dataStart(of: entry) + entry.compressedSize
        }
    }

    /// A zip on the Mac, mapped rather than read: a package is tens of
    /// megabytes, and only the entry being unpacked has to be in memory.
    public init(contentsOf file: URL) throws {
        try self.init(data: Self.data(contentsOf: file))
    }

    /// The bytes of a zip on the Mac. A disk that is not the Mac's own is read
    /// rather than mapped, so the size is looked at first.
    static func data(contentsOf file: URL) throws -> Data {
        let path = file.resolvingSymlinksInPath().path
        let size = try FileManager.default.attributesOfItem(atPath: path)[.size] as? Int ?? 0
        guard size <= maximumArchiveSize else { throw FirmwareZipError.tooLarge }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }

    /// The entry's bytes, with their size and CRC checked.
    public func contents(of entry: Entry) throws -> Data {
        let start = data.startIndex + (try dataStart(of: entry))
        let packed = data[start..<(start + entry.compressedSize)]
        let isDeflated = Self.number(data, at: entry.headerOffset + 8, bytes: 2) == 8
        let contents = isDeflated ? try Self.inflate(packed, size: entry.size) : Data(packed)
        guard contents.count == entry.size, Self.crc32(contents) == entry.crc32 else {
            throw FirmwareZipError.damaged("\(entry.path) is not what the zip says")
        }
        return contents
    }

    /// The directory alone, from the archive's last bytes.
    public static func entries(tail: Data, archiveSize: Int) throws -> [Entry] {
        guard archiveSize <= maximumArchiveSize else { throw FirmwareZipError.tooLarge }
        let tailStart = archiveSize - tail.count

        // The end record is the last one whose comment reaches the last byte.
        let lowest = max(0, tail.count - longestEnd)
        let found = stride(from: tail.count - endSize, through: lowest, by: -1).first { at in
            number(tail, at: at, bytes: 4) == 0x06054b50
                && at + endSize + number(tail, at: at + 20, bytes: 2) == tail.count
        }
        guard let end = found else {
            let needed = max(0, archiveSize - longestEnd)
            throw tailStart > needed ? FirmwareZipError.directoryStartsAt(needed) : .notAZip
        }

        let onThisDisk = number(tail, at: end + 8, bytes: 2)
        let count = number(tail, at: end + 10, bytes: 2)
        let length = number(tail, at: end + 12, bytes: 4)
        let start = number(tail, at: end + 16, bytes: 4)
        let hasZip64Locator = end >= 20 && number(tail, at: end - 20, bytes: 4) == 0x07064b50
        guard !hasZip64Locator, count != 0xFFFF, length != 0xFFFF_FFFF, start != 0xFFFF_FFFF else {
            throw FirmwareZipError.unsupported("ZIP64")
        }
        guard number(tail, at: end + 4, bytes: 4) == 0, onThisDisk == count else {
            throw FirmwareZipError.unsupported("in several parts")
        }
        guard count <= maximumEntries else { throw FirmwareZipError.tooLarge }
        guard start + length == tailStart + end else {
            throw FirmwareZipError.damaged("its list of files is not where it says")
        }
        guard start >= tailStart else { throw FirmwareZipError.directoryStartsAt(start) }

        var entries: [Entry] = []
        var at = start - tailStart
        var unpacked = 0
        let damagedList = FirmwareZipError.damaged("its list of files")
        for _ in 0..<count {
            guard at + recordSize <= end, number(tail, at: at, bytes: 4) == 0x02014b50 else { throw damagedList }
            let flags = number(tail, at: at + 8, bytes: 2)
            let method = number(tail, at: at + 10, bytes: 2)
            let compressedSize = number(tail, at: at + 20, bytes: 4)
            let size = number(tail, at: at + 24, bytes: 4)
            let nameLength = number(tail, at: at + 28, bytes: 2)
            let next = at + recordSize + nameLength
                + number(tail, at: at + 30, bytes: 2) + number(tail, at: at + 32, bytes: 2)
            let headerOffset = number(tail, at: at + 42, bytes: 4)
            guard next <= end else { throw damagedList }
            // Bits 0, 6 and 13 each mean encryption.
            guard flags & 0x2041 == 0 else { throw FirmwareZipError.unsupported("encrypted") }
            guard method == 0 || method == 8 else { throw FirmwareZipError.unsupported("compression \(method)") }
            guard compressedSize != 0xFFFF_FFFF, size != 0xFFFF_FFFF, headerOffset != 0xFFFF_FFFF else {
                throw FirmwareZipError.unsupported("ZIP64")
            }
            guard number(tail, at: at + 34, bytes: 2) == 0 else {
                throw FirmwareZipError.unsupported("in several parts")
            }
            guard headerOffset + localHeaderSize + compressedSize <= start else {
                throw FirmwareZipError.damaged("a file runs past its place")
            }
            unpacked += size
            guard unpacked <= maximumUnpackedSize else { throw FirmwareZipError.tooLarge }

            let nameStart = tail.startIndex + at + recordSize
            guard let path = String(bytes: tail[nameStart..<(nameStart + nameLength)], encoding: .utf8) else {
                throw FirmwareZipError.unsupported("a file name that is not UTF-8")
            }
            // The Unix file type, in the upper half of the external attributes.
            let mode = number(tail, at: at + 40, bytes: 2)
            entries.append(Entry(path: path, isFolder: path.hasSuffix("/"),
                                 crc32: UInt32(number(tail, at: at + 16, bytes: 4)), size: size,
                                 compressedSize: compressedSize, isLink: mode & 0o170000 == 0o120000,
                                 headerOffset: headerOffset))
            at = next
        }
        guard at == end else { throw damagedList }
        return entries
    }

    public static func crc32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { buffer in
            UInt32(zlib.crc32(0, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(buffer.count)))
        }
    }

    // MARK: - Private

    /// Where the entry's bytes begin, past its local header. The sizes come
    /// from the directory: an entry written with a data descriptor has none here.
    private func dataStart(of entry: Entry) throws -> Int {
        let header = entry.headerOffset
        guard header + Self.localHeaderSize <= data.count,
              Self.number(data, at: header, bytes: 4) == 0x04034b50
        else { throw FirmwareZipError.damaged("\(entry.path) is missing") }
        let start = header + Self.localHeaderSize
            + Self.number(data, at: header + 26, bytes: 2) + Self.number(data, at: header + 28, bytes: 2)
        guard start + entry.compressedSize <= data.count else {
            throw FirmwareZipError.damaged("\(entry.path) is cut off")
        }
        return start
    }

    /// A little-endian number. The caller has checked that it is in range.
    private static func number(_ data: Data, at offset: Int, bytes: Int) -> Int {
        let start = data.startIndex + offset
        return data[start..<(start + bytes)].reversed().reduce(0) { $0 << 8 | Int($1) }
    }

    /// Raw deflate. Grows as it goes and stops past `size`, so a zip that lies
    /// about a size cannot make this allocate it.
    private static func inflate(_ packed: Data, size: Int) throws -> Data {
        let damaged = FirmwareZipError.damaged("a file does not unpack")
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw damaged }
        defer { inflateEnd(&stream) }

        var output = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        var input = [UInt8](packed)
        try input.withUnsafeMutableBufferPointer { source in
            stream.next_in = source.baseAddress
            stream.avail_in = uInt(source.count)
            var status = Z_OK
            while status != Z_STREAM_END {
                let produced = chunk.withUnsafeMutableBufferPointer { target -> Int in
                    stream.next_out = target.baseAddress
                    stream.avail_out = uInt(target.count)
                    status = zlib.inflate(&stream, Z_NO_FLUSH)
                    return target.count - Int(stream.avail_out)
                }
                guard status == Z_OK || status == Z_STREAM_END else { throw damaged }
                output.append(contentsOf: chunk[0..<produced])
                guard output.count <= size else { throw damaged }
            }
        }
        return output
    }
}
