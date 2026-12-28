import Foundation

/// One line of the player's `playback.log`: a track it finished, was skipped
/// out of, or was playing when it stopped. PodBox writes
/// `timestamp:elapsed:length:path` when a track ends for any reason, once at
/// least half a second in, and nothing on the line says which reason it was.
public struct PlayLogEntry: Hashable, Sendable {
    /// The whole line, without its line break. What makes this play itself.
    public let text: String
    /// The player's wall clock when the track ended, as an epoch. See `PlayerClock`.
    public let timestamp: Int
    /// Where the track was when it ended, not how long it was listened to: a
    /// track resumed half way in and played out reads as all of it. Never
    /// above `lengthMS`, when there is one.
    public let elapsedMS: Int
    /// The track's length. 0 when the player did not know it.
    public let lengthMS: Int
    /// As the player spells it, volume prefix included (`/<HDD0>/Music/...`).
    public let path: String

    public init(text: String, timestamp: Int, elapsedMS: Int, lengthMS: Int, path: String) {
        self.text = text
        self.timestamp = timestamp
        self.elapsedMS = lengthMS > 0 ? min(elapsedMS, lengthMS) : elapsedMS
        self.lengthMS = lengthMS
        self.path = path
    }
}

public enum PlaybackLogParser {
    /// Longer than any line the player writes (its paths stop at 260 bytes).
    static let maxLineBytes = 64 * 1024

    /// The plays in one log file, in order. Lines starting "#" (one per boot)
    /// and blank lines are skipped. Only the first three colons separate, so
    /// a path may hold more. A last line with no line break was cut off, and
    /// is left for the import that finds it whole.
    public static func entries(in data: Data) -> (entries: [PlayLogEntry], malformed: Int) {
        var entries: [PlayLogEntry] = []
        var malformed = 0
        let lines = data.split(separator: 0x0a, omittingEmptySubsequences: false).dropLast()
        for var line in lines {
            while line.last == 0x0d { line = line.dropLast() }
            guard let first = line.first, first != UInt8(ascii: "#") else { continue }
            if line.count <= maxLineBytes, let entry = entry(String(decoding: line, as: UTF8.self)) {
                entries.append(entry)
            } else {
                malformed += 1
            }
        }
        return (entries, malformed)
    }

    /// The log's files among `names`, oldest first: `playback_0001.log` and
    /// up by number, then the live `playback.log`. The player renames a log
    /// past 511 KB to one more than the highest number there.
    public static func orderedLogNames(_ names: [String]) -> [String] {
        let live = names.filter { $0.lowercased() == "playback.log" }
        let numbered = names.compactMap { name -> (number: Int, name: String)? in
            let lower = name.lowercased()
            guard lower.hasPrefix("playback_"), lower.hasSuffix(".log") else { return nil }
            return number(lower.dropFirst("playback_".count).dropLast(".log".count)).map { ($0, name) }
        }
        return numbered.sorted { ($0.number, $0.name) < ($1.number, $1.name) }.map(\.name) + live
    }

    private static func entry(_ text: String) -> PlayLogEntry? {
        let parts = text.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4, let timestamp = number(parts[0]), let elapsed = number(parts[1]),
              let length = number(parts[2]), !parts[3].isEmpty
        else { return nil }
        return PlayLogEntry(text: text, timestamp: timestamp, elapsedMS: elapsed, lengthMS: length,
                            path: String(parts[3]))
    }

    /// Digits and nothing else: `Int` alone would take a sign.
    private static func number(_ text: Substring) -> Int? {
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text)
    }
}

/// Everything the player's log files held when they were read.
public struct PlaybackLog: Sendable, Equatable {
    /// Oldest file first, in the order written.
    public let entries: [PlayLogEntry]
    /// Lines that are not plays and not comments.
    public let malformed: Int
    /// Log files that were there but not read to their end, by name: the
    /// import is not everything, and a message should say so.
    public let unread: [String]

    public init(entries: [PlayLogEntry], malformed: Int = 0, unread: [String] = []) {
        self.entries = entries
        self.malformed = malformed
        self.unread = unread
    }
}

/// Reads the log off a mounted player, under the probe's rules: regular files
/// only, opened for reading, never more than a fixed number of bytes. Nothing
/// is renamed, emptied or deleted; the player keeps its own history.
///
/// Only `playback.log` and its numbered copies. `/.scrobbler.log` holds the
/// same plays again when the player is set to last.fm (it writes both), so
/// reading it too would count each of them twice.
public enum PlaybackLogReader {
    static let folder = ".rockbox/library/user"
    /// Per file. The player starts a new one at its next boot past 511 KB.
    static let fileCap = 4 * 1024 * 1024
    /// For all of them together, the newest first.
    static let totalCap = 64 * 1024 * 1024

    /// nil when the player has written no log.
    public static func read(volumeRoot: URL, fileManager: FileManager = .default) -> PlaybackLog? {
        read(volumeRoot: volumeRoot, fileCap: fileCap, totalCap: totalCap, fileManager: fileManager)
    }

    static func read(volumeRoot: URL, fileCap: Int, totalCap: Int, fileManager: FileManager = .default) -> PlaybackLog? {
        let folder = volumeRoot.appendingPathComponent(folder, isDirectory: true)
        // A folder whose real path leaves the volume (a symlink) is not read.
        guard DeviceWritePolicy.relativePath(of: folder, under: volumeRoot) != nil,
              let found = try? fileManager.contentsOfDirectory(atPath: folder.path)
        else { return nil }
        let names = PlaybackLogParser.orderedLogNames(found)
        guard !names.isEmpty else { return nil }

        var files: [(entries: [PlayLogEntry], malformed: Int)] = []
        var unread: [String] = []
        var room = totalCap
        for name in names.reversed() {
            let cap = min(fileCap, room)
            // One byte over the cap tells a file that fits from one that does not.
            guard cap > 0, let data = DeviceFirmwareProbe.readCapped(folder.appendingPathComponent(name),
                                                                    cap: cap + 1, fileManager: fileManager)
            else {
                unread.append(name)
                continue
            }
            if data.count > cap { unread.append(name) }
            room -= min(data.count, cap)
            files.append(PlaybackLogParser.entries(in: data.prefix(cap)))
        }
        return PlaybackLog(entries: files.reversed().flatMap(\.entries),
                           malformed: files.reduce(0) { $0 + $1.malformed },
                           unread: unread.reversed())
    }
}
