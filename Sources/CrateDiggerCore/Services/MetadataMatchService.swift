import Foundation

/// Finds the release a selection of tracks came from, and says what accepting it
/// would change. The lookup half of FIX TAGS.
///
/// Nothing here writes: the service proposes, the review sheet disposes. Every
/// judgement it makes (what to search for, which release wins, which fields
/// actually differ) is pure value work in `ReleaseScorer` /
/// `MetadataNormalization`, so the logic deciding what lands in a user's files
/// is unit-tested rather than trusted.
public struct MetadataMatchService: Sendable {

    /// Below this, a candidate is noise — the user gets an honest "no match"
    /// instead of a plausible-looking wrong album.
    public static let minimumScore = 0.62

    /// The score a match must clear to be written **without a human looking at
    /// it** (APPLY ALL across the queue). Score is one condition of several:
    /// ask `ReleaseMatch.canApplyUnattended`.
    ///
    /// `minimumScore` answers "is this worth showing?", which is a much lower
    /// question than "is this safe to write to disk unseen?". Applying tags is
    /// destructive — it rewrites the file — so a match good enough to offer is
    /// not automatically good enough to apply blind. Anything under this stays
    /// in the queue for review rather than being silently skipped.
    public static let unattendedApplyScore = 0.85

    /// How many of each source's results get a track-list lookup. Every extra
    /// one costs a request (and a second of MusicBrainz throttle), and results
    /// past the third are rarely the answer.
    private static let detailLimit = 3

    private let providers: [any ReleaseMetadataProvider]

    public init(providers: [any ReleaseMetadataProvider]) {
        self.providers = providers
    }

    /// The real thing: MusicBrainz for depth, iTunes for speed and genre.
    public static func live(session: URLSession? = nil) -> MetadataMatchService {
        MetadataMatchService(providers: [
            MusicBrainzReleaseClient(session: session),
            ITunesReleaseClient(session: session)
        ])
    }

    // MARK: - Query building

    /// What to search for, given one album's tracks.
    ///
    /// Tags first; where they're blank, fall back to the file and folder names,
    /// which are often the only honest signal left on an untagged rip
    /// ("Artist - Album (1997)/03 Title.flac"). Album artist beats track artist
    /// for the release-level query, since that's what a release is filed under.
    public static func query(for tracks: [LoadedTrack]) -> ReleaseQuery {
        guard let first = tracks.first else { return ReleaseQuery() }

        let planner = OutputPathPlanner()
        // The album's folder, not a disc folder inside it.
        let folder = MetadataNormalization.albumFolderComponents(
            (planner.albumSourceFolder(for: first) as NSString).lastPathComponent
        )

        // "(Disc 1)" belongs to the file: neither service files a release under it.
        let taggedAlbum = mostCommon(tracks.map {
            clean($0.metadata.album).map(OutputPathPlanner.strippingDiscSuffix)
        })
        var album = taggedAlbum ?? folder.album.map(OutputPathPlanner.strippingDiscSuffix)
        // A file that says who and what it is searches better by that than by
        // whatever folder it happens to sit in ("Downloads").
        if taggedAlbum == nil, folder.artist == nil,
           tracks.contains(where: { clean($0.metadata.artist) != nil && clean($0.metadata.title) != nil }) {
            album = nil
        }

        let albumArtist = mostCommon(tracks.map { clean($0.metadata.albumArtist) })
        // A compilation is searched the way the library files it, not under
        // whichever of its performers comes up first.
        let isCompilation = taggedAlbum != nil && albumArtist == nil
            && planner.albumFolderKeys(for: tracks).values
                .allSatisfy { $0.artistBucket == OutputPathPlanner.variousArtists }
        let artist = isCompilation
            ? OutputPathPlanner.variousArtists
            : albumArtist ?? mostCommon(tracks.map { clean($0.metadata.artist) }) ?? folder.artist
        let year = mostCommon(tracks.compactMap { $0.metadata.year }) ?? folder.year

        let queryTracks = tracks.map { loaded in
            QueryTrack(
                title: clean(loaded.metadata.title)
                    ?? MetadataNormalization.title(
                        fromFilename: loaded.track.fileURL.deletingPathExtension().lastPathComponent
                    ),
                trackNumber: loaded.metadata.trackNumber
                    ?? MetadataNormalization.trackNumber(
                        fromFilename: loaded.track.fileURL.deletingPathExtension().lastPathComponent
                    ),
                discNumber: loaded.metadata.discNumber,
                durationSeconds: loaded.track.durationSeconds > 0 ? loaded.track.durationSeconds : nil
            )
        }

        return ReleaseQuery(artist: artist, album: album, year: year, tracks: queryTracks)
    }

    // MARK: - Album grouping

    private enum AlbumGroup: Hashable {
        case album(AlbumFolderKey)
        case folder(String)
        case single(UUID)
    }

