import Foundation

/// The old tag of fixed fields in an MP3's last 128 bytes. It stays in the file
/// with the edited fields changed there too, as far as they fit.
struct ID3v1Tag {
    static let size = 128
    private(set) var bytes: [UInt8]

    private static let titleField = 3..<33, artistField = 33..<63, albumField = 63..<93
    private static let yearField = 93..<97, commentField = 97..<125
    /// Said to be "no genre". The others are numbers from a fixed list.
    private static let noGenre: UInt8 = 255

    init?(_ bytes: [UInt8]) {
        guard bytes.count == Self.size, bytes.starts(with: Array("TAG".utf8)) else { return nil }
        self.bytes = bytes
    }

    var title: String { text(Self.titleField) }
    var artist: String { text(Self.artistField) }
    var album: String { text(Self.albumField) }
    var year: String { text(Self.yearField) }
    var comment: String { text(hasTrack ? Self.commentField : 97..<127) }
    var track: Int? { hasTrack ? Int(bytes[126]) : nil }
    var genre: Int? { bytes[127] == Self.noGenre ? nil : Int(bytes[127]) }

    private var hasTrack: Bool { bytes[125] == 0 && bytes[126] != 0 }

    mutating func apply(_ metadata: ConversionMetadata) {
        set(Self.titleField, metadata.title)
        set(Self.artistField, metadata.artist)
        set(Self.albumField, metadata.album)
        set(Self.yearField, metadata.year.map(String.init))
        if metadata.comment != nil {
            let track = track
            set(97..<127, "")
            set(Self.commentField, metadata.comment)
            bytes[126] = UInt8(track ?? 0)
        }
        if let number = metadata.trackNumber {
            bytes[125] = 0
            bytes[126] = UInt8(exactly: number) ?? 0
        }
        if metadata.genre != nil { bytes[127] = Self.noGenre }
    }

    private mutating func set(_ field: Range<Int>, _ value: String?) {
        guard let value else { return }
        let new = [UInt8](value.data(using: .isoLatin1, allowLossyConversion: true) ?? Data()).prefix(field.count)
        bytes.replaceSubrange(field, with: new + [UInt8](repeating: 0, count: field.count - new.count))
    }

    /// The tag does not say its encoding. Text that is valid UTF-8 beyond ASCII
    /// is that; a long one may be cut inside its last character.
    private func text(_ field: Range<Int>) -> String {
        let value = bytes[field].prefix { $0 != 0 }
        let cuts = value.count == field.count ? 0...3 : 0...0
        let utf8 = cuts.lazy.compactMap { String(bytes: value.dropLast($0), encoding: .utf8) }
            .first { !$0.utf8.allSatisfy { $0 < 0x80 } }
        return (utf8 ?? String(bytes: value, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespaces)
    }
}
