import Darwin
import Foundation

/// The audio files in a device's music folder as they are on the disk now,
/// for a sync to check the catalog and the journal against. Reading it opens
/// no file and writes nothing.
public struct DeviceMusicListing: Equatable, Sendable {
    public struct File: Equatable, Sendable {
        /// From the volume root, spelled as on the disk.
        public let relativePath: String
        /// nil for anything but a regular file.
        public let size: Int64?

        public init(relativePath: String, size: Int64?) {
            self.relativePath = relativePath
            self.size = size
        }
    }

    /// By device key. More than one when a case-sensitive volume holds two
    /// names FAT would take for one.
    private let filesByKey: [String: [File]]

    public init(files: [File]) {
        filesByKey = Dictionary(grouping: files) { DeviceWritePolicy.key(forRelativePath: $0.relativePath) }
    }

    public var keys: Set<String> { Set(filesByKey.keys) }

    /// The one file at `key`; nil when there is none, or no telling which.
    public func file(at key: String) -> File? {
        guard let files = filesByKey[key], files.count == 1 else { return nil }
        return files[0]
    }

    /// Lists what the catalog's own scan would read (`LibraryScanService`:
    /// nothing hidden) inside `musicFolder`. nil when any of it could not be
    /// listed; a music folder that is not there yet holds nothing.
    public static func read(musicFolder: URL, volumeRoot: URL, fileManager: FileManager = .default) -> DeviceMusicListing? {
        var isFolder: ObjCBool = false
        guard fileManager.fileExists(atPath: volumeRoot.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        guard fileManager.fileExists(atPath: musicFolder.path) else { return DeviceMusicListing(files: []) }

        var failed = false
        guard let enumerator = fileManager.enumerator(at: musicFolder, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles],
                                                      errorHandler: { _, _ in failed = true; return false })
        else { return nil }
        var files: [File] = []
        for case let url as URL in enumerator
        where LibraryScanService.defaultSupportedExtensions.contains(url.pathExtension.lowercased())
            && DeviceTransferResolver.isMusic(url, in: musicFolder, mountedAt: volumeRoot) {
            var info = stat()
            guard let path = relativePath(of: url, under: volumeRoot), lstat(url.path, &info) == 0 else { return nil }
            let isRegular = (info.st_mode & S_IFMT) == S_IFREG
            files.append(File(relativePath: path, size: isRegular ? Int64(info.st_size) : nil))
        }
        return failed ? nil : DeviceMusicListing(files: files)
    }

    /// By the spelling of the path alone; nil outside the volume.
    static func relativePath(of url: URL, under volumeRoot: URL) -> String? {
        let root = DevicePlayResolver.plainPath(volumeRoot)
        let prefix = root == "/" ? "/" : root + "/"
        let path = DevicePlayResolver.plainPath(url)
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
    }
}
