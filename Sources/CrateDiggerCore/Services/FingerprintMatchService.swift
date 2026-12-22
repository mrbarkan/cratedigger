import Foundation

/// What a deep scan came back with.
///
/// With no matches and no `alreadyCorrect`, the counts say why, because
/// "AcoustID does not know this record" is only true when nothing went wrong.
public struct FingerprintMatchResult: Sendable {
    /// Releases that would change something, best first.
    public let matches: [ReleaseMatch]
    /// The release the audio confirms the tags already agree with.
    public let alreadyCorrect: ReleaseMatch?
    /// AcoustID turned us away. Any match comes from the files it had already
    /// answered for.
    public let serviceError: AcoustIDError?
    /// Files AcoustID recognised.
    public let recognisedFiles: Int
    /// Files fpcalc could not read.
    public let unreadableFiles: Int
    /// Files AcoustID could not be asked about.
    public let failedLookups: Int
    /// Releases MusicBrainz did not hand over.
    public let failedReleases: Int

    public init(
        matches: [ReleaseMatch],
        alreadyCorrect: ReleaseMatch? = nil,
        serviceError: AcoustIDError? = nil,
        recognisedFiles: Int = 0,
        unreadableFiles: Int = 0,
        failedLookups: Int = 0,
        failedReleases: Int = 0
    ) {
        self.matches = matches
        self.alreadyCorrect = alreadyCorrect
        self.serviceError = serviceError
        self.recognisedFiles = recognisedFiles
        self.unreadableFiles = unreadableFiles
        self.failedLookups = failedLookups
        self.failedReleases = failedReleases
    }
}

/// DEEP SCAN: identify an album by what it *sounds* like, not by what its tags
/// claim.
///
/// Text matching (`MetadataMatchService`) searches with the artist and album
/// already on the files, so it is helpless in the one case that matters most —
/// a rip with no tags, or tags belonging to a different record. This path
/// starts from the audio instead:
///
/// 1. `fpcalc` fingerprints each file (Chromaprint),
/// 2. AcoustID turns each fingerprint into MusicBrainz recordings,
/// 3. the files vote on which release they all appear on,
/// 4. MusicBrainz supplies the winning release's real track list,
/// 5. the existing `ReleaseScorer` turns it into per-track proposals, paired by
///    recording MBID so each file lands on the track it genuinely is.
///
/// The score is the vote share, not text similarity: a fingerprint match is
/// trustworthy precisely because it never looked at the tags.
///
/// `@unchecked Sendable`: the only non-Sendable member is the fingerprinter's
/// injected `CommandRunning`, which in production is the stateless
/// `ProcessCommandRunner`.
public struct FingerprintMatchService: @unchecked Sendable {

    /// Fingerprinting decodes audio, so every extra file is real work. A vote is
    /// settled long before the twelfth track.
    // ponytail: fixed cap. If box sets start matching the wrong disc, sample
    // across the album rather than taking the first twelve.
    public static let maxTracksPerAlbum = 12

    /// How many voted releases get a MusicBrainz fetch. Past the third, the
    /// vote has already spoken.
    public static let releaseDetailLimit = 3

    /// A release needs this share of the album's recognised files to be offered
    /// at all. Half the album agreeing is a real edition; two stray tracks off a
    /// compilation are not.
    public static let minimumVoteShare = 0.5

    private let fingerprinter: AudioFingerprintService
    private let acoustID: AcoustIDClient
    private let musicBrainz: MusicBrainzReleaseClient

    public init(
        fpcalcURL: URL,
        runner: CommandRunning = ProcessCommandRunner(timeoutSeconds: 30),
        session: URLSession? = nil,
        apiKey: String = AcoustIDClient.applicationKey
    ) {
        self.fingerprinter = AudioFingerprintService(fpcalcURL: fpcalcURL, runner: runner)
        self.acoustID = AcoustIDClient(session: session, apiKey: apiKey)
        self.musicBrainz = MusicBrainzReleaseClient(session: session)
    }

    /// Injection seam for tests, which supply their own fingerprinter and
    /// clients rather than spawning fpcalc.
    init(
        fingerprinter: AudioFingerprintService,
        acoustID: AcoustIDClient,
        musicBrainz: MusicBrainzReleaseClient
    ) {
        self.fingerprinter = fingerprinter
        self.acoustID = acoustID
        self.musicBrainz = musicBrainz
    }

