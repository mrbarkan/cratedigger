import Foundation

/// What the update sheet says about the owner's own firmware folder before it
/// asks. Reads the folder, and writes nothing.
public struct FirmwareUpdatePreview: Equatable, Sendable {
    /// What the copy on this Mac takes.
    public let bytes: Int64
    /// The themes that the new firmware does not bring.
    public let ownThemes: [String]
    /// What comes along and still will not work.
    public let sentences: [String]
    /// The firmware's own files that the owner changed; nil when nothing tells.
    public let editedFiles: [String]?
    /// Defaults that would change what the iPod does, because the owner never
    /// set them.
    public let changedDefaults: [ChangedDefault]

    /// `brings` are the files of the new firmware, `buildDay` is the live one's.
    /// With a receipt the files it lists are read, which takes some seconds.
    public static func read(folder: URL, buildDay: String?, receipt: FirmwareReceipt?, source: FirmwareSource,
                            brings: [String], isCancelled: () -> Bool = { false }) throws -> FirmwareUpdatePreview {
        let tree = try FirmwareTree.read(folder: folder, isCancelled: isCancelled)
        let due = source.changedDefaults.filter { change in buildDay.map { $0 < change.before } ?? false }
        let config = due.isEmpty ? nil : tree.files.first { FirmwareTree.key($0.path) == "config.cfg" }.flatMap {
            try? Data(contentsOf: folder.appendingPathComponent($0.path))
        }
        return FirmwareUpdatePreview(
            bytes: tree.bytes,
            ownThemes: FirmwareUpdateNotes.themes(in: tree, notAmong: brings),
            sentences: FirmwareUpdateNotes.sentences(old: tree),
            editedFiles: try edited(tree, in: folder, receipt: receipt, brings: brings, isCancelled: isCancelled),
            changedDefaults: config.map { FirmwareDefaults.adding(due, to: $0).added } ?? [])
    }

    /// Reads only the files that could be unchanged: one of another size is
    /// not, and stays without a hash.
    private static func edited(_ tree: FirmwareTree, in folder: URL, receipt: FirmwareReceipt?, brings: [String],
                               isCancelled: () -> Bool) throws -> [String]? {
        guard let receipt else { return nil }
        let sizes = Dictionary(receipt.files.map { (FirmwareTree.key($0.path), Int64($0.size)) }) { first, _ in first }
        let toRead = tree.files.filter { sizes[FirmwareTree.key($0.path)] == $0.size }
        let read = try FirmwareTree(files: toRead, folders: []).hashed(
            folder: folder, checkpoint: { if isCancelled() { throw CancellationError() } })
        let readPaths = Set(toRead.map(\.path))
        let all = FirmwareTree(files: read.files + tree.files.filter { !readPaths.contains($0.path) }, folders: [])
        return FirmwareUpdateNotes.editedFiles(old: all, receipt: receipt, brings: brings)
    }
}
