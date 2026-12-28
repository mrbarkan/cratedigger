import Foundation

/// The picture inside a FLAC file, whatever it is marked as. macOS hands out
/// only one marked as the front cover, and many programs write another mark.
enum FLACPicture {
    private static let pictureBlock: UInt8 = 6

    /// Far more than any real file has before its music.
    private static let blockLimit = 128

    /// The first picture that is no file icon, else the icon. nil when `url`
    /// is no FLAC, has no picture, or ends before it does. Only the blocks
    /// before the music are read.
    static func data(in url: URL) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func read(_ count: Int) -> Data? {
            guard let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return data
        }
        guard read(4) == Data("fLaC".utf8) else { return nil }
        var icon: Data?
        // Each block: a flag for the last one, its kind, and its size in 24 bits.
        for _ in 0..<blockLimit {
            guard let header = read(4) else { break }
            let size = Int(number(header) & 0xFF_FFFF)
            guard let offset = try? file.offset() else { break }
            if header[0] & 0x7F == pictureBlock, let block = read(size) {
                // Kinds 1 and 2 are file icons.
                if (1...2).contains(number(block.prefix(4))) {
                    icon = icon ?? picture(in: block)
                } else {
                    return picture(in: block)
                }
            }
            guard header[0] & 0x80 == 0, (try? file.seek(toOffset: offset + UInt64(size))) != nil else { break }
        }
        return icon
    }

    /// What the picture is of, its type and its caption (each with its length
    /// first), four numbers about its pixels, then the picture (likewise).
    private static func picture(in block: Data) -> Data? {
        var rest = block.dropFirst(4)
        func text() -> Data? {
            guard rest.count >= 4 else { return nil }
            let count = Int(number(rest.prefix(4)))
            rest = rest.dropFirst(4)
            guard rest.count >= count else { return nil }
            defer { rest = rest.dropFirst(count) }
            return Data(rest.prefix(count))
        }
        guard text() != nil, text() != nil else { return nil }
        rest = rest.dropFirst(16)
        return text().flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func number(_ bytes: Data) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }
}
