import Foundation

/// What a hand edit of the tags means to the two things that receive it. The tag
/// writer leaves a nil field alone and deletes a tag handed "", while the
/// library stores no empty strings.
public extension ConversionMetadata {

    private static var textTags: [WritableKeyPath<ConversionMetadata, String?>] {
        [\.title, \.artist, \.albumArtist, \.album, \.genre, \.comment]
    }

    /// The form the writer takes: a text field that had a value in `original`
    /// and now has none is "", so the old tag is removed from the file. Fields
    /// that were already empty stay as they are.
    func markingClearedText(since original: ConversionMetadata) -> ConversionMetadata {
        var out = self
        for field in Self.textTags
        where !(original[keyPath: field] ?? "").isEmpty && (self[keyPath: field] ?? "").isEmpty {
            out[keyPath: field] = ""
        }
        return out
    }

    /// The form the library stores.
    var withoutEmptyText: ConversionMetadata {
        var out = self
        for field in Self.textTags where out[keyPath: field]?.isEmpty == true {
            out[keyPath: field] = nil
        }
        return out
    }

    /// The writer has no way to remove a number, so one emptied here keeps the
    /// value the file will still have. A track or disc total can be dropped
    /// while its number is written, since the pair is one tag.
    func keepingUnremovableNumbers(of original: ConversionMetadata) -> ConversionMetadata {
        var out = self
        out.year = year ?? original.year
        out.trackNumber = trackNumber ?? original.trackNumber
        out.discNumber = discNumber ?? original.discNumber
        if out.trackNumber == nil { out.trackTotal = trackTotal ?? original.trackTotal }
        if out.discNumber == nil { out.discTotal = discTotal ?? original.discTotal }
        return out
    }
}
