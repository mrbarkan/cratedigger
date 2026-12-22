import Foundation

/// Where a release candidate came from. Every source is free and needs no user
/// account; the badge is shown in the review sheet so the user can judge a
/// proposal by its origin.
///
/// `acoustID` is the odd one out: the release data itself still comes from
/// MusicBrainz, but the badge says how the release was *found*, and "we
/// listened to it" is a very different claim from "we searched your tags".
public enum ReleaseSource: String, Codable, Sendable, CaseIterable {
    case musicBrainz = "MusicBrainz"
    case iTunes = "iTunes"
    case acoustID = "AcoustID"

    public var label: String { rawValue }

    /// True when the candidate was identified from the audio rather than the
    /// tags, which is what makes its score trustworthy on an untagged file.
    public var isAudioMatch: Bool { self == .acoustID }
}

/// One track of the selection, reduced to what a lookup can actually use.
public struct QueryTrack: Equatable, Sendable {
    public var title: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var durationSeconds: Double?

    public init(
        title: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        durationSeconds: Double? = nil
    ) {
        self.title = title
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.durationSeconds = durationSeconds
    }
}

/// What we know about the selection, used to search. Built by
/// `MetadataMatchService.query(for:)` from tags, falling back to file/folder
/// names so an untagged rip can still be matched.
public struct ReleaseQuery: Equatable, Sendable {
    public var artist: String?
    public var album: String?
    public var year: Int?
    public var tracks: [QueryTrack]

    public init(artist: String? = nil, album: String? = nil, year: Int? = nil, tracks: [QueryTrack] = []) {
        self.artist = artist
        self.album = album
        self.year = year
        self.tracks = tracks
    }

    /// Nothing to search with — the caller should say so rather than firing a
    /// request that can only return noise.
    public var isEmpty: Bool {
        (artist?.isEmpty ?? true)
            && (album?.isEmpty ?? true)
            && tracks.allSatisfy { $0.title?.isEmpty ?? true }
    }
}

/// One track on a candidate release.
public struct ReleaseTrack: Equatable, Sendable {
    public var position: Int
    public var discNumber: Int
    public var title: String
    public var artist: String?
    public var durationSeconds: Double?
    /// MusicBrainz recording MBID, when the source reports one. DEEP SCAN pairs
    /// files to slots by this: a fingerprint names the recording outright, so
    /// an untagged file lands on the right track instead of being guessed into
    /// position.
    public var recordingID: String?

    public init(
        position: Int,
        discNumber: Int = 1,
        title: String,
        artist: String? = nil,
        durationSeconds: Double? = nil,
        recordingID: String? = nil
    ) {
        self.position = position
        self.discNumber = discNumber
        self.title = title
        self.artist = artist
        self.durationSeconds = durationSeconds
        self.recordingID = recordingID
    }
}

/// A release a provider offered as a possible match for the selection.
public struct ReleaseCandidate: Identifiable, Equatable, Sendable {
    public var source: ReleaseSource
    public var providerID: String
    public var title: String
    public var artist: String
    public var year: Int?
    public var genre: String?
    public var totalTracks: Int?
    public var totalDiscs: Int?
    public var tracks: [ReleaseTrack]
    public var artworkURL: URL?

    public var id: String { "\(source.rawValue):\(providerID)" }

    public init(
        source: ReleaseSource,
        providerID: String,
        title: String,
        artist: String,
        year: Int? = nil,
        genre: String? = nil,
        totalTracks: Int? = nil,
        totalDiscs: Int? = nil,
        tracks: [ReleaseTrack] = [],
        artworkURL: URL? = nil
    ) {
        self.source = source
        self.providerID = providerID
        self.title = title
        self.artist = artist
        self.year = year
        self.genre = genre
        self.totalTracks = totalTracks
        self.totalDiscs = totalDiscs
        self.tracks = tracks
        self.artworkURL = artworkURL
    }
}

/// What one selected track would become if this release is accepted.
public struct TrackTagProposal: Identifiable, Equatable, Sendable {
    public let trackID: UUID
    /// The track's current display title, for the sheet's row label.
    public let trackTitle: String
    public let current: ConversionMetadata
    public let proposed: ConversionMetadata
    /// Fields where `proposed` actually differs from `current` — the only ones
    /// worth showing or writing.
    public let changedFields: [MetadataRepairField]
    /// Whether the file was placed on a track of the release. When it was not,
    /// nothing about its title or number is proposed.
    public let isPaired: Bool

    public var id: UUID { trackID }

    public init(
        trackID: UUID,
        trackTitle: String,
        current: ConversionMetadata,
        proposed: ConversionMetadata,
        changedFields: [MetadataRepairField],
        isPaired: Bool
    ) {
        self.trackID = trackID
        self.trackTitle = trackTitle
        self.current = current
        self.proposed = proposed
        self.changedFields = changedFields
        self.isPaired = isPaired
    }
}

/// How much of an album DEEP SCAN heard on one release.
public struct AudioEvidence: Equatable, Sendable {
    /// Recognised files with a recording on this release.
    public let agreeingFiles: Int
    /// Files AcoustID recognised at all.
    public let recognisedFiles: Int
    /// Every file in the album, listened to or not.
    public let albumFiles: Int

    public init(agreeingFiles: Int, recognisedFiles: Int, albumFiles: Int) {
        self.agreeingFiles = agreeingFiles
        self.recognisedFiles = recognisedFiles
        self.albumFiles = albumFiles
    }

    /// Enough of the album to write tags to all of it without anyone looking.
    var isEnoughToApplyUnattended: Bool {
        agreeingFiles >= 3 && Double(recognisedFiles) >= 0.85 * Double(albumFiles)
    }
}

