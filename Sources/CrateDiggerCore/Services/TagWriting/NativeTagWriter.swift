import Foundation

/// Writes a copy of an audio file with its tags changed and nothing else: the
/// audio, and every tag the edit does not name, are copied byte for byte.
///
/// ffmpeg cannot do this. It rebuilds the whole tag from the parts it knows,
/// which drops Serato's and Traktor's cue points, ratings and track ids from an
/// MP3, and ReplayGain and gapless data from an M4A.
enum NativeTagWriter {

    enum Picture {
        case keep
        case remove
        case front([UInt8])
    }

    enum Failure: Error {
        /// A layout this does not take on. `losesData` when the file holds what
        /// a rewrite by ffmpeg would drop, so that is no way out either.
        case unsupported(losesData: Bool)
        case unusableCover
    }

    private enum Container { case mpeg, aiff, mp4 }

    private static func container(of url: URL) -> Container? {
        switch url.pathExtension.lowercased() {
        case "mp3", "aac": return .mpeg
        case "aif", "aiff", "aifc": return .aiff
        case "m4a", "m4b", "m4v", "mp4": return .mp4
        default: return nil
        }
    }

    static func handles(_ url: URL) -> Bool { container(of: url) != nil }

    static func rewrite(_ source: URL, to destination: URL, metadata: ConversionMetadata, picture: Picture) throws {
        let file = try SourceFile(source)
        defer { file.close() }
        let parts: [Part]
        switch container(of: source) {
        case .mpeg: parts = try mpegParts(file, metadata, picture)
        case .aiff: parts = try aiffParts(file, metadata, picture)
        case .mp4: parts = try mp4Parts(file, metadata, picture)
        case nil: throw Failure.unsupported(losesData: false)
        }
        try write(parts, of: file, to: destination)
    }

    // MARK: - Copying

    /// A stretch of the new file: new bytes, or a range of the old one.
    private enum Part {
        case bytes([UInt8])
        case copy(Range<Int>)
    }

    private final class SourceFile {
        private let handle: FileHandle
        let size: Int

        init(_ url: URL) throws {
            handle = try FileHandle(forReadingFrom: url)
            size = Int(try handle.seekToEnd())
        }

        func close() { try? handle.close() }

        /// The bytes of `range` that exist.
        func read(_ range: Range<Int>) throws -> [UInt8] {
            let range = range.clamped(to: 0..<size)
            guard !range.isEmpty else { return [] }
            try handle.seek(toOffset: UInt64(range.lowerBound))
            let data = try handle.read(upToCount: range.count) ?? Data()
            // Short only when the file or its drive went away under us.
            guard data.count == range.count else { throw CocoaError(.fileReadUnknown) }
            return [UInt8](data)
        }
    }

    private static func write(_ parts: [Part], of file: SourceFile, to destination: URL) throws {
        try Data().write(to: destination)
        let out = try FileHandle(forWritingTo: destination)
        defer { try? out.close() }
        for part in parts {
            switch part {
            case .bytes(let bytes):
                try out.write(contentsOf: Data(bytes))
            case .copy(let range):
                for start in stride(from: range.lowerBound, to: range.upperBound, by: 1 << 20) {
                    try autoreleasepool {
                        let bytes = try file.read(start..<min(start + 1 << 20, range.upperBound))
                        try out.write(contentsOf: Data(bytes))
                    }
                }
            }
        }
        // On the disk before it replaces the original.
        try out.synchronize()
    }

    // MARK: - ID3

    private static func edit(_ tag: inout ID3Tag, _ metadata: ConversionMetadata, _ picture: Picture) throws {
        tag.apply(metadata)
        switch picture {
        case .keep: break
        case .remove: tag.removePictures()
        case .front(let image):
            guard let format = CoverImageFormat(image) else { throw Failure.unusableCover }
            tag.setFrontCover(image, format: format)
        }
    }

    private static func serialized(_ tag: ID3Tag) throws -> [UInt8] {
        guard !tag.frames.isEmpty else { return [] }
        guard let bytes = tag.serialized() else { throw Failure.unsupported(losesData: true) }
        return bytes
    }

    /// MP3 and raw AAC: an ID3 tag, the audio, and maybe an old 128-byte tag.
    private static func mpegParts(_ file: SourceFile, _ metadata: ConversionMetadata, _ picture: Picture) throws -> [Part] {
        var tag = ID3Tag()
        var audioStart = 0
        var tagBytes: [UInt8] = []
        let header = try file.read(0..<ID3Tag.headerSize)
        if header.starts(with: Array("ID3".utf8)) {
            let size = ID3Tag.totalSize(header: header) ?? file.size
            tagBytes = try file.read(0..<size)
            guard size < file.size, let read = ID3Tag(tagBytes) else {
                throw Failure.unsupported(losesData: ID3Tag.holdsOtherAppsData(tagBytes))
            }
            tag = read
            audioStart = size
        }

        let next = try file.read(audioStart..<audioStart + 4096)
        let audio = next.drop { $0 == 0 }
        guard audio.count >= 2, audio[audio.startIndex] == 0xFF, audio[audio.startIndex + 1] & 0xE0 == 0xE0 else {
            // A second tag, or not MPEG audio at all.
            let second = try ID3Tag.totalSize(header: next).map { try file.read(audioStart..<audioStart + $0) } ?? []
            throw Failure.unsupported(losesData: ID3Tag.holdsOtherAppsData(tagBytes) || ID3Tag.holdsOtherAppsData(second))
        }

        var audioEnd = file.size
        let last = try file.read(max(audioStart, file.size - 128)..<file.size)
        if last.count == 128, last.starts(with: Array("TAG".utf8)) {
            // It cannot hold the new values, and old players would show the old.
            audioEnd -= 128
        }
        if tag.frames.isEmpty {
            // A new ID3 tag would hide an APE one. ffmpeg carries its values over.
            guard try !file.read(max(audioStart, audioEnd - 32)..<audioEnd).starts(with: Array("APETAGEX".utf8)) else {
                throw Failure.unsupported(losesData: false)
            }
            if audioEnd < file.size { tag.adopt(id3v1: last) }
        }
        try edit(&tag, metadata, picture)
        return [.bytes(try serialized(tag)), .copy(audioStart..<audioEnd)]
    }

