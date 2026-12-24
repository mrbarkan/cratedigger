import Foundation

/// The shelf a video goes on.
public enum VideoKind: String, CaseIterable, Codable, Sendable {
    case movie, tvShow, musicVideo

    /// The `stik` atom's value, which the player reads before anything else.
    var mediaType: Int {
        switch self {
        case .movie: return 9
        case .tvShow: return 10
        case .musicVideo: return 6
        }
    }

    init?(mediaType: String?) {
        guard let value = mediaType.flatMap({ Int($0) }),
              let kind = Self.allCases.first(where: { $0.mediaType == value }) else { return nil }
        self = kind
    }
}

/// What the owner sees and corrects in the sheet, and what is written into
/// the file: the player sorts by these.
public struct VideoDetails: Equatable, Codable, Sendable {
    public var kind: VideoKind
    /// The movie's, the episode's or the song's.
    public var title: String
    public var year: Int?
    public var show: String
    public var season: Int?
    public var episode: Int?
    public var artist: String

    public init(kind: VideoKind, title: String = "", year: Int? = nil, show: String = "",
                season: Int? = nil, episode: Int? = nil, artist: String = "") {
        self.kind = kind
        self.title = title
        self.year = year
        self.show = show
        self.season = season
        self.episode = episode
        self.artist = artist
    }

    /// These details as another kind: guessed again for it, with whatever the
    /// owner had typed kept.
    public func changed(to kind: VideoKind, for info: VideoSourceInfo) -> VideoDetails {
        let before = VideoGuess.details(for: info, as: self.kind)
        var changed = VideoGuess.details(for: info, as: kind)
        if title != before.title { changed.title = title }
        if year != before.year { changed.year = year }
        if show != before.show { changed.show = show }
        if season != before.season { changed.season = season }
        if episode != before.episode { changed.episode = episode }
        if artist != before.artist { changed.artist = artist }
        return changed
    }

    /// ffmpeg's names for the MP4 tags.
    var metadata: [(name: String, value: String)] {
        var tags: [(String, String?)] = [("media_type", "\(kind.mediaType)"), ("title", title),
                                         ("date", year.map { "\($0)" })]
        switch kind {
        case .movie: break
        case .tvShow:
            tags += [("show", show), ("season_number", (season ?? 1).description),
                     ("episode_sort", episode.map { "\($0)" })]
        case .musicVideo: tags.append(("artist", artist))
        }
        return tags.compactMap { name, value in
            guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return (name, value)
        }
    }
}

/// Guesses the details of a file that is not on a shelf yet: from its tags,
/// then its name, then its folders, then "Artist - Title" on something short.
/// A guess only; the owner has the last word.
public enum VideoGuess {
    /// Longer than nearly every music video, shorter than an episode.
    static let longestMusicVideo: Double = 12 * 60

