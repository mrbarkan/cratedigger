import Foundation

/// An ID3v2 tag taken apart into frames, so some can be changed and every other
/// one written back byte for byte: cue points, ratings, track ids, whatever
/// another app put there.
///
/// Reading is strict. A tag that does not add up is refused (nil) rather than
/// half understood, because what was not understood would be lost on writing.
struct ID3Tag {
    struct Frame {
        /// Four characters, three in version 2.2.
        var id: String
        /// The two flag bytes, as stored. Unused in 2.2.
        var flags: [UInt8] = [0, 0]
        /// As stored: still unsynchronised or grouped if `flags` says so.
        var body: [UInt8]
    }

    /// The major version (2, 3 or 4), which a rewrite keeps.
    let version: UInt8
    var frames: [Frame]

    /// For a file with no tag. 2.3 is what every player reads.
    init() {
        version = 3
        frames = []
    }

    static let headerSize = 10

    /// The whole tag's length in bytes, footer included, from its first ten.
    static func totalSize(header: [UInt8]) -> Int? {
        guard header.count >= headerSize, header.starts(with: Array("ID3".utf8)),
              let size = synchsafe(header[6..<10]) else { return nil }
        let hasFooter = header[3] == 4 && header[5] & 0x10 != 0
        return headerSize + size + (hasFooter ? headerSize : 0)
    }

    /// - Parameter bytes: the whole tag, `totalSize` long.
    init?(_ bytes: [UInt8]) {
        guard bytes.count >= Self.headerSize, let size = Self.synchsafe(bytes[6..<10]),
              bytes.count >= Self.headerSize + size else { return nil }
        version = bytes[3]
        let flags = bytes[5]
        let isUnsynchronised = flags & 0x80 != 0
        guard (2...4).contains(version), flags & 0x0F == 0,
              !(version == 2 && flags & 0x40 != 0) else { return nil }

        var body = Array(bytes[Self.headerSize..<Self.headerSize + size])
        // 2.4 does this frame by frame, so there the frames stay as stored.
        if isUnsynchronised, version < 4 { body = Self.resynchronised(body) }
        if version > 2, flags & 0x40 != 0 {
            guard body.count >= 4,
                  let length = version == 4 ? Self.synchsafe(body[0..<4]) : Self.integer(body[0..<4]) + 4,
                  (4...body.count).contains(length) else { return nil }
            body.removeFirst(length)
        }

        // Old iTunes wrote 2.4 sizes as plain integers.
        guard let read = Self.frames(in: body, version: version, synchsafeSizes: version == 4)
                ?? (version == 4 ? Self.frames(in: body, version: version, synchsafeSizes: false) : nil)
        else { return nil }
        frames = read
        if isUnsynchronised, version == 4 {
            for index in frames.indices { frames[index].flags[1] |= 0x02 }
        }
    }