/// A scored release plus the per-track changes accepting it would make.
public struct ReleaseMatch: Identifiable, Equatable, Sendable {
    public let candidate: ReleaseCandidate
    /// 0…1. Text similarity for a tag match (at least
    /// `MetadataMatchService.minimumScore` to be offered), the share of the
    /// recognised files that are on this release for an audio match.
    public let score: Double
    public let trackProposals: [TrackTagProposal]
    /// Whether the files or their folder named an artist, and an album.
    public let knewArtist: Bool
    public let knewAlbum: Bool
    /// Set for audio matches only.
    public let audioEvidence: AudioEvidence?

    public var id: String { candidate.id }

    /// Fields this release would change on at least one track — the rows the
    /// review sheet shows.
    public var changedFields: [MetadataRepairField] {
        let changed = Set(trackProposals.flatMap { $0.changedFields })
        return MetadataRepairField.allCases.filter { changed.contains($0) }
    }

    public var hasChanges: Bool { !changedFields.isEmpty }

    /// Whether there was a track list to hold the files against. A release
    /// whose list could not be fetched has only been compared by its name.
    public var comparedTrackList: Bool { !candidate.tracks.isEmpty }

    /// The files were found on the release's track list and nothing differs.
    public var confirmsCurrentTags: Bool {
        comparedTrackList && !hasChanges
            && trackProposals.filter(\.isPaired).count * 2 > trackProposals.count
    }

    /// Whether this match may be written without anyone looking at it (APPLY
    /// ALL). Much stricter than being worth showing, because applying rewrites
    /// the files. A tag match also needs an album name: an artist and a song
    /// title alone fit any compilation the song is on.
    public var canApplyUnattended: Bool {
        guard score >= MetadataMatchService.unattendedApplyScore, comparedTrackList, knewArtist else {
            return false
        }
        if let audioEvidence { return audioEvidence.isEnoughToApplyUnattended }
        return knewAlbum
    }

    public init(
        candidate: ReleaseCandidate,
        score: Double,
        trackProposals: [TrackTagProposal],
        knewArtist: Bool,
        knewAlbum: Bool,
        audio: AudioEvidence? = nil
    ) {
        self.candidate = candidate
        self.score = score
        self.trackProposals = trackProposals
        self.knewArtist = knewArtist
        self.knewAlbum = knewAlbum
        self.audioEvidence = audio
    }
}

// MARK: - Reviewing

public extension ReleaseMatch {
    /// What the review sheet says about how sure the match is. An audio match
    /// counts tracks of the album; its score is only the share of the files
    /// AcoustID recognised.
    var confidenceText: String {
        if let audioEvidence {
            return "\(audioEvidence.agreeingFiles) OF \(audioEvidence.albumFiles) TRACKS"
        }
        let percent = "\(Int((score * 100).rounded()))% MATCH"
        return comparedTrackList ? percent : percent + " · TRACK LIST NOT CHECKED"
    }

    /// Year and Genre, where the files already carry one: a reissue's year is
    /// not the album's and a store's genre is an opinion, so these replace what
    /// is there only when asked to.
    var fieldsKeptByDefault: Set<MetadataRepairField> {
        Set([MetadataRepairField.year, .genre].filter { field in
            trackProposals.contains { proposal in
                guard proposal.changedFields.contains(field) else { return false }
                let value = MetadataRepairPlanner.value(of: field, in: proposal.current) ?? ""
                return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        })
    }
}

/// What the owner's ticks on reviewed albums mean for the albums after them:
/// what a later sheet opens with, and what APPLY ALL writes unseen.
public struct MatchFieldChoices: Equatable, Sendable {
    /// Fields unticked that would have been written.
    private var refused: Set<MetadataRepairField> = []
    /// Fields ticked that would have been left alone (`fieldsKeptByDefault`).
    private var accepted: Set<MetadataRepairField> = []

    public init() {}

    /// The fields that start ticked for `match`.
    public func fields(for match: ReleaseMatch) -> Set<MetadataRepairField> {
        Set(match.changedFields)
            .subtracting(refused)
            .subtracting(match.fieldsKeptByDefault.subtracting(accepted))
    }

    /// Takes in one reviewed album. Only a field that was shown and whose tick
    /// was changed counts as an answer.
    public mutating func review(_ match: ReleaseMatch, checked: Set<MetadataRepairField>) {
        let startedTicked = fields(for: match)
        let kept = match.fieldsKeptByDefault
        for field in match.changedFields {
            if checked.contains(field) {
                refused.remove(field)
                if kept.contains(field) { accepted.insert(field) }
            } else if startedTicked.contains(field) {
                refused.insert(field)
                accepted.remove(field)
            }
        }
    }
}

/// What a lookup by tags came back with.
public struct ReleaseMatchResult: Equatable, Sendable {
    /// Releases that would change something, best first.
    public let matches: [ReleaseMatch]
    /// The release the tags already agree with, when nothing scores above it.
    public let alreadyCorrect: ReleaseMatch?
    /// Sources that could not be asked, or could not finish answering.
    public let failedSources: [ReleaseSource]

    /// `ranked` is every release worth showing, best first, including the ones
    /// that would change nothing. One of those beats every other release that
    /// does not score above it: tags that are right for one edition must not be
    /// rewritten to those of another that fits no better.
    public init(ranked: [ReleaseMatch], failedSources: [ReleaseSource] = []) {
        let confirmation = ranked.first(where: \.confirmsCurrentTags)
        var matches = ranked.filter(\.hasChanges)
        if let confirmation {
            matches = matches.filter { $0.comparedTrackList && $0.score > confirmation.score }
        }
        self.matches = matches
        self.alreadyCorrect = matches.isEmpty ? confirmation : nil
        self.failedSources = failedSources
    }
}
