import Darwin
import Foundation

/// How a device's space is used, by kind. Reading it opens no file and
/// writes nothing.
public struct DeviceSpaceUse: Codable, Equatable, Sendable {
    public let music: Int64
    public let spokenWord: Int64
    public let video: Int64
    /// How many videos are on their shelves.
    public let videos: Int
    /// Everything else in use: pictures, the player's own files, and what the
    /// file system loses to rounding.
    public let other: Int64
    public let free: Int64

    public var total: Int64 { music + spokenWord + video + other + free }

    /// `files`: the catalog's tracks with their sizes on the disk.
    public init(files: [(track: LoadedTrack, bytes: Int64)], videoBytes: Int64, videos: Int,
                capacity: Int64, free: Int64) {
        var music: Int64 = 0, spokenWord: Int64 = 0
        for file in files {
            if Self.isSpokenWord(file.track) { spokenWord += file.bytes } else { music += file.bytes }
        }
        self.music = music
        self.spokenWord = spokenWord
        video = videoBytes
        self.videos = videos
        self.free = free
        other = max(0, capacity - free - music - spokenWord - videoBytes)
    }

    /// nil when the volume does not say how big it is, `isVolumeThere` says it
    /// is gone (asked before and after), or `isCancelled` said to let go of it. Off the main actor: it asks the
    /// size of every file in the catalog.
    public static func measure(volumeRoot: URL, catalog: [LoadedTrack], isVolumeThere: () -> Bool,
                               isCancelled: () -> Bool = { false }) -> DeviceSpaceUse? {
        var root = URL(fileURLWithPath: volumeRoot.path, isDirectory: true)
        root.removeAllCachedResourceValues()
        guard isVolumeThere(), let capacity = (try? root.resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity,
              let free = root.volumeFreeBytes else { return nil }
        let measured = measuredFiles(volumeRoot: root, catalog: catalog, isCancelled: isCancelled)
        guard !isCancelled(), isVolumeThere() else { return nil }
        return DeviceSpaceUse(files: measured.files, videoBytes: measured.videoBytes, videos: measured.videos,
                              capacity: Int64(capacity), free: free)
    }

    static func measuredFiles(volumeRoot: URL, catalog: [LoadedTrack],
                              isCancelled: () -> Bool = { false })
        -> (files: [(track: LoadedTrack, bytes: Int64)], videoBytes: Int64, videos: Int) {
        var counted = Set<String>()
        func key(_ url: URL) -> String { DevicePlayResolver.plainPath(url).precomposedStringWithCanonicalMapping.lowercased() }
        let files = catalog.compactMap { track -> (track: LoadedTrack, bytes: Int64)? in
            guard !isCancelled(), counted.insert(key(track.track.fileURL)).inserted, case .file(let bytes) = entry(track.track.fileURL)
            else { return nil }
            return (track, bytes)
        }
        var videos = 0
        /// Everything on the video shelves, posters included, that is not a track.
        func bytes(in folder: URL) -> Int64 {
            (AppleDoubleSweeper.entryNames(inFolder: folder.path) ?? []).reduce(0) { sum, name in
                guard !isCancelled() else { return sum }
                let child = folder.appendingPathComponent(name)
                switch entry(child) {
                case .file(let size):
                    guard !counted.contains(key(child)) else { return sum }
                    if VideoSourceInfo.fileExtensions.contains(child.pathExtension.lowercased()) { videos += 1 }
                    return sum + size
                case .folder: return sum + bytes(in: child)
                case nil: return sum
                }
            }
        }
        let shelves = [VideoDestination.moviesFolder, VideoDestination.tvFolder, VideoDestination.musicVideosFolder]
        let videoBytes = shelves.reduce(0) { $0 + bytes(in: volumeRoot.appendingPathComponent($1)) }
        return (files, videoBytes, videos)
    }

    private enum Entry {
        case file(Int64), folder
    }

    /// Never follows a link.
    private static func entry(_ url: URL) -> Entry? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .file(Int64(info.st_size))
        case S_IFDIR: return .folder
        default: return nil
        }
    }

    // MARK: - Spoken word

    /// An audiobook or a podcast, as PodBox tells them: by genre, or by a tag
    /// naming the media type. An `.m4b` is a book whatever its tags say.
    static func isSpokenWord(_ track: LoadedTrack) -> Bool {
        if track.track.fileURL.pathExtension.lowercased() == "m4b" { return true }
        let genre = ID3Genre.name(for: track.metadata.genre ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if ["audiobook", "audio book", "spoken word"].contains(where: genre.contains) { return true }
        if ["book", "books", "spoken", "speech", "podcast", "podcasts", "non-music", "nonmusic"].contains(genre)
            || genre.hasPrefix("podcast/") || genre.hasPrefix("podcasts/") { return true }
        return track.metadata.customTagPairs.contains { pair in
            let key = pair.key.lowercased().filter { $0.isLetter || $0.isNumber }
            guard ["mediatype", "itunesmediatype", "stik"].contains(key) else { return false }
            let value = pair.value.lowercased()
            // MP4's numbers for an audiobook and a podcast.
            return ["2", "21"].contains(value) || ["audiobook", "audio book", "podcast"].contains(where: value.contains)
        }
    }
}
