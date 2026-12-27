import CryptoKit
import Darwin
import Foundation

/// What a write puts on the device: bytes in memory or a file on the Mac.
public enum DeviceFileContents: Sendable {
    case data(Data)
    case file(URL)
}

/// One planned change to one file on a device, by path relative to the volume root.
public enum DeviceFileOperation: Sendable {
    /// `replacesForeign` is honoured for `.cover` only (spec D19): the
    /// transfer that wrote a folder's tracks owns its cover. The replaced file
    /// is still backed up first.
    /// `subject` names who the file is for (an artist picture's player key),
    /// kept in the journal record so a later plan can tell whose it is.
    /// `libraryPath` is the library file an audio write came from, kept in
    /// its journal record; other roles ignore it.
    case write(relativePath: String, role: DeviceFileRole, contents: DeviceFileContents, replacesForeign: Bool = false,
               subject: String? = nil, libraryPath: String? = nil)
    case delete(relativePath: String, reason: DeviceDeleteReason)
    /// An audio file CrateDigger sent and the owner no longer keeps on the
    /// device. It goes only while it is still the write of session `sentIn` on
    /// a volume known by its UUID, its size unchanged, and every one of
    /// `libraryFiles` (paths on the Mac it is a copy of) is there to read.
    /// Not backed up: the library has it.
    case deleteSentAudio(relativePath: String, sentIn: UUID, libraryFiles: [String])
    /// An audio file the user chose to Replace in the device review, written
    /// over the file at its path whether or not CrateDigger wrote that one.
    /// The write side of a `.userReplace` delete: the audio role's policy,
    /// no proof of ownership, and (as for that delete, by the duplicates
    /// spec) no backup. Where nothing is there it is an ordinary write.
    case replaceAudio(relativePath: String, contents: DeviceFileContents, libraryPath: String? = nil)

    var relativePath: String {
        switch self {
        case .write(let path, _, _, _, _, _), .delete(let path, _), .replaceAudio(let path, _, _),
             .deleteSentAudio(let path, _, _): return path
        }
    }
}

public enum DeviceFileOutcome: Equatable, Sendable {
    case written, unchanged, refusedForeign, refusedPolicy(String), refusedWrongVolume, refusedNoSpace,
         deleted, alreadyGone, refusedNotAppleDouble, failed(String)
}

/// Who put the file at a path there.
public enum DeviceFileOwnership: Equatable, Sendable {
    case absent, ours, notOurs
}

/// The one door PodBox writers go through (spec invariant I1): every
/// operation is checked against the volume, the policy and the journal, and
/// only then handed to `DeviceFileIO`.
///
/// The volume (I7): at init the executor captures the root's identity (device
/// and inode from `stat`) and its volume UUID. Before the plan and before each
/// operation the root must still be that same mount point, a mount point at
/// all, and report the expected UUID when one was given. "Whatever is at that
/// path now" is never enough. Journal records from another volume UUID are
/// not ours here.
///
/// For a write: (1) the volume, (2) the policy, for the file and for its
/// `.cdtmp`, both as given and after resolving symlinks (I2), (3) an existing
/// file with identical bytes is left alone (I5), (4) there is room for it plus
/// `freeSpaceMargin`, (5) a file the journal proves ours is backed up and
/// replaced (a video is replaced without a backup, below), anything else is
/// foreign and refused (I3), (6) the bytes land
/// through a flushed temp and a rename, attributes stripped (I8), and on FAT
/// or exFAT the `._` twin macOS made for the file's (and each new folder's)
/// unremovable `com.apple.provenance` is taken away again
/// (`DeviceFileIO.removeProvenanceTwins`: only a twin that was not there
/// before and holds nothing else; not journalled), (7) the journal records
/// it. A delete needs the journal's proof for `ownedByCrateDigger` and backs
/// the file up first; audio the owner stopped keeping needs the proof of
/// `deleteSentAudio` and is not backed up. An AppleDouble twin is
/// proven and read through one descriptor, backed up from those bytes, and
/// deleted only if the path still holds that very file, checked again
/// immediately before the `unlink` (I4).
public struct DeviceFileExecutor {
    /// Room left on the device after any write.
    public static let freeSpaceMargin: Int64 = 8 * 1024 * 1024

