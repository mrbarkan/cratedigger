import CryptoKit
import Darwin
import Foundation

public enum FirmwareTreeError: Error, Equatable, LocalizedError {
    /// Paths inside the folder, or the folder's own name.
    case unreadable([String])

    public var errorDescription: String? {
        switch self {
        case .unreadable(let paths):
            return "\(FirmwareTree.named(paths)) could not be read, and CrateDigger only goes on after a complete copy. "
                + "Check the iPod's disk with First Aid in Disk Utility, then try again."
        }
    }
}

/// What one firmware folder holds: the names, sizes and dates of its files,
/// their hashes where they have been read, and its folders. The Mac's `._`
/// files are not part of it.
public struct FirmwareTree: Codable, Equatable, Sendable {
    public struct File: Codable, Hashable, Sendable {
        /// Inside the folder, spelled as on the disk.
        public let path: String
        public let size: Int64
        public let modified: Date
        public var sha256: String?
    }

    /// Sorted by key, as are the folders; two names FAT holds apart and our
    /// key does not, such as "kır" and "kir", then by their letters.
    public let files: [File]
    /// Empty ones too.
    public let folders: [String]

    init(files: [File], folders: [String]) {
        self.files = files.sorted { (Self.key($0.path), $0.path) < (Self.key($1.path), $1.path) }
        self.folders = folders.sorted { (Self.key($0), $0) < (Self.key($1), $1) }
    }

    public var bytes: Int64 { files.reduce(0) { $0 + $1.size } }

    /// The room the folder needs on a disk with clusters of `clusterSize`:
    /// each file in whole ones, and one for each folder, itself included. A
    /// folder so full that it takes a second is left to the caller's margin.
    public func room(clusterSize: Int) -> Int64 {
        Self.room(sizes: files.map(\.size), folders: folders.count, clusterSize: clusterSize)
    }

    static func room(sizes: [Int64], folders: Int, clusterSize: Int) -> Int64 {
        let cluster = Int64(clusterSize)
        return sizes.reduce(Int64(folders + 1)) { $0 + ($1 + cluster - 1) / cluster } * cluster
    }

