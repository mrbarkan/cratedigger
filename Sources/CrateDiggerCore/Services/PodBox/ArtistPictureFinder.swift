import Foundation

/// How sure a candidate is to be the artist on the device (spec D2).
public enum ArtistPictureVerdict: Equatable, Sendable {
    /// The name keys as ours and one of its albums is one of ours: taken without asking.
    case confident
    /// The name keys as ours but no album confirms it: held for the owner to pick.
    case uncertain
    /// The player would not take this name for ours.
    case noMatch
}

/// The match rule (D2). A candidate is `noMatch` unless the player would take
/// its name for ours (`PodBoxArtName.matches`). It is `confident` when, in
/// addition, one device album title equals one candidate album title after
/// dropping trailing parenthesised or bracketed suffixes from both
/// (`OK Computer (Remastered)` is `OK Computer`) and folding with
/// `PodBoxArtName.folded` (case, accents and punctuation ignored).
///
/// Titles that say nothing about which act it is never count: a title that
/// folds to nothing, a self-titled album (`Boston` by Boston), and generic
/// ones (`Greatest Hits`, `Best Of…`, `Live`, `Gold`, …), which many acts of
/// one name share. Anything else is `uncertain`. The finder still accepts a
/// confident candidate only when it is the only confident one of its source.
public enum ArtistPictureMatcher {
    /// Folded titles too common to tell two acts apart.
    static let genericTitles: Set<String> = [
        "greatesthits", "greatest", "hits", "best", "bestof", "verybestof", "essential", "essentials",
        "live", "liveinconcert", "inconcert", "concert", "unplugged", "mtvunplugged", "acoustic",
        "collection", "completecollection", "definitivecollection", "ultimatecollection", "anthology",
        "singles", "singlescollection", "remixes", "remixed", "remastered", "gold", "platinum",
        "demos", "rarities", "bsides", "bsidesandrarities", "retrospective", "compilation", "hitsalbum",
        "demo", "demotape", "ep", "untitled", "selftitled", "st", "christmas", "split", "promo", "vol", "volume",
    ]
    /// Folded titles that stay generic with a number after them: "Demo 2008",
    /// "EP2", "Untitled #1", "Volume 3", "Vol. II", "Volume One".
    static let numberedGenericStems: Set<String> = ["demo", "demos", "demotape", "ep", "promo", "split", "untitled",
                                                     "vol", "volume", "christmas"]
    static let numberWords: Set<String> = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    /// Folded beginnings that make a title generic whatever follows ("Best of Boston").
    /// (Not `gold` or `live`: "Golden Hour" and "Live Through This" tell acts apart.)
    static let genericPrefixes = ["greatesthits", "bestof", "verybestof", "essential", "anthology",
                                  "collection", "singles", "remixes", "unplugged", "mtvunplugged"]

    public static func verdict(_ candidate: ArtistPictureCandidate, name: String,
                               deviceAlbumTitles: [String]) -> ArtistPictureVerdict {
        guard PodBoxArtName.matches(candidate.name, name) else { return .noMatch }
        return sharedTellingTitles(candidate.albumTitles, with: deviceAlbumTitles, name: name) > 0
            ? .confident : .uncertain
    }

    /// How many different titles of `theirs` are also among `ours` once both
    /// are reduced to titles that can tell this act from another of the same
    /// `name`. The album half of the rule; `ArtistIdentityMatcher` applies it
    /// to MusicBrainz.
    static func sharedTellingTitles(_ theirs: [String], with ours: [String], name: String) -> Int {
        let keys = Set(ours.compactMap { telling($0, name: name) })
        return Set(theirs.compactMap { telling($0, name: name) }).intersection(keys).count
    }

