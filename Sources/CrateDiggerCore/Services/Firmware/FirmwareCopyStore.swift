import Darwin
import Foundation

public enum FirmwareCopyError: Error, Equatable, LocalizedError {
    /// The folder on the iPod changed while it was being copied.
    case changed(device: String)
    /// What reads back from the Mac's disk is not what was read from the iPod.
    case mismatch([String])
    case notOurs(String)

    public var errorDescription: String? {
        switch self {
        case .changed(let device):
            return "Something else is writing to \(device). Close it and try again."
        case .mismatch(let paths):
            return "The copy of \(FirmwareTree.named(paths)) on this Mac does not match what was read. "
                + "Check the Mac's disk, then try again."
        case .notOurs(let name):
            return "\(name) is not a copy CrateDigger made, so it was left alone. "
                + "Remove it in Finder if you no longer need it."
        }
    }
}

/// One proven copy of a firmware folder, kept on the Mac.
public struct FirmwareCopy: Identifiable, Equatable, Sendable {
    /// What a copy is of, as the iPod tells it.
    public struct About: Equatable, Sendable {
        public let volumeUUID, deviceName, title: String
        public let sourceID, build, buildDay: String?
        public let installID: UUID?

        public init(volumeUUID: String, deviceName: String, title: String, sourceID: String?,
                    build: String?, buildDay: String?, installID: UUID?) {
            self.volumeUUID = volumeUUID
            self.deviceName = deviceName
            self.title = title
            self.sourceID = sourceID
            self.build = build
            self.buildDay = buildDay
            self.installID = installID
        }
    }

    /// Which install a copy is of. Two installs can be the same build, so its
    /// receipt's ID tells; one without a receipt has only its `rockbox.ipod`.
    public struct Install: Hashable, Sendable {
        public let installID: UUID?
        public let imageSHA256: String

        public init(installID: UUID?, imageSHA256: String) {
            self.installID = installID
            self.imageSHA256 = imageSHA256.lowercased()
        }
    }

    /// What is noted beside a copy (`copy.json`).
    public struct Info: Codable, Equatable, Sendable {
        /// The name the copy was given. A folder with another one was
        /// duplicated or renamed by somebody, so it is no longer ours.
        public let folderName: String
        public let volumeUUID, deviceName, title: String
        public let sourceID, build, buildDay: String?
        public let installID: UUID?
        /// Of the folder's `rockbox.ipod`; empty when it had none.
        public let imageSHA256: String
        public let createdAt: Date
        /// The first copy made of this iPod.
        public let isFirst: Bool
        /// Names, sizes and dates as the iPod had them, and every hash.
        public let tree: FirmwareTree
        /// The name of the parked folder this is a copy of, made right before it
        /// was parked or, when CrateDigger had none, while it was there: nothing
        /// uses it there, so it still has to be the same.
        /// At most one copy of an iPod has a name, the last one parked by it.
        public var parkedAs: String?
        /// The folder on the iPod was no longer what this copy says, by damage or
        /// by another Mac: it is never tidied away, and the owner's to delete.
        /// Copies from before this was noted have no value.
        public var isKept: Bool?
    }

    public let folder: URL
    public let info: Info

    public var id: URL { folder }
    public var install: Install { Install(installID: info.installID, imageSHA256: info.imageSHA256) }
    public var firmwareFolder: URL { folder.appendingPathComponent(".rockbox", isDirectory: true) }

    /// The hashes of the files of `listed` that are in this copy with the same
    /// name, size and date, by the exact bytes of their names: a key can stand
    /// for two. In another time zone every date is off by one and the same shift.
    fileprivate func knownHashes(in listed: FirmwareTree) -> [Data: String] {
        let had = Dictionary(info.tree.files.map { (Data($0.path.utf8), $0) }) { first, _ in first }
        let shift = listed.timeShift(from: info.tree)
        var known: [Data: String] = [:]
        for file in listed.files {
            let name = Data(file.path.utf8)
            if let before = had[name], before.size == file.size,
               abs(file.modified.timeIntervalSince(before.modified) - shift) < FirmwareTree.sameDate {
                known[name] = before.sha256
            }
        }
        return known
    }

    /// How much of the folder that `listed` is of would have to be read to make
    /// a new copy of it from this one.
    func bytesChanged(in listed: FirmwareTree) -> Int64 {
        let known = knownHashes(in: listed)
        return listed.files.reduce(0) { $0 + (known[Data($1.path.utf8)] == nil ? $1.size : 0) }
    }
}

