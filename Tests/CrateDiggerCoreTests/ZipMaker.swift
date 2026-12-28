import Foundation
@testable import CrateDiggerCore

/// Zips built in memory, stored or deflated, and broken ones on request.
enum ZipMaker {
    struct Item {
        var path: String
        var data = Data()
        var deflated = false
        var flags: UInt16 = 0
        /// What the headers say instead of the truth.
        var method: UInt16?
        var crc: UInt32?
        var size: Int?
        var compressedSize: Int?
        var headerOffset: Int?
        var unixMode: UInt16?
        var diskStart: UInt16 = 0
        /// Sizes and CRC follow the data; the local header holds zeros.
        var dataDescriptor = false

        init(_ path: String, _ data: Data = Data(), deflated: Bool = false) {
            self.path = path
            self.data = data
            self.deflated = deflated
        }

        init(_ path: String, _ text: String, deflated: Bool = false) {
            self.init(path, Data(text.utf8), deflated: deflated)
        }
    }

    static func zip(_ items: [Item], comment: String = "") -> Data {
        var body = Data()
        var directory = Data()
        for item in items {
            let name = Data(item.path.utf8)
            let packed = item.deflated ? deflate(item.data) : item.data
            let method = item.method ?? (item.deflated ? 8 : 0)
            let flags = item.flags | (item.dataDescriptor ? 8 : 0)
            let crc = item.crc ?? FirmwareZip.crc32(item.data)
            let compressed = UInt32(item.compressedSize ?? packed.count)
            let size = UInt32(item.size ?? item.data.count)
            let offset = UInt32(item.headerOffset ?? body.count)

            body.append32(0x04034b50)
            body.append16(20)
            body.append16(flags)
            body.append16(method)
            body.append32(0) // time and date
            body.append32(item.dataDescriptor ? 0 : crc)
            body.append32(item.dataDescriptor ? 0 : compressed)
            body.append32(item.dataDescriptor ? 0 : size)
            body.append16(UInt16(name.count))
            body.append16(0)
            body.append(name)
            body.append(packed)
            if item.dataDescriptor {
                body.append32(0x08074b50)
                body.append32(crc)
                body.append32(compressed)
                body.append32(size)
            }

            directory.append32(0x02014b50)
            directory.append16(0x031E) // made on Unix
            directory.append16(20)
            directory.append16(flags)
            directory.append16(method)
            directory.append32(0)
            directory.append32(crc)
            directory.append32(compressed)
            directory.append32(size)
            directory.append16(UInt16(name.count))
            directory.append16(0) // extra
            directory.append16(0) // comment
            directory.append16(item.diskStart)
            directory.append16(0) // internal attributes
            directory.append32(UInt32(item.unixMode ?? 0o100644) << 16)
            directory.append32(offset)
            directory.append(name)
        }
        var zip = body + directory
        zip.append32(0x06054b50)
        zip.append32(0) // disk numbers
        zip.append16(UInt16(truncatingIfNeeded: items.count))
        zip.append16(UInt16(truncatingIfNeeded: items.count))
        zip.append32(UInt32(directory.count))
        zip.append32(UInt32(body.count))
        zip.append16(UInt16(comment.utf8.count))
        zip.append(Data(comment.utf8))
        return zip
    }

    /// Raw deflate, which is what a zip holds.
    static func deflate(_ data: Data) -> Data {
        // swiftlint:disable:next force_try
        data.isEmpty ? Data([3, 0]) : try! (data as NSData).compressed(using: .zlib) as Data
    }
}

extension Data {
    mutating func append16(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func append32(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
