import Darwin
import Foundation

/// Deletes what a `DeviceKeepPlan` removes, through the write door, which
/// proves each file again at that moment (`DeviceFileOperation.deleteSentAudio`).
/// One that no longer holds up is kept and named. Our own unchanged
/// `cover.jpg` leaves with the last audio file of its folder; nothing else in
/// the folder goes, and neither does the folder.
///
/// Synchronous: call it off the main actor. Patch the catalog with
/// `Outcome.removedPaths` afterwards.
public struct DeviceKeepRemover {
    public struct Failure: Equatable, Sendable {
        public let removal: DeviceKeepRemoval
        public let reason: String
    }

    public struct Outcome: Sendable {
        public var removed: [DeviceKeepRemoval] = []
        /// Files that were no longer there.
        public var alreadyGone: [DeviceKeepRemoval] = []
        public var failed: [Failure] = []
        /// Covers removed with the last track of their folder, from the volume root.
        public var coversRemoved: [String] = []
        public var wasCancelled = false

        public init() {}

        /// The catalog paths of files no longer on the device.
        public var removedPaths: Set<String> {
            Set((removed + alreadyGone).map(\.track.track.fileURL.path))
        }

        public var changes: DeviceWriteChanges {
            var changes: DeviceWriteChanges = []
            if !removed.isEmpty { changes.insert(.audio) }
            if !coversRemoved.isEmpty { changes.insert(.covers) }
            return changes
        }
    }

    private let door: DeviceTransferDoor

    public init(door: DeviceTransferDoor) {
        self.door = door
    }

    /// `onProgress` gets (files done, files in all). A cancel keeps the rest.
    public func run(_ removals: [DeviceKeepRemoval], isCancelled: () -> Bool = { false },
                    onProgress: (Int, Int) -> Void = { _, _ in }) -> Outcome {
        var outcome = Outcome()
        var folders: [String] = []
        for (index, removal) in removals.enumerated() {
            if isCancelled() {
                outcome.wasCancelled = true
                break
            }
            do {
                if try door.removeSentAudio(at: removal.relativePath, sentIn: removal.sentIn,
                                            libraryFiles: removal.libraryPaths) {
                    outcome.removed.append(removal)
                    let folder = (removal.relativePath as NSString).deletingLastPathComponent
                    if !folders.contains(folder) { folders.append(folder) }
                } else {
                    outcome.alreadyGone.append(removal)
                }
            } catch {
                outcome.failed.append(Failure(removal: removal, reason: error.localizedDescription))
            }
            onProgress(index + 1, removals.count)
        }
        for folder in folders {
            guard let cover = coverLeftAlone(in: folder), door.removeOwnCover(at: cover) else { continue }
            outcome.coversRemoved.append(cover)
        }
        return outcome
    }

    /// The `cover.jpg` in `folder` when nothing there can still show it: no
    /// audio or video, and no folder below (the discs of an album share the
    /// cover above them). A folder that cannot be listed keeps its cover.
    private func coverLeftAlone(in folder: String) -> String? {
        let url = folder.isEmpty ? door.volumeRoot : door.volumeRoot.appendingPathComponent(folder)
        guard let names = AppleDoubleSweeper.entryNames(inFolder: url.path) else { return nil }
        let playable = LibraryScanService.knownAudioExtensions.union(["m4v", "mp4", "mov", "mkv"])
        for name in names where !name.hasPrefix("._") {
            var info = stat()
            guard lstat(url.appendingPathComponent(name).path, &info) == 0, (info.st_mode & S_IFMT) != S_IFDIR,
                  !playable.contains((name as NSString).pathExtension.lowercased())
            else { return nil }
        }
        return names.first { $0.lowercased() == "cover.jpg" }.map { folder.isEmpty ? $0 : folder + "/" + $0 }
    }
}
