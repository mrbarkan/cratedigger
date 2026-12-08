import Foundation

/// How much a smart crate holds, for the sidebar's count and the editor's live
/// readout.
public struct SmartCrateSummary: Sendable, Equatable {
    public let tracks: Int
    /// The albums the matched tracks belong to. Always counted for an album
    /// crate; for a track crate only when the caller passed an album grouping,
    /// since counting them otherwise means grouping the whole library.
    public let albums: Int?

    public init(tracks: Int, albums: Int?) {
        self.tracks = tracks
        self.albums = albums
    }
}

/// What one evaluation of a crate found: its members, in library order, and
/// the counts. Two memberships with the same `trackIDs` draw the same crate,
/// which is how the app knows a play that changed nothing need not rebuild
/// the browser.
public struct SmartCrateMembership: Sendable, Equatable {
    public let trackIDs: [UUID]
    public let summary: SmartCrateSummary

    public init(trackIDs: [UUID], summary: SmartCrateSummary) {
        self.trackIDs = trackIDs
        self.summary = summary
    }
}

/// Decides which tracks a smart crate holds. Pure: everything it needs beyond
/// the tracks themselves arrives in the `RuleContext`.
public enum SmartCrateEvaluator {

    // MARK: - A crate

    /// The tracks this crate holds, in the order they arrived. A crate does
    /// not sort; the browser's own sort does that.
    ///
    /// Pass `albums` when several crates are evaluated against one track list,
    /// so album crates share one grouping pass. A grouping that is not for
    /// `tracks` is ignored and built again.
    public static func members(of crate: SmartCrate,
                               in tracks: [LoadedTrack],
                               context: RuleContext,
                               albums: SmartCrateAlbums? = nil) -> [LoadedTrack] {
        outcome(of: crate, in: tracks, context: context, albums: albums).positions.map { tracks[$0] }
    }

    /// The counts alone, without building the member list.
    public static func summary(of crate: SmartCrate,
                               in tracks: [LoadedTrack],
                               context: RuleContext,
                               albums: SmartCrateAlbums? = nil) -> SmartCrateSummary {
        let outcome = outcome(of: crate, in: tracks, context: context, albums: albums)
        return SmartCrateSummary(tracks: outcome.positions.count, albums: outcome.albumCount)
    }

    /// The member positions and the counts from one pass, for a caller that
    /// wants both: the app keeps the member IDs to draw the crate and the
    /// summary for the sidebar.
    public static func membership(of crate: SmartCrate,
                                  in tracks: [LoadedTrack],
                                  context: RuleContext,
                                  albums: SmartCrateAlbums? = nil) -> SmartCrateMembership {
        let outcome = outcome(of: crate, in: tracks, context: context, albums: albums)
        return SmartCrateMembership(
            trackIDs: outcome.positions.map { tracks[$0].track.id },
            summary: SmartCrateSummary(tracks: outcome.positions.count, albums: outcome.albumCount)
        )
    }

    /// One rule against one track.
    public static func matches(_ track: LoadedTrack, rule: SmartRule, context: RuleContext) -> Bool {
        var probe = Probe(loaded: track)
        return answer(Question(rule, context: context), of: &probe, context: context)
    }

    /// The menu for a `format` rule: the distinct formats these tracks hold,
    /// by name, plus the value the rule already names when the library no
    /// longer holds it.
    public static func formatChoices(in tracks: [LoadedTrack], including current: String? = nil) -> [RuleChoice] {
        var titleByKey: [String: String] = [:]
        for track in tracks {
            guard let format = text(.format, of: track) else { continue }
            let key = BrowserFilter.fold(format)
            if titleByKey[key] == nil { titleByKey[key] = format }
        }
        if let current = current.flatMap(nonBlank), titleByKey[BrowserFilter.fold(current)] == nil {
            titleByKey[BrowserFilter.fold(current)] = current
        }
        return titleByKey.values
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { RuleChoice(value: $0, title: $0) }
    }

    // MARK: - Matching a whole crate

    private struct Outcome {
        /// Positions of the member tracks in the input, ascending.
        let positions: [Int]
        let albumCount: Int?
    }

