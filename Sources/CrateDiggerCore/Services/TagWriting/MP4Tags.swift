import Foundation

/// The iTunes tags of an MP4 file (.m4a, .m4b, .mp4): the items in
/// `moov/udta/meta/ilst`. Some are changed; every other one, and every other
/// box, is written back byte for byte.
struct MP4Tags {
    struct Box {
        let type: String
        /// The whole box, header included.
        let bytes: [UInt8]
        /// 8, or 16 with a 64-bit size.
        let headerSize: Int
        var body: ArraySlice<UInt8> { bytes[headerSize...] }

        init(type: String, bytes: [UInt8], headerSize: Int) {
            self.type = type
            self.bytes = bytes
            self.headerSize = headerSize
        }

        init(_ type: String, _ body: [UInt8]) {
            self.init(type: type,
                      bytes: ByteOrder.big(body.count + 8, bytes: 4) + type.unicodeScalars.map { UInt8($0.value) } + body,
                      headerSize: 8)
        }

        /// A box's type and sizes from its first bytes. `size` is nil when the
        /// box runs to the end of the file.
        static func header(_ bytes: ArraySlice<UInt8>) -> (type: String, size: Int?, headerSize: Int)? {
            guard bytes.count >= 8 else { return nil }
            let start = bytes.startIndex
            let type = String(String.UnicodeScalarView(bytes[start + 4..<start + 8].map { Unicode.Scalar($0) }))
            switch ByteOrder.integer(bytes[start..<start + 4]) {
            case 0:
                return (type, nil, 8)
            case 1:
                guard bytes.count >= 16, bytes[start + 8] < 0x80 else { return nil }
                let size = ByteOrder.integer(bytes[start + 8..<start + 16])
                return size >= 16 ? (type, size, 16) : nil
            case let size:
                return size >= 8 ? (type, size, 8) : nil
            }
        }

        /// The boxes in `body` and what is left after the last (`udta` may end
        /// in four zero bytes). Nil when they do not add up.
        static func split(_ body: ArraySlice<UInt8>) -> (boxes: [Box], tail: [UInt8])? {
            var boxes: [Box] = []
            var at = body.startIndex
            while body.endIndex - at >= 8 {
                guard let header = header(body[at...]), let size = header.size,
                      size <= body.endIndex - at else { return nil }
                boxes.append(Box(type: header.type, bytes: Array(body[at..<at + size]), headerSize: header.headerSize))
                at += size
            }
            let tail = Array(body[at...])
            return tail.allSatisfy { $0 == 0 } ? (boxes, tail) : nil
        }

        static func join(_ boxes: [Box], _ tail: [UInt8] = []) -> [UInt8] {
            boxes.flatMap(\.bytes) + tail
        }
    }

    private(set) var items: [Box]
    /// The types an edit set or removed.
    private var edited: Set<String> = []

    private init(items: [Box]) { self.items = items }

    // MARK: - Finding them

    /// `moov` with its tag items edited, everything else as it was. Nil when
    /// the layout is not one this can rebuild.
    static func editing(moov: Box, _ edit: (inout MP4Tags) -> Void) -> Box? {
        guard case (var moovBoxes, let moovTail)? = Box.split(moov.body),
              !moovBoxes.contains(where: { $0.type == "meta" }) else { return nil }
        var userBoxes: [(index: Int, boxes: [Box], tail: [UInt8])] = []
        for (index, box) in moovBoxes.enumerated() where box.type == "udta" {
            guard let (boxes, tail) = Box.split(box.body) else { return nil }
            userBoxes.append((index, boxes, tail))
        }
        // Two sets of tags would answer for each other.
        guard userBoxes.flatMap(\.boxes).filter({ $0.type == "meta" }).count <= 1 else { return nil }
        if userBoxes.isEmpty {
            userBoxes = [(moovBoxes.count, [], [])]
            moovBoxes.append(Box("udta", []))
        }
        let user = userBoxes.firstIndex { $0.boxes.contains { $0.type == "meta" } } ?? 0
        let metaIndex = userBoxes[user].boxes.firstIndex { $0.type == "meta" }

        // Four bytes of version and flags come first, which QuickTime leaves out.
        var metaStart: [UInt8] = [0, 0, 0, 0]
        var metaBoxes = [Box("hdlr", [UInt8](repeating: 0, count: 8) + Array("mdirappl".utf8) + [UInt8](repeating: 0, count: 9))]
        var metaTail: [UInt8] = []
        if let metaIndex {
            let body = userBoxes[user].boxes[metaIndex].body
            let isPlain = Box.header(body)?.type == "hdlr"
            metaStart = isPlain ? [] : Array(body.prefix(4))
            guard let split = Box.split(body.dropFirst(metaStart.count)),
                  split.boxes.filter({ $0.type == "ilst" }).count <= 1,
                  let handler = split.boxes.first(where: { $0.type == "hdlr" })?.body,
                  handler.dropFirst(8).starts(with: Array("mdir".utf8)) else { return nil }
            (metaBoxes, metaTail) = split
        }

        let ilstIndex = metaBoxes.firstIndex { $0.type == "ilst" }
        guard case (let items, let tail)? = ilstIndex.map({ Box.split(metaBoxes[$0].body) }) ?? .some(([], [])) else { return nil }
        var tags = MP4Tags(items: items)
        edit(&tags)

        func put(_ box: Box, at index: Int?, in boxes: inout [Box]) {
            if let index { boxes[index] = box } else { boxes.append(box) }
        }
        put(Box("ilst", Box.join(tags.items, tail)), at: ilstIndex, in: &metaBoxes)
        put(Box("meta", metaStart + Box.join(metaBoxes, metaTail)), at: metaIndex, in: &userBoxes[user].boxes)
        for (index, boxes, tail) in userBoxes {
            // QuickTime keeps a title and the like here, outside the tags.
            let kept = boxes.filter { !tags.edited.contains($0.type) }
            moovBoxes[index] = Box("udta", Box.join(kept, tail))
        }
        return Box("moov", Box.join(moovBoxes, moovTail))
    }