/// The copies of firmware folders on this Mac. A folder is one of them only
/// with our `copy.json`, which it gets after every file was read back and
/// compared, and under the name noted there. Anything else in the store, a copy
/// the owner duplicated or renamed among it, is never listed and never removed.
public final class FirmwareCopyStore: Sendable {
    private static let infoName = "copy.json"
    /// In a `….part` folder, so that only our own unfinished copies are removed.
    private static let marker = "part.json"
    private static let unfinished = "part"

    public let root: URL

    /// The app's is `Application Support/CrateDigger/Firmware`.
    public init(root: URL) {
        self.root = root
    }

    /// Newest first.
    public func copies(volumeUUID: String) -> [FirmwareCopy] {
        let found = folders().compactMap { folder in
            info(of: folder).map { FirmwareCopy(folder: folder, info: $0) }
        }.filter { $0.info.volumeUUID == volumeUUID }
        return found.sorted {
            ($0.info.createdAt, $0.folder.lastPathComponent) > ($1.info.createdAt, $1.folder.lastPathComponent)
        }
    }

    /// Copies `folder` without the Mac's `._` files and keeps the files'
    /// dates, reads the copy back from the disk and compares every hash, and
    /// only then gives it its name. When anything goes wrong there is no copy.
    /// `progress` counts each byte twice: read, and read back.
    public func makeCopy(of folder: URL, about: FirmwareCopy.About, now: Date = Date(),
                         progress: (Int64, Int64) -> Void,
                         checkpoint: () throws -> Void) throws -> FirmwareCopy {
        try makeCopy(of: folder, about: about, startingFrom: nil, now: now, progress: progress,
                     checkpoint: checkpoint)
    }

    private func makeCopy(of folder: URL, about: FirmwareCopy.About, startingFrom old: (copy: FirmwareCopy, limit: Int64)?,
                          now: Date, progress: (Int64, Int64) -> Void,
                          checkpoint: () throws -> Void) throws -> FirmwareCopy {
        try makeFolder(root)
        removeUnfinished()
        try checkpoint()
        let isFirst = copies(volumeUUID: about.volumeUUID).isEmpty
        let listed = try FirmwareTree.read(folder: folder, isCancelled: { (try? checkpoint()) == nil })
        let known = old?.copy.knownHashes(in: listed) ?? [:]
        /// The hash of a file that is still the one in the old copy.
        func knownHash(_ file: FirmwareTree.File) -> String? { known[Data(file.path.utf8)] }
        if let old, old.copy.bytesChanged(in: listed) > old.limit {
            throw FirmwareInstallError.changedTooMuch(device: about.deviceName)
        }
        let name = freeName(about, now: now)
        let part = root.appendingPathComponent("\(name).\(Self.unfinished)", isDirectory: true)
        do {
            try makeFolder(part)
            try save(Data("{}".utf8), to: part.appendingPathComponent(Self.marker))
            let target = part.appendingPathComponent(".rockbox", isDirectory: true)
            try makeFolder(target)
            for inside in listed.folders {
                try makeFolder(target.appendingPathComponent(inside, isDirectory: true))
            }

            var done: Int64 = 0
            func count(_ data: Data) {
                done += Int64(data.count)
                progress(done, listed.bytes * 2)
            }
            var files = listed.files
            for index in files.indices where knownHash(files[index]) == nil {
                let file = files[index]
                files[index].sha256 = try copy(file, from: folder, to: target, device: about.deviceName,
                                               checkpoint: checkpoint, piece: count)
            }
            // What was written to the iPod meanwhile may be in neither.
            let after = try FirmwareTree.read(folder: folder, isCancelled: { (try? checkpoint()) == nil })
            guard listed.hasSameListing(as: after) else { throw FirmwareCopyError.changed(device: about.deviceName) }
            // The Mac's own part last, so that the iPod is not kept waiting.
            for index in files.indices {
                guard let old, let hash = knownHash(files[index]) else { continue }
                try takeOver(files[index], hash: hash, from: old.copy, to: target, checkpoint: checkpoint, piece: count)
                files[index].sha256 = hash
            }

            let tree = FirmwareTree(files: files, folders: listed.folders)
            let image = tree.files.first { FirmwareTree.key($0.path) == FirmwareTree.image }
            let info = FirmwareCopy.Info(
                folderName: name, volumeUUID: about.volumeUUID, deviceName: about.deviceName, title: about.title,
                sourceID: about.sourceID, build: about.build, buildDay: about.buildDay,
                installID: about.installID, imageSHA256: image?.sha256 ?? "", createdAt: now,
                isFirst: isFirst, tree: tree)
            try save(JSONEncoder().encode(info), to: part.appendingPathComponent(Self.infoName))
            let finished = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.moveItem(at: part, to: finished)
            try? FileManager.default.removeItem(at: finished.appendingPathComponent(Self.marker))
            return FirmwareCopy(folder: finished, info: info)
        } catch {
            try? discard(part)
            throw error
        }
    }

