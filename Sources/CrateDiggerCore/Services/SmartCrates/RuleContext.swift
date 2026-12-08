import Foundation

/// The facts a rule needs that are not on the track itself: listening stats,
/// which tracks have a cover, and the clock.
public struct RuleContext: Sendable {
    /// Keyed by `ListeningStore.key(for:)`, as `ListeningStore.allStats` is.
    public let statsByPath: [String: ListeningStats]
    /// Tracks that have artwork of their own or sit in an album that does.
    public let coveredTrackIDs: Set<UUID>
    /// Injected rather than read inside the evaluator: "played in the last
    /// thirty days" is otherwise untestable without freezing the clock.
    public let now: Date
    /// Decides where a day starts for "is before" and "is after".
    public let calendar: Calendar

    public init(
        statsByPath: [String: ListeningStats] = [:],
        coveredTrackIDs: Set<UUID> = [],
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        self.statsByPath = statsByPath
        self.coveredTrackIDs = coveredTrackIDs
        self.now = now
        self.calendar = calendar
    }

    // MARK: - Coverage

    /// Every track that would draw a cover: its own artwork, or its album's.
    /// A track in an album with a cover counts as covered, so "no cover art"
    /// means the albums the browser draws without one.
    public static func coveredTrackIDs(in index: LibraryIndex) -> Set<UUID> {
        var ids: Set<UUID> = []
        for artist in index.artists {
            for album in artist.albums {
                let albumCovered = album.artworkHash != nil
                for track in album.tracks where albumCovered || track.track.artworkHash != nil {
                    ids.insert(track.track.id)
                }
            }
        }
        return ids
    }

    /// The same answer from a plain track list and its album grouping, for a
    /// caller that evaluates over tracks no index was built from.
    public static func coveredTrackIDs(in tracks: [LoadedTrack], albums: SmartCrateAlbums) -> Set<UUID> {
        guard albums.describes(tracks) else { return coveredTrackIDs(in: tracks, albums: SmartCrateAlbums(tracks: tracks)) }
        var ids: Set<UUID> = []
        for members in albums.members where members.contains(where: { tracks[$0].track.artworkHash != nil }) {
            for position in members { ids.insert(tracks[position].track.id) }
        }
        return ids
    }
}
