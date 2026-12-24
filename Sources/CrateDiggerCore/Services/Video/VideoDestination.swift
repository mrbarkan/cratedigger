import Foundation

/// Where a video and its poster go, relative to the volume root or the chosen
/// Mac folder. The three folders are the ones PodBox sorts by.
public struct VideoDestination: Equatable, Sendable {
    public static let moviesFolder = "Movies"
    public static let tvFolder = "TV Shows"
    public static let musicVideosFolder = "Music Videos"
    static let videoExtension = "m4v"

    public let videoPath: String
    public let posterPath: String

    /// Every name is one FAT can hold and the player can open. A name too long
    /// for the player's path limit is cut, not refused. Throws
    /// `VideoError.missingDetail` when there is nothing to name it by.
    public init(for details: VideoDetails, playerPathPrefix: String? = nil) throws {
        // A name cut shorter can fail to be a name (all dots), so each length is tried whole.
        for limit in stride(from: 200, through: 8, by: -4) {
            let paths = try Self.paths(for: details, nameLimit: limit)
            if [paths.video, paths.poster].allSatisfy({ FATName.fitsPlayerPath($0, prefix: playerPathPrefix) }) {
                videoPath = paths.video
                posterPath = paths.poster
                return
            }
        }
        throw VideoError.missingDetail("a shorter title")
    }

    /// Places in `destinations` that share a video's path with an earlier one,
    /// compared as FAT does.
    public static func clashes(in destinations: [VideoDestination]) -> Set<Int> {
        var seen: Set<String> = []
        return Set(destinations.indices.filter {
            !seen.insert(DeviceWritePolicy.key(forRelativePath: destinations[$0].videoPath)).inserted
        })
    }

    private static func paths(for details: VideoDetails, nameLimit: Int) throws -> (video: String, poster: String) {
        /// `limit` in UTF-8 bytes, which is what the player counts.
        func part(_ text: String, suffix: String = "", limit: Int) -> String? {
            var cut = text.trimmingCharacters(in: .whitespacesAndNewlines)
            while cut.utf8.count > limit { cut.removeLast() }
            return FATName.component(cut + suffix, extension: nil)
                .map(ExternalDeviceTransferPlanner.withoutShortNameMarker)
        }
        switch details.kind {
        case .movie:
            guard part(details.title, limit: nameLimit) != nil,
                  let name = part(details.title, suffix: details.year.map { " (\($0))" } ?? "", limit: nameLimit)
            else { throw VideoError.missingDetail("the title") }
            let folder = "\(moviesFolder)/\(name)"
            return ("\(folder)/\(name).\(videoExtension)", "\(folder)/poster.jpg")
        case .tvShow:
            guard let show = part(details.show, limit: nameLimit) else { throw VideoError.missingDetail("the show") }
            let season = max(0, details.season ?? 1)
            let name: String
            if let episode = details.episode {
                name = "\(show) " + String(format: "S%02dE%02d", season, episode)
            } else if let title = part(details.title, limit: nameLimit) {
                name = "\(show) - \(title)"
            } else {
                throw VideoError.missingDetail("the episode number or its title")
            }
            let folder = "\(tvFolder)/\(show)"
            return ("\(folder)/Season \(season)/\(name).\(videoExtension)", "\(folder)/poster.jpg")
        case .musicVideo:
            guard let title = part(details.title, limit: nameLimit) else { throw VideoError.missingDetail("the title") }
            let name = part(details.artist, limit: nameLimit).map { "\($0) - \(title)" } ?? title
            return ("\(musicVideosFolder)/\(name).\(videoExtension)", "\(musicVideosFolder)/\(name).jpg")
        }
    }
}
