import Foundation

public enum DevicePlayMatch: Sendable, Equatable {
    case matched(LoadedTrack)
    /// Not on the device any more, or nothing in the library has its tags.
    case unmatched
    /// Several library tracks fit equally well.
    case ambiguous
}

/// Finds the library track behind a path in the player's log. The device's
/// catalog says what tags the file at that path has, and the tags decide:
/// album, slot and title must all agree. The journal's note of which library
/// file was sent there only chooses between tracks the tags already accept,
/// so a stale one can never credit a play to the wrong track.
///
/// Reads nothing from disk. Reconciling a whole library's albums takes a
/// moment, so build it off the main actor.
public struct DevicePlayResolver: Sendable {
    /// How far a track's length may be from the logged one and still be it.
    static let lengthTolerance: TimeInterval = 2

    private struct Song: Hashable {
        let album: DeviceAlbumIdentity
        let title: String
    }

    private let pathPrefix: String?
    private let hints: [String: String]
    private var deviceSongs: [String: (song: Song, slot: DeviceTrackSlot)] = [:]
    private var librarySongs: [Song: [LoadedTrack]] = [:]

    /// - `library`: every track in it, as All Records lists them. Never the
    ///   index on screen, which is one source's, and may be the device's own.
    /// - `pathPrefix`: the volume prefix the player writes (`DeviceFirmware.playerPathPrefix`).
    /// - `hints`: `DeviceWriteJournal.libraryPathHints(volumeUUID:)`.
    public init(catalog: [LoadedTrack], library: [LoadedTrack], mountRoot: URL, pathPrefix: String?,
                hints: [String: String] = [:]) {
        self.pathPrefix = pathPrefix
        self.hints = hints

        let onDevice = DeviceTrackIdentity.uniqueByPath(catalog)
        let deviceAlbums = DeviceAlbumIdentity.identities(for: onDevice)
        let root = Self.plainPath(mountRoot) + "/"
        for track in onDevice {
            let path = Self.plainPath(track.track.fileURL)
            guard path.hasPrefix(root), let album = deviceAlbums[track.track.id] else { continue }
            let key = DeviceWritePolicy.key(forRelativePath: String(path.dropFirst(root.count)))
            deviceSongs[key] = (Song(album: album, title: DeviceTrackIdentity.foldedTitle(track)), DeviceTrackSlot(track))
        }

        let inLibrary = DeviceTrackIdentity.uniqueByPath(library.filter { $0.track.fileURL.isFileURL })
        let libraryAlbums = DeviceAlbumIdentity.identities(for: inLibrary)
        for track in inLibrary {
            guard let album = libraryAlbums[track.track.id] else { continue }
            librarySongs[Song(album: album, title: DeviceTrackIdentity.foldedTitle(track)), default: []].append(track)
        }
    }

    public func match(devicePath: String, lengthMS: Int) -> DevicePlayMatch {
        guard let relative = relativePath(devicePath) else { return .unmatched }
        let key = DeviceWritePolicy.key(forRelativePath: relative)
        guard let played = deviceSongs[key] else { return .unmatched }

        // Loose singles all carry track 1, so there the title alone decides,
        // as in the transfer review.
        var candidates = (librarySongs[played.song] ?? []).filter {
            played.song.album.isUnknownAlbum || DeviceTrackIdentity.slotsAgree(DeviceTrackSlot($0), played.slot)
        }
        if candidates.count > 1 {
            let length = TimeInterval(lengthMS) / 1000
            let close = candidates.filter { abs($0.track.durationSeconds - length) <= Self.lengthTolerance }
            if !close.isEmpty { candidates = close }
        }
        if candidates.count > 1, let hint = hints[key],
           let sent = candidates.first(where: { ListeningStore.key(for: $0.track.fileURL) == hint }) {
            candidates = [sent]
        }
        switch candidates.count {
        case 0: return .unmatched
        case 1: return .matched(candidates[0])
        default: return .ambiguous
        }
    }

    /// `path` from the volume's root. nil for a path on another volume (a
    /// player with a memory card has two): FAT allows no `<` in a name, so
    /// `/<` is always a volume.
    private func relativePath(_ path: String) -> String? {
        if let pathPrefix, path.hasPrefix(pathPrefix + "/") { return String(path.dropFirst(pathPrefix.count + 1)) }
        guard path.hasPrefix("/"), !path.hasPrefix("/<") else { return nil }
        return String(path.dropFirst())
    }

    /// Foundation drops `/private` from some spellings of a path and not
    /// others, so neither side keeps it.
    static func plainPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }
}