    /// The folded title without its trailing `(…)` and `[…]` groups.
    static func titleKey(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, last == ")" || last == "]" {
            guard let open = text.lastIndex(of: last == ")" ? "(" : "[") else { break }
            text = String(text[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return PodBoxArtName.folded(text)
    }

    /// The title's key when it can tell this act from another of the same
    /// name: nil when empty, self-titled or generic.
    static func telling(_ title: String, name: String) -> String? {
        let key = titleKey(title)
        guard key.count >= 3, !key.allSatisfy(\.isNumber), !isRomanNumber(key),
              !PodBoxArtName.matches(key, name), key != PodBoxArtName.folded(name),
              !genericTitles.contains(key), !genericPrefixes.contains(where: key.hasPrefix),
              !key.contains("greatesthits"), !isNumberedGeneric(key)
        else { return nil }
        return key
    }

    /// I to XXXIX, the numbers albums are counted with ("III", "IV"). Only
    /// that range, so a word that happens to be a larger numeral ("mix")
    /// still counts.
    static func isRomanNumber(_ key: String) -> Bool {
        key.range(of: "^x{0,3}(ix|iv|v?i{0,3})$", options: .regularExpression) != nil
    }

    /// A generic stem followed by a number in digits, roman numerals or words.
    static func isNumberedGeneric(_ key: String) -> Bool {
        numberedGenericStems.contains { stem in
            guard key.hasPrefix(stem), key.count > stem.count else { return false }
            let number = String(key.dropFirst(stem.count))
            return number.allSatisfy(\.isNumber) || isRomanNumber(number) || numberWords.contains(number)
        }
    }
}

/// Whether a picture a source offered may become an artist's default photo
/// (and so reach the iPod) without the owner seeing it first. The finder's
/// own rule takes one confident candidate, one shared telling album title;
/// that is not enough once the picture becomes what an iPod shows, because
/// two acts of one name share a title more often than that suggests.
///
/// Under a confirmed identity: a Commons pick only when it is that very
/// MusicBrainz artist's (`sourceID`), any other only when the player keys
/// its name as it keys the confirmed artist's (`PodBoxArtName.key`; two
/// names of symbols both fold to nothing). Under any other identity (not looked
/// up, uncertain, not found, "None of these"): only with at least
/// `titlesWithoutIdentity` shared telling titles. Anything else is held as
/// a candidate for the owner to pick. The owner's own library picture
/// is not a source's pick and is always taken.
public enum ArtistPhotoTrust {
    public static let titlesWithoutIdentity = 2

    public static func mayBecomeDefault(_ candidate: ArtistPictureCandidate, source: ArtistPictureSourceID,
                                        sharedTitles: Int?, identity: ArtistProfile.Identity,
                                        confirmedName: String?) -> Bool {
        if case .confirmed(let id, _) = identity {
            if source == .commons { return candidate.sourceID == id }
            return PodBoxArtName.key(candidate.name) == PodBoxArtName.key(confirmedName ?? candidate.name)
        }
        return (sharedTitles ?? 0) >= titlesWithoutIdentity
    }
}

/// What the finder concluded for one name.
public struct ArtistPictureFinding: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// `prepared` is the exact JPEG to write. `candidate` is nil for the library's own picture.
        case found(prepared: Data, candidate: ArtistPictureCandidate?, source: ArtistPictureSourceID)
        /// Name matches nobody confirmed alone, at most five, for the owner to pick from.
        case uncertain([ArtistPictureCandidate])
        case notFound
        /// Something failed (no answer, a broken answer, a picture that would
        /// not download): nothing is known, so nothing may be stored and the
        /// name is asked again next time.
        case failed(String)

        /// Whether the outcome may be kept in the picture store. A failure
        /// never becomes "not found", which would be trusted for 30 days.
        public var isStorable: Bool {
            if case .failed = self { return false }
            return true
        }
    }

    public let name: String, outcome: Outcome
    /// For a found picture: the bytes it was prepared from (the download,
    /// or the library file) and where they came from, so whoever keeps it
    /// as an artist photo has the full-size original without fetching it a
    /// second time. nil otherwise.
    public let original: Data?, originalURL: URL?
    /// For a source's pick: how many telling album titles it shares with
    /// ours (`ArtistPictureMatcher.sharedTellingTitles`), which decides
    /// whether it may become the default without the owner seeing it
    /// (`ArtistPhotoTrust`). nil for the owner's own library picture.
    public let sharedTitles: Int?

    public init(name: String, outcome: Outcome, original: Data? = nil, originalURL: URL? = nil,
                sharedTitles: Int? = nil) {
        self.name = name
        self.outcome = outcome
        self.original = original
        self.originalURL = originalURL
        self.sharedTitles = sharedTitles
    }
}

/// Finds pictures for names, one name at a time, and only ever returns a
/// picture for a sure match. Per name: the library's own picture if there
/// is one and it prepares; then each source in order. A source's
/// name-matching candidates are all scored (album titles fetched when
/// missing) before anything is accepted, and a picture is taken only when
/// exactly one of them is confident and its image prepares. Two or more
/// confident ones are an ambiguity: everything is held for the owner and no
/// later source is asked. Name matches not accepted come back as
/// `.uncertain` (at most five), nothing at all as `.notFound`.
///
/// Failures are never "not found": a broken answer or a picture that would
/// not download gives `.failed`, which is not stored. A failure to reach a
/// service at all (offline, a timeout, a 5xx) gives `.failed` for that name
/// and stops the run. A quota answer pauses the whole run, outside any
/// name's time budget, by each `quotaBackoff` delay in turn and asks again;
/// past the last delay the run stops, and that name is left for later.
///
/// Bounds: each name gets `perArtist` and the run `perRun`. A name not
/// reached or cut off by its own budget is absent from the result. The
/// finder never touches the store or a device.
public struct ArtistPictureFinder: Sendable {
    public typealias Request = (name: String, deviceAlbumTitles: [String], libraryPicture: URL?)