    /// Lists a folder without opening any file. A folder that cannot be
    /// listed, or something that is neither a file nor a folder, is never
    /// passed over: what is left out of a copy would be lost.
    public static func read(folder: URL, isCancelled: () -> Bool = { false }) throws -> FirmwareTree {
        var files: [File] = []
        var folders: [String] = []
        var unreadable: [String] = []
        var waiting = [""]
        var top = stat()
        if lstat(folder.path, &top) != 0 || top.st_mode & S_IFMT != S_IFDIR {
            throw FirmwareTreeError.unreadable([folder.lastPathComponent])
        }
        while let inside = waiting.popLast() {
            let here = inside.isEmpty ? folder : folder.appendingPathComponent(inside, isDirectory: true)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: here.path) else {
                unreadable.append(inside.isEmpty ? folder.lastPathComponent : inside)
                continue
            }
            for name in names where !name.hasPrefix("._") {
                guard !isCancelled() else { throw CancellationError() }
                let path = inside.isEmpty ? name : inside + "/" + name
                var info = stat()
                let type = lstat(folder.appendingPathComponent(path).path, &info) == 0 ? info.st_mode & S_IFMT : 0
                if type == S_IFDIR {
                    folders.append(path)
                    waiting.append(path)
                } else if type == S_IFREG {
                    let seconds = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
                    files.append(File(path: path, size: Int64(info.st_size),
                                      modified: Date(timeIntervalSince1970: seconds)))
                } else {
                    unreadable.append(path)
                }
            }
        }
        guard unreadable.isEmpty else { throw FirmwareTreeError.unreadable(unreadable.sorted()) }
        return FirmwareTree(files: files, folders: folders)
    }

    /// Names, sizes, dates. Never hashes. Letter case counts: a renamed file
    /// is a change somebody made.
    public func hasSameListing(as other: FirmwareTree) -> Bool {
        func listed(_ files: [File]) -> [File] {
            files.map { File(path: $0.path, size: $0.size, modified: $0.modified) }
        }
        return folders == other.folders && listed(files) == listed(other.files)
    }

    /// Paths whose size or hash is not that of `other`, or that only one of
    /// the two has, with names compared as FAT does. A file without a hash is
    /// not proven to be the same, unless `acceptsUnread`: then its size counts.
    public func differences(from other: FirmwareTree, acceptsUnread: Bool = false) -> [String] {
        let (filePairs, onlyInOneFiles) = Self.paired(files, other.files, \.path)
        let (_, onlyInOneFolders) = Self.paired(folders, other.folders, \.self)
        let changed = filePairs.filter { file, match in
            if file.sha256 == nil, acceptsUnread { return file.size != match.size }
            return file.sha256 == nil || file.sha256 != match.sha256 || file.size != match.size
        }
        // A set, since a name can be a file here and a folder there.
        let differing = Set(changed.map(\.0.path) + onlyInOneFiles.map(\.path) + onlyInOneFolders)
        return differing.sorted { (Self.key($0), $0) < (Self.key($1), $1) }
    }

    /// By how much the dates of `other`, an older list of the same folder, read
    /// differently now. FAT keeps local time, so after a change of time zone
    /// every date on the disk is off by the same whole quarter hours. Zero when
    /// most files kept their dates, or when they do not agree on a shift.
    func timeShift(from other: FirmwareTree) -> TimeInterval {
        let before = Dictionary(other.files.map { (Data($0.path.utf8), $0) }) { first, _ in first }
        var counts: [TimeInterval: Int] = [:]
        for file in files {
            guard let old = before[Data(file.path.utf8)], old.size == file.size else { continue }
            let difference = file.modified.timeIntervalSince(old.modified)
            let shift = (difference / 900).rounded() * 900
            // From one end of the world to the other.
            guard abs(shift) <= 26 * 3600, abs(difference - shift) < Self.sameDate else { continue }
            counts[shift, default: 0] += 1
        }
        let most = counts.values.max() ?? 0
        return counts[0] == most ? 0 : counts.first { $0.value == most }?.key ?? 0
    }

    /// Dates that are less apart are one: adding a shift can round the last digits.
    static let sameDate: TimeInterval = 0.001

    /// Without the files that `isExtra` says, by key, and that `list` does not
    /// have: what may turn up in a folder without anyone having changed it.
    func ignoring(besides list: FirmwareTree, _ isExtra: (String) -> Bool) -> FirmwareTree {
        let listed = Set(list.files.map { Self.key($0.path) })
        return FirmwareTree(files: files.filter { file in
            let key = Self.key(file.path)
            return listed.contains(key) || !isExtra(key)
        }, folders: folders)
    }

    /// The same files with the same bytes, but for what turns up by itself.
    func isLike(_ other: FirmwareTree) -> Bool {
        ignoring(besides: other, Self.turnsUpByItself).differences(from: other).isEmpty
    }

    /// Finder's file, and `database.ignore`: the installer adds a missing one
    /// itself before a folder goes live, and may be stopped right after.
    static func turnsUpByItself(_ key: String) -> Bool { isFinderFile(key) || key == FirmwareInstallPlan.ignoreMarker }

    /// Finder leaves a `.DS_Store` in any folder it shows, a copy on the Mac
    /// opened with Show in Finder among them.
    static func isFinderFile(_ key: String) -> Bool {
        key == ".ds_store" || key.hasSuffix("/.ds_store")
    }

    /// Each item of `mine` with the one of `theirs` that has its name, and the
    /// items of both that have no such match. Where a key stands for more than
    /// one name, the exact name decides, so that no item is passed over.
    private static func paired<T>(_ mine: [T], _ theirs: [T],
                                  _ path: (T) -> String) -> (pairs: [(T, T)], onlyInOne: [T]) {
        let mineByKey = Dictionary(grouping: mine) { key(path($0)) }
        var theirsByKey = Dictionary(grouping: theirs) { key(path($0)) }
        var pairs: [(T, T)] = []
        var onlyInOne: [T] = []
        for (key, items) in mineByKey {
            var candidates = theirsByKey.removeValue(forKey: key) ?? []
            let isOneName = items.count == 1 && candidates.count == 1
            for item in items {
                if let index = candidates.firstIndex(where: { isOneName || path($0) == path(item) }) {
                    pairs.append((item, candidates.remove(at: index)))
                } else {
                    onlyInOne.append(item)
                }
            }
            onlyInOne += candidates
        }
        return (pairs, onlyInOne + theirsByKey.values.joined())
    }

    /// The same tree with every file read and hashed; `piece` sees the bytes
    /// on the way. A file that cannot be read whole is named.
    func hashed(folder: URL, checkpoint: () throws -> Void,
                piece: (File, Data) -> Void = { _, _ in }) throws -> FirmwareTree {
        var unreadable: [String] = []
        let read = try files.map { file -> File in
            var hashed = file
            do {
                let result = try Self.readFile(folder.appendingPathComponent(file.path), checkpoint: checkpoint) {
                    piece(file, $0)
                }
                if result.size == file.size { hashed.sha256 = result.sha256 } else { unreadable.append(file.path) }
            } catch let stopped as CancellationError {
                throw stopped
            } catch {
                unreadable.append(file.path)
            }
            return hashed
        }
        guard unreadable.isEmpty else { throw FirmwareTreeError.unreadable(unreadable) }
        return FirmwareTree(files: read, folders: folders)
    }

    /// Reads one file in pieces of 1 MB, with `checkpoint` before each, and
    /// gives its SHA-256 and length. It asks past the Mac's cache, so that
    /// what was just written is read back from the disk.
    static func readFile(_ url: URL, checkpoint: () throws -> Void,
                         piece: (Data) throws -> Void) throws -> (sha256: String, size: Int64) {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw DeviceFileIOError(operation: "Read", path: url.path, code: errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        _ = fcntl(descriptor, F_NOCACHE, 1)
        var hasher = SHA256()
        var size: Int64 = 0
        /// false at the end. A pool for each piece, or all of a large file
        /// would be in memory at once.
        func readPiece() throws -> Bool {
            try autoreleasepool {
                try checkpoint()
                guard let data = try handle.read(upToCount: 1 << 20), !data.isEmpty else { return false }
                hasher.update(data: data)
                size += Int64(data.count)
                try piece(data)
                return true
            }
        }
        while try readPiece() {}
        return (hasher.finalize().hexString, size)
    }

    /// The key of the file the iPod starts.
    static let image = "rockbox.ipod"

    static func key(_ path: String) -> String { DeviceWritePolicy.key(forRelativePath: path) }

    /// "a, b, c and 2 more", for a message.
    static func named(_ paths: [String]) -> String {
        let first = paths.prefix(3).joined(separator: ", ")
        return paths.count > 3 ? "\(first) and \(paths.count - 3) more" : first
    }
}
