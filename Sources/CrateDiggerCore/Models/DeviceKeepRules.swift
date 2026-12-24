import Foundation

/// One thing the owner ticked to keep on a device.
public enum DeviceKeepSource: Hashable, Sendable {
    /// A playlist, crate or smart crate: the same tick that writes it to the
    /// player as a playlist.
    case list(KeptPlaylist)
    /// An artist as the browser's Artist column names them (`Artist.name`).
    case artist(String)

    public var name: String {
        switch self {
        case .list(let list): return list.name
        case .artist(let name): return name
        }
    }

    /// How `DeviceKeepMemory` names it. Case is folded: a crate file renamed
    /// from "Jazz" to "jazz" is the same crate.
    var memoryKey: String {
        switch self {
        case .list(let list):
            return "\(list.kind.rawValue):\(list.name.precomposedStringWithCanonicalMapping.lowercased())"
        case .artist(let name):
            return "artist:\(DeviceAlbumIdentity.fold(name))"
        }
    }
}

/// What one device is told to keep. Nothing ticked means the feature is off.
public struct DeviceKeepRules: Equatable, Sendable {
    public var lists: [KeptPlaylist]
    public var artists: [String]
    /// Some of what was ticked could not be read, so the rest is not the
    /// whole choice (`PodBoxPreferences.keptListsAreIncomplete`).
    public var isIncomplete: Bool

    public init(lists: [KeptPlaylist] = [], artists: [String] = [], isIncomplete: Bool = false) {
        self.lists = lists
        self.artists = artists
        self.isIncomplete = isIncomplete
    }

    public var isEmpty: Bool { lists.isEmpty && artists.isEmpty }

    /// Every tick once, lists first.
    public var sources: [DeviceKeepSource] {
        var seen = Set<DeviceKeepSource>()
        return (lists.map(DeviceKeepSource.list) + artists.map(DeviceKeepSource.artist))
            .filter { seen.insert($0).inserted }
    }

    /// The tracks of the ticked artists, by the album artist the browser
    /// files them under. An artist exists only through their tracks, so one
    /// with none has no entry: it reads as not found, never as empty.
    ///
    /// `library`: every track in it. Call off the main actor.
    public func artistTracks(in library: [LoadedTrack]) -> [DeviceKeepSource: [LoadedTrack]] {
        guard !artists.isEmpty else { return [:] }
        let identities = DeviceAlbumIdentity.identities(for: library)
        var byArtist: [String: [LoadedTrack]] = [:]
        for track in library {
            guard let identity = identities[track.track.id] else { continue }
            byArtist[identity.artist, default: []].append(track)
        }
        var tracks: [DeviceKeepSource: [LoadedTrack]] = [:]
        for name in artists {
            let bucket = PathComponentSanitizer.sanitize(name, fallback: name)
            tracks[.artist(name)] = byArtist[DeviceAlbumIdentity.fold(name)] ?? byArtist[DeviceAlbumIdentity.fold(bucket)]
        }
        return tracks
    }
}