    public static let maximumUncertain = 5

    let sources: [ArtistPictureSource]
    private let fetcher: ArtistPictureFetching
    let perArtist: Duration
    private let perRun: Duration
    private let quotaBackoff: [Duration]

    public init(sources: [ArtistPictureSource], fetcher: ArtistPictureFetching,
                perArtist: Duration = .seconds(8), perRun: Duration = .seconds(120),
                quotaBackoff: [Duration] = [.seconds(1), .seconds(2), .seconds(4)]) {
        self.sources = sources
        self.fetcher = fetcher
        self.perArtist = perArtist
        self.perRun = perRun
        self.quotaBackoff = quotaBackoff
    }

    /// Serial. Stops early on a quota past its back-off, on a failure to
    /// reach a service, or when `perRun` elapses; names not reached are
    /// simply absent from the result.
    /// `progress` gets (names done, names asked for) after each name, for a
    /// run the owner watches. `lane` is where the sources' MusicBrainz
    /// requests wait: the background artist lookup passes `.background`.
    public func find(_ requests: [(name: String, deviceAlbumTitles: [String], libraryPicture: URL?)],
                     lane: MusicBrainzGate.Lane = .foreground,
                     progress: (@Sendable (Int, Int) -> Void)? = nil) async
        -> [ArtistPictureFinding] {
        let clock = ContinuousClock()
        let deadline = clock.now + perRun
        var findings: [ArtistPictureFinding] = []
        var pauses = quotaBackoff[...]
        var index = requests.startIndex
        while index < requests.endIndex {
            let request = requests[index]
            let remaining = deadline - clock.now
            guard remaining > .zero, !Task.isCancelled else { break }
            switch await bounded(min(perArtist, remaining), { try await self.findOne(request, lane: lane) }) {
            case .finished(let found):
                findings.append(ArtistPictureFinding(name: request.name, outcome: found.outcome,
                                                     original: found.original?.data, originalURL: found.original?.url,
                                                     sharedTitles: found.sharedTitles))
                pauses = quotaBackoff[...]
                index += 1
                progress?(index, requests.count)
            case .unreachable(let reason):
                findings.append(ArtistPictureFinding(name: request.name, outcome: .failed(reason)))
                return findings
            case .quota:
                // Back off for the whole run, then ask for the same name again.
                guard let pause = pauses.popFirst(), clock.now + pause < deadline else { return findings }
                do { try await Task.sleep(for: pause) } catch { return findings }
            case .timedOut:
                index += 1
                progress?(index, requests.count)
            }
        }
        return findings
    }

    /// How one name ended when it is asked about on its own (`findSingle`).
    public enum Single: Sendable {
        case finding(ArtistPictureFinding)
        /// The name's `perArtist` budget ran out (or the task was cancelled).
        case timedOut
        /// The service kept saying it has had enough, past every back-off.
        case quota
    }

    /// One name, with the same rules and budget as `find`, saying why when
    /// there is no finding: a timeout and a quota are different things to
    /// the background lookup (no photo this time, against try again later).
    public func findSingle(_ request: Request, lane: MusicBrainzGate.Lane = .foreground) async -> Single {
        var pauses = quotaBackoff[...]
        while true {
            switch await bounded(perArtist, { try await self.findOne(request, lane: lane) }) {
            case .finished(let found):
                return .finding(ArtistPictureFinding(name: request.name, outcome: found.outcome,
                                                     original: found.original?.data, originalURL: found.original?.url,
                                                     sharedTitles: found.sharedTitles))
            case .unreachable(let reason):
                return .finding(ArtistPictureFinding(name: request.name, outcome: .failed(reason)))
            case .quota:
                guard let pause = pauses.popFirst() else { return .quota }
                do { try await Task.sleep(for: pause) } catch { return .timedOut }
            case .timedOut:
                return .timedOut
            }
        }
    }

    /// The same finder asking `sources` instead of its own.
    func asking(_ sources: [ArtistPictureSource]) -> ArtistPictureFinder {
        ArtistPictureFinder(sources: sources, fetcher: fetcher, perArtist: perArtist, perRun: perRun,
                            quotaBackoff: quotaBackoff)
    }