    /// AIFF: chunks in a FORM, one of them an ID3 tag.
    private static func aiffParts(_ file: SourceFile, _ metadata: ConversionMetadata, _ picture: Picture) throws -> [Part] {
        let header = try file.read(0..<12)
        guard header.count == 12, header.starts(with: Array("FORM".utf8)),
              ["AIFF", "AIFC"].contains(String(decoding: header[8..<12], as: UTF8.self)) else {
            throw Failure.unsupported(losesData: false)
        }
        let end = 8 + ByteOrder.integer(header[4..<8])
        guard end <= file.size else { throw Failure.unsupported(losesData: true) }

        var parts: [Part] = []
        var size = 4
        func add(_ part: Part, length: Int) {
            parts.append(part)
            size += length
            if length % 2 == 1 {
                parts.append(.bytes([0]))
                size += 1
            }
        }
        var tag = ID3Tag()
        var tagIndex: Int?
        var at = 12
        while at < end {
            let chunk = try file.read(at..<at + 8)
            guard chunk.count == 8 else { throw Failure.unsupported(losesData: true) }
            let id = String(decoding: chunk[0..<4], as: UTF8.self)
            let length = ByteOrder.integer(chunk[4..<8])
            let next = at + 8 + length
            guard next <= end else { throw Failure.unsupported(losesData: true) }
            switch id {
            case "ID3 ":
                let bytes = try file.read(at + 8..<next)
                guard tagIndex == nil, let read = ID3Tag(bytes) else {
                    throw Failure.unsupported(losesData: ID3Tag.holdsOtherAppsData(bytes))
                }
                tag = read
                tagIndex = parts.count
            // AIFF's own title and comment, read after the ID3 ones.
            case "NAME" where metadata.title != nil: break
            case "ANNO" where metadata.comment != nil: break
            default: add(.copy(at..<next), length: 8 + length)
            }
            at = next + length % 2
        }

        try edit(&tag, metadata, picture)
        var bytes = try serialized(tag)
        if !bytes.isEmpty {
            if bytes.count % 2 == 1 { bytes.append(0) }
            bytes = Array("ID3 ".utf8) + ByteOrder.big(bytes.count, bytes: 4) + bytes
            parts.insert(.bytes(bytes), at: tagIndex ?? parts.endIndex)
            size += bytes.count
        }
        guard size <= Int(UInt32.max) else { throw Failure.unsupported(losesData: true) }
        parts.insert(.bytes(Array(header[0..<4]) + ByteOrder.big(size, bytes: 4) + Array(header[8..<12])), at: 0)
        if end < file.size { parts.append(.copy(min(end + end % 2, file.size)..<file.size)) }
        return parts
    }

    // MARK: - MP4

    private static func mp4Parts(_ file: SourceFile, _ metadata: ConversionMetadata, _ picture: Picture) throws -> [Part] {
        var moovRange: Range<Int>?
        var isFragmented = false
        var at = 0
        while file.size - at >= 8 {
            guard let header = MP4Tags.Box.header(try file.read(at..<at + 16)[...]) else {
                throw Failure.unsupported(losesData: true)
            }
            let size = header.size ?? file.size - at
            // Compared before adding: a broken size can be near Int.max.
            guard size <= file.size - at else { throw Failure.unsupported(losesData: true) }
            let end = at + size
            if header.type == "moov" {
                guard moovRange == nil, header.headerSize == 8, header.size != nil else {
                    throw Failure.unsupported(losesData: true)
                }
                moovRange = at..<end
            }
            if header.type == "moof" { isFragmented = true }
            at = end
        }
        guard let moovRange else { throw Failure.unsupported(losesData: false) }

        let moov = MP4Tags.Box(type: "moov", bytes: try file.read(moovRange), headerSize: 8)
        let unsupported = Failure.unsupported(losesData: Data(moov.bytes).range(of: Data("----".utf8)) != nil)
        guard !isFragmented else { throw unsupported }

        var cover: (bytes: [UInt8], kind: Int)?
        if case .front(let image) = picture {
            guard let kind = CoverImageFormat(image)?.mp4Kind else { throw Failure.unusableCover }
            cover = (image, kind)
        }
        let edited = MP4Tags.editing(moov: moov) { tags in
            tags.apply(metadata)
            if case .remove = picture { tags.removePictures() }
            if let cover { tags.setCover(cover.bytes, kind: cover.kind) }
        }
        guard let edited, edited.bytes.count <= Int(UInt32.max),
              let shifted = MP4Tags.shifting(moov: edited, positionsFrom: moovRange.upperBound, notIn: moovRange,
                                             by: edited.bytes.count - moovRange.count) else { throw unsupported }
        return [.copy(0..<moovRange.lowerBound), .bytes(shifted.bytes), .copy(moovRange.upperBound..<file.size)]
    }
}