    /// `moov` with every audio position past `end` moved by `delta`. The
    /// positions count from the start of the file, so they shift when the box
    /// in front of the audio changes size. Nil when one cannot be moved.
    static func shifting(moov: Box, positionsFrom end: Int, notIn old: Range<Int>, by delta: Int) -> Box? {
        func shift(_ box: Box) -> Box? {
            switch box.type {
            case "moov", "trak", "mdia", "minf", "stbl":
                guard let (boxes, tail) = Box.split(box.body),
                      // Fragments, encryption and a compressed moov keep positions elsewhere.
                      !boxes.contains(where: { ["saio", "mvex", "cmov"].contains($0.type) }) else { return nil }
                var shifted: [Box] = []
                for child in boxes {
                    guard let child = shift(child) else { return nil }
                    shifted.append(child)
                }
                return Box(box.type, Box.join(shifted, tail))
            case "stco", "co64":
                let width = box.type == "stco" ? 4 : 8
                var body = Array(box.body)
                guard body.count >= 8 else { return nil }
                let count = ByteOrder.integer(body[4..<8])
                guard count <= (body.count - 8) / width else { return nil }
                for index in 0..<count {
                    let at = 8 + index * width
                    guard body[at] == 0 || width == 4 else { return nil }
                    let position = ByteOrder.integer(body[at..<at + width])
                    guard !old.contains(position) else { return nil }
                    guard position >= end else { continue }
                    let moved = position + delta
                    guard width == 8 || moved <= Int(UInt32.max) else { return nil }
                    body.replaceSubrange(at..<at + width, with: ByteOrder.big(moved, bytes: width))
                }
                return Box(box.type, body)
            default:
                return box
            }
        }
        return shift(moov)
    }

    // MARK: - Editing

    /// Same contract as `ID3Tag.apply`.
    mutating func apply(_ metadata: ConversionMetadata) {
        set("\u{A9}nam", metadata.title, copies: ["title"])
        set("\u{A9}ART", metadata.artist, copies: ["artist"])
        set("aART", metadata.albumArtist, copies: ["albumartist"])
        set("\u{A9}alb", metadata.album, copies: ["album"])
        if metadata.genre != nil { items.removeAll { $0.type == "gnre" } }
        set("\u{A9}gen", metadata.genre, copies: ["genre"])
        set("\u{A9}cmt", metadata.comment, copies: ["comment", "description"])
        if let year = metadata.year.map(String.init) {
            // A date of that year keeps its month and day.
            let current = items.first { $0.type == "\u{A9}day" }.flatMap(Self.text)
            set("\u{A9}day", current?.hasPrefix(year) == true ? current : year, copies: ["date", "year"])
        }
        if let number = metadata.trackNumber, number <= Int(UInt16.max) {
            set("trkn", kind: 0, Self.pair(number, metadata.trackTotal) + [0, 0], copies: TagPair.trackKeys)
        }
        if let number = metadata.discNumber, number <= Int(UInt16.max) {
            set("disk", kind: 0, Self.pair(number, metadata.discTotal), copies: TagPair.discKeys)
        }
        if let compilation = metadata.compilation {
            set("cpil", kind: 21, [compilation ? 1 : 0], copies: ["compilation", "tcmp", "cpil"])
        }
    }

    mutating func setCover(_ image: [UInt8], kind: Int) {
        set("covr", kind: kind, image, copies: [])
    }

    mutating func removePictures() {
        items.removeAll { $0.type == "covr" }
    }

    private mutating func set(_ type: String, _ value: String?, copies: Set<String>) {
        guard let value else { return }
        set(type, kind: 1, Array(MetadataNormalization.sanitizedTagValue(value).utf8), copies: copies)
    }

    /// An empty value removes the item.
    private mutating func set(_ type: String, kind: Int, _ value: [UInt8], copies: Set<String>) {
        edited.insert(type)
        let at = items.firstIndex { $0.type == type }
        items.removeAll { $0.type == type }
        if !value.isEmpty {
            let data = Box("data", ByteOrder.big(kind, bytes: 4) + [0, 0, 0, 0] + value)
            items.insert(Box(type, data.bytes), at: at ?? items.endIndex)
        }
        items.removeAll { item in
            Self.freeformName(item).map { copies.contains(MetadataNormalization.normalizedKey($0)) } ?? false
        }
    }

    private static func pair(_ number: Int, _ total: Int?) -> [UInt8] {
        [0, 0] + ByteOrder.big(number, bytes: 2) + ByteOrder.big(total ?? 0, bytes: 2)
    }

    private static func text(_ item: Box) -> String? {
        guard let data = Box.split(item.body)?.boxes.first(where: { $0.type == "data" }), data.body.count >= 8 else { return nil }
        return String(bytes: data.body.dropFirst(8), encoding: .utf8)
    }

    /// The name of one of iTunes' free-form items, "iTunSMPB" and the like.
    private static func freeformName(_ item: Box) -> String? {
        guard item.type == "----", let name = Box.split(item.body)?.boxes.first(where: { $0.type == "name" }),
              name.body.count >= 4 else { return nil }
        return String(bytes: name.body.dropFirst(4), encoding: .utf8)
    }
}