    public let volumeRoot: URL
    public let expectedVolumeUUID: String?
    public let policy: DeviceWritePolicy
    public let journal: DeviceWriteJournal
    private let fileManager: FileManager
    private let volumeUUID: (URL) -> String?
    private let freeSpace: (URL) -> Int64?
    private let rootMustBeMountPoint: Bool
    /// The root as it was when the session was planned.
    private let capturedIdentity: VolumeIdentity?
    /// The UUID journal records are matched and written against: the expected
    /// one, else what the volume reported at init.
    private let sessionVolumeUUID: String?
    /// Tests only: runs between an AppleDouble twin's backup and its removal,
    /// so a test can swap the file in that gap.
    private let beforeAppleDoubleRemoval: ((URL) -> Void)?
    /// The volume keeps attributes in `._` files (FAT, exFAT), so a write
    /// takes away the provenance twins it caused. Read once at init: the
    /// volume is pinned by device and inode for the whole session.
    private let keepsAttributesInTwins: Bool
    /// Tests only: runs on each folder the write created and on the landed
    /// file, before their provenance twins are settled, so a test can stand
    /// in for the kernel making one.
    private let afterLanding: ((URL) -> Void)?

    public init(volumeRoot: URL, expectedVolumeUUID: String?, policy: DeviceWritePolicy,
                journal: DeviceWriteJournal, fileManager: FileManager = .default,
                volumeUUID: @escaping (URL) -> String? = DeviceFileExecutor.systemVolumeUUID,
                freeSpace: @escaping (URL) -> Int64? = DeviceFileExecutor.systemFreeSpace) {
        self.init(volumeRoot: volumeRoot, expectedVolumeUUID: expectedVolumeUUID, policy: policy,
                  journal: journal, fileManager: fileManager, volumeUUID: volumeUUID, freeSpace: freeSpace,
                  rootMustBeMountPoint: true)
    }

    /// Tests only: `rootMustBeMountPoint: false` lets a temp folder stand in
    /// for a device. Every other volume check still applies. `fileSystemType`
    /// lets an APFS folder stand in for FAT.
    init(volumeRoot: URL, expectedVolumeUUID: String?, policy: DeviceWritePolicy,
         journal: DeviceWriteJournal, fileManager: FileManager = .default,
         volumeUUID: @escaping (URL) -> String? = DeviceFileExecutor.systemVolumeUUID,
         freeSpace: @escaping (URL) -> Int64? = DeviceFileExecutor.systemFreeSpace,
         fileSystemType: (URL) -> String? = AppleDoubleSweeper.systemFileSystemType,
         rootMustBeMountPoint: Bool, beforeAppleDoubleRemoval: ((URL) -> Void)? = nil,
         afterLanding: ((URL) -> Void)? = nil) {
        self.volumeRoot = volumeRoot
        self.expectedVolumeUUID = expectedVolumeUUID
        self.policy = policy
        self.journal = journal
        self.fileManager = fileManager
        self.volumeUUID = volumeUUID
        self.freeSpace = freeSpace
        self.rootMustBeMountPoint = rootMustBeMountPoint
        self.beforeAppleDoubleRemoval = beforeAppleDoubleRemoval
        self.afterLanding = afterLanding
        keepsAttributesInTwins = fileSystemType(volumeRoot).map(AppleDoubleSweeper.sweptFileSystems.contains) ?? false
        capturedIdentity = VolumeIdentity(of: volumeRoot)
        sessionVolumeUUID = expectedVolumeUUID ?? (capturedIdentity == nil ? nil : volumeUUID(volumeRoot))
    }

    /// The volume UUID at `root`, read fresh every time: a new URL made from
    /// the path, its cache emptied, so Foundation cannot answer from values
    /// it cached on a URL the caller kept (another iPod at the same mount
    /// point must not read as the first).
    public static func systemVolumeUUID(_ root: URL) -> String? {
        var fresh = URL(fileURLWithPath: root.path, isDirectory: true)
        fresh.removeAllCachedResourceValues()
        return try? fresh.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }

    public static func systemFreeSpace(_ root: URL) -> Int64? {
        (try? root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(Int64.init)
    }

    /// True when `root` is where a file system is mounted (its real path is
    /// the mount point `statfs` reports), not a folder on some other disk.
    public static func isMountPoint(_ root: URL) -> Bool {
        guard let real = realpath(root.path, nil) else { return false }
        let path = String(cString: real)
        free(real)
        var info = statfs()
        guard statfs(path, &info) == 0 else { return false }
        let mountedOn = withUnsafeBytes(of: info.f_mntonname) {
            String(cString: $0.bindMemory(to: CChar.self).baseAddress!)
        }
        return mountedOn == path
    }

    /// Whether the volume mounted at `root` now is the one with `uuid`, or
    /// any volume at all when that is not known. Read fresh; off the main actor.
    public static func isVolume(_ uuid: String?, mountedAt root: URL) -> Bool {
        isMountPoint(root) && (uuid == nil || systemVolumeUUID(root) == uuid)
    }

    /// Applies `ops` in order. The outcomes are index-aligned with `ops`.
    /// `progress` gets (operations done, total) after each one.
    public func apply(_ ops: [DeviceFileOperation], sessionID: UUID,
                      progress: (Int, Int) -> Void = { _, _ in }) -> [DeviceFileOutcome] {
        guard isExpectedVolume() else {
            return ops.map { _ in .refusedWrongVolume }
        }

        // Only temps an earlier (crashed) session on this volume announced
        // are ever cleaned up as stale: asked of the journal's index per
        // path, never by filtering the whole journal.
        let journal = self.journal
        let volume = sessionVolumeUUID
        let earlierIntents = { (key: String) in
            journal.hasTempIntent(forKey: key, volumeUUID: volume, otherThan: sessionID)
        }
        recordTempIntents(for: ops, sessionID: sessionID)

        var outcomes: [DeviceFileOutcome] = []
        outcomes.reserveCapacity(ops.count)
        for (index, op) in ops.enumerated() {
            let outcome: DeviceFileOutcome
            if !isExpectedVolume() {
                outcome = .refusedWrongVolume
            } else {
                switch op {
                case let .write(path, role, contents, replacesForeign, subject, libraryPath):
                    outcome = write(path, role: role, contents: contents, replacesForeign: replacesForeign,
                                    subject: subject, libraryPath: libraryPath, sessionID: sessionID,
                                    earlierIntents: earlierIntents)
                case let .replaceAudio(path, contents, libraryPath):
                    outcome = write(path, role: .audio, contents: contents, replacesForeign: false,
                                    userReplace: true, subject: nil, libraryPath: libraryPath, sessionID: sessionID,
                                    earlierIntents: earlierIntents)
                case let .delete(path, reason):
                    outcome = delete(path, reason: reason, sessionID: sessionID, earlierIntents: earlierIntents)
                case let .deleteSentAudio(path, sentIn, libraryFiles):
                    // The library first: it can be slow (a drive waking up),
                    // and the device file is proven last, right before it goes.
                    outcome = Self.areReadable(libraryFiles, besides: volumeRoot)
                        ? delete(path, reason: .sentAudio, sentIn: sentIn, sessionID: sessionID,
                                 earlierIntents: earlierIntents)
                        : .failed(Self.noLibraryFileReason)
                }
            }
            outcomes.append(outcome)
            progress(index + 1, ops.count)
        }
        return outcomes
    }

    // MARK: - Write

    private func write(_ path: String, role: DeviceFileRole, contents: DeviceFileContents, replacesForeign: Bool,
                       userReplace: Bool = false, subject: String?, libraryPath: String?,
                       sessionID: UUID, earlierIntents: (String) -> Bool) -> DeviceFileOutcome {
        // (2) The file and the temp it lands through, as given and as resolved.
        let tempPath = path + DeviceFileIO.tempSuffix
        let target: URL
        switch resolve(path, check: { resolved in
            try policy.checkWrite(resolved, role: role)
            try policy.checkWrite(resolved + DeviceFileIO.tempSuffix, role: .temp)
        }) {
        case .success(let url): target = url
        case .failure(let refusal): return refusal.outcome
        }

        let incomingSize: Int64
        switch contents {
        case .data(let data): incomingSize = Int64(data.count)
        case .file(let source):
            guard let size = regularFileSize(source) else {
                return .failed("The file to copy is missing: \(source.lastPathComponent)")
            }
            incomingSize = size
        }

        // (3) Identical bytes need nothing, not even room. Hashed only when the sizes agree.
        let existing = fileState(target)
        if case .regular(let size) = existing, size == incomingSize {
            do {
                if try DeviceFileIO.sha256(of: target) == hash(of: contents) { return .unchanged }
            } catch {
                return .failed("Could not read \(target.lastPathComponent): \(describe(error))")
            }
        }

        // (4) Room.
        if let available = freeSpace(volumeRoot), available < incomingSize + Self.freeSpaceMargin {
            return .refusedNoSpace
        }

        // A leftover temp is ours to clear only when an earlier session on this
        // volume said it would make one. Decided before anything is touched.
        let temp = DeviceFileIO.tempURL(for: target)
        var staleTemp = false
        switch fileState(temp) {
        case .missing:
            break
        case .other:
            return .refusedForeign
        case .regular:
            guard earlierIntents(DeviceWritePolicy.key(forRelativePath: tempPath)),
                  (try? policy.checkDelete(tempPath, reason: .staleTemp)) != nil
            else { return .refusedForeign }
            staleTemp = true
        }

        // (5) What is there already.
        var kind = DeviceFileRecord.Kind.created
        var backupFile: String?
        switch existing {
        case .missing:
            break
        case .other:
            return .refusedForeign
        case .regular(let size):
            do {
                if !userReplace {
                    let owned = try isOwned(path, at: target, size: size)
                    guard owned || (replacesForeign && role == .cover) else { return .refusedForeign }
                    // Our own video is a conversion the Mac can make again, and
                    // often gigabytes: a copy of each would fill the Mac.
                    if role != .video {
                        backupFile = try journal.backUp(fileAt: target, relativePath: path, sessionID: sessionID)
                    }
                }
                kind = .replaced
            } catch {
                return .failed("Could not read \(target.lastPathComponent) or keep a copy of it before replacing it: \(describe(error))")
            }
        }

        // (6) Folders only for a path the policy passed, then the bytes. A
        // file that was not there must still not be there at the rename
        // (`exclusive`): one that appeared since is not ours. Folders this
        // write made are removed again when it fails and leaves them empty.
        // On FAT the provenance twins each step caused are settled right
        // after it, the new folders' first (outermost first), and noted
        // before it, so a twin that was already there is never touched.
        let folder = target.deletingLastPathComponent()
        let newFolders = missingFolders(for: target)
        let createdFolder = newFolders.first
        var fileTwins: ProvenanceTwins?
        do {
            if staleTemp { try DeviceFileIO.remove(temp) }
            if !newFolders.isEmpty {
                let folderTwins = keepsAttributesInTwins ? ProvenanceTwins.beforeCreating(newFolders) : nil
                try DeviceFileIO.createDirectory(folder, fileManager: fileManager)
                settle(folderTwins, landed: newFolders)
            }
            fileTwins = keepsAttributesInTwins ? ProvenanceTwins.beforeWriting(target, through: temp) : nil
            let exclusive = kind == .created
            switch contents {
            case .data(let data):
                try DeviceFileIO.writeAtomically(data, to: target, exclusive: exclusive, fileManager: fileManager)
            case .file(let source):
                try DeviceFileIO.copyDataOnly(from: source, to: target, exclusive: exclusive, fileManager: fileManager)
            }
            settle(fileTwins, landed: [target])
        } catch {
            // A temp the failure left behind may have left its twin too. Only
            // the temp's: every step that throws comes before the rename, so
            // a `._<target>` here was made by someone else.
            if let fileTwins {
                let tempTwin = DeviceFileIO.twinURL(of: temp)
                DeviceFileIO.removeProvenanceTwins(
                    ProvenanceTwins(removable: fileTwins.removable.filter { $0 == tempTwin }))
            }
            if let createdFolder { DeviceFileIO.removeEmptyFolders(from: folder, upTo: createdFolder) }
            if let failure = error as? DeviceFileIOError, failure.code == EEXIST { return .refusedForeign }
            return .failed(describe(error))
        }

        // (7) The journal: no hash for audio (spec D18). A hash that cannot be
        // read leaves the record without one, so the file reads as not ours.
        let written = regularFileSize(target)
        // A video's hash is taken from the Mac's copy, since reading gigabytes
        // back from an iPod takes as long as writing them.
        let sha: String?
        switch role {
        case .audio: sha = nil
        case .video: sha = try? hash(of: contents)
        default: sha = try? DeviceFileIO.sha256(of: target)
        }
        let record = DeviceFileRecord(relativePath: path, kind: kind, role: role.rawValue, size: written,
                                      sha256: sha, backupFile: backupFile,
                                      libraryPath: role == .audio ? libraryPath : nil,
                                      volumeUUID: sessionVolumeUUID, sessionID: sessionID, subject: subject,
                                      modified: role == .audio ? Self.modificationDate(of: target) : nil)
        do {
            try journal.append([record])
        } catch {
            return .failed("\(target.lastPathComponent) was written but could not be recorded, so CrateDigger will treat it as not its own: \(describe(error))")
        }
        return .written
    }

    // MARK: - Ownership

    /// Whose file is at `path`, by the journal and the size alone: quick
    /// enough to ask for a whole list. A replace proves the bytes as well.
    func ownership(of path: String) -> DeviceFileOwnership {
        switch fileState(path.split(separator: "/").reduce(volumeRoot) { $0.appendingPathComponent(String($1)) }) {
        case .missing: return .absent
        case .other: return .notOurs
        case .regular(let size):
            let record = journal.ownedRecord(forKey: DeviceWritePolicy.key(forRelativePath: path),
                                             volumeUUID: sessionVolumeUUID)
            return record?.sha256 != nil && record?.size == size ? .ours : .notOurs
        }
    }

    // MARK: - Delete

    private func delete(_ path: String, reason: DeviceDeleteReason, sentIn: UUID? = nil, sessionID: UUID,
                        earlierIntents: (String) -> Bool) -> DeviceFileOutcome {
        let target: URL
        switch resolve(path, check: { try policy.checkDelete($0, reason: reason) }) {
        case .success(let url): target = url
        case .failure(let refusal): return refusal.outcome
        }

        let size: Int64
        switch fileState(target) {
        case .missing: return .alreadyGone
        case .other: return reason == .appleDouble ? .refusedNotAppleDouble : .refusedForeign
        case .regular(let found): size = found
        }

        var backupFile: String?
        switch reason {
        case .userReplace:
            break // the user chose this; no proof and no backup (duplicates spec)
        case .sentAudio:
            guard let sentIn, isSentAudio(path, at: target, size: size, sentIn: sentIn) else { return .refusedForeign }
        case .staleTemp:
            guard earlierIntents(DeviceWritePolicy.key(forRelativePath: path)) else { return .refusedForeign }
        case .ownedByCrateDigger:
            do {
                guard try isOwned(path, at: target, size: size) else { return .refusedForeign }
                backupFile = try journal.backUp(fileAt: target, relativePath: path, sessionID: sessionID)
            } catch {
                return .failed("Could not keep a copy of \(target.lastPathComponent) before removing it: \(describe(error))")
            }
        case .appleDouble:
            // The proof again, now: the file may have changed since the plan.
            // (The policy above has re-checked that it is the twin of a media file.)
            guard let proof = DeviceFileIO.proveAppleDouble(target) else { return .refusedNotAppleDouble }
            do {
                backupFile = try journal.backUp(proof.bytes, relativePath: path, sessionID: sessionID)
            } catch {
                return .failed("Could not keep a copy of \(target.lastPathComponent) before removing it: \(describe(error))")
            }
            beforeAppleDoubleRemoval?(target)
            do {
                switch try DeviceFileIO.removeProvenAppleDouble(target, proof: proof) {
                case .removed: break
                case .changed: return .refusedNotAppleDouble // the backup stays on the Mac, unused
                case .gone: return .alreadyGone
                }
            } catch {
                return .failed(describe(error))
            }
        }

        if reason != .appleDouble {
            do { try DeviceFileIO.remove(target) } catch { return .failed(describe(error)) }
        }

        let record = DeviceFileRecord(relativePath: path, kind: .deleted, role: reason.rawValue, size: size,
                                      backupFile: backupFile, volumeUUID: sessionVolumeUUID, sessionID: sessionID)
        do {
            try journal.append([record])
        } catch {
            return .failed("\(target.lastPathComponent) was removed but could not be recorded: \(describe(error))")
        }
        return .deleted
    }

    // MARK: - Checks

    private struct Refusal: Error {
        let outcome: DeviceFileOutcome
    }

    /// `check`, run on the path as given and again on the path its folder
    /// really resolves to, so a symlink cannot carry an operation out of its area.
    private func resolve(_ path: String, check: (String) throws -> Void) -> Result<URL, Refusal> {
        do {
            try check(path)
        } catch {
            return .failure(Refusal(outcome: .refusedPolicy(describe(error))))
        }
        let target = path.split(separator: "/").reduce(volumeRoot) { $0.appendingPathComponent(String($1)) }
        guard let folder = DeviceWritePolicy.relativePath(of: target.deletingLastPathComponent(), under: volumeRoot)
        else {
            return .failure(Refusal(outcome: .refusedPolicy("the path leads off the device")))
        }
        let resolved = folder.isEmpty ? target.lastPathComponent : folder + "/" + target.lastPathComponent
        do {
            try check(resolved)
        } catch {
            return .failure(Refusal(outcome: .refusedPolicy(describe(error))))
        }
        return .success(target)
    }

    /// The same mount point the session was planned on: same device and
    /// inode as at init, a folder, a mount point (unless a test allowed a
    /// plain folder), and the expected UUID when there is one.
    private func isExpectedVolume() -> Bool {
        guard let capturedIdentity, VolumeIdentity(of: volumeRoot) == capturedIdentity else { return false }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: volumeRoot.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return false }
        if rootMustBeMountPoint, !Self.isMountPoint(volumeRoot) { return false }
        guard let expectedVolumeUUID else { return true }
        return volumeUUID(volumeRoot) == expectedVolumeUUID
    }

