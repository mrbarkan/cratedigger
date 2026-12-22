import Foundation

/// Fuzzy string comparison for release/track matching. Titles in the wild
/// disagree on case, punctuation, and leading articles far more often than they
/// disagree on substance ("The Beatles" vs "Beatles", "Power, Corruption & Lies"
/// vs "Power Corruption and Lies"), so normalize those away before measuring
/// edit distance.
public enum StringSimilarity {

    /// 0 (nothing in common) … 1 (identical after normalization).
    public static func score(_ lhs: String, _ rhs: String) -> Double {
        let a = normalized(lhs)
        let b = normalized(rhs)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1 }

        let distance = levenshtein(Array(a), Array(b))
        let longest = max(a.count, b.count)
        return max(0, 1 - Double(distance) / Double(longest))
    }

    /// Lowercased, punctuation stripped, "&" spelled out, leading article
    /// dropped, whitespace collapsed.
    static func normalized(_ value: String) -> String {
        var text = value.lowercased()
        text = text.replacingOccurrences(of: "&", with: " and ")
        text = text.replacingOccurrences(of: "_", with: " ")
        text = String(text.map { $0.isLetter || $0.isNumber || $0.isWhitespace ? $0 : " " })
        let words = text.split(separator: " ").map(String.init)
        let meaningful = (words.first == "the" || words.first == "a" || words.first == "an") && words.count > 1
            ? Array(words.dropFirst())
            : words
        return meaningful.joined(separator: " ")
    }

    /// Classic edit distance, two-row variant (only the previous row is needed).
    private static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }

        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)

        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(
                    previous[j] + 1,        // deletion
                    current[j - 1] + 1,     // insertion
                    substitution
                )
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}

/// Ranks release candidates against what we know about a selection, and turns
/// the winner into per-track tag proposals.
///
/// Pure value work — no network, no filesystem — so the judgement that decides
/// what gets written to a user's files is fully unit-testable.
public enum ReleaseScorer {

    /// How far a track's runtime may drift from the release's before it counts
    /// as a different recording. Rips and database entries routinely disagree by
    /// a second or two (gapless trims, silence handling).
    private static let durationToleranceSeconds: Double = 5
    /// Past this the tracks are unrelated, not merely a different edition.
    private static let durationMismatchSeconds: Double = 30
    /// The most a release with no track list can score: worth showing, never
    /// high enough to be applied unseen.
    private static let uncheckedScoreCap = MetadataMatchService.unattendedApplyScore - 0.01

    // MARK: - Scoring

    /// 0…1 confidence that `candidate` is the release the selection came from.
    ///
    /// A weighted mean over whatever signals the query actually has: artist and
    /// album names, how well the track count agrees, and how closely runtimes
    /// line up. Components the query can't speak to (an untagged album name, a
    /// source with no durations) drop out of the mean rather than scoring zero —
    /// otherwise a perfectly good match for an untagged rip would be buried.
    /// A release with no track list is capped, since dropping the title and
    /// runtime components would otherwise raise it above one that was checked.
    public static func score(_ candidate: ReleaseCandidate, against query: ReleaseQuery) -> Double {
        var components: [(value: Double, weight: Double)] = []

        if let artist = query.artist, !artist.isEmpty {
            components.append((StringSimilarity.score(artist, candidate.artist), 0.3))
        }
        if let album = query.album, !album.isEmpty {
            components.append((StringSimilarity.score(album, candidate.title), 0.4))
        }
        if let titleScore = titleAgreement(candidate, query) {
            components.append((titleScore, 0.3))
        }
        if let countScore = trackCountAgreement(candidate, query) {
            components.append((countScore, 0.15))
        }
        if let durationScore = durationAgreement(candidate, query) {
            components.append((durationScore, 0.15))
        }

        let totalWeight = components.reduce(0) { $0 + $1.weight }
        guard totalWeight > 0 else { return 0 }
        let mean = components.reduce(0) { $0 + $1.value * $1.weight } / totalWeight
        return candidate.tracks.isEmpty ? min(mean, uncheckedScoreCap) : mean
    }