    /// A new copy of `folder`, which `copy` was made of: only the files whose
    /// name, size or date is another one are read from it, at most `limit`
    /// bytes, and all others are taken from `copy` and compared with its list.
    /// It is proven as any other. `copy` stays, also after it. This is for
    /// Apple's disk mode, which cannot be trusted with reading a whole folder.
    func refreshed(_ copy: FirmwareCopy, from folder: URL, about: FirmwareCopy.About, limit: Int64, now: Date = Date(),
                   progress: (Int64, Int64) -> Void, checkpoint: () throws -> Void) throws -> FirmwareCopy {
        try makeCopy(of: folder, about: about, startingFrom: (copy, limit), now: now, progress: progress,
                     checkpoint: checkpoint)
    }

    /// Notes that this copy stays, whatever other copies there are.
    func keep(_ copy: FirmwareCopy) throws {
        guard var info = info(of: copy.folder) else { throw FirmwareCopyError.notOurs(copy.info.folderName) }
        info.isKept = true
        try save(JSONEncoder().encode(info), to: copy.folder.appendingPathComponent(Self.infoName))
    }

    /// Notes, before it is done, that the folder `copy` was made of is parked
    /// as `name`. An older copy loses that name: it is of a folder that had it
    /// before. `copy` is nil for one that is parked without a copy.
    public func note(parkedAs name: String, of copy: FirmwareCopy?, volumeUUID: String) throws {
        let all = copies(volumeUUID: volumeUUID)
        if let copy, !all.contains(where: { $0.info.folderName == copy.info.folderName }) {
            throw FirmwareCopyError.notOurs(copy.info.folderName)
        }
        for other in all {
            let isIt = other.info.folderName == copy?.info.folderName
            let parkedAs = isIt ? name : (other.info.parkedAs == name ? nil : other.info.parkedAs)
            guard parkedAs != other.info.parkedAs else { continue }
            var info = other.info
            info.parkedAs = parkedAs
            try save(JSONEncoder().encode(info), to: other.folder.appendingPathComponent(Self.infoName))
        }
    }

    /// Reads the whole copy again. nil: it is proven. Else the paths that are
    /// missing, extra or different; a `.DS_Store` that Finder added is not.
    public func problems(in copy: FirmwareCopy) -> [String]? {
        do {
            let tree = try FirmwareTree.read(folder: copy.firmwareFolder)
                .hashed(folder: copy.firmwareFolder, checkpoint: {})
            let differences = tree.ignoring(besides: copy.info.tree, FirmwareTree.isFinderFile)
                .differences(from: copy.info.tree)
            return differences.isEmpty ? nil : differences
        } catch FirmwareTreeError.unreadable(let paths) {
            return paths
        } catch {
            return [copy.firmwareFolder.lastPathComponent]
        }
    }

    /// What may go now. For each iPod the very first copy stays, those that are
    /// kept (`Info.isKept`), the newest copy of every install, on it or not, the one made of each folder parked
    /// there, and of the older copies as many as make two with those of the
    /// installs that are not on it any more. A build the owner removed may not
    /// be had again, and they were told that it can be put back: its last copy
    /// is theirs to delete. One in use never goes.
    ///
    /// `stillThere` names each install on the iPod, also when two of them are
    /// the same: nothing tells whose their copies are, so all of those stay.
    /// `parkedAs` are the names of the parked folders: one that was damaged no
    /// longer tells which install it is, and then its copy is the only good one.
    public static func removable(_ copies: [FirmwareCopy], stillThere: [FirmwareCopy.Install],
                                 parkedAs: Set<String> = [], inUse: Set<URL>) -> [FirmwareCopy] {
        let used = Set(inUse.map(\.standardizedFileURL.path))
        let installs = Dictionary(stillThere.map { ($0, 1) }, uniquingKeysWith: +)
        return Dictionary(grouping: copies, by: \.info.volumeUUID).values.flatMap { ofOneIPod in
            var copied: Set<FirmwareCopy.Install> = []
            var lastOnes = 0
            var older: [FirmwareCopy] = []
            for copy in ofOneIPod.sorted(by: { $0.info.createdAt > $1.info.createdAt }) {
                let count = installs[copy.install] ?? 0
                let isNewest = copied.insert(copy.install).inserted
                let isOfAFolderThere = copy.info.parkedAs.map(parkedAs.contains) ?? false
                if copy.info.isFirst || copy.info.isKept == true || isOfAFolderThere || count > 1 || (count == 1 && isNewest) { continue }
                if isNewest { lastOnes += 1 } else { older.append(copy) }
            }
            return older.dropFirst(max(0, 2 - lastOnes)).filter { !used.contains($0.folder.standardizedFileURL.path) }
        }
    }