    private static func frames(in body: [UInt8], version: UInt8, synchsafeSizes: Bool) -> [Frame]? {
        let idLength = version == 2 ? 3 : 4
        let frameHeader = version == 2 ? 6 : 10
        var frames: [Frame] = []
        var at = 0
        while at < body.count {
            // Padding runs to the end. Anything else after a zero means the
            // sizes were misread.
            if body[at] == 0 { return body[at...].allSatisfy { $0 == 0 } ? frames : nil }
            guard at + frameHeader <= body.count else { return nil }
            let id = body[at..<at + idLength]
            // iTunes once padded 2.2's three-letter names to four ("TCP ").
            let isPadded = idLength == 4 && [0, 0x20].contains(body[at + 3])
            guard (isPadded ? id.dropLast() : id)
                .allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }) else { return nil }
            let sizeBytes = body[at + idLength..<at + 2 * idLength]
            guard let size = synchsafeSizes ? synchsafe(sizeBytes) : integer(sizeBytes),
                  at + frameHeader + size <= body.count else { return nil }
            let flags = version == 2 ? [0, 0] : Array(body[at + 8..<at + 10])
            at += frameHeader
            if size > 0 {
                frames.append(Frame(id: String(decoding: id, as: UTF8.self), flags: flags,
                                    body: Array(body[at..<at + size])))
            }
            at += size
        }
        return frames
    }

    /// The tag as bytes, or nil when it is larger than ID3 can say.
    func serialized() -> [UInt8]? {
        var body: [UInt8] = []
        for frame in frames {
            body += Array(frame.id.utf8)
            switch version {
            case 2:
                guard frame.body.count < 1 << 24 else { return nil }
                body += ByteOrder.big(frame.body.count, bytes: 3)
            case 3:
                body += ByteOrder.big(frame.body.count, bytes: 4) + frame.flags
            default:
                guard frame.body.count < 1 << 28 else { return nil }
                body += Self.synchsafeBytes(frame.body.count) + frame.flags
            }
            body += frame.body
        }
        // A little room lets other taggers save without moving the audio.
        body += [UInt8](repeating: 0, count: 1024)
        guard body.count < 1 << 28 else { return nil }
        return Array("ID3".utf8) + [version, 0, 0] + Self.synchsafeBytes(body.count) + body
    }

    // MARK: - Editing

    /// Applies the fields `metadata` names (nil leaves a field alone, "" removes
    /// it), each with the copies of it that would answer for the old value.
    mutating func apply(_ metadata: ConversionMetadata) {
        set("TIT2", metadata.title, copies: ["title"])
        set("TPE1", metadata.artist, copies: ["artist"])
        set("TPE2", metadata.albumArtist, copies: ["albumartist"])
        set("TALB", metadata.album, copies: ["album"])
        set("TCON", metadata.genre, copies: ["genre"])
        set("TCMP", metadata.compilation.map { $0 ? "1" : "0" }, copies: ["compilation", "tcmp", "cpil"])
        set("TRCK", TagPair.text(metadata.trackNumber, metadata.trackTotal), copies: TagPair.trackKeys)
        set("TPOS", TagPair.text(metadata.discNumber, metadata.discTotal), copies: TagPair.discKeys)
        if let year = metadata.year { setYear(String(year)) }
        if let comment = metadata.comment { setComment(comment) }
    }

    private mutating func set(_ id: String, _ value: String?, copies: Set<String>) {
        guard let value else { return }
        removeFreeText(named: copies)
        let padded = Self.names22[id].map { [$0 + " ", $0 + "\0"] } ?? []
        let id = name(id)
        let current = frames.filter { $0.id == id || padded.contains($0.id) }
        // A frame can hold a list, of which a scan reads the first: written
        // back unchanged, it must not cost the others.
        if current.count == 1, current[0].id == id,
           text(of: current[0])?.split(separator: "\0").first.map(String.init) == value { return }
        replace(where: { $0.id == id || padded.contains($0.id) }, with: textFrame(id, value))
    }

    /// A date that already starts with the year keeps its month and day. Every
    /// other one goes, since any of them can be read as the year. The original
    /// release year is another field.
    private mutating func setYear(_ year: String) {
        let main = name(version == 4 ? "TDRC" : "TYER")
        let dates = Set(["TYER", "TDRC", "TDRL"].map(name))
        let wrong = Set(frames.filter { dates.contains($0.id) && !(text(of: $0) ?? "").hasPrefix(year) }.map(\.id))
        let hasYear = frames.contains { $0.id == main } && !wrong.contains(main)
        if !hasYear || !wrong.isEmpty {
            // Days and times kept apart from the year they belong to.
            let parts = Set(["TDAT", "TIME", "TRDA"].map(name))
            frames.removeAll { parts.contains($0.id) || (wrong.contains($0.id) && $0.id != main) }
        }
        if !hasYear { replace(where: { $0.id == main }, with: textFrame(main, year)) }
        removeFreeText(named: ["date", "year"])
    }

    /// Only the comment with no name of its own: iTunes keeps its volume
    /// levels in named ones.
    private mutating func setComment(_ comment: String) {
        let id = name("COMM")
        let before = self
        func isPlain(_ frame: Frame) -> Bool {
            guard frame.id == id, let payload = before.payload(of: frame), payload.count >= 4 else { return false }
            return before.described(payload, from: 4)?.name.isEmpty ?? true
        }
        let language = frames.first(where: isPlain).flatMap { payload(of: $0) }.map { Array($0[1..<4]) }
        let clean = MetadataNormalization.sanitizedTagValue(comment)
        let encoded = encode(clean)
        let new = clean.isEmpty ? nil : Frame(
            id: id, body: [encoded.encoding] + (language ?? Array("eng".utf8)) + terminator(encoded.encoding) + encoded.bytes)
        replace(where: isPlain, with: new)
        removeFreeText(named: ["comment", "description"])
    }

    /// `image` becomes the front cover. Pictures of anything else (the back,
    /// the booklet) stay behind it.
    mutating func setFrontCover(_ image: [UInt8], format: CoverImageFormat) {
        let id = name("APIC")
        let kind = version == 2 ? Array(format.id3v22Name.utf8) : Array(format.mimeType.utf8) + [0]
        let cover = Frame(id: id, body: [0] + kind + [3, 0] + image)
        let at = frames.firstIndex { $0.id == id } ?? frames.endIndex
        frames.insert(cover, at: at)
        for index in frames.indices.reversed() where index != at && frames[index].id == id {
            // 0 is "other", which is what covers with no type are filed as.
            if let type = pictureType(of: frames[index]), type == 3 || type == 0 { frames.remove(at: index) }
        }
    }

    mutating func removePictures() {
        let id = name("APIC")
        frames.removeAll { $0.id == id }
    }

    /// Takes in what only the old tag says, when this one names nothing: the old
    /// one is what the file shows until a newer one does.
    mutating func adopt(_ old: ID3v1Tag) {
        guard !frames.contains(where: { ["TIT2", "TPE1", "TALB"].map(name).contains($0.id) }) else { return }
        func has(_ ids: String...) -> Bool { frames.contains { ids.map(name).contains($0.id) } }
        func add(_ id: String, _ value: String?) {
            if !has(id), let frame = value.flatMap({ textFrame(name(id), $0) }) { frames.append(frame) }
        }
        add("TIT2", old.title)
        add("TPE1", old.artist)
        add("TALB", old.album)
        add("TRCK", old.track.map(String.init))
        add("TCON", old.genre.map { "(\($0))" })
        if !old.year.isEmpty, !has("TYER", "TDRC", "TDRL") { setYear(old.year) }
        if !old.comment.isEmpty, !has("COMM") { setComment(old.comment) }
    }

    /// Whether the bytes of a tag hold what a rewrite by ffmpeg would drop.
    static func holdsOtherAppsData(_ bytes: Data) -> Bool {
        let names = bytes.dropFirst(3).first == 2
            ? ["GEO", "POP", "UFI", "RVA", "CNT", "SLT", "MCI", "WXX"]
            : ["GEOB", "POPM", "UFID", "PRIV", "RVA2", "RVAD", "PCNT", "SYLT", "MCDI", "WXXX",
               "WOAR", "WOAF", "WOAS", "WORS", "WPAY", "WPUB", "WCOM", "WCOP"]
        return names.contains { bytes.range(of: Data($0.utf8)) != nil }
    }

    // MARK: - Frames

    private static let names22 = [
        "TIT2": "TT2", "TPE1": "TP1", "TPE2": "TP2", "TALB": "TAL", "TCON": "TCO", "TCMP": "TCP", "TRCK": "TRK",
        "TPOS": "TPA", "TYER": "TYE", "TDAT": "TDA", "TIME": "TIM", "TRDA": "TRD", "COMM": "COM", "TXXX": "TXX",
        "APIC": "PIC"
    ]

    private func name(_ id: String) -> String {
        version == 2 ? Self.names22[id] ?? id : id
    }

    /// Puts `frame` where the first match was, or at the end, and removes the
    /// other matches. Nil removes them all.
    private mutating func replace(where matches: (Frame) -> Bool, with frame: Frame?) {
        let at = frames.firstIndex(where: matches)
        frames.removeAll(where: matches)
        if let frame { frames.insert(frame, at: at ?? frames.endIndex) }
    }

    private mutating func removeFreeText(named keys: Set<String>) {
        let id = name("TXXX")
        frames = frames.filter { frame in
            guard frame.id == id, let payload = payload(of: frame),
                  let name = described(payload, from: 1)?.name else { return true }
            return !keys.contains(MetadataNormalization.normalizedKey(name))
        }
    }

    private func textFrame(_ id: String, _ value: String) -> Frame? {
        let clean = MetadataNormalization.sanitizedTagValue(value)
        guard !clean.isEmpty else { return nil }
        let encoded = encode(clean)
        return Frame(id: id, body: [encoded.encoding] + encoded.bytes)
    }

    /// ASCII as it is; anything else as UTF-8 in 2.4, which older versions do
    /// not have, and UTF-16 in those.
    private func encode(_ text: String) -> (encoding: UInt8, bytes: [UInt8]) {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return (0, Array(text.utf8)) }
        if version == 4 { return (3, Array(text.utf8)) }
        return (1, [0xFF, 0xFE] + text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
    }

    /// An empty string and its end, in `encoding`.
    private func terminator(_ encoding: UInt8) -> [UInt8] {
        encoding == 1 ? [0xFF, 0xFE, 0, 0] : [0]
    }

    private static func decode(_ bytes: ArraySlice<UInt8>, encoding: UInt8) -> String? {
        let encodings: [UInt8: String.Encoding] = [0: .isoLatin1, 1: .utf16, 2: .utf16BigEndian, 3: .utf8]
        return encodings[encoding].flatMap { String(bytes: bytes, encoding: $0) }
    }

    private func text(of frame: Frame) -> String? {
        guard let payload = payload(of: frame), let encoding = payload.first else { return nil }
        return Self.decode(payload.dropFirst(), encoding: encoding)
    }

    /// Splits "name, zero, value", which starts at `start` of a payload whose
    /// first byte is the encoding.
    private func described(_ payload: [UInt8], from start: Int) -> (name: String, value: ArraySlice<UInt8>)? {
        guard let encoding = payload.first, payload.count >= start else { return nil }
        let width = encoding == 1 || encoding == 2 ? 2 : 1
        var at = start
        while at + width <= payload.count {
            if payload[at..<at + width].allSatisfy({ $0 == 0 }) {
                return Self.decode(payload[start..<at], encoding: encoding).map { ($0, payload[(at + width)...]) }
            }
            at += width
        }
        return nil
    }

    private func pictureType(of frame: Frame) -> UInt8? {
        guard let payload = payload(of: frame) else { return nil }
        if version == 2 { return payload.count > 4 ? payload[4] : nil }
        guard let end = payload.dropFirst().firstIndex(of: 0), end + 1 < payload.count else { return nil }
        return payload[end + 1]
    }

    /// A frame's content with its storage undone, nil when it is compressed or
    /// encrypted. Such a frame is kept, never looked into.
    private func payload(of frame: Frame) -> [UInt8]? {
        let flags = frame.flags[1]
        switch version {
        case 3:
            guard flags & 0xC0 == 0 else { return nil }
            return Array(frame.body.dropFirst(flags & 0x20 != 0 ? 1 : 0))
        case 4:
            guard flags & 0x0C == 0 else { return nil }
            let extra = (flags & 0x40 != 0 ? 1 : 0) + (flags & 0x01 != 0 ? 4 : 0)
            let body = Array(frame.body.dropFirst(extra))
            return flags & 0x02 != 0 ? Self.resynchronised(body) : body
        default:
            return frame.body
        }
    }

    // MARK: - Numbers

    /// Undoes unsynchronisation: a zero put after every FF.
    private static func resynchronised(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var afterFF = false
        for byte in bytes {
            if afterFF, byte == 0 {
                afterFF = false
                continue
            }
            out.append(byte)
            afterFF = byte == 0xFF
        }
        return out
    }

    /// Seven bits to a byte; nil when an eighth is set.
    private static func synchsafe(_ bytes: ArraySlice<UInt8>) -> Int? {
        guard bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        return bytes.reduce(0) { $0 << 7 | Int($1) }
    }

    private static func synchsafeBytes(_ value: Int) -> [UInt8] {
        [21, 14, 7, 0].map { UInt8(value >> $0 & 0x7F) }
    }

    private static func integer(_ bytes: ArraySlice<UInt8>) -> Int { ByteOrder.integer(bytes) }
}

