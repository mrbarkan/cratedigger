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

    /// Only what differs from `original`, for the writer. The library's record
    /// can hold a title guessed from the file name or the first of several
    /// artists, so writing an untouched field back would change the file.
    func changedFields(since original: ConversionMetadata) -> ConversionMetadata {
        var out = ConversionMetadata()
        for field in Self.textTags where self[keyPath: field] != original[keyPath: field] {
            out[keyPath: field] = self[keyPath: field]
        }
        if year != original.year { out.year = year }
        if compilation != original.compilation { out.compilation = compilation }
        // A number and its total are one tag.
        if trackNumber != original.trackNumber || trackTotal != original.trackTotal {
            out.trackNumber = trackNumber
            out.trackTotal = trackTotal
        }
        if discNumber != original.discNumber || discTotal != original.discTotal {
            out.discNumber = discNumber
            out.discTotal = discTotal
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
