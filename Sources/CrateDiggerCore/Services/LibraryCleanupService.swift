import CryptoKit
import Foundation

public enum DuplicateScanMode: String, Sendable {
    /// Same recording AND same (normalized) album tag — re-rips/re-encodes of
    /// one release. A missing album tag on one copy drops the pair out of
    /// strict; documented ceiling.
    case strict
    /// Same recording anywhere in the library (album + compilation copies).
    case broad
}

public struct DuplicateGroup: Sendable, Identifiable, Hashable {
    public var id: String { bestTrack.track.id.uuidString }
    public let bestTrack: LoadedTrack
    public let worstTracks: [LoadedTrack]
    /// The copies differ in words that can name another recording (mono,
    /// stereo, deluxe, an edition), so only the owner can say which to lose.
    public let needsReview: Bool
    /// Paths of members whose file is gone while their drive is connected.
    public let missingPaths: Set<String>
    /// Other library paths that reach the same file as a member, by the
    /// member's path: one folder filed under two spellings or through a link.
    public let aliasPaths: [String: [String]]

    public init(
        bestTrack: LoadedTrack,
        worstTracks: [LoadedTrack],
        needsReview: Bool = false,
        missingPaths: Set<String> = [],
        aliasPaths: [String: [String]] = [:]
    ) {
        self.bestTrack = bestTrack
        self.worstTracks = worstTracks
        self.needsReview = needsReview
        self.missingPaths = missingPaths
        self.aliasPaths = aliasPaths
    }

    /// Best first.
    public var members: [LoadedTrack] { [bestTrack] + worstTracks }

    /// What is ticked for the Trash until the owner says otherwise.
    public var defaultTickedPaths: Set<String> {
        needsReview ? [] : Set(worstTracks.map { TrackStore.key(for: $0.track.fileURL) })
    }
}

/// The owner's ticks in the duplicates list, kept apart from the defaults so a
/// rescan can rebuild the groups without losing what was chosen.
public struct DuplicateTicks: Equatable, Sendable {
    private struct Choice: Equatable, Sendable {
        let ticked: Bool
        let madeOnBest: Bool
    }

    private var choices: [String: Choice] = [:]

    public init() {}

    public mutating func set(_ ticked: Bool, path: String, in groups: [DuplicateGroup]) {
        let isBest = groups.contains { TrackStore.key(for: $0.bestTrack.track.fileURL) == path }
        choices[path] = Choice(ticked: ticked, madeOnBest: isBest)
    }

    /// The paths ticked among `groups`. A best copy is ticked only if the owner
    /// ticked it while it was the best one: a tick made on a lesser copy must
    /// not follow the file to the top.
    public func ticked(in groups: [DuplicateGroup]) -> Set<String> {
        var result = Set<String>()
        for group in groups {
            let defaults = group.defaultTickedPaths
            for (index, member) in group.members.enumerated() {
                let path = TrackStore.key(for: member.track.fileURL)
                let choice = choices[path]
                let ticked = index == 0
                    ? choice.map { $0.ticked && $0.madeOnBest } ?? false
                    : choice?.ticked ?? defaults.contains(path)
                if ticked { result.insert(path) }
            }
        }
        return result
    }
}

/// What TRASH SELECTED is going to do, decided before anything is touched.
public struct DuplicateTrashPlan: Sendable {
    public enum SkipReason: Equatable, Sendable {
        case driveDisconnected
        case keptCopyUnavailable
        case libraryChanged
        case sameFileAsKeptCopy

        public var message: String {
            switch self {
            case .driveDisconnected:
                return "Its drive is not connected. Reconnect it and scan again."
            case .keptCopyUnavailable:
                return "None of the copies to be kept can be found. Reconnect the drive or restore a file, then scan again."
            case .libraryChanged:
                return "The library changed since the scan. Scan again and check the group."
            case .sameFileAsKeptCopy:
                return "It is the same file as the copy being kept, so it was left in place."
            }
        }
    }

    public struct Skipped: Equatable, Sendable {
        public let path: String
        public let reason: SkipReason
    }