    /// The copy becomes an unfinished one first, so that the next `makeCopy`
    /// finishes a removal that was cut off.
    public func remove(_ copy: FirmwareCopy) throws {
        let name = copy.folder.lastPathComponent
        guard info(of: copy.folder) != nil else { throw FirmwareCopyError.notOurs(name) }
        let part = root.appendingPathComponent("\(name).\(Self.unfinished)", isDirectory: true)
        try save(Data("{}".utf8), to: copy.folder.appendingPathComponent(Self.marker))
        try FileManager.default.moveItem(at: copy.folder, to: part)
        try discard(part)
    }

    // MARK: - Private, all of it on the Mac

    /// The folders directly in the store.
    private func folders() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.map { root.appendingPathComponent($0, isDirectory: true) }.filter(isInStore)
    }

    /// A folder directly in the store; a link is not one.
    private func isInStore(_ folder: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: folder.path)
        return attributes?[.type] as? FileAttributeType == .typeDirectory
            && folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
    }

    /// What is noted about a folder, when it is one of our copies.
    private func info(of folder: URL) -> FirmwareCopy.Info? {
        guard isInStore(folder),
              let data = try? Data(contentsOf: folder.appendingPathComponent(Self.infoName)),
              let info = try? JSONDecoder().decode(FirmwareCopy.Info.self, from: data),
              info.folderName == folder.lastPathComponent
        else { return nil }
        return info
    }

    /// `<device> <title> <build day> <now>`, and a number when that is taken.
    private func freeName(_ about: FirmwareCopy.About, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: now)
        let words = [about.deviceName, about.title, about.buildDay, stamp].compactMap { $0 }
        let base = FATName.component(words.joined(separator: " "), extension: nil) ?? stamp
        func isTaken(_ name: String) -> Bool {
            [name, "\(name).\(Self.unfinished)"].contains {
                FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
            }
        }
        var name = base
        var number = 1
        while isTaken(name) {
            number += 1
            name = "\(base) \(number)"
        }
        return name
    }

    /// One file, hashed as it is read and again from the Mac's disk, with the
    /// original's date. Returns the hash.
    private func copy(_ file: FirmwareTree.File, from folder: URL, to copyFolder: URL, device: String,
                      checkpoint: () throws -> Void, piece: (Data) -> Void) throws -> String {
        let target = copyFolder.appendingPathComponent(file.path)
        let descriptor = open(target.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard descriptor >= 0 else { throw DeviceFileIOError(operation: "Copy", path: target.path, code: errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        _ = fcntl(descriptor, F_NOCACHE, 1) // or the read back would find it in memory
        let source = try FirmwareTree.readFile(folder.appendingPathComponent(file.path), checkpoint: checkpoint) {
            try handle.write(contentsOf: $0)
            piece($0)
        }
        try handle.synchronize()
        guard source.size == file.size else { throw FirmwareCopyError.changed(device: device) }
        let back = try FirmwareTree.readFile(target, checkpoint: checkpoint, piece: piece)
        guard back.sha256 == source.sha256 else { throw FirmwareCopyError.mismatch([file.path]) }
        try FileManager.default.setAttributes([.modificationDate: file.modified], ofItemAtPath: target.path)
        return source.sha256
    }

    /// One file of an older copy, which has to be what that copy's list says.
    private func takeOver(_ file: FirmwareTree.File, hash: String, from old: FirmwareCopy, to copyFolder: URL,
                          checkpoint: () throws -> Void, piece: (Data) -> Void) throws {
        let damaged = FirmwareCopyError.mismatch([file.path])
        do {
            let found = try copy(file, from: old.firmwareFolder, to: copyFolder, device: old.info.deviceName,
                                 checkpoint: checkpoint, piece: piece)
            guard found == hash else { throw damaged }
        } catch FirmwareCopyError.changed { // another size
            throw damaged
        } catch let error as DeviceFileIOError where error.code == ENOENT {
            throw damaged
        }
    }

    /// Unfinished copies of ours that an earlier run left.
    private func removeUnfinished() {
        for folder in folders() where folder.pathExtension == Self.unfinished
            && FileManager.default.fileExists(atPath: folder.appendingPathComponent(Self.marker).path) {
            try? discard(folder)
        }
    }

    private func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private func save(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    /// The only removal of a folder here, and only of one directly in the store.
    /// Its marker goes last: without it the rest would be nobody's.
    private func discard(_ folder: URL) throws {
        guard isInStore(folder) else { throw FirmwareCopyError.notOurs(folder.lastPathComponent) }
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name != Self.marker {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        try FileManager.default.removeItem(at: folder)
    }
}