    /// `wanted`: the kind the owner chose, which then needs no guess.
    public static func details(for info: VideoSourceInfo, as wanted: VideoKind? = nil) -> VideoDetails {
        let stem = info.url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        let folders = Array(info.url.deletingLastPathComponent().pathComponents.dropFirst().reversed())
        let name = cleanedName(stem)
        let episode = episode(in: name)
        let dash = artistAndTitle(name.text)
        let tag = { (key: String) in info.tags[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let season = folders.prefix(2).lazy.compactMap(seasonFolder).first

        let kind: VideoKind
        if let wanted {
            kind = wanted
        } else if let tagged = VideoKind(mediaType: info.tags["media_type"]) {
            kind = tagged
        } else if !tag("show").isEmpty || episode != nil {
            kind = .tvShow
        } else if folders.prefix(3).contains(where: { isNamed($0, ["music videos"]) }) {
            kind = .musicVideo
        } else if season != nil || folders.prefix(3).contains(where: { isNamed($0, shelves) }) {
            kind = .tvShow
        } else if dash != nil, let seconds = info.durationSeconds, seconds <= longestMusicVideo {
            kind = .musicVideo
        } else {
            kind = .movie
        }

        // A title tag that is a file name ("Some.Film.1999.1080p") reads as one.
        let taggedName: CleanedName = tag("title").contains(" ") ? (tag("title"), tag("title"), false) : cleanedName(tag("title"))
        let titleTag = taggedName.text
        var details = VideoDetails(kind: kind, year: year(fromTag: tag("date")))
        switch kind {
        case .movie:
            let named = movieTitle(name), tagged = movieTitle(taggedName)
            details.title = titleTag.isEmpty ? named.title : tagged.title
            details.year = details.year ?? tagged.year ?? named.year
        case .tvShow:
            // "03 - Title", which the player reads as an episode too.
            let leading = episode == nil && tag("episode_sort").isEmpty ? leadingNumber(in: name.text) : nil
            details.show = [tag("show"), episode?.before ?? "", showFolder(folders)].first { !$0.isEmpty } ?? ""
            details.season = Int(tag("season_number")) ?? episode?.season ?? season ?? 1
            details.episode = Int(tag("episode_sort")) ?? episode?.episode ?? leading?.number
            details.title = titleTag.isEmpty ? episode?.after ?? leading?.after ?? name.text : titleTag
        case .musicVideo:
            details.artist = tag("artist").isEmpty ? dash?.artist ?? "" : tag("artist")
            // A tag that repeats the artist is a web page's title, not the song's.
            let tagged = artistAndTitle(titleTag)?.title ?? titleTag
            details.title = withoutMusicNoise(tagged.isEmpty ? dash?.title ?? name.text : tagged)
        }
        return details
    }

    // MARK: - Names

    /// Resolution, source and codec words; a name's useful part ends before the first.
    private static let releaseWords = regex(
        "(?<![a-z0-9])(?:480p|576p|720p|1080[pi]|2160p|4k|uhd|blu-?ray|b[rd]rip|dvd-?rip|dvd|web-?dl|web-?rip|hdtv|[xh][ .]?26[45]|hevc|xvid|divx|remux)(?![a-z0-9]).*$")
    /// yt-dlp puts the page's id at the end: "Song [dQw4w9WgXcQ]".
    private static let videoID = regex("\\s*\\[[A-Za-z0-9_-]{11}\\]$")
    private static let musicNoise = regex(
        "\\s*[(\\[][^)\\]]*\\b(?:official|lyrics?|music video|video ?clip|visuali[sz]er|audio|hd|hq|4k)\\b[^)\\]]*[)\\]]")
    private static let bracketedYear = regex("[(\\[]((?:18[89]|19\\d|20\\d)\\d)[)\\]]")
    private static let bareYear = regex("(?<!\\d)((?:18[89]|19\\d|20\\d)\\d)$")
    /// "S01E02", and "S01E01-E02" for two in one file, which goes by its first.
    private static let numberedEpisode = "s(\\d{1,2})[ ._-]*e(\\d{1,3})(?:[ ._-]*e\\d{1,3})*"
    private static let episodeWords = regex(
        "(?<![\\p{L}\\p{N}])(?:\(numberedEpisode)|(\\d{1,2})x(\\d{2,3}))(?![\\p{L}\\p{N}])")
    private static let numberedEpisodeWords = regex("(?<![\\p{L}\\p{N}])\(numberedEpisode)(?![\\p{L}\\p{N}])")
    private static let leadingWords = regex("^(\\d{1,3})(?![\\p{L}\\p{N}])")
    private static let seasonWords = regex("^(?:season|series|s) *(\\d{1,2})$")

    /// `whole` is the text before a release's words were cut off.
    typealias CleanedName = (text: String, whole: String, isRelease: Bool)

    /// Dots and underscores back to spaces, and what a release name or a
    /// download adds at the end cut off. `isRelease` says it was such a name.
    private static func cleanedName(_ raw: String) -> CleanedName {
        var text = raw
        let dotted = !raw.contains(" ") && raw.contains { $0 == "." || $0 == "_" }
        if dotted { text = String(raw.map { $0 == "." || $0 == "_" ? " " : $0 }) }
        text = replacing(videoID, in: text)
        let cut = tidy(replacing(releaseWords, in: text), endings: " -._([")
        let isRelease = cut != tidy(text, endings: " -._([") && !cut.isEmpty
        return (tidy(cut.isEmpty ? text : cut), tidy(text), dotted || isRelease)
    }

    /// A year in brackets counts anywhere; a bare one only at the end of a
    /// release name, where "Wonder Woman 1984" cannot be meant.
    private static func movieTitle(_ name: CleanedName) -> (title: String, year: Int?) {
        let limit = Calendar(identifier: .gregorian).component(.year, from: Date()) + 1
        for pattern in name.isRelease ? [bracketedYear, bareYear] : [bracketedYear] {
            guard let match = matches(pattern, in: name.text).last, let year = Int(match.groups[0] ?? ""),
                  year <= limit else { continue }
            let title = tidy(String(name.text[..<match.range.lowerBound]))
            if !title.isEmpty { return (title, year) }
        }
        return (name.text, nil)
    }

    private typealias Episode = (season: Int, episode: Int, before: String, after: String)

    /// Looked for among a release's words only as "S01E02", which can follow
    /// them ("Show 1080p S01E02"); "5.1x264" is sound and a codec.
    private static func episode(in name: CleanedName) -> Episode? {
        for (pattern, text) in [(episodeWords, name.text), (numberedEpisodeWords, name.whole)] {
            guard let match = matches(pattern, in: text).first else { continue }
            let numbers = match.groups.compactMap { $0.flatMap { Int($0) } }
            guard numbers.count == 2 else { continue }
            let around = [text[..<match.range.lowerBound], text[match.range.upperBound...]]
                .map { tidy(replacing(releaseWords, in: String($0)), endings: " -._([") }
            return (numbers[0], numbers[1], around[0], around[1])
        }
        return nil
    }

    private static func leadingNumber(in text: String) -> (number: Int, after: String)? {
        guard let match = matches(leadingWords, in: text).first,
              let number = match.groups[0].flatMap({ Int($0) }), number > 0 else { return nil }
        return (number, tidy(String(text[match.range.upperBound...])))
    }

    /// The show in the file's name, in lower case: empty for "S01E02", nil
    /// when the name is no episode's.
    static func showNamed(by url: URL) -> String? {
        episode(in: cleanedName(url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping))?
            .before.lowercased()
    }

    private static func artistAndTitle(_ text: String) -> (artist: String, title: String)? {
        for dash in [" - ", " – ", " — "] {
            guard let range = text.range(of: dash) else { continue }
            let artist = tidy(String(text[..<range.lowerBound])), title = tidy(String(text[range.upperBound...]))
            if !artist.isEmpty, !title.isEmpty { return (artist, title) }
        }
        return nil
    }

    private static func withoutMusicNoise(_ title: String) -> String {
        let clean = tidy(replacing(musicNoise, in: title))
        return clean.isEmpty ? title : clean
    }

    private static func year(fromTag date: String) -> Int? {
        guard let year = Int(date.prefix(4)), (1880...2200).contains(year) else { return nil }
        return year
    }

    // MARK: - Folders

    private static func isNamed(_ folder: String, _ names: [String]) -> Bool { names.contains(folder.lowercased()) }

    private static let shelves = ["tv shows", "tv", "series"]

    /// A season's folder, one that has the show's name, or one inside TV Shows.
    static func isShowFolder(_ folder: URL, show: String) -> Bool {
        let name = folder.lastPathComponent
        return isSeasonFolder(name) || isNamed(name, [show.lowercased()])
            || isNamed(folder.deletingLastPathComponent().lastPathComponent, shelves)
    }

    static func isSeasonFolder(_ folder: String) -> Bool { seasonFolder(folder) != nil }

    private static func seasonFolder(_ folder: String) -> Int? {
        matches(seasonWords, in: folder).first.flatMap { $0.groups[0].flatMap { Int($0) } }
    }

    /// The folder around the season's, or the one inside TV Shows.
    private static func showFolder(_ folders: [String]) -> String {
        if let season = folders.prefix(2).firstIndex(where: { seasonFolder($0) != nil }), season + 1 < folders.count {
            return tidy(folders[season + 1])
        }
        if let shelf = folders.prefix(3).firstIndex(where: { isNamed($0, shelves) }), shelf > 0 {
            return tidy(folders[shelf - 1])
        }
        return ""
    }

    // MARK: - Text

    private static func tidy(_ text: String, endings: String = " -._") -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: endings)).split(separator: " ").joined(separator: " ")
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive) // the patterns above are constants
    }

    private static func replacing(_ regex: NSRegularExpression, in text: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }

    private static func matches(_ regex: NSRegularExpression,
                                in text: String) -> [(range: Range<String.Index>, groups: [String?])] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let groups = (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
            return (range, groups)
        }
    }
}
