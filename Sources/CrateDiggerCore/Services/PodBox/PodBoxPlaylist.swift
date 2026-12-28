import Darwin
import Foundation

/// A playlist as PodBox itself writes one: a UTF-8 BOM, then one absolute
/// path a line with the player's volume prefix, and nothing else.
public enum PodBoxPlaylistWriter {
    static let fileExtension = "m3u8"
    private static let bom = Data([0xef, 0xbb, 0xbf])

    /// `relativePaths` are from the volume root; `prefix` is "/<HDD0>".
    public static func render(relativePaths: [String], prefix: String) -> Data {
        relativePaths.reduce(into: bom) { data, path in
            data.append(Data("\(prefix)/\(path.precomposedStringWithCanonicalMapping)\n".utf8))
        }
    }

    /// The first of "Name", "Name (CrateDigger)", "Name (CrateDigger 2)"…
    /// that no `taken` file name has (compared as FAT does). The name is made
    /// FAT-safe and short enough for the player to open in `directory`. nil
    /// when nothing usable is left of `playlistName`.
    public static func fileName(for playlistName: String, taken: Set<String>,
                                directory: String = "Playlists", prefix: String? = nil) -> String? {
        // "~1" reads as a FAT short name, which the write policy refuses.
        let name = playlistName.replacingOccurrences(of: "~(?=[0-9])", with: "-", options: .regularExpression)
        let takenKeys = Set(taken.map { DeviceWritePolicy.key(forRelativePath: $0) })

        for number in 0...takenKeys.count {
            let suffix = number == 0 ? "" : number == 1 ? " (CrateDigger)" : " (CrateDigger \(number))"
            var stem = name
            while true {
                guard let base = FATName.component(stem, extension: nil),
                      let file = FATName.component(base + suffix, extension: fileExtension)
                else { return nil }
                if FATName.fitsPlayerPath(directory.isEmpty ? file : directory + "/" + file, prefix: prefix) {
                    if takenKeys.contains(DeviceWritePolicy.key(forRelativePath: file)) { break }
                    return file
                }
                guard !stem.isEmpty else { return nil }
                stem.removeLast()
            }
        }
        return nil
    }
}

/// A playlist file in the device's playlist folder.
public struct DevicePlaylistFile: Hashable, Sendable {
    public let name: String
    /// From the volume root.
    public let relativePath: String
}

/// Reads the playlists on a device, the player's own included. Never writes.
public enum PodBoxPlaylistReader {
    private static let sizeCap = 4 * 1024 * 1024

    /// The entries as written, without comments. A file without a BOM that is
    /// not UTF-8 is read in the player's default codepage (Latin-1).
    public static func paths(in data: Data) -> [String] {
        var bytes = data
        if bytes.starts(with: [0xef, 0xbb, 0xbf]) { bytes = bytes.dropFirst(3) }
        let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) ?? ""
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            var path = String(line)
            while path.last == " " || path.last == "\t" { path.removeLast() }
            guard !path.isEmpty, !path.hasPrefix("#") else { return nil }
            return path.replacingOccurrences(of: "\\", with: "/")
        }
    }

    /// The player reads a relative entry from the playlist's own folder.
    public static func volumePath(_ line: String, playlistDirectory: String) -> String {
        guard !line.hasPrefix("/") else { return line }
        var parts: [Substring] = []
        for part in "\(playlistDirectory)/\(line)".split(separator: "/") where part != "." {
            if part == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else {
                parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// The `.m3u8` and `.m3u` files directly in the playlist folder, by name.
    public static func files(volumeRoot: URL, playlistDirectory: String,
                             fileManager: FileManager = .default) -> [DevicePlaylistFile] {
        let folder = volumeRoot.appendingPathComponent(playlistDirectory, isDirectory: true)
        let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { file -> DevicePlaylistFile? in
            let parts = file as NSString
            guard ["m3u", "m3u8"].contains(parts.pathExtension.lowercased()), !file.hasPrefix("._") else { return nil }
            return DevicePlaylistFile(name: parts.deletingPathExtension,
                                      relativePath: playlistDirectory.isEmpty ? file : playlistDirectory + "/" + file)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// nil when the file cannot be read or is too large to be a playlist.
    public static func read(_ file: DevicePlaylistFile, volumeRoot: URL) -> [String]? {
        contents(of: volumeRoot.appendingPathComponent(file.relativePath)).map(paths(in:))
    }

    /// The library tracks behind a playlist's entries, in its order, and the
    /// entries no single track answers to.
    public static func tracks(lines: [String], playlistDirectory: String,
                              resolver: DevicePlayResolver) -> (tracks: [LoadedTrack], unmatched: [String]) {
        var tracks: [LoadedTrack] = []
        var unmatched: [String] = []
        for line in lines {
            let path = volumePath(line, playlistDirectory: playlistDirectory)
            if case .matched(let track) = resolver.match(devicePath: path, lengthMS: 0) {
                tracks.append(track)
            } else {
                unmatched.append(line)
            }
        }
        return (tracks, unmatched)
    }

    /// A regular file of playlist size only, so a pipe cannot block the read.
    static func contents(of url: URL) -> Data? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= sizeCap
        else { return nil }
        return try? Data(contentsOf: url)
    }
}
