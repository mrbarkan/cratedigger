import Foundation

/// Which album each track of a list belongs to, as the browser groups them:
/// the reconciled `OutputPathPlanner.albumFolderKeys(for:)` key plus the
/// album's source folder, which is what `LibraryIndex.build` groups by.
///
/// Built once over the whole list and handed to every album crate evaluated
/// against that list, so several crates share one pass.
public struct SmartCrateAlbums: Sendable {
    /// For each position in the track list, the position of its album in
    /// `members`.
    public let albumOfTrack: [Int]
    /// For each album, the positions of its tracks, in input order. Albums are
    /// in the order their first track arrived.
    public let members: [[Int]]

    public var albumCount: Int { members.count }

    public init(tracks: [LoadedTrack]) {
        struct Key: Hashable {
            let tagKey: AlbumFolderKey
            let folder: String
        }
        let planner = OutputPathPlanner()
        let keyByTrackID = planner.albumFolderKeys(for: tracks)

        var albumByKey: [Key: Int] = [:]
        var albumOfTrack: [Int] = []
        var members: [[Int]] = []
        albumOfTrack.reserveCapacity(tracks.count)
        for (position, track) in tracks.enumerated() {
            let key = Key(
                tagKey: keyByTrackID[track.track.id] ?? planner.albumFolderKey(for: track),
                folder: planner.albumSourceFolder(for: track)
            )
            if let album = albumByKey[key] {
                albumOfTrack.append(album)
                members[album].append(position)
            } else {
                albumByKey[key] = members.count
                albumOfTrack.append(members.count)
                members.append([position])
            }
        }
        self.albumOfTrack = albumOfTrack
        self.members = members
    }

    /// Whether this grouping can be for `tracks`. Only the count is compared:
    /// the caller builds it from the list it evaluates, and this catches the
    /// stale one left over from before a library change.
    public func describes(_ tracks: [LoadedTrack]) -> Bool {
        albumOfTrack.count == tracks.count
    }
}