/// "3/9": a number and its total are one tag.
enum TagPair {
    static let trackKeys: Set<String> = ["tracknumber", "track", "trck", "tracktotal", "totaltracks"]
    static let discKeys: Set<String> = ["discnumber", "disc", "disk", "tpos", "disctotal", "totaldiscs"]

    static func text(_ number: Int?, _ total: Int?) -> String? {
        guard let number else { return nil }
        guard let total, total > 0 else { return String(number) }
        return "\(number)/\(total)"
    }
}

/// Big-endian integers, which every tag format here uses.
enum ByteOrder {
    static func integer(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { $0 << 8 | Int($1) }
    }

    static func big(_ value: Int, bytes: Int) -> [UInt8] {
        (0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * (bytes - 1 - $0))) }
    }
}

/// The picture formats a tag can name, told by their first bytes: a cover's
/// file extension is often wrong.
enum CoverImageFormat: String {
    case jpeg, png, gif, bmp, webp

    init?(_ bytes: [UInt8]) {
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { self = .jpeg
        } else if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { self = .png
        } else if bytes.starts(with: Array("GIF8".utf8)) { self = .gif
        } else if bytes.starts(with: Array("BM".utf8)) { self = .bmp
        } else if bytes.starts(with: Array("RIFF".utf8)), bytes.count > 12, bytes[8..<12] == ArraySlice("WEBP".utf8) { self = .webp
        } else { return nil }
    }

    var mimeType: String { "image/\(rawValue)" }
    var id3v22Name: String { self == .jpeg ? "JPG" : String(rawValue.uppercased().prefix(3)) }
    /// MP4's number for the format; it has none for GIF and WebP.
    var mp4Kind: Int? { [.jpeg: 13, .png: 14, .bmp: 27][self] }
}