    /// Mean similarity of each queried track title to its best match on the
    /// release. `nil` when the selection has no titles to compare.
    private static func titleAgreement(_ candidate: ReleaseCandidate, _ query: ReleaseQuery) -> Double? {
        let titles = query.tracks.compactMap { $0.title }.filter { !$0.isEmpty }
        guard !titles.isEmpty, !candidate.tracks.isEmpty else { return nil }

        let scores = titles.map { title in
            candidate.tracks.map { StringSimilarity.score(title, $0.title) }.max() ?? 0
        }
        return scores.reduce(0, +) / Double(scores.count)
    }

    /// 1 when the release has exactly as many tracks as the selection, falling
    /// off as the gap widens. `nil` when the release doesn't say.
    ///
    /// A partial selection (3 tracks off a 12-track album) is legitimate, so a
    /// release with *more* tracks than the selection is only mildly penalized;
    /// a release with *fewer* is more suspicious — it can't contain them all.
    private static func trackCountAgreement(_ candidate: ReleaseCandidate, _ query: ReleaseQuery) -> Double? {
        let releaseCount = candidate.totalTracks ?? (candidate.tracks.isEmpty ? nil : candidate.tracks.count)
        guard let releaseCount, releaseCount > 0, !query.tracks.isEmpty else { return nil }

        let selectionCount = query.tracks.count
        if releaseCount == selectionCount { return 1 }
        if releaseCount > selectionCount {
            return max(0, 1 - Double(releaseCount - selectionCount) / Double(releaseCount) * 0.5)
        }
        return max(0, Double(releaseCount) / Double(selectionCount) * 0.5)
    }

    /// Mean per-track runtime agreement over tracks we can pair up by disc and
    /// number. A file with a number and no disc takes the closest runtime among
    /// the tracks at that position.
    /// `nil` when either side lacks durations.
    private static func durationAgreement(_ candidate: ReleaseCandidate, _ query: ReleaseQuery) -> Double? {
        var scores: [Double] = []
        for queryTrack in query.tracks {
            guard let duration = queryTrack.durationSeconds, duration > 0 else { continue }
            let atPosition = candidate.tracks.filter { $0.position == queryTrack.trackNumber }
            let releaseTrack = atPosition.first { $0.discNumber == queryTrack.discNumber }
                ?? bestDurationMatch(duration, in: atPosition.isEmpty ? candidate.tracks : atPosition)
            guard let releaseDuration = releaseTrack?.durationSeconds, releaseDuration > 0 else { continue }

            let delta = abs(releaseDuration - duration)
            if delta <= durationToleranceSeconds {
                scores.append(1)
            } else if delta >= durationMismatchSeconds {
                scores.append(0)
            } else {
                let span = durationMismatchSeconds - durationToleranceSeconds
                scores.append(1 - (delta - durationToleranceSeconds) / span)
            }
        }
        guard !scores.isEmpty else { return nil }
        return scores.reduce(0, +) / Double(scores.count)
    }

    private static func bestDurationMatch(_ duration: Double, in tracks: [ReleaseTrack]) -> ReleaseTrack? {
        tracks
            .filter { ($0.durationSeconds ?? 0) > 0 }
            .min { abs(($0.durationSeconds ?? 0) - duration) < abs(($1.durationSeconds ?? 0) - duration) }
    }

    // MARK: - Track mapping & proposals