    // MARK: - Private

    /// One name's outcome, with the original bytes of a found picture.
    private struct Found: Sendable {
        var outcome: ArtistPictureFinding.Outcome
        var original: (data: Data, url: URL)?
        var sharedTitles: Int?
    }

    private enum Step: Sendable {
        case finished(Found), quota, unreachable(String), timedOut
    }

    /// The run must stop: a quota, or a service that cannot be reached.
    private struct Stop: Error {
        let step: Step
    }

    /// Runs `work` against a timer; whichever ends first wins and the other is cancelled.
    private func bounded(_ budget: Duration,
                         _ work: @escaping @Sendable () async throws -> Found) async -> Step {
        await withTaskGroup(of: Step.self) { group in
            group.addTask {
                do {
                    return .finished(try await work())
                } catch let stop as Stop {
                    return stop.step
                } catch {
                    return .timedOut // cancelled
                }
            }
            group.addTask {
                try? await Task.sleep(for: budget)
                return .timedOut
            }
            let first = await group.next() ?? .timedOut
            group.cancelAll()
            return first
        }
    }

    /// Throws only `Stop` and cancellation.
    private func findOne(_ request: Request, lane: MusicBrainzGate.Lane) async throws -> Found {
        if let url = request.libraryPicture, let picture = Self.libraryPicture(url) {
            return Found(outcome: .found(prepared: picture.prepared, candidate: nil, source: .libraryFolder),
                         original: (picture.data, url))
        }
        var held: [ArtistPictureCandidate] = []
        var failure: String?
        sources: for source in sources {
            var scored: [(candidate: ArtistPictureCandidate, verdict: ArtistPictureVerdict)] = []
            do {
                for var candidate in try await source.candidates(for: request.name, lane: lane)
                where PodBoxArtName.matches(candidate.name, request.name) {
                    if candidate.albumTitles.isEmpty {
                        candidate.albumTitles = try await source.albumTitles(for: candidate, lane: lane)
                    }
                    scored.append((candidate, ArtistPictureMatcher.verdict(
                        candidate, name: request.name, deviceAlbumTitles: request.deviceAlbumTitles)))
                }
            } catch {
                try check(error)
                failure = failure ?? "\(source.id.rawValue) gave an answer CrateDigger could not read"
                continue
            }

            let confident = scored.filter { $0.verdict == .confident }.map(\.candidate)
            held += confident + scored.filter { $0.verdict != .confident }.map(\.candidate)
            switch confident.count {
            case 0:
                continue
            case 1:
                do {
                    let data = try await fetcher.data(from: confident[0].imageURL)
                    if let prepared = ArtistPictureImage.prepare(data) {
                        let shared = ArtistPictureMatcher.sharedTellingTitles(
                            confident[0].albumTitles, with: request.deviceAlbumTitles, name: request.name)
                        return Found(outcome: .found(prepared: prepared, candidate: confident[0], source: source.id),
                                     original: (data, confident[0].imageURL), sharedTitles: shared)
                    }
                } catch {
                    try check(error)
                    failure = failure ?? "the picture from \(source.id.rawValue) did not download"
                }
            default:
                break sources // two acts both look right: the owner decides
            }
        }
        try Task.checkCancellation()
        if let failure { return Found(outcome: .failed(failure)) }
        return Found(outcome: held.isEmpty ? .notFound : .uncertain(Array(held.prefix(Self.maximumUncertain))))
    }

    /// Rethrows what must stop the run (a quota, an unreachable service) or
    /// cancellation; anything else is one name's failure and returns.
    private func check(_ error: Error) throws {
        try Task.checkCancellation()
        if error is CancellationError { throw error }
        guard let source = ArtistPictureSourceError.reading(error) else { return }
        if source == .quota { throw Stop(step: .quota) }
        if source.stopsTheRun {
            let reason: String
            if case .transport(let detail) = source {
                reason = "could not reach the picture service: \(detail)"
            } else {
                reason = "the picture service is not answering"
            }
            throw Stop(step: .unreachable(reason))
        }
    }

    /// A picture file in the owner's library, read on the Mac when it is a
    /// plain file no bigger than a source image may be.
    static func libraryPicture(_ url: URL) -> (data: Data, prepared: Data)? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize,
              size <= ArtistPictureImage.maximumSourceBytes,
              let data = try? Data(contentsOf: url),
              let prepared = ArtistPictureImage.prepare(data)
        else { return nil }
        return (data, prepared)
    }
}
