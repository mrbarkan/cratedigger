import Foundation

/// A tag write limited to the fields the user chose, in the two forms it takes.
///
/// The writer writes every field it is handed, and the library's record holds
/// more than the file does (a title and a track number read from the file
/// name, a year cut from a full date). So the file is handed the chosen fields
/// and nothing else.
public struct TagFieldWrite: Equatable, Sendable {
    /// For `MetadataEditorService.writeMetadata`: every field not being written
    /// is nil, so the file keeps its own.
    public let file: ConversionMetadata
    /// What the library records once `file` is written.
    public let library: ConversionMetadata

    /// - Parameters:
    ///   - fields: what the user chose.
    ///   - reviewed: `stored` with the chosen fields set to their new values.
    ///   - stored: what the library held before.
    ///   - fileTags: what the file carries now (`ConversionMetadata.fileTags`).
    public init(fields: Set<MetadataRepairField>, reviewed: ConversionMetadata,
                stored: ConversionMetadata, fileTags: ConversionMetadata) {
        var file = ConversionMetadata()
        var library = reviewed
        if fields.contains(.title) { file.title = reviewed.title }
        if fields.contains(.artist) { file.artist = reviewed.artist }
        if fields.contains(.albumArtist) { file.albumArtist = reviewed.albumArtist }
        if fields.contains(.album) { file.album = reviewed.album }
        if fields.contains(.genre) { file.genre = reviewed.genre }
        if fields.contains(.year) { file.year = reviewed.year }

        // A number and its total are one tag ("3/12"): writing either half
        // writes both, the other as the file has it. A chosen total beside a
        // file with no number takes the reviewed number, the one on screen.
        if fields.contains(.trackNumber) || fields.contains(.trackTotal) {
            file.trackNumber = fields.contains(.trackNumber) ? reviewed.trackNumber : fileTags.trackNumber ?? reviewed.trackNumber
            if file.trackNumber != nil {
                file.trackTotal = fields.contains(.trackTotal) ? reviewed.trackTotal : fileTags.trackTotal
            } else {
                library.trackTotal = stored.trackTotal
            }
        }
        if fields.contains(.discNumber) || fields.contains(.discTotal) {
            file.discNumber = fields.contains(.discNumber) ? reviewed.discNumber : fileTags.discNumber ?? reviewed.discNumber
            if file.discNumber != nil {
                file.discTotal = fields.contains(.discTotal) ? reviewed.discTotal : fileTags.discTotal
            } else {
                library.discTotal = stored.discTotal
            }
        }

        self.file = file
        self.library = library
    }
}

public extension ConversionMetadata {
    /// The tags the file itself carries, with nothing filled in from its name.
    /// The container's tags win; Ogg and Opus keep theirs on the audio stream.
    static func fileTags(of probed: ProbedMetadata) -> ConversionMetadata {
        MetadataNormalization.normalize(
            formatTags: probed.formatTags,
            fallback: MetadataNormalization.normalize(formatTags: probed.primaryAudioStream?.tags ?? [:]))
    }
}

public extension MetadataRepairField {
    /// The field a library assistant tag name (`AssistantTagValues.fieldNames`) means.
    init?(assistantName: String) {
        switch assistantName {
        case "title": self = .title
        case "artist": self = .artist
        case "album_artist": self = .albumArtist
        case "album": self = .album
        case "year": self = .year
        case "genre": self = .genre
        case "track_number": self = .trackNumber
        case "track_total": self = .trackTotal
        case "disc_number": self = .discNumber
        case "disc_total": self = .discTotal
        default: return nil
        }
    }
}
