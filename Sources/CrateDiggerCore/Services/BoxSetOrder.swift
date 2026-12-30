import Foundation

/// The order a box set's volumes are listed and played in.
///
/// The order they were grouped in comes from the browser's own sort, where one
/// stray dash in a title ("Works - Volume 6") puts that volume first. The number
/// a volume carries is the better evidence, when they all carry one.
enum BoxSetOrder {

    /// `members` by volume number, or as given when they are not numbered: a
    /// box of an artist's studio albums has no numbers to follow.
    static func sorted(_ members: [Album]) -> [Album] {
        // The owner's own label first, then the title, then the disc tag.
        let sources: [(Album) -> Int?] = [
            { $0.editionLabel.flatMap(volumeNumber(in:)) },
            { volumeNumber(in: $0.title) },
            { $0.isMultiDisc ? nil : $0.tracks.first?.track.discNumber }
        ]
        for number in sources {
            let numbers = members.compactMap(number)
            // A number missing or used twice says these are not volume numbers.
            guard numbers.count == members.count, Set(numbers).count == members.count else { continue }
            return zip(numbers, members).sorted { $0.0 < $1.0 }.map(\.1)
        }
        return members
    }

    /// "Volume 6", "Vol. 06", "CD6" and a bare "6" are all 6. A year is not.
    static func volumeNumber(in text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 3, let bare = Int(trimmed) { return bare }
        let pattern = #"\b(?:volume|vol|disc|disk|cd|part|pt)[\s.#:-]*(\d{1,3})\b"#
        guard let match = trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return Int(trimmed[match].drop { !$0.isNumber })
    }
}