    /// Ours only when the journal's last act here, on this volume, was a write
    /// and the size and hash it recorded are what is on disk now (I3). The
    /// file is hashed only when the size already agrees.
    private func isOwned(_ path: String, at url: URL, size: Int64) throws -> Bool {
        guard let record = journal.ownedRecord(forKey: DeviceWritePolicy.key(forRelativePath: path),
                                               volumeUUID: sessionVolumeUUID),
              let recordedHash = record.sha256, record.size == size
        else { return false }
        return try DeviceFileIO.sha256(of: url) == recordedHash
    }

    /// The audio file at `path` is what session `sentIn` wrote on this very
    /// volume. Stricter than `isOwned` about the volume, because audio has no
    /// hash to go by: a record or a session with no UUID proves nothing, and
    /// neither does a file written to since.
    private func isSentAudio(_ path: String, at url: URL, size: Int64, sentIn: UUID) -> Bool {
        guard let expectedVolumeUUID, let modified = Self.modificationDate(of: url),
              let record = journal.ownedRecord(forKey: DeviceWritePolicy.key(forRelativePath: path),
                                               volumeUUID: expectedVolumeUUID)
        else { return false }
        return record.role == DeviceFileRole.audio.rawValue && record.volumeUUID == expectedVolumeUUID
            && record.sessionID == sentIn && record.size == size && !record.wasChanged(nowDated: modified)
    }