    private static func outcome(of crate: SmartCrate,
                                in tracks: [LoadedTrack],
                                context: RuleContext,
                                albums: SmartCrateAlbums?) -> Outcome {
        // An unfinished crate holds nothing, under either match mode and
        // whatever its limit: a limit narrows a rule set, it does not replace
        // one.
        guard !crate.rules.isEmpty else {
            return Outcome(positions: [], albumCount: crate.scope == .albums || albums != nil ? 0 : nil)
        }
        // Compiled once, so the rule's own value is folded once and not once
        // per track.
        let questions = crate.rules.map { Question($0, context: context) }
        let limit = crate.limit.flatMap { $0.isValid ? $0 : nil }
        let grouping = albums.flatMap { $0.describes(tracks) ? $0 : nil }

        switch crate.scope {
        case .tracks:
            var matched: [Int] = []
            for (position, loaded) in tracks.enumerated() {
                var probe = Probe(loaded: loaded)
                if holds(crate.match, questions, { answer($0, of: &probe, context: context) }) {
                    matched.append(position)
                }
            }
            if let limit, matched.count > limit.count {
                matched = keeping(limit, of: matched.map { position in
                    var probe = Probe(loaded: tracks[position])
                    return Candidate(unit: position,
                                     value: orderValue(limit.by, of: &probe, context: context),
                                     path: tracks[position].track.fileURL.path)
                })
            }
            let albumCount = grouping.map { grouping in Set(matched.map { grouping.albumOfTrack[$0] }).count }
            return Outcome(positions: matched, albumCount: albumCount)

        case .albums:
            let grouping = grouping ?? SmartCrateAlbums(tracks: tracks)
            var matched: [Int] = []
            var probesByAlbum: [Int: [Probe]] = [:]
            for (album, members) in grouping.members.enumerated() {
                var probes = members.map { Probe(loaded: tracks[$0]) }
                if holds(crate.match, questions, { answer($0, ofAlbum: &probes, context: context) }) {
                    matched.append(album)
                    if limit != nil { probesByAlbum[album] = probes }
                }
            }
            if let limit, matched.count > limit.count {
                matched = keeping(limit, of: matched.map { album in
                    var probes = probesByAlbum[album] ?? []
                    return Candidate(unit: album,
                                     value: orderValue(limit.by, ofAlbum: &probes, context: context),
                                     path: tracks[grouping.members[album][0]].track.fileURL.path)
                })
            }
            let positions = matched.flatMap { grouping.members[$0] }.sorted()
            return Outcome(positions: positions, albumCount: matched.count)
        }
    }

    private static func holds(_ mode: MatchMode, _ questions: [Question], _ ask: (Question) -> Bool) -> Bool {
        switch mode {
        case .all: return questions.allSatisfy(ask)
        case .any: return questions.contains(where: ask)
        }
    }

    // MARK: - Limit

    private struct Candidate {
        /// A track position, or an album position in album scope.
        let unit: Int
        let value: Double?
        let path: String
    }

    /// The first `count` candidates by value, returned in input order. A
    /// candidate with no value comes last whichever way the limit sorts, and
    /// equal values fall back to the file path, so the answer is stable.
    private static func keeping(_ limit: SmartCrate.Limit, of candidates: [Candidate]) -> [Int] {
        let ordered = candidates.sorted { a, b in
            switch (a.value, b.value) {
            case (nil, nil):
                return a.path < b.path
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            case (.some(let x), .some(let y)):
                if x == y { return a.path < b.path }
                return limit.descending ? x > y : x < y
            }
        }
        return ordered.prefix(limit.count).map(\.unit).sorted()
    }

    private static func orderValue(_ field: RuleField, of probe: inout Probe, context: RuleContext) -> Double? {
        switch field.kind {
        case .number: return number(field, of: &probe, context: context)
        case .date:   return date(field, of: &probe, context: context)?.timeIntervalSinceReferenceDate
        default:      return nil
        }
    }

    private static func orderValue(_ field: RuleField, ofAlbum probes: inout [Probe], context: RuleContext) -> Double? {
        switch field.kind {
        case .number: return average(field, ofAlbum: &probes, context: context)
        case .date:   return latest(field, ofAlbum: &probes, context: context)?.timeIntervalSinceReferenceDate
        default:      return nil
        }
    }

    // MARK: - A compiled rule

    /// What a rule asks, with everything that does not depend on the track
    /// worked out ahead: the folded text, the day boundary, the cutoff.
    private struct Question {
        /// "Is" or "is not" a number, as opposed to an ordering.
        var asksForAnExactNumber: Bool {
            if case .number(let op, _) = test { return op == .equals || op == .notEquals }
            return false
        }

        enum Test {
            /// A rule the evaluator cannot ask. Matches nothing.
            case never
            /// True asks for no value, false asks for one.
            case isEmpty(Bool)
            case text(RuleOperator, String)
            case number(RuleOperator, Double)
            case before(Date)
            case onOrAfter(Date)
            /// "Not in the last N days": before the cutoff, or never.
            case notSince(Date)
            case flag(Bool)
        }

        let field: RuleField
        let test: Test

        init(_ rule: SmartRule, context: RuleContext) {
            field = rule.field
            test = Self.test(for: rule, context: context)
        }