    /// Split a selection into per-album groups using the same reconciled
    /// `albumFolderKeys` the browser index builds from — FIX TAGS must agree
    /// with the browser on "what an album is", or a soundtrack whose tracks
    /// carry a performer each becomes one lookup per performer. Groups come
    /// back in first-appearance order.
    ///
    /// Files with no album tag share one key wherever they are, so they are
    /// grouped by folder, and only where the folder looks like one album: it
    /// reads "Artist - Album", or its files are numbered with no number used
    /// twice; and they do not name different artists. Any other file is looked
    /// up alone: one release must not be written over a pile of unrelated files.
    public static func partitionByAlbum(_ tracks: [LoadedTrack]) -> [[LoadedTrack]] {
        let planner = OutputPathPlanner()
        let keyByTrackID = planner.albumFolderKeys(for: tracks)
        func key(of track: LoadedTrack) -> AlbumFolderKey {
            keyByTrackID[track.track.id] ?? planner.albumFolderKey(for: track)
        }

        var artistsByFolder: [String: Set<String>] = [:]
        var positionsByFolder: [String: Set<String>] = [:]
        var unnumberedFolders = Set<String>()
        for track in tracks where key(of: track).album == OutputPathPlanner.defaultUnknownAlbum {
            let folder = planner.albumSourceFolder(for: track)
            if let artist = clean(track.metadata.artist) {
                artistsByFolder[folder, default: []].insert(artist)
            }
            // The file's own folder tells CD1's track 1 from CD2's.
            let file = track.track.fileURL
            let number = track.metadata.trackNumber ?? MetadataNormalization.trackNumber(
                fromFilename: file.deletingPathExtension().lastPathComponent)
            let position = "\(file.deletingLastPathComponent().path)/\(track.metadata.discNumber ?? 1)-\(number ?? 0)"
            if number == nil || !positionsByFolder[folder, default: []].insert(position).inserted {
                unnumberedFolders.insert(folder)
            }
        }

        func group(of track: LoadedTrack) -> AlbumGroup {
            let albumKey = key(of: track)
            guard albumKey.album == OutputPathPlanner.defaultUnknownAlbum else { return .album(albumKey) }
            let folder = planner.albumSourceFolder(for: track)
            let name = (folder as NSString).lastPathComponent
            guard MetadataNormalization.albumFolderComponents(name).artist != nil || !unnumberedFolders.contains(folder),
                  artistsByFolder[folder, default: []].count <= 1
            else { return .single(track.track.id) }
            return .folder(folder)
        }

        var order: [AlbumGroup] = []
        var members: [AlbumGroup: [LoadedTrack]] = [:]
        for track in tracks {
            let albumGroup = group(of: track)
            if members[albumGroup] == nil { order.append(albumGroup) }
            members[albumGroup, default: []].append(track)
        }
        return order.compactMap { members[$0] }
    }

    private static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// The value most tracks agree on. An album's stray mistagged track
    /// shouldn't decide what the whole selection is searched as.
    private static func mostCommon<T: Hashable>(_ values: [T?]) -> T? {
        let present = values.compactMap { $0 }
        guard !present.isEmpty else { return nil }
        let counts = present.reduce(into: [T: Int]()) { $0[$1, default: 0] += 1 }
        return counts.max { lhs, rhs in lhs.value < rhs.value }?.key
    }

    // MARK: - Matching

    /// The releases `tracks` could be from, best-first, or the one their tags
    /// already agree with.
    ///
    /// Sources are queried concurrently and fail one at a time: if MusicBrainz
    /// is down, iTunes results still come back, and the result says which one
    /// could not be asked.
    public func lookUp(for tracks: [LoadedTrack]) async -> ReleaseMatchResult {
        let query = Self.query(for: tracks)
        guard !query.isEmpty else { return ReleaseMatchResult(ranked: []) }

        let answers = await withTaskGroup(
            of: (source: ReleaseSource, candidates: [ReleaseCandidate], failed: Bool).self
        ) { group in
            for provider in providers {
                group.addTask {
                    do {
                        let found = try await provider.searchReleases(query: query, detailLimit: Self.detailLimit)
                        // A missing track list is a lookup the source did not finish.
                        return (provider.source, found, found.contains { $0.tracks.isEmpty })
                    } catch {
                        AppLog.library.warning(
                            "\(provider.source.rawValue, privacy: .public) release lookup failed: \(String(describing: error), privacy: .public)"
                        )
                        return (provider.source, [], !ReleaseProviderSupport.isCancellation(error))
                    }
                }
            }
            var all: [(source: ReleaseSource, candidates: [ReleaseCandidate], failed: Bool)] = []
            for await answer in group { all.append(answer) }
            return all
        }

        let knewArtist = query.artist?.isEmpty == false
        let knewAlbum = query.album?.isEmpty == false
        let ranked = answers.flatMap(\.candidates)
            .map { ReleaseMatch(
                candidate: $0,
                score: ReleaseScorer.score($0, against: query),
                trackProposals: ReleaseScorer.proposals(from: $0, for: tracks),
                knewArtist: knewArtist,
                knewAlbum: knewAlbum
            ) }
            .filter { $0.score >= Self.minimumScore }
            .sorted { lhs, rhs in
                if lhs.comparedTrackList != rhs.comparedTrackList { return lhs.comparedTrackList }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                // A tie on score goes to the source with the fuller record.
                return lhs.candidate.tracks.count > rhs.candidate.tracks.count
            }

        let failed = Set(answers.filter(\.failed).map(\.source))
        return ReleaseMatchResult(ranked: ranked, failedSources: ReleaseSource.allCases.filter(failed.contains))
    }

    /// The matches alone, for a caller with nothing to say about the rest.
    public func match(for tracks: [LoadedTrack]) async -> [ReleaseMatch] {
        await lookUp(for: tracks).matches
    }
}
