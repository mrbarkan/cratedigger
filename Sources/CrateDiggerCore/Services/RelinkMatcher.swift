import Foundation

/// Matches missing-track file URLs to replacements found under a folder the user
/// pointed us at, so a whole moved library can be re-attached in one pick.
///
/// Matching is by filename; the longer the shared *trailing* path, the better
/// the match (`Rock/Album/01.flac` prefers `NewDrive/Rock/Album/01.flac` over
/// `NewDrive/Jazz/Album/01.flac`). The best matches are assigned first, so a
/// track never takes the file another one fits better, and each candidate is
/// claimed at most once. A file name alone is not enough when several library
/// tracks or several candidates carry it ("01.flac"): a wrong guess would play one song under
/// another's tags. Names are compared with case and Unicode form folded, as
/// drives disagree about both.
/// Pure — no disk access; the caller supplies the lists.
public enum RelinkMatcher {

    /// - Parameters:
    ///   - missing: last-known file URLs of the tracks that need re-attaching.
    ///   - candidates: file URLs discovered under the chosen folder.
    ///   - library: the file of every library track, to tell which names are shared.
    ///   - held: files that crates already hold for other tracks. They are never
    ///     candidates. Only pass files that exist.
    /// - Returns: old URL → new URL for every missing file that found a match.
    public static func match(
        missing: [URL],
        candidates: [URL],
        library: [URL] = [],
        held: [URL] = []
    ) -> [URL: URL] {
        let heldKeys = Set(held.map(key))

        var pool: [String: [(url: URL, key: [String])]] = [:]
        var openKeys = Set<[String]>()
        for candidate in candidates {
            let candidateKey = key(candidate)
            guard let name = candidateKey.last, !heldKeys.contains(candidateKey),
                  openKeys.insert(candidateKey).inserted else { continue }
            pool[name, default: []].append((candidate, candidateKey))
        }

        // How many different library files carry each name. A candidate that is
        // also a library path is only staged, and may be the missing file itself
        // at its new place, so it is not another carrier.
        var carriers: [String: Int] = [:]
        for trackKey in Set((library + missing).map(key)).subtracting(openKeys) {
            guard let name = trackKey.last else { continue }
            carriers[name, default: 0] += 1
        }

        var pairs: [(score: Int, old: URL, new: URL)] = []
        for old in missing {
            let oldKey = key(old)
            guard let name = oldKey.last else { continue }
            for candidate in pool[name] ?? [] {
                let score = sharedTrailingCount(oldKey, candidate.key)
                guard score > 1 || (carriers[name] == 1 && pool[name]?.count == 1) else { continue }
                pairs.append((score, old, candidate.url))
            }
        }
        // Path order breaks ties, so a run is repeatable.
        pairs.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.old.path != $1.old.path { return $0.old.path < $1.old.path }
            return $0.new.path < $1.new.path
        }

        var result: [URL: URL] = [:]
        var claimed = Set<URL>()
        for pair in pairs where result[pair.old] == nil && !claimed.contains(pair.new) {
            result[pair.old] = pair.new
            claimed.insert(pair.new)
        }
        return result
    }

    /// Staged entries that stand for the same file as a track just re-linked:
    /// the track takes their place, or the file would be listed twice.
    public static func stagedDuplicates(in staged: [LoadedTrack], of relinked: [LoadedTrack]) -> Set<UUID> {
        let files = Set(relinked.map { key($0.track.fileURL) })
        let ids = Set(relinked.map(\.track.id))
        return Set(staged
            .filter { !ids.contains($0.track.id) && files.contains(key($0.track.fileURL)) }
            .map(\.track.id))
    }

    private static func key(_ url: URL) -> [String] {
        url.standardizedFileURL.pathComponents.map {
            $0.precomposedStringWithCanonicalMapping.lowercased()
        }
    }

    /// Number of path components two keys share, counting from the tail.
    private static func sharedTrailingCount(_ a: [String], _ b: [String]) -> Int {
        var count = 0
        while count < min(a.count, b.count), a[a.count - 1 - count] == b[b.count - 1 - count] {
            count += 1
        }
        return count
    }
}

public extension LoadedTrack {
    /// This record with the audio facts of `fresh`, a read of the file it now
    /// points at. Identity, tags, art and markers stay.
    func takingAudioProperties(of fresh: LoadedTrack) -> LoadedTrack {
        var updated = track
        updated.durationSeconds = fresh.track.durationSeconds
        updated.formatName = fresh.track.formatName
        updated.bitrateKbps = fresh.track.bitrateKbps
        updated.sampleRateHz = fresh.track.sampleRateHz
        updated.bitDepth = fresh.track.bitDepth
        return LoadedTrack(track: updated, metadata: metadata, recordMarkers: recordMarkers)
    }
}