        private static func test(for rule: SmartRule, context: RuleContext) -> Test {
            guard rule.isValid else { return .never }
            switch (rule.op, rule.value) {
            case (.isEmpty, _):    return .isEmpty(true)
            case (.isNotEmpty, _): return .isEmpty(false)
            case (.isTrue, _):     return .flag(true)
            case (.isFalse, _):    return .flag(false)
            case (_, .text(let text)):
                return .text(rule.op, BrowserFilter.fold(text.trimmingCharacters(in: .whitespacesAndNewlines)))
            case (_, .number(let number)):
                return .number(rule.op, number)
            case (.isBefore, .date(let day)):
                // Before the day begins.
                return .before(context.calendar.startOfDay(for: day))
            case (.isAfter, .date(let day)):
                // After the day has ended, which is from the next one's start.
                let start = context.calendar.startOfDay(for: day)
                return .onOrAfter(context.calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
            case (.inLastDays, .days(let days)):
                return .onOrAfter(context.now.addingTimeInterval(-Double(days) * 86_400))
            case (.notInLastDays, .days(let days)):
                return .notSince(context.now.addingTimeInterval(-Double(days) * 86_400))
            default:
                return .never
            }
        }
    }

    /// One track while its rules are asked, so its listening record is looked
    /// up at most once however many rules read it.
    private struct Probe {
        let loaded: LoadedTrack
        private var lookedUp = false
        private var found: ListeningStats?

        init(loaded: LoadedTrack) {
            self.loaded = loaded
        }

        mutating func stats(in context: RuleContext) -> ListeningStats? {
            if !lookedUp {
                found = context.statsByPath[ListeningStore.key(for: loaded.track.fileURL)]
                lookedUp = true
            }
            return found
        }
    }

    // MARK: - Asking a track

    private static func answer(_ question: Question, of probe: inout Probe, context: RuleContext) -> Bool {
        switch question.field.kind {
        case .text, .choice:
            return check(text(question.field, of: probe.loaded), question.test)
        case .number:
            return check(number(question.field, of: &probe, context: context), question.test)
        case .date:
            return check(date(question.field, of: &probe, context: context), question.test)
        case .flag:
            guard case .flag(let wanted) = question.test else { return false }
            return flag(question.field, of: probe.loaded, context: context) == wanted
        }
    }

    // MARK: - Asking an album

    /// A number rule reads the average over the tracks that have a value, a
    /// date rule the latest; anything else is asked of each track and holds
    /// when more than half of them say so, so one stray tag does not decide
    /// an album either way.
    ///
    /// "Is" and "is not" on a number go by the majority too. An average is
    /// exactly 1999 only when every track agrees, so one stray track would
    /// cost an album "Year is 1999".
    private static func answer(_ question: Question, ofAlbum probes: inout [Probe], context: RuleContext) -> Bool {
        switch question.field.kind {
        case .number where question.asksForAnExactNumber:
            return majority(question, ofAlbum: &probes, context: context)
        case .number:
            return check(average(question.field, ofAlbum: &probes, context: context), question.test)
        case .date:
            return check(latest(question.field, ofAlbum: &probes, context: context), question.test)
        case .text, .choice, .flag:
            return majority(question, ofAlbum: &probes, context: context)
        }
    }

    /// More than half the album's tracks. Exactly half is not.
    private static func majority(_ question: Question, ofAlbum probes: inout [Probe], context: RuleContext) -> Bool {
        var yes = 0
        for position in probes.indices where answer(question, of: &probes[position], context: context) {
            yes += 1
        }
        return yes * 2 > probes.count
    }

    private static func average(_ field: RuleField, ofAlbum probes: inout [Probe], context: RuleContext) -> Double? {
        var sum = 0.0
        var count = 0
        for position in probes.indices {
            guard let value = number(field, of: &probes[position], context: context) else { continue }
            sum += value
            count += 1
        }
        return count > 0 ? sum / Double(count) : nil
    }

    private static func latest(_ field: RuleField, ofAlbum probes: inout [Probe], context: RuleContext) -> Date? {
        var latest: Date?
        for position in probes.indices {
            guard let value = date(field, of: &probes[position], context: context) else { continue }
            if latest.map({ value > $0 }) ?? true { latest = value }
        }
        return latest
    }

    // MARK: - Checks

    /// A missing value fails every positive question and every ordering one
    /// ("is at least", "is before"), and satisfies the negations: a track with
    /// no genre "is not Jazz", and one never played was "not played in the
    /// last 30 days". That is what a person means by them, where SQL's NULL
    /// would leave both out.
    private static func check(_ subject: String?, _ test: Question.Test) -> Bool {
        switch test {
        case .isEmpty(let wanted):
            return (subject == nil) == wanted
        case .text(let op, let needle):
            guard let subject else { return op == .notEquals || op == .doesNotContain }
            let folded = BrowserFilter.fold(subject)
            switch op {
            case .equals:         return folded == needle
            case .notEquals:      return folded != needle
            case .contains:       return folded.contains(needle)
            case .doesNotContain: return !folded.contains(needle)
            case .beginsWith:     return folded.hasPrefix(needle)
            case .endsWith:       return folded.hasSuffix(needle)
            default:              return false
            }
        default:
            return false
        }
    }