    /// Current records of the files to move to the Trash.
    public let trash: [LoadedTrack]
    /// Old path to the current record of the copy kept in its place.
    public let repoint: [String: LoadedTrack]
    /// Ticked entries whose file is already gone: nothing to trash.
    public let deadPaths: Set<String>
    /// Other library paths that die with a trashed file, by its path.
    public let aliasPaths: [String: [String]]
    public let skipped: [Skipped]
    /// Songs that would have no copy left in the library.
    public let songsLosingEveryCopy: Int

    /// What to repoint and then purge once the Trash has taken `trashed`. A
    /// file that could not be trashed keeps its entry, crates and history.
    public func changes(
        afterTrashing trashed: [LoadedTrack]
    ) -> (repoint: [String: LoadedTrack], purge: Set<String>) {
        var purge = deadPaths
        for track in trashed {
            let path = TrackStore.key(for: track.track.fileURL)
            purge.insert(path)
            purge.formUnion(aliasPaths[path] ?? [])
        }
        return (repoint.filter { purge.contains($0.key) }, purge)
    }
}

public struct TrashOutcome: Sendable {
    public struct Failure: Sendable {
        public let track: LoadedTrack
        /// The system's words.
        public let message: String
    }

    public var trashed: [LoadedTrack] = []
    /// Gone before we got there, with the drive connected.
    public var alreadyGone: [LoadedTrack] = []
    /// On a drive that is not connected: left alone.
    public var offline: [LoadedTrack] = []
    public var failed: [Failure] = []
}

public struct CopyOutcome: Equatable, Sendable {
    public let copied: Int
    /// Sources with no file to copy.
    public let missing: [URL]
}

public enum LibraryCleanupError: LocalizedError, Equatable {
    case driveDisconnected(volume: String)

    public var errorDescription: String? {
        switch self {
        case .driveDisconnected(let volume):
            return "The drive “\(volume)” is not connected. Reconnect it and try again."
        }
    }
}

public final class LibraryCleanupService {
    private let fileManager: FileManager
    private let isVolumeMounted: (String) -> Bool

    public init(
        fileManager: FileManager = .default,
        isVolumeMounted: @escaping (String) -> Bool = {
            FileManager.default.fileExists(atPath: "/Volumes/\($0)")
        }
    ) {
        self.fileManager = fileManager
        self.isVolumeMounted = isVolumeMounted
    }

    // MARK: - Files

    private enum FileState {
        case present, missing, offline
    }

    private func state(of url: URL) -> FileState {
        if let volume = LibraryLocation.volumeName(of: url), !isVolumeMounted(volume) { return .offline }
        return fileManager.fileExists(atPath: url.path) ? .present : .missing
    }

