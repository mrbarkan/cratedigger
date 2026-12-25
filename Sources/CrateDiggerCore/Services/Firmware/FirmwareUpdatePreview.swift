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
    /// The same of files that came with a theme, which are only replaced when
    /// the owner has that theme's newest version come along.
    public let editedThemeFiles: [String]?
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
        let read = try hashed(tree, in: folder, receipt: receipt, isCancelled: isCancelled)
        return FirmwareUpdatePreview(
            bytes: tree.bytes,
            ownThemes: FirmwareUpdateNotes.themes(in: tree, notAmong: brings),
            sentences: FirmwareUpdateNotes.sentences(old: tree),
            editedFiles: FirmwareUpdateNotes.editedFiles(old: read, receipt: receipt, brings: brings),
            editedThemeFiles: FirmwareUpdateNotes.editedThemeFiles(old: read, receipt: receipt, brings: brings),
            changedDefaults: config.map { FirmwareDefaults.adding(due, to: $0).added } ?? [])
    }

    /// Reads only the files that could be unchanged: one of another size is
    /// not, and stays without a hash.
    private static func hashed(_ tree: FirmwareTree, in folder: URL, receipt: FirmwareReceipt?,
                               isCancelled: () -> Bool) throws -> FirmwareTree {
        guard let receipt else { return tree }
        let sizes = Dictionary(receipt.files.map { (FirmwareTree.key($0.path), Int64($0.size)) }) { first, _ in first }
        let toRead = tree.files.filter { sizes[FirmwareTree.key($0.path)] == $0.size }
        let read = try FirmwareTree(files: toRead, folders: []).hashed(
            folder: folder, checkpoint: { if isCancelled() { throw CancellationError() } })
        let readPaths = Set(toRead.map(\.path))
        return FirmwareTree(files: read.files + tree.files.filter { !readPaths.contains($0.path) }, folders: [])
    }
}