    private static func check(_ subject: Double?, _ test: Question.Test) -> Bool {
        switch test {
        case .isEmpty(let wanted):
            return (subject == nil) == wanted
        case .number(let op, let target):
            guard let subject else { return op == .notEquals }
            switch op {
            case .equals:    return subject == target
            case .notEquals: return subject != target
            case .isAtLeast: return subject >= target
            case .isAtMost:  return subject <= target
            default:         return false
            }
        default:
            return false
        }
    }

    private static func check(_ subject: Date?, _ test: Question.Test) -> Bool {
        switch test {
        case .isEmpty(let wanted):
            return (subject == nil) == wanted
        case .before(let limit):
            return subject.map { $0 < limit } ?? false
        case .onOrAfter(let limit):
            return subject.map { $0 >= limit } ?? false
        case .notSince(let limit):
            return subject.map { $0 < limit } ?? true
        default:
            return false
        }
    }

    // MARK: - Reading a track

    /// The field's text, or nil when the tag is absent or blank. Blank and
    /// absent are one answer: a tag of three spaces is not a title.
    static func text(_ field: RuleField, of loaded: LoadedTrack) -> String? {
        let track = loaded.track
        let metadata = loaded.metadata
        switch field {
        case .title:
            return metadata.title.flatMap(nonBlank) ?? nonBlank(track.title)
        case .artist:
            return metadata.artist.flatMap(nonBlank) ?? nonBlank(track.artist)
        case .albumArtist:
            // Most files carry no album artist, and a rule that ignored the
            // fallback would miss all of them. The browser's facet does the same.
            return metadata.albumArtist.flatMap(nonBlank)
                ?? metadata.artist.flatMap(nonBlank) ?? nonBlank(track.artist)
        case .album:
            return metadata.album.flatMap(nonBlank) ?? nonBlank(track.album)
        case .genre:
            // Decoded first, as the browser's genre column does: "17" is Rock.
            return metadata.genre.map(ID3Genre.name(for:)).flatMap(nonBlank)
        case .comment:
            return metadata.comment.flatMap(nonBlank)
        case .path:
            return track.fileURL.path
        case .format:
            // The browser's Format column: the recorded name, else the extension.
            return track.formatName.flatMap(nonBlank) ?? nonBlank(track.fileURL.pathExtension.uppercased())
        case .quality:
            return AudioQuality.of(track).rawValue
        default:
            return nil
        }
    }

    /// The field's number, or nil when it is absent.
    ///
    /// A track the listening store has no record of has been played and
    /// skipped zero times: those are real zeros. Only `rating` maps zero to
    /// absent, because `ListeningStats` stores unrated as zero and "unrated"
    /// is a different question from "rated zero". A tag of zero or less (year,
    /// track, disc, the audio specs) is a tag nobody filled in.
    private static func number(_ field: RuleField, of probe: inout Probe, context: RuleContext) -> Double? {
        let track = probe.loaded.track
        let metadata = probe.loaded.metadata
        switch field {
        case .year:        return positive(metadata.year ?? track.year)
        case .trackNumber: return positive(metadata.trackNumber ?? track.trackNumber)
        case .discNumber:  return positive(metadata.discNumber ?? track.discNumber)
        case .duration:    return track.durationSeconds > 0 ? track.durationSeconds : nil
        case .bitrate:     return positive(track.bitrateKbps)
        case .sampleRate:  return positive(track.sampleRateHz)
        case .bitDepth:    return positive(track.bitDepth)
        case .playCount:   return Double(probe.stats(in: context)?.playCount ?? 0)
        case .skipCount:   return Double(probe.stats(in: context)?.skipCount ?? 0)
        case .rating:      return positive(probe.stats(in: context)?.rating)
        default:           return nil
        }
    }

    private static func date(_ field: RuleField, of probe: inout Probe, context: RuleContext) -> Date? {
        switch field {
        case .lastPlayed: return probe.stats(in: context)?.lastPlayed
        case .dateAdded:  return probe.stats(in: context)?.dateAdded
        default:          return nil
        }
    }

    private static func flag(_ field: RuleField, of loaded: LoadedTrack, context: RuleContext) -> Bool {
        switch field {
        case .hasArtwork: return context.coveredTrackIDs.contains(loaded.track.id)
        default:          return false
        }
    }

    private static func positive(_ value: Int?) -> Double? {
        guard let value, value > 0 else { return nil }
        return Double(value)
    }

    private static func nonBlank(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
