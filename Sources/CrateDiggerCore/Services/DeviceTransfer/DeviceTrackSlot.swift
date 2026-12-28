import Foundation

/// Where a track sits in its album: (disc, or 1, track number).
struct DeviceTrackSlot: Hashable, Sendable {
    let disc: Int
    let number: Int?

    init(_ track: LoadedTrack) {
        disc = track.metadata.discNumber ?? track.track.discNumber ?? 1
        number = track.metadata.trackNumber ?? track.track.trackNumber
    }
}

/// How a track on a device and one in the library are told to be the same:
/// by album (`DeviceAlbumIdentity`), slot and title, never by file name.
/// Shared by the transfer review and the play import, so a play lands on the
/// track the review would call this one.
enum DeviceTrackIdentity {
    static func foldedTitle(_ track: LoadedTrack) -> String {
        let title = track.metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return DeviceAlbumIdentity.fold(title.isEmpty ? track.track.title : title)
    }

    /// Whether two slots leave the tracks in them free to be one: the same
    /// place, or a side without a number, which only its title can tell.
    static func slotsAgree(_ a: DeviceTrackSlot, _ b: DeviceTrackSlot) -> Bool {
        a.number == nil || b.number == nil || a == b
    }

    /// Drops later entries at a path already seen: a crate listing one file
    /// twice must not count as two.
    static func uniqueByPath(_ tracks: [LoadedTrack]) -> [LoadedTrack] {
        var seen: Set<String> = []
        return tracks.filter { seen.insert($0.track.fileURL.standardizedFileURL.path).inserted }
    }
}