    /// Read from the disk, not from values Foundation may have cached.
    private static func modificationDate(of url: URL) -> Date? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
    }

    static let noLibraryFileReason = "Its file in the library is not on this Mac now, so this copy was kept"

    /// Every path is a file on the Mac that can be read, and none is on the
    /// device itself: a library can list files there, and then the file about
    /// to go would be its own proof.
    private static func areReadable(_ libraryFiles: [String], besides volumeRoot: URL) -> Bool {
        !libraryFiles.isEmpty && libraryFiles.allSatisfy { path in
            guard let real = realpath(path, nil) else { return false }
            defer { free(real) }
            var info = stat()
            return stat(real, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG && info.st_size > 0
                && access(real, R_OK) == 0
                && DeviceWritePolicy.relativePath(of: URL(fileURLWithPath: String(cString: real)), under: volumeRoot) == nil
        }
    }

    /// One `tempIntent` per `.cdtmp` the writes in `ops` may leave, before
    /// the first of them. A failure here costs only the cleanup of a temp a
    /// crash leaves behind, which then reads as foreign: the safe way round.
    private func recordTempIntents(for ops: [DeviceFileOperation], sessionID: UUID) {
        let intents: [DeviceFileRecord] = ops.compactMap { op in
            let planned: (path: String, role: DeviceFileRole)
            switch op {
            case let .write(path, role, _, _, _, _): planned = (path, role)
            case let .replaceAudio(path, _, _): planned = (path, .audio)
            case .delete, .deleteSentAudio: return nil
            }
            let (path, role) = planned
            guard (try? policy.checkWrite(path, role: role)) != nil,
                  (try? policy.checkWrite(path + DeviceFileIO.tempSuffix, role: .temp)) != nil
            else { return nil }
            return DeviceFileRecord(relativePath: path + DeviceFileIO.tempSuffix, kind: .tempIntent,
                                    role: DeviceFileRole.temp.rawValue, volumeUUID: sessionVolumeUUID,
                                    sessionID: sessionID)
        }
        try? journal.append(intents)
    }

    /// Which file system object the root is: device and inode, from `stat`.
    private struct VolumeIdentity: Equatable {
        let device: Int64
        let inode: UInt64

        init?(of url: URL) {
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            device = Int64(info.st_dev)
            inode = UInt64(info.st_ino)
        }
    }

    private enum FileState {
        case missing
        case regular(size: Int64)
        /// A folder, a symlink or anything else CrateDigger never writes.
        case other
    }

    private func fileState(_ url: URL) -> FileState {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return .missing }
        guard (info.st_mode & S_IFMT) == S_IFREG else { return .other }
        return .regular(size: Int64(info.st_size))
    }

    /// The folders on the way to `target` that do not exist yet (within the
    /// volume), outermost first; empty when its folder is there.
    /// The target is the root with components appended, so a plain prefix
    /// of its path is the root's (no standardising: Foundation rewrites
    /// `/private/tmp` as `/tmp` for one URL and not another).
    private func missingFolders(for target: URL) -> [URL] {
        let rootPath = volumeRoot.path.hasSuffix("/") ? String(volumeRoot.path.dropLast()) : volumeRoot.path
        var missing: [URL] = []
        var folder = target.deletingLastPathComponent()
        while folder.path.hasPrefix(rootPath + "/"), !fileManager.fileExists(atPath: folder.path) {
            missing.insert(folder, at: 0)
            folder = folder.deletingLastPathComponent()
        }
        return missing
    }

    /// The test hook on what landed, then the twins it caused (nil: not a
    /// volume that keeps attributes in `._` files). Never fails the write.
    private func settle(_ twins: ProvenanceTwins?, landed: [URL]) {
        for url in landed { afterLanding?(url) }
        if let twins { DeviceFileIO.removeProvenanceTwins(twins) }
    }

    private func regularFileSize(_ url: URL) -> Int64? {
        guard case .regular(let size) = fileState(url) else { return nil }
        return size
    }

    private func hash(of contents: DeviceFileContents) throws -> String {
        switch contents {
        case .data(let data): return SHA256.hash(data: data).hexString
        case .file(let url): return try DeviceFileIO.sha256(of: url)
        }
    }

    private func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