    /// Releases the audio says these tracks came from, best-first.
    ///
    /// `progress` reports (files fingerprinted, files to fingerprint) so a long
    /// album can say what it is doing. A cancelled run comes back empty, and a
    /// request dropped by the cancel is not counted as a failure.
    public func match(
        for tracks: [LoadedTrack],
        progress: @Sendable (Int, Int) -> Void = { _, _ in }
    ) async -> FingerprintMatchResult {
        let sampled = Array(tracks.prefix(Self.maxTracksPerAlbum))
        guard !sampled.isEmpty else { return FingerprintMatchResult(matches: []) }

        var identified: [(track: LoadedTrack, recordings: [AcoustIDRecording])] = []
        var unreadableFiles = 0
        var failedLookups = 0
        var refusal: AcoustIDError?
        for (offset, track) in sampled.enumerated() {
            if Task.isCancelled { return FingerprintMatchResult(matches: []) }
            progress(offset + 1, sampled.count)
            let name = track.track.fileURL.lastPathComponent

            let fingerprint: AudioFingerprint
            do {
                // fpcalc blocks while it decodes; the cooperative pool is only
                // as wide as the CPU, so this has to leave it (see BlockingWork).
                fingerprint = try await BlockingWork.run {
                    try fingerprinter.fingerprint(track.track.fileURL)
                }
            } catch {
                AppLog.library.warning("fpcalc could not fingerprint \(name, privacy: .public)")
                unreadableFiles += 1
                continue
            }

            do {
                let recordings = try await acoustID.recordings(for: fingerprint)
                if !recordings.isEmpty { identified.append((track, recordings)) }
            } catch let error as AcoustIDError {
                // Being refused is not "this track is obscure": every remaining
                // file would be refused too, so stop asking. What was already
                // recognised still counts.
                refusal = error
                break
            } catch where !ReleaseProviderSupport.isCancellation(error) {
                AppLog.library.warning(
                    "AcoustID lookup failed for \(name, privacy: .public): \(String(describing: error), privacy: .public)"
                )
                failedLookups += 1
            } catch {
                return FingerprintMatchResult(matches: [])
            }
        }

        let ballots = identified.map(\.recordings)

        // Every file's identified recordings, so the proposal builder can pair
        // each one to its actual slot on whichever release wins.
        var recordingIDs: [UUID: Set<String>] = [:]
        for entry in identified {
            recordingIDs[entry.track.track.id] = Set(entry.recordings.map(\.id).filter { !$0.isEmpty })
        }

        // What the files' own tags and folder name, which unattended apply
        // asks about.
        let query = MetadataMatchService.query(for: tracks)

        var matches: [ReleaseMatch] = []
        var failedReleases = 0
        for releaseID in AcoustIDClient.rankReleases(ballots).prefix(Self.releaseDetailLimit) {
            if Task.isCancelled { return FingerprintMatchResult(matches: []) }
            let share = AcoustIDClient.voteShare(of: releaseID, in: ballots)
            guard share >= Self.minimumVoteShare else { continue }

            let fetched: ReleaseCandidate?
            do {
                fetched = try await musicBrainz.release(id: releaseID)
            } catch {
                AppLog.library.warning("MusicBrainz release \(releaseID, privacy: .public) could not be fetched for DEEP SCAN")
                if !ReleaseProviderSupport.isCancellation(error) { failedReleases += 1 }
                continue
            }
            // Re-badge: the data is MusicBrainz's, but how we got here is what
            // the review sheet needs to tell the user.
            guard var candidate = fetched else { continue }
            candidate.source = .acoustID

            let heardElsewhere = identified
                .filter { entry in !entry.recordings.contains { $0.releaseIDs.contains(releaseID) } }
                .map(\.track.track.id)

            matches.append(ReleaseMatch(
                candidate: candidate,
                score: share,
                trackProposals: ReleaseScorer.proposals(
                    from: candidate,
                    for: tracks,
                    recordingIDs: recordingIDs,
                    heardElsewhere: Set(heardElsewhere)
                ),
                knewArtist: query.artist?.isEmpty == false,
                knewAlbum: query.album?.isEmpty == false,
                audio: AudioEvidence(
                    agreeingFiles: AcoustIDClient.agreeingFiles(for: releaseID, in: ballots),
                    recognisedFiles: identified.count,
                    albumFiles: tracks.count
                )
            ))
        }

        // On a tied vote the release nearest the album's size leads, rather than
        // the biggest compilation. A single file says nothing about the size.
        let ranked = matches.enumerated().sorted { lhs, rhs in
            if lhs.element.score != rhs.element.score { return lhs.element.score > rhs.element.score }
            if tracks.count > 1 {
                let left = abs(lhs.element.candidate.tracks.count - tracks.count)
                let right = abs(rhs.element.candidate.tracks.count - tracks.count)
                if left != right { return left < right }
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let result = ReleaseMatchResult(ranked: ranked)
        return FingerprintMatchResult(
            matches: result.matches,
            alreadyCorrect: result.alreadyCorrect,
            serviceError: refusal,
            recognisedFiles: identified.count,
            unreadableFiles: unreadableFiles,
            failedLookups: failedLookups,
            failedReleases: failedReleases
        )
    }
}