    /// Pair each selected track with a track on the release, then describe what
    /// accepting the release would change.
    ///
    /// Pairing prefers, in order: the recording the audio was fingerprinted as
    /// (DEEP SCAN only), the track's own number, the closest title (with runtime
    /// as the tie-breaker), and, for a file with no title of its own, selection
    /// order where the runtimes agree. Each release track is claimed at most
    /// once, so two files that look alike can't both become track 1. A file that
    /// fits nowhere stays unpaired: a bonus or stray track keeps its title and
    /// number.
    ///
    /// `recordingIDs` maps a track's id to the MusicBrainz recording MBIDs
    /// AcoustID identified its audio as, and is empty for a tag match.
    /// `heardElsewhere` names the files AcoustID recognised and lists on other
    /// releases only. A recognised file whose recordings are not on this release
    /// is never paired by number or order, and one that was also heard elsewhere
    /// and fits by nothing else gets no changes at all.
    public static func proposals(
        from candidate: ReleaseCandidate,
        for tracks: [LoadedTrack],
        recordingIDs: [UUID: Set<String>] = [:],
        heardElsewhere: Set<UUID> = []
    ) -> [TrackTagProposal] {
        var available = candidate.tracks
        var pairings: [Int: ReleaseTrack] = [:]

        // Pass 0: the recording the audio actually is. This is the whole reason
        // DEEP SCAN can be trusted on an untagged rip: with no number and no
        // title to match on, every later pass is guessing, but a fingerprint
        // names the recording outright, so the slot is known rather than
        // inferred.
        var byTags: [Int] = []
        var recognisedButNotPlaced: [Int] = []
        for (index, track) in tracks.enumerated() {
            let identified = recordingIDs[track.track.id] ?? []
            if let slot = available.firstIndex(where: { $0.recordingID.map(identified.contains) ?? false }) {
                pairings[index] = available.remove(at: slot)
            } else if identified.isEmpty && !heardElsewhere.contains(track.track.id) {
                byTags.append(index)
            } else {
                recognisedButNotPlaced.append(index)
            }
        }

        // Pass 1: explicit track numbers — the strongest signal, so let them
        // claim their slots before fuzzier matching gets a look in. Strongest
        // is not infallible, though: a rip whose numbers were shuffled will
        // hand every file the wrong slot with total confidence, and the result
        // is a review sheet quietly proposing to retitle songs into each
        // other. `numberIsContradicted` is the second opinion.
        var unmatched: [Int] = []
        for index in byTags {
            let track = tracks[index]
            guard let number = track.metadata.trackNumber ?? track.track.trackNumber,
                  let slot = available.firstIndex(where: {
                      $0.position == number && $0.discNumber == (track.metadata.discNumber ?? 1)
                  }) ?? available.firstIndex(where: { $0.position == number })
            else {
                unmatched.append(index)
                continue
            }
            guard !numberIsContradicted(title: title(of: track), numberedSlot: slot, in: available) else {
                unmatched.append(index)
                continue
            }
            pairings[index] = available.remove(at: slot)
        }

        // Pass 2: by title, best-first, so the strongest title match claims its
        // track before a weaker one can take it.
        let titleRanked = unmatched
            .map { index -> (index: Int, best: Double) in
                let name = title(of: tracks[index])
                return (index, available.map { StringSimilarity.score(name, $0.title) }.max() ?? 0)
            }
            .sorted { $0.best > $1.best }

        var stillUnmatched: [Int] = []
        for (index, best) in titleRanked {
            let track = tracks[index]
            guard best >= titleAgreementFloor,
                  let slot = bestTitleSlot(title: title(of: track), duration: track.track.durationSeconds, in: available)
            else {
                stillUnmatched.append(index)
                continue
            }
            pairings[index] = available.remove(at: slot)
        }

        // A recognised file whose recording ID is not listed here may still be
        // this song (one song has several IDs): a near-exact title of the same
        // length says so.
        for index in recognisedButNotPlaced {
            let track = tracks[index]
            guard let slot = available.firstIndex(where: {
                StringSimilarity.score(title(of: track), $0.title) >= titleOverridesNumber
                    && durationsAgree(track.track.durationSeconds, $0.durationSeconds)
            }) else { continue }
            pairings[index] = available.remove(at: slot)
        }

        // Pass 3: files with no title of their own, in order.
        for index in stillUnmatched.sorted() {
            let track = tracks[index]
            guard hasNoTitleOfItsOwn(track), let next = available.first,
                  durationsAgree(track.track.durationSeconds, next.durationSeconds)
            else { continue }
            pairings[index] = available.removeFirst()
        }

        return tracks.enumerated().map { index, track in
            if pairings[index] == nil && heardElsewhere.contains(track.track.id) {
                return TrackTagProposal(
                    trackID: track.track.id, trackTitle: track.track.title,
                    current: track.metadata, proposed: track.metadata,
                    changedFields: [], isPaired: false
                )
            }
            return proposal(for: track, releaseTrack: pairings[index], candidate: candidate)
        }
    }

    private static func title(of track: LoadedTrack) -> String {
        track.metadata.title ?? track.track.title
    }

    /// Blank, or only the file's name, which is what the scan shows for an
    /// untagged file.
    private static func hasNoTitleOfItsOwn(_ track: LoadedTrack) -> Bool {
        let name = title(of: track).trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = track.track.fileURL.deletingPathExtension().lastPathComponent
        return name.isEmpty || name.caseInsensitiveCompare(fileName) == .orderedSame
    }

