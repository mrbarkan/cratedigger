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
/// file was sent there chooses between tracks the tags already accept. It
/// names one by itself in two cases, and only when the length agrees too: the
/// album alone differs (part of a compilation is an album of its own on the
/// device), or the file is no longer on the device to read tags from.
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

    private struct DeviceFile {
        let song: Song
        let slot: DeviceTrackSlot
        let seconds: TimeInterval
    }

    private let pathPrefix: String?
    private let hints: [String: String]
    private var deviceFiles: [String: DeviceFile] = [:]
    /// The device's keys by the same path without its extension.
    private var deviceKeysByStem: [String: [String]] = [:]
    private var librarySongs: [Song: [LoadedTrack]] = [:]
    private var libraryByPath: [String: LoadedTrack] = [:]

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
            deviceFiles[key] = DeviceFile(song: Song(album: album, title: DeviceTrackIdentity.foldedTitle(track)),
                                          slot: DeviceTrackSlot(track), seconds: track.track.durationSeconds)
            deviceKeysByStem[Self.stem(key), default: []].append(key)
        }

        let inLibrary = DeviceTrackIdentity.uniqueByPath(library.filter { $0.track.fileURL.isFileURL })
        let libraryAlbums = DeviceAlbumIdentity.identities(for: inLibrary)
        for track in inLibrary {
            libraryByPath[ListeningStore.key(for: track.track.fileURL)] = track
            guard let album = libraryAlbums[track.track.id] else { continue }
            librarySongs[Song(album: album, title: DeviceTrackIdentity.foldedTitle(track)), default: []].append(track)
        }
    }

    /// `lengthMS`: the length the player logged, 0 when there is none (a
    /// playlist entry), which leaves the device file's own.
    public func match(devicePath: String, lengthMS: Int) -> DevicePlayMatch {
        guard let relative = relativePath(devicePath) else { return .unmatched }
        var key = DeviceWritePolicy.key(forRelativePath: relative)
        let logged = TimeInterval(lengthMS) / 1000
        if deviceFiles[key] == nil {
            // Removed or replaced since it was played.
            if let sent = hints[key].flatMap({ libraryByPath[$0] }),
               Self.lengthsAgree(sent.track.durationSeconds, logged) {
                return .matched(sent)
            }
            guard let successor = successor(of: key, seconds: logged) else { return .unmatched }
            key = successor
        }
        guard let played = deviceFiles[key] else { return .unmatched }
        let length = logged > 0 ? logged : played.seconds

        // Loose singles all carry track 1, so there the title alone decides,
        // as in the transfer review. "Track 01" is a title too, so a length
        // that says it is another recording is believed.
        var candidates = (librarySongs[played.song] ?? []).filter {
            played.song.album.isUnknownAlbum
                ? !Self.lengthsConflict($0.track.durationSeconds, length)
                : DeviceTrackIdentity.slotsAgree(DeviceTrackSlot($0), played.slot)
        }
        if candidates.isEmpty, let sent = hints[key].flatMap({ libraryByPath[$0] }),
           DeviceTrackIdentity.foldedTitle(sent) == played.song.title,
           DeviceTrackIdentity.slotsAgree(DeviceTrackSlot(sent), played.slot),
           Self.lengthsAgree(sent.track.durationSeconds, length) {
            candidates = [sent]
        }
        if candidates.count > 1 {
            let close = candidates.filter { Self.lengthsAgree($0.track.durationSeconds, length) }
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

    /// The file a Replace in another format left where `key` was: the same
    /// path but for the extension, and the same length. Its tags then decide.
    private func successor(of key: String, seconds: TimeInterval) -> String? {
        deviceKeysByStem[Self.stem(key)]?
            .filter { Self.lengthsAgree(deviceFiles[$0]?.seconds ?? 0, seconds) }
            .min()
    }

    private static func stem(_ key: String) -> String {
        (key as NSString).deletingPathExtension
    }

    /// Both known, and near enough to be one recording.
    static func lengthsAgree(_ a: TimeInterval, _ b: TimeInterval) -> Bool {
        a > 0 && b > 0 && abs(a - b) <= lengthTolerance
    }

    /// Both known, and too far apart to be one recording.
    static func lengthsConflict(_ a: TimeInterval, _ b: TimeInterval) -> Bool {
        a > 0 && b > 0 && abs(a - b) > lengthTolerance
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
