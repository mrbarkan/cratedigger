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
        /// A layout this does not take on, for ffmpeg to rewrite.
        case unsupported
        /// The same, but the file holds what ffmpeg would drop.
        case wouldLoseData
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
        do {
            switch container(of: source) {
            case .mpeg: parts = try mpegParts(file, metadata, picture)
            case .aiff: parts = try aiffParts(file, metadata, picture)
            case .mp4: parts = try mp4Parts(file, metadata, picture)
            case nil: throw Failure.unsupported
            }
        } catch Failure.unsupported {
            throw try holdsWhatFFmpegDrops(source) ? Failure.wouldLoseData : Failure.unsupported
        }
        try write(parts, of: file, to: destination)
    }

    /// Looks through a file whose layout could not be followed, for what is
    /// certain wherever it lies: an ID3 tag with another app's frames, one of
    /// iTunes' free-form items, or video, which the cover edits leave out.
    private static func holdsWhatFFmpegDrops(_ url: URL) throws -> Bool {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        func any(_ mark: String, _ test: (Int) -> Bool) -> Bool {
            var from = data.startIndex
            while let found = data.range(of: Data(mark.utf8), in: from..<data.endIndex) {
                if test(found.lowerBound) { return true }
                from = found.upperBound
            }
            return false
        }
        func has(_ type: String, at start: Int) -> Bool { data.dropFirst(start).starts(with: Array(type.utf8)) }
        return any("ID3") { start in
            let header = [UInt8](data.dropFirst(start).prefix(ID3Tag.headerSize))
            guard let size = ID3Tag.totalSize(header: header), (2...4).contains(header[3]) else { return false }
            return ID3Tag.holdsOtherAppsData(Data(data.dropFirst(start).prefix(size)))
        } || any("----") { has("mean", at: $0 + 8) } || any("hdlr") { has("vide", at: $0 + 12) }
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
            // 2.2 has names for these two only.
            guard let format = CoverImageFormat(image), tag.version > 2 || [.jpeg, .png].contains(format) else {
                throw Failure.unusableCover
            }
            tag.setFrontCover(image, format: format)
        }
    }

    private static func serialized(_ tag: ID3Tag) throws -> [UInt8] {
        guard !tag.frames.isEmpty else { return [] }
        // Only a picture is ever that large.
        guard let bytes = tag.serialized() else { throw Failure.unusableCover }
        return bytes
    }

    /// MP3 and raw AAC: an ID3 tag, the audio, and maybe an old 128-byte tag. An
    /// APE tag counts as audio: it is copied.
    private static func mpegParts(_ file: SourceFile, _ metadata: ConversionMetadata, _ picture: Picture) throws -> [Part] {
        var tag = ID3Tag()
        var audioStart = 0
        let header = try file.read(0..<ID3Tag.headerSize)
        if header.starts(with: Array("ID3".utf8)) {
            guard let size = ID3Tag.totalSize(header: header), size < file.size,
                  let read = ID3Tag(try file.read(0..<size)) else { throw Failure.unsupported }
            tag = read
            audioStart = size
        }

        // Without a tag, a file that does not open with audio is another kind
        // under this name. After one, taggers leave zeros and junk behind.
        let next = try file.read(audioStart..<audioStart + (audioStart == 0 ? 4096 : 1 << 16))
        let candidates = audioStart == 0 ? next.drop { $0 == 0 }.prefix(2) : next[...]
        let isAudio = zip(candidates, candidates.dropFirst()).contains { $0 == 0xFF && $1 & 0xE0 == 0xE0 }
        let hasSecondTag = next.drop { $0 == 0 }.starts(with: Array("ID3".utf8))
        guard isAudio, !hasSecondTag else { throw Failure.unsupported }

        var audioEnd = file.size
        var old = ID3v1Tag(try file.read(max(audioStart, file.size - ID3v1Tag.size)..<file.size))
        if let old {
            audioEnd -= ID3v1Tag.size
            tag.adopt(old)
        }
        old?.apply(metadata)
        try edit(&tag, metadata, picture)
        return [.bytes(try serialized(tag)), .copy(audioStart..<audioEnd), .bytes(old?.bytes ?? [])]
    }

    /// AIFF: chunks in a FORM, one of them an ID3 tag.
    private static func aiffParts(_ file: SourceFile, _ metadata: ConversionMetadata, _ picture: Picture) throws -> [Part] {
        let header = try file.read(0..<12)
        guard header.count == 12, header.starts(with: Array("FORM".utf8)),
              ["AIFF", "AIFC"].contains(String(decoding: header[8..<12], as: UTF8.self)) else {
            throw Failure.unsupported
        }
        // The stated size is often a little off, so the chunks decide.
        let end = min(8 + ByteOrder.integer(header[4..<8]), file.size)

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
        var seen: Set<String> = []
        var at = 12
        while at < end, file.size - at >= 8 {
            let chunk = try file.read(at..<at + 8)
            let id = String(decoding: chunk[0..<4], as: UTF8.self)
            let length = ByteOrder.integer(chunk[4..<8])
            let next = at + 8 + length
            guard chunk[0..<4].allSatisfy({ (0x20...0x7E).contains($0) }), next <= file.size else { throw Failure.unsupported }
            seen.insert(id)
            switch id {
            case "ID3 ":
                guard tagIndex == nil, let read = ID3Tag(try file.read(at + 8..<next)) else { throw Failure.unsupported }
                tag = read
                tagIndex = parts.count
            // AIFF's own title and comment, read after the ID3 ones.
            case "NAME" where metadata.title != nil: break
            case "ANNO" where metadata.comment != nil: break
            default: add(.copy(at..<next), length: 8 + length)
            }
            at = next + length % 2
        }
        guard seen.isSuperset(of: ["COMM", "SSND"]) else { throw Failure.unsupported }

        try edit(&tag, metadata, picture)
        var bytes = try serialized(tag)
        if !bytes.isEmpty {
            if bytes.count % 2 == 1 { bytes.append(0) }
            bytes = Array("ID3 ".utf8) + ByteOrder.big(bytes.count, bytes: 4) + bytes
            parts.insert(.bytes(bytes), at: tagIndex ?? parts.endIndex)
            size += bytes.count
        }
        guard size <= Int(UInt32.max) else { throw Failure.unsupported }
        parts.insert(.bytes(Array(header[0..<4]) + ByteOrder.big(size, bytes: 4) + Array(header[8..<12])), at: 0)
        if at < file.size { parts.append(.copy(at..<file.size)) }
        return parts
    }

    // MARK: - MP4

    private static func mp4Parts(_ file: SourceFile, _ metadata: ConversionMetadata, _ picture: Picture) throws -> [Part] {
        var moovRange: Range<Int>?
        var hasAudio = false
        var at = 0
        while file.size - at >= 8 {
            let header = MP4Tags.Box.header(try file.read(at..<at + 16)[...])
            if header?.type == "mdat" { hasAudio = true }
            let size = header.map { $0.size ?? file.size - at }
            // Compared before adding: a broken size can be near Int.max.
            guard let header, let size, size <= file.size - at else {
                // Bytes after the last box, or a file cut short: copied as they are.
                if moovRange != nil, hasAudio { break }
                throw Failure.unsupported
            }
            guard header.type != "moof" else { throw Failure.unsupported }
            if header.type == "moov" {
                guard moovRange == nil, header.headerSize == 8, header.size != nil else { throw Failure.unsupported }
                moovRange = at..<at + size
            }
            at += size
        }
        guard let moovRange else { throw Failure.unsupported }
        let moov = MP4Tags.Box(type: "moov", bytes: try file.read(moovRange), headerSize: 8)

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
                                             by: edited.bytes.count - moovRange.count) else { throw Failure.unsupported }
        return [.copy(0..<moovRange.lowerBound), .bytes(shifted.bytes), .copy(moovRange.upperBound..<file.size)]
    }
}
