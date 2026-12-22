import Foundation

/// Whether files are inside a folder, decided by whole path components: a bare
/// string prefix counts "/Music Old/a.flac" as inside "/Music".
public enum FolderContainment {
    /// True for `folder` itself and everything below it.
    public static func contains(_ item: URL, in folder: URL) -> Bool {
        item.standardizedFileURL.pathComponents
            .starts(with: folder.standardizedFileURL.pathComponents)
    }

    /// The tracks an organise into `folder` left behind: still at the path they
    /// started on, outside the folder. Ask only after a pass that reported
    /// failures; `organized` is the organiser's output for `originals`.
    public static func leftOutside(
        _ originals: [LoadedTrack], after organized: [LoadedTrack], into folder: URL
    ) -> Set<UUID> {
        let endedAt = Dictionary(organized.map { ($0.track.id, $0.track.fileURL) },
                                 uniquingKeysWith: { first, _ in first })
        return Set(originals.filter {
            endedAt[$0.track.id] == $0.track.fileURL && !contains($0.track.fileURL, in: folder)
        }.map(\.track.id))
    }
}