    /// Which file on disk a path reaches. Paths alone cannot tell: drives ignore
    /// case, and a linked folder gives one file two addresses.
    private struct FileID: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    private static func fileID(_ url: URL) -> FileID? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return FileID(device: info.st_dev, inode: info.st_ino)
    }

    // MARK: - Duplicate match normalization

    /// Decoration tails that don't change the recording. Word-bounded so
    /// "mono" never matches "Monochrome". A bracket group is only stripped
    /// when it contains a decoration keyword AND no different-recording
    /// marker — "(Live Remastered Version)" survives whole: a missed dup
    /// (false negative) is cheaper than trashing a distinct recording.
    private static let decorationKeywords = try! NSRegularExpression(
        pattern: "\\b(remaster(ed)?|reissued?|explicit|deluxe|anniversary|editions?|bonus|mono|stereo)\\b",
        options: [.caseInsensitive]
    )
    /// The decorations that can also name a different recording or pressing.
    private static let variantKeywords = try! NSRegularExpression(
        pattern: "\\b(deluxe|anniversary|edition|bonus|mono|stereo)(?=s?\\b)",
        options: [.caseInsensitive]
    )
    private static let protectedKeywords = try! NSRegularExpression(
        pattern: "\\b(live|mix|remix|edit|demo|acoustic|instrumental|dub|session)\\b",
        options: [.caseInsensitive]
    )
    private static let bracketGroup = try! NSRegularExpression(
        pattern: "[\\(\\[][^\\)\\]]*[\\)\\]]"
    )
    private static let featuringToken = try! NSRegularExpression(
        pattern: "\\b(featuring|feat\\.|ft\\.)",
        options: [.caseInsensitive]
    )

    static func normalizeForMatch(_ raw: String) -> String {
        var s = raw.lowercased()

        // Strip decoration-only bracket groups, back to front so ranges stay valid.
        let groups = Self.bracketGroup.matches(in: s, range: NSRange(s.startIndex..., in: s))
        for match in groups.reversed() {
            guard let range = Range(match.range, in: s) else { continue }
            let content = String(s[range])
            let contentRange = NSRange(content.startIndex..., in: content)
            let isDecoration = Self.decorationKeywords.firstMatch(in: content, range: contentRange) != nil
            let isProtected = Self.protectedKeywords.firstMatch(in: content, range: contentRange) != nil
            if isDecoration && !isProtected {
                s.replaceSubrange(range, with: " ")
            }
        }

        s = Self.featuringToken.stringByReplacingMatches(
            in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "feat"
        )
        s = String(s.map { $0.isLetter || $0.isNumber || $0 == " " ? $0 : " " })
        return s.split(separator: " ").joined(separator: " ")
    }

    /// nil when the title normalizes to nothing — untitled tracks never group.
    static func duplicateMatchKey(artist: String, title: String) -> String? {
        let cleanTitle = normalizeForMatch(title)
        guard !cleanTitle.isEmpty else { return nil }
        return normalizeForMatch(artist) + " :: " + cleanTitle
    }

    public func findDeadTracks(in index: LibraryIndex) -> [LoadedTrack] {
        return index.allTracks.filter { track in
            !fileManager.fileExists(atPath: track.track.fileURL.path)
        }
    }

    /// One file of the library, as the scan found it on disk.
    private struct Copy {
        let loaded: LoadedTrack
        let path: String
        let isPresent: Bool
        /// 0 when unreadable or gone.
        let size: Int64
    }

    // ponytail: metadata + duration matching only. If re-encodes with rewritten
    // tags still slip through, the upgrade path is AudioFingerprintService
    // (fpcalc), cached by path+mtime. Not the bundled ffmpeg: it is built
    // without libchromaprint, so `-f chromaprint` does not exist there.
    public func findDuplicates(
        in index: LibraryIndex,
        mode: DuplicateScanMode = .strict,
        ignoring ignoredSignatures: Set<String> = []
    ) -> [DuplicateGroup] {
        // Tracks inside a grouped release are fenced off from the other
        // pressings: a JP and a US pressing of one album are not duplicates
        // of each other. The fence is the exact tag set rather than the
        // pressing itself, so two pressings whose files carry identical tags
        // (one rip filed in two folders) still surface.
        // ponytail: same pressing, differently tagged copies no longer pair;
        // key on the pressing id as well if that ever bites.
        var inVersionGroup: Set<UUID> = []
        for album in index.allAlbums where album.isVersionGroup {
            for version in album.versions ?? [] {
                for loaded in version.tracks {
                    inVersionGroup.insert(loaded.track.id)
                }
            }
        }

        let (copies, aliasPaths) = copiesOnDisk(index.allTracks)

        var grouped: [String: [Copy]] = [:]
        for copy in copies {
            let track = copy.loaded.track
            guard var key = Self.duplicateMatchKey(artist: track.artist, title: track.title) else { continue }
            if mode == .strict {
                key += " @@ " + Self.normalizeForMatch(track.album)
            }
            if inVersionGroup.contains(track.id) {
                key += " :: " + Self.exactTagFence(copy.loaded)
            }
            grouped[key, default: []].append(copy)
        }

        var duplicateGroups: [DuplicateGroup] = []
        for (_, candidates) in grouped where candidates.count > 1 {
            for cluster in Self.clusters(candidates, mode: mode)
            where cluster.count > 1 && cluster.contains(where: \.isPresent) {
                let ranked = Self.ranked(cluster)
                let group = DuplicateGroup(
                    bestTrack: ranked[0].loaded,
                    worstTracks: ranked.dropFirst().map(\.loaded),
                    needsReview: Set(cluster.map { Self.variantWords($0.loaded.track) }).count > 1,
                    missingPaths: Set(cluster.filter { !$0.isPresent }.map(\.path)),
                    aliasPaths: aliasPaths.filter { alias in cluster.contains { $0.path == alias.key } }
                )
                guard !ignoredSignatures.contains(Self.signature(for: group)) else { continue }
                duplicateGroups.append(group)
            }
        }
        return duplicateGroups.sorted {
            $0.bestTrack.track.title.localizedCaseInsensitiveCompare($1.bestTrack.track.title) == .orderedAscending
        }
    }

    /// The library's files that can take part: one entry per file on disk, none
    /// on a disconnected drive. The other paths reaching a file are returned by
    /// the path of the entry that stands for it.
    private func copiesOnDisk(_ tracks: [LoadedTrack]) -> (copies: [Copy], aliasPaths: [String: [String]]) {
        var copies: [Copy] = []
        var sameFile: [FileID: [(copy: Copy, isLink: Bool)]] = [:]
        var seen = Set<String>()
        for loaded in tracks {
            let url = loaded.track.fileURL
            let path = TrackStore.key(for: url)
            guard seen.insert(path).inserted else { continue }
            let state = state(of: url)
            guard state != .offline else { continue }
            let attributes = try? fileManager.attributesOfItem(atPath: url.path)
            let copy = Copy(
                loaded: loaded, path: path, isPresent: state == .present,
                size: attributes?[.size] as? Int64 ?? 0)
            if let id = Self.fileID(url) {
                let isLink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
                sameFile[id, default: []].append((copy, isLink))
            } else {
                copies.append(copy)
            }
        }

        var aliasPaths: [String: [String]] = [:]
        for entries in sameFile.values {
            // A real file stands for its links: trashing a link frees nothing.
            let sorted = entries.sorted { ($0.isLink ? 1 : 0, $0.copy.path) < ($1.isLink ? 1 : 0, $1.copy.path) }
            copies.append(sorted[0].copy)
            if sorted.count > 1 {
                aliasPaths[sorted[0].copy.path] = sorted.dropFirst().map(\.copy.path)
            }
        }
        return (copies.sorted { $0.path < $1.path }, aliasPaths)
    }

    /// Splits tracks sharing a match key into sets that are the same recording.
    private static func clusters(_ copies: [Copy], mode: DuplicateScanMode) -> [[Copy]] {
        // Within one release, two different numbers are two different tracks.
        // A missing number says nothing either way.
        func numbersAgree(_ cluster: [Copy], _ copy: Copy) -> Bool {
            guard mode == .strict else { return true }
            func agree(_ a: Int?, _ b: Int?) -> Bool { a == nil || b == nil || a == b }
            return cluster.allSatisfy {
                agree($0.loaded.track.trackNumber, copy.loaded.track.trackNumber)
                    && agree($0.loaded.track.discNumber, copy.loaded.track.discNumber)
            }
        }
        func split(_ copies: [Copy], joining fits: (_ cluster: [Copy], _ copy: Copy) -> Bool) -> [[Copy]] {
            var clusters: [[Copy]] = []
            for copy in copies {
                if let i = clusters.firstIndex(where: { fits($0, copy) && numbersAgree($0, copy) }) {
                    clusters[i].append(copy)
                } else {
                    clusters.append([copy])
                }
            }
            return clusters
        }

        // With no artist and no album, the title is usually just the file name
        // ("Track 01"), so only an identical byte size proves anything.
        func isUntagged(_ copy: Copy) -> Bool {
            normalizeForMatch(copy.loaded.track.artist).isEmpty
                && normalizeForMatch(copy.loaded.track.album).isEmpty
        }
        func duration(_ copy: Copy) -> Double { copy.loaded.track.durationSeconds }

        let tagged = copies.filter { !isUntagged($0) }
        // Within 2 s of the shortest, so a run of close lengths cannot chain
        // very different ones together.
        let timed = tagged.filter { duration($0) > 0 }.sorted { duration($0) < duration($1) }
        var result = split(timed) { duration($1) - duration($0[0]) <= 2.0 }
        // An unknown duration cannot be time-checked: an identical byte size
        // stands in (the " (1)" double import). Size 0 is no evidence.
        for unverified in [tagged.filter { duration($0) <= 0 }, copies.filter(isUntagged)] {
            result += split(unverified.filter { $0.size > 0 }) { $0[0].size == $1.size }
        }
        return result
    }

    private static func variantWords(_ track: AudioTrack) -> Set<String> {
        let text = track.title + " " + track.album
        let matches = variantKeywords.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return Set(matches.compactMap { Range($0.range, in: text).map { text[$0].lowercased() } })
    }

    /// Best first: a file that is there, then the quality tier with DSD on top,
    /// then the finer detail, then size.
    private static func ranked(_ cluster: [Copy]) -> [Copy] {
        // A bit depth that was never read is unknown, not shallow, so depth
        // only decides when every lossless copy has one.
        let comparesDepth = cluster.allSatisfy { !AudioQuality.wantsBitDepth($0.loaded.track) }

        func score(_ copy: Copy) -> [Int64] {
            let track = copy.loaded.track
            let quality = AudioQuality.of(track)
            let format = (track.formatName ?? "").lowercased()
            let isDSD = quality == .hiRes
                && (format.hasPrefix("dsd") || ["dsf", "dff"].contains(track.fileURL.pathExtension.lowercased()))
            let tier = isDSD ? -1 : quality.rank
            let bitrate = Int64(track.bitrateKbps ?? 0)
            let sampleRate = Int64(track.sampleRateHz ?? 0)

            let detail: [Int64]
            if isDSD {
                // "DSD128" over "DSD64": the recorded sample rate may be the
                // bit rate or the byte rate, so it does not compare.
                detail = [Int64(format.dropFirst(3)) ?? 0, bitrate]
            } else if quality == .hiRes || quality == .lossless {
                detail = [comparesDepth ? Int64(track.bitDepth ?? 0) : 0, sampleRate, bitrate]
            } else {
                detail = [bitrate, sampleRate]
            }
            return [copy.isPresent ? 1 : 0, Int64(-tier)] + detail + [copy.size]
        }

        return cluster
            .map { (copy: $0, score: score($0)) }
            .sorted {
                $0.score == $1.score
                    ? $0.copy.path < $1.copy.path
                    : $1.score.lexicographicallyPrecedes($0.score)
            }
            .map(\.copy)
    }

    // MARK: - Trash plan

    /// Decides what TRASH SELECTED does, from the disk and the library as they
    /// are now rather than as the scan saw them.
    ///
    /// - Parameters:
    ///   - ticked: the paths ticked for the Trash (`DuplicateTicks.ticked`).
    ///   - currentRecord: the library's record for a path now, nil if it has none.
    public func planTrash(
        groups: [DuplicateGroup],
        ticked: Set<String>,
        currentRecord: (String) -> LoadedTrack?
    ) -> DuplicateTrashPlan {
        var trash: [LoadedTrack] = []
        var repoint: [String: LoadedTrack] = [:]
        var deadPaths = Set<String>()
        var aliasPaths: [String: [String]] = [:]
        var skipped: [DuplicateTrashPlan.Skipped] = []
        var songsLosingEveryCopy = 0

        for group in groups {
            let paths = group.members.map { TrackStore.key(for: $0.track.fileURL) }
            let chosen = paths.filter(ticked.contains)
            guard !chosen.isEmpty else { continue }
            func skip(_ paths: [String], _ reason: DuplicateTrashPlan.SkipReason) {
                skipped += paths.map { DuplicateTrashPlan.Skipped(path: $0, reason: reason) }
            }

            let records = paths.compactMap(currentRecord)
            guard records.count == paths.count else {
                skip(chosen, .libraryChanged)
                continue
            }
            let members = zip(paths, records).map {
                (path: $0, record: $1, state: state(of: $1.track.fileURL))
            }
            let kept = members.filter { !ticked.contains($0.path) }
            let keeper = kept.first { $0.state == .present }
            // The owner meant to keep a copy and there is none to keep.
            guard keeper != nil || kept.isEmpty else {
                skip(chosen, .keptCopyUnavailable)
                continue
            }
            let keptFiles = Set(kept.compactMap { Self.fileID($0.record.track.fileURL) })

            var everyCopyGoes = kept.isEmpty
            for member in members where ticked.contains(member.path) {
                switch member.state {
                case .offline:
                    skip([member.path], .driveDisconnected)
                    everyCopyGoes = false
                    continue
                case .missing:
                    deadPaths.insert(member.path)
                case .present:
                    let file = Self.fileID(member.record.track.fileURL)
                    if let file, keptFiles.contains(file) {
                        skip([member.path], .sameFileAsKeptCopy)
                        continue
                    }
                    trash.append(member.record)
                    let aliases = (group.aliasPaths[member.path] ?? []).filter { alias in
                        currentRecord(alias).map { Self.fileID($0.track.fileURL) == file } ?? false
                    }
                    if !aliases.isEmpty { aliasPaths[member.path] = aliases }
                    for alias in aliases { repoint[alias] = keeper?.record }
                }
                repoint[member.path] = keeper?.record
            }
            if everyCopyGoes { songsLosingEveryCopy += 1 }
        }

        return DuplicateTrashPlan(
            trash: trash, repoint: repoint, deadPaths: deadPaths, aliasPaths: aliasPaths,
            skipped: skipped, songsLosingEveryCopy: songsLosingEveryCopy)
    }

    /// The tags as written, untouched by `normalizeForMatch`: what a user
    /// means by "the exact same metadata".
    static func exactTagFence(_ loaded: LoadedTrack) -> String {
        let t = loaded.track
        let m = loaded.metadata
        return [t.title, t.artist, t.album, m.albumArtist ?? "", m.genre ?? "",
                t.year.map(String.init) ?? "", t.trackNumber.map(String.init) ?? "",
                t.discNumber.map(String.init) ?? ""].joined(separator: "\u{1F}")
    }

    /// Stable identity for "this exact set of files is not a duplicate":
    /// SHA-256 over the sorted member paths. Membership changes → new
    /// signature → the group resurfaces for review. Intended.
    public static func signature(for group: DuplicateGroup) -> String {
        let joined = ([group.bestTrack] + group.worstTracks)
            .map { $0.track.fileURL.standardizedFileURL.path }
            .sorted()
            .joined(separator: "\n")
        return SHA256.hash(data: Data(joined.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    // MARK: - Trash and copy

    /// Moves each file on its own, so one that is locked, or on a volume with
    /// no Trash, does not stop the rest or hide what already moved.
    public func trashTracks(_ tracks: [LoadedTrack], useTrash: Bool = true) -> TrashOutcome {
        var outcome = TrashOutcome()
        for track in tracks {
            let url = track.track.fileURL
            switch state(of: url) {
            case .offline:
                outcome.offline.append(track)
            case .missing:
                outcome.alreadyGone.append(track)
            case .present:
                do {
                    try remove(url, useTrash: useTrash)
                    outcome.trashed.append(track)
                } catch {
                    outcome.failed.append(.init(track: track, message: error.localizedDescription))
                }
            }
        }
        return outcome
    }

    /// For callers acting on one file or album as a whole: throws at the first
    /// problem. Nothing is touched when any file is on a disconnected drive,
    /// because the caller forgets every track it passed.
    public func deleteTracks(_ tracks: [LoadedTrack], useTrash: Bool = true) throws {
        for track in tracks where state(of: track.track.fileURL) == .offline {
            throw LibraryCleanupError.driveDisconnected(
                volume: LibraryLocation.volumeName(of: track.track.fileURL) ?? "")
        }
        for track in tracks {
            let url = track.track.fileURL
            if fileManager.fileExists(atPath: url.path) {
                try remove(url, useTrash: useTrash)
            }
        }
    }

    private func remove(_ url: URL, useTrash: Bool) throws {
        if useTrash {
            try fileManager.trashItem(at: url, resultingItemURL: nil)
        } else {
            try fileManager.removeItem(at: url)
        }
    }

    /// Copies what is there and reports what is not. A destination that cannot
    /// be written still throws.
    @discardableResult
    public func copyTracks(_ tracks: [LoadedTrack], to destinationFolder: URL) throws -> CopyOutcome {
        if !fileManager.fileExists(atPath: destinationFolder.path) {
            try fileManager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        }

        var copied = 0
        var missing: [URL] = []
        for track in tracks {
            let source = track.track.fileURL
            guard fileManager.fileExists(atPath: source.path) else {
                missing.append(source)
                continue
            }
            let dest = destinationFolder.appendingPathComponent(source.lastPathComponent)

            // Check for name collision
            var attempt = 1
            var uniqueDest = dest
            while fileManager.fileExists(atPath: uniqueDest.path) {
                let ext = source.pathExtension
                let base = source.deletingPathExtension().lastPathComponent
                uniqueDest = destinationFolder.appendingPathComponent("\(base) (\(attempt)).\(ext)")
                attempt += 1
            }

            try fileManager.copyItem(at: source, to: uniqueDest)
            copied += 1
        }
        return CopyOutcome(copied: copied, missing: missing)
    }
}
