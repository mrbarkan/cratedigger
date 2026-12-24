import Foundation

public struct Playlist: Identifiable, Codable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public var trackURLs: [URL]

    public init(name: String, trackURLs: [URL] = []) {
        self.name = name
        self.trackURLs = trackURLs
    }
}

public final class PlaylistService {
    private let fileManager: FileManager
    private let playlistsDirectoryURL: URL

    /// `directory` replaces the shared `Application Support/CrateDigger/Playlists`
    /// folder; the debug demo library passes one of its own.
    public init(fileManager: FileManager = .default, directory: URL? = nil) {
        self.fileManager = fileManager
        if let directory {
            self.playlistsDirectoryURL = directory
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let appDirectory = appSupport.appendingPathComponent("CrateDigger", isDirectory: true)
            self.playlistsDirectoryURL = appDirectory.appendingPathComponent("Playlists", isDirectory: true)
        }
        try? fileManager.createDirectory(at: playlistsDirectoryURL, withIntermediateDirectories: true)
    }

    public func listPlaylists() -> [Playlist] {
        guard let contents = try? fileManager.contentsOfDirectory(at: playlistsDirectoryURL, includingPropertiesForKeys: nil) else {
            return []
        }
        
        return contents
            .filter { $0.pathExtension.lowercased() == "m3u" || $0.pathExtension.lowercased() == "m3u8" }
            .compactMap { try? loadPlaylist(from: $0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func loadPlaylist(from url: URL) throws -> Playlist {
        let content = try String(contentsOf: url, encoding: .utf8)
        let name = url.deletingPathExtension().lastPathComponent
        var trackURLs: [URL] = []

        content.enumerateLines { line, _ in
            if let trackURL = Self.entryURL(line) { trackURLs.append(trackURL) }
        }

        return Playlist(name: name, trackURLs: trackURLs)
    }

    public func savePlaylist(_ playlist: Playlist) throws {
        let url = playlistsDirectoryURL.appendingPathComponent(playlist.name).appendingPathExtension("m3u")
        try exportPlaylist(playlist, to: url)
    }

    /// `useTrash` is what the app passes, so a deleted playlist can be put back.
    public func deletePlaylist(name: String, useTrash: Bool = false) throws {
        let url = playlistsDirectoryURL.appendingPathComponent(name).appendingPathExtension("m3u")
        guard fileManager.fileExists(atPath: url.path) else { return }
        if useTrash {
            try fileManager.trashItem(at: url, resultingItemURL: nil)
        } else {
            try fileManager.removeItem(at: url)
        }
    }

    /// Rename a playlist file on disk (`<old>.m3u` → `<new>.m3u`). Throws if the
    /// source is missing or a different playlist already uses the new name.
    public func renamePlaylist(from oldName: String, to newName: String) throws {
        let src = playlistsDirectoryURL.appendingPathComponent(oldName).appendingPathExtension("m3u")
        let dest = playlistsDirectoryURL.appendingPathComponent(newName).appendingPathExtension("m3u")
        guard fileManager.fileExists(atPath: src.path) else { throw CocoaError(.fileNoSuchFile) }

        // On case-insensitive volumes a case-only rename needs a temp hop so the
        // move isn't treated as "destination already exists".
        let caseOnly = oldName.lowercased() == newName.lowercased()
        if !caseOnly && fileManager.fileExists(atPath: dest.path) {
            throw CocoaError(.fileWriteFileExists)
        }
        if caseOnly {
            let tmp = playlistsDirectoryURL.appendingPathComponent(UUID().uuidString).appendingPathExtension("m3u")
            try fileManager.moveItem(at: src, to: tmp)
            try fileManager.moveItem(at: tmp, to: dest)
        } else {
            try fileManager.moveItem(at: src, to: dest)
        }
    }

    /// Follows moved or replaced files in every playlist that names one.
    /// `moves` maps a `TrackStore.key` path to the path that now holds the song.
    ///
    /// Each file keeps its name, order and `#EXTINF` lines. When two entries
    /// come to name the same file, the first stays.
    ///
    /// Returns the names of the playlists that could not be rewritten.
    @discardableResult
    public func repointTracks(_ moves: [String: String]) -> [String] {
        guard !moves.isEmpty,
              let contents = try? fileManager.contentsOfDirectory(
                at: playlistsDirectoryURL, includingPropertiesForKeys: nil)
        else { return [] }

        var failed: [String] = []
        for url in contents where ["m3u", "m3u8"].contains(url.pathExtension.lowercased()) {
            // A file that can't be read isn't listed as a playlist either.
            guard let content = try? String(contentsOf: url, encoding: .utf8),
                  let repointed = Self.repointing(content, moves) else { continue }
            do {
                try repointed.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                AppLog.library.error("A playlist could not follow moved files: \(error.localizedDescription, privacy: .private)")
                failed.append(url.deletingPathExtension().lastPathComponent)
            }
        }
        return failed.sorted()
    }

    /// The M3U text with `moves` applied, or nil when it names none of them.
    private static func repointing(_ content: String, _ moves: [String: String]) -> String? {
        let lines = content.components(separatedBy: "\n")
        let entries = lines.map { line in entryURL(line).map { TrackStore.key(for: $0) } }
        guard entries.contains(where: { $0.map { moves[$0] != nil } ?? false }) else { return nil }

        // Where two different songs come to the same file, one entry is enough.
        var origins: [String: Set<String>] = [:]
        for case let old? in entries { origins[moves[old] ?? old, default: []].insert(old) }

        var output: [String] = []
        var listed = Set<String>()
        for (line, old) in zip(lines, entries) {
            guard let old else {
                output.append(line)
                continue
            }
            let new = moves[old] ?? old
            if (origins[new]?.count ?? 0) > 1, !listed.insert(new).inserted {
                // Its #EXTINF goes with it, or it would describe the next song.
                while output.last?.hasPrefix("#EXTINF") == true { output.removeLast() }
                continue
            }
            if moves[old] == nil {
                output.append(line)
            } else {
                output.append(line.unicodeScalars.last == "\r" ? new + "\r" : new)
            }
        }
        return output.joined(separator: "\n")
    }

    /// The file an M3U line names; nil for a blank or comment line.
    private static func entryURL(_ line: String) -> URL? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        return trimmed.hasPrefix("file://") ? URL(string: trimmed) : URL(fileURLWithPath: trimmed)
    }

    public func exportPlaylist(_ playlist: Playlist, to url: URL) throws {
        var lines = ["#EXTM3U"]
        for trackURL in playlist.trackURLs {
            lines.append(trackURL.path)
        }
        let content = lines.joined(separator: "\n")
        try content.write(to: url, atomically: true, encoding: .utf8)
    }
}

public extension Playlist {
    /// `name` made usable as a playlist's, with " 2", " 3"… after it when
    /// `existing` has it: an import never replaces a playlist.
    static func newName(_ name: String, existing: [String]) -> String {
        var base = name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasPrefix(".") { base.removeFirst() }
        if base.isEmpty { base = "Playlist" }
        var number = 1
        while true {
            let candidate = number == 1 ? base : "\(base) \(number)"
            if case .ok(let free) = CrateNameValidator.validate(candidate, existing: existing) { return free }
            number += 1
        }
    }

    /// `existing` with every new local file in `adding` appended, in the order
    /// given. Entries already in the playlist, repeats within `adding`, and
    /// non-file URLs (a remote stream has no path an M3U can hold) are skipped,
    /// so adding the same album twice is harmless.
    static func appending(_ adding: [URL], to existing: [URL]) -> [URL] {
        var seen = Set(existing.map(\.standardizedFileURL.path))
        var result = existing
        for url in adding where url.isFileURL {
            if seen.insert(url.standardizedFileURL.path).inserted {
                result.append(url)
            }
        }
        return result
    }

    /// A playlist's order *is* its content, so reordering has to be exact.
    ///
    /// Returns `urls` with every entry in `moving` lifted out and reinserted
    /// immediately before `destination`, keeping the moved entries in the order
    /// they appeared. A nil `destination` (or one that is itself being moved)
    /// appends them at the end.
    static func reordered(_ urls: [URL], moving: [URL], before destination: URL?) -> [URL] {
        let movingSet = Set(moving.map(\.standardizedFileURL))
        guard !movingSet.isEmpty else { return urls }

        // Keep the list's own order for the moved run, not the order they were
        // clicked in — a drag of rows 3, 7, 5 lands as 3, 5, 7.
        let lifted = urls.filter { movingSet.contains($0.standardizedFileURL) }
        let remaining = urls.filter { !movingSet.contains($0.standardizedFileURL) }

        guard let destination,
              !movingSet.contains(destination.standardizedFileURL),
              let insertAt = remaining.firstIndex(where: {
                  $0.standardizedFileURL == destination.standardizedFileURL
              })
        else { return remaining + lifted }

        var result = remaining
        result.insert(contentsOf: lifted, at: insertAt)
        return result
    }
}