    private static func durationsAgree(_ file: Double, _ release: Double?) -> Bool {
        guard file > 0, let release, release > 0 else { return false }
        return abs(release - file) <= durationToleranceSeconds
    }

    /// Whether a file's own title says its track number is lying.
    ///
    /// Only fires when the disagreement is not a judgement call: the slot the
    /// number points at is a poor match for this title (below the same 0.6 bar
    /// title matching uses to accept anything at all) *and* some other slot is
    /// a near-exact one. An untagged file has no title, scores 0 everywhere and
    /// so can never trigger this — its number stays the only signal it has.
    static func numberIsContradicted(title: String, numberedSlot: Int, in available: [ReleaseTrack]) -> Bool {
        let numbered = StringSimilarity.score(title, available[numberedSlot].title)
        guard numbered < titleAgreementFloor else { return false }
        let elsewhere = available.enumerated()
            .filter { $0.offset != numberedSlot }
            .map { StringSimilarity.score(title, $0.element.title) }
            .max() ?? 0
        return elsewhere >= titleOverridesNumber
    }

    /// Below this a title match is too weak for pass 2 to accept at all.
    private static let titleAgreementFloor = 0.6
    /// A title has to be this close to a *different* slot before it is allowed
    /// to overrule an explicit track number.
    private static let titleOverridesNumber = 0.85

    private static func bestTitleSlot(title: String, duration: Double, in tracks: [ReleaseTrack]) -> Int? {
        var bestIndex: Int?
        var bestScore = 0.0
        for (index, track) in tracks.enumerated() {
            var score = StringSimilarity.score(title, track.title)
            // Tie-break on runtime: two same-named tracks (a reprise, a remix)
            // are told apart by how long they run.
            if durationsAgree(duration, track.durationSeconds) { score += 0.01 }
            if score > bestScore {
                bestScore = score
                bestIndex = index
            }
        }
        return bestScore >= titleAgreementFloor ? bestIndex : nil
    }

    /// Merge one release track over one file's tags. Fields the release knows
    /// nothing about keep their current value — a lookup should never blank out
    /// what the file already had.
    private static func proposal(
        for track: LoadedTrack,
        releaseTrack: ReleaseTrack?,
        candidate: ReleaseCandidate
    ) -> TrackTagProposal {
        let current = track.metadata
        var proposed = current

        if let releaseTrack {
            proposed.title = releaseTrack.title
            proposed.artist = releaseTrack.artist ?? candidate.artist
            proposed.trackNumber = releaseTrack.position
        }
        proposed.albumArtist = candidate.artist
        proposed.album = candidate.title
        if let year = candidate.year { proposed.year = year }
        if let genre = candidate.genre { proposed.genre = genre }

        // Disc numbers only carry meaning on a multi-disc release. Stamping
        // "disc 1 of 1" onto every track of an ordinary album would fill the
        // review sheet with changes nobody asked for — so leave them alone
        // unless the release really has several discs, or the file already
        // tracks a disc number worth correcting.
        let isMultiDisc = (candidate.totalDiscs ?? 1) > 1
            || (candidate.tracks.map(\.discNumber).max() ?? 1) > 1
        // A track total is the disc's own. On several discs that takes knowing
        // which one the file is on; `totalTracks` counts them all.
        if isMultiDisc {
            if let releaseTrack {
                proposed.trackTotal = candidate.tracks.filter { $0.discNumber == releaseTrack.discNumber }.count
            }
        } else if releaseTrack != nil || candidate.totalDiscs == 1, let totalTracks = candidate.totalTracks {
            proposed.trackTotal = totalTracks
        }

        if isMultiDisc || current.discNumber != nil {
            if let releaseTrack { proposed.discNumber = releaseTrack.discNumber }
            if let totalDiscs = candidate.totalDiscs { proposed.discTotal = totalDiscs }
        }

        let changed = MetadataRepairField.allCases.filter { field in
            MetadataRepairPlanner.value(of: field, in: current) != MetadataRepairPlanner.value(of: field, in: proposed)
        }

        return TrackTagProposal(
            trackID: track.track.id,
            trackTitle: track.track.title,
            current: current,
            proposed: proposed,
            changedFields: changed,
            isPaired: releaseTrack != nil
        )
    }
}
