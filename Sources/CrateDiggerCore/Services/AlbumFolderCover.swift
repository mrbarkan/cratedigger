import Foundation

/// The cover pictures an album folder already holds, and the rules for writing
/// one more there without taking anything from the owner.
public enum AlbumFolderCover {
    /// The file names a folder's cover goes by, best first.
    static let names = [
        "cover.jpg", "cover.jpeg", "cover.png",
        "folder.jpg", "folder.jpeg", "folder.png",
        "front.jpg", "front.jpeg", "front.png"
    ]
    /// Where they are looked for, the album folder itself first.
    static let subfolders = ["", "Artwork", "artwork", "Art", "art", "Covers", "covers"]

    public struct Found: Equatable, Sendable {
        /// Longest edge of the largest picture that could be read.
        public var longEdge: Int?
        /// There is a picture (or a folder) that cannot be read, so what it
        /// holds is unknown and it must be taken as a cover.
        public var hasUnreadable = false

        public var isEmpty: Bool { longEdge == nil && !hasUnreadable }
    }

    /// Every picture the app would show as this folder's cover, measured.
    /// Reads image headers, so keep it off the main thread.
    public static func existing(in folder: URL, fileManager: FileManager = .default) -> Found {
        var found = Found()
        for subfolder in subfolders {
            let base = subfolder.isEmpty ? folder : folder.appendingPathComponent(subfolder)
            guard let listing = try? fileManager.contentsOfDirectory(atPath: base.path) else {
                if subfolder.isEmpty { found.hasUnreadable = true }
                continue
            }
            for name in listing where isCoverName(name, inAlbumFolder: subfolder.isEmpty) {
                if let size = ArtworkQuality.pixelSize(ofImageAt: base.appendingPathComponent(name)) {
                    found.longEdge = max(found.longEdge ?? 0, size.longEdge)
                } else {
                    found.hasUnreadable = true
                }
            }
        }
        return found
    }

    private static func isCoverName(_ name: String, inAlbumFolder: Bool) -> Bool {
        let lower = name.lowercased()
        if names.contains(lower) { return true }
        // Windows Media's "AlbumArt_{…}_Large.jpg" and friends.
        return inAlbumFolder && lower.hasPrefix("albumart")
            && ["jpg", "jpeg", "png"].contains((lower as NSString).pathExtension)
    }

    public enum WriteResult: Equatable, Sendable {
        case added
        /// The former `cover.jpg` is in the Trash.
        case replaced
        /// What the album already has stays, and nothing was written.
        case kept
    }

    /// Writes `data` as the folder's `cover.jpg`, but only when it is larger
    /// than every picture the album already has. The folder is looked at again
    /// here, right before the write, since a download takes a while.
    ///
    /// - Parameters:
    ///   - albumLongEdge: the album's art outside these files (embedded, booklet).
    ///   - onlyWhereNone: keep any picture already there, however small.
    ///   - moveToTrash: takes away a `cover.jpg` about to be replaced. When it
    ///     throws, nothing is written.
    public static func write(
        _ data: Data,
        longEdge: Int,
        into folder: URL,
        albumLongEdge: Int?,
        onlyWhereNone: Bool,
        fileManager: FileManager = .default,
        moveToTrash: (URL) throws -> Void
    ) throws -> WriteResult {
        let found = existing(in: folder, fileManager: fileManager)
        guard !found.hasUnreadable, !(onlyWhereNone && found.longEdge != nil) else { return .kept }
        let best = max(found.longEdge ?? 0, albumLongEdge ?? 0)
        guard ArtworkQuality.isUpgrade(from: best, to: longEdge) else { return .kept }

        let old = try fileManager.contentsOfDirectory(atPath: folder.path)
            .first { $0.lowercased() == FolderCoverArtWriter.filename }
        if let old { try moveToTrash(folder.appendingPathComponent(old)) }
        try data.write(to: folder.appendingPathComponent(FolderCoverArtWriter.filename), options: .atomic)
        return old == nil ? .added : .replaced
    }

    /// The folders holding files of more than one album: a `cover.jpg` there
    /// would become every one's cover. Keyed by standardized folder path.
    public static func sharedFolders(in tracks: [LoadedTrack]) -> Set<String> {
        let tracks = LoadedTrack.healingDuplicateIDs(tracks)
        let keys = OutputPathPlanner().albumFolderKeys(for: tracks)
        var albums: [String: Set<AlbumFolderKey>] = [:]
        for loaded in tracks where loaded.track.fileURL.isFileURL {
            guard let key = keys[loaded.track.id] else { continue }
            let folder = loaded.track.fileURL.deletingLastPathComponent().standardizedFileURL.path
            albums[folder, default: []].insert(key)
        }
        return Set(albums.filter { $0.value.count > 1 }.keys)
    }

    /// Whether the names are stand-ins for missing tags, which a cover search
    /// would answer with some unrelated record.
    public static func isPlaceholder(artist: String, album: String) -> Bool {
        func isBlank(_ name: String, or standIn: String) -> Bool {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.caseInsensitiveCompare(standIn) == .orderedSame
        }
        return isBlank(artist, or: "Unknown Artist")
            || isBlank(album, or: OutputPathPlanner.defaultUnknownAlbum)
    }
}
