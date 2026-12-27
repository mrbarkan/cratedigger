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
        /// nil when it was not read.
        public let modified: Date?

        public init(relativePath: String, size: Int64?, modified: Date? = nil) {
            self.relativePath = relativePath
            self.size = size
            self.modified = modified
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
    /// listed, or `isCancelled` said to let go of the device; a music folder
    /// that is not there yet holds nothing. `isVolumeThere` is asked before
    /// and after (`DeviceFileExecutor.isVolume`): the folder a volume was
    /// mounted on can stay behind, and it is empty.
    public static func read(musicFolder: URL, volumeRoot: URL, isVolumeThere: () -> Bool,
                            fileManager: FileManager = .default,
                            isCancelled: () -> Bool = { false }) -> DeviceMusicListing? {
        var isFolder: ObjCBool = false
        guard isVolumeThere(), fileManager.fileExists(atPath: volumeRoot.path, isDirectory: &isFolder), isFolder.boolValue
        else { return nil }
        guard fileManager.fileExists(atPath: musicFolder.path) else { return isVolumeThere() ? DeviceMusicListing(files: []) : nil }

        var failed = false
        guard let enumerator = fileManager.enumerator(at: musicFolder, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles],
                                                      errorHandler: { _, _ in failed = true; return false })
        else { return nil }
        var files: [File] = []
        for case let url as URL in enumerator {
            guard !isCancelled() else { return nil }
            guard LibraryScanService.defaultSupportedExtensions.contains(url.pathExtension.lowercased()),
                  DeviceTransferResolver.isMusic(url, in: musicFolder, mountedAt: volumeRoot) else { continue }
            var info = stat()
            guard let path = relativePath(of: url, under: volumeRoot), lstat(url.path, &info) == 0 else { return nil }
            let isRegular = (info.st_mode & S_IFMT) == S_IFREG
            files.append(File(relativePath: path, size: isRegular ? Int64(info.st_size) : nil,
                              modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))))
        }
        return failed || !isVolumeThere() ? nil : DeviceMusicListing(files: files)
    }

    /// By the spelling of the path alone; nil outside the volume.
    public static func relativePath(of url: URL, under volumeRoot: URL) -> String? {
        let root = DevicePlayResolver.plainPath(volumeRoot)
        let prefix = root == "/" ? "/" : root + "/"
        let path = DevicePlayResolver.plainPath(url)
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
    }
}
