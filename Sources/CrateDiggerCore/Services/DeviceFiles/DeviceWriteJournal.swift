import Darwin
import Foundation

/// One thing CrateDigger did to one file on a device.
public struct DeviceFileRecord: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case created, replaced, deleted
        /// Written before a session's first write: a `.cdtmp` path that
        /// session may leave behind if it is interrupted. Not ownership.
        case tempIntent
    }

    /// NFC, case-folded (`DeviceWritePolicy.key(forRelativePath:)`).
    public let relativeKey: String
    /// As written.
    public let relativePath: String
    public let kind: Kind
    /// `DeviceFileRole.rawValue`, or the delete reason for a deletion.
    public let role: String
    public let size: Int64?
    /// nil for audio (spec D18).
    public let sha256: String?
    /// Replaced or deleted files: a copy kept on the Mac, relative to the journal folder.
    public let backupFile: String?
    /// Audio only: the library track the file is a copy of
    /// (`ListeningStore.key(for:)`), where it is now. A hint, never proof.
    /// nil in records from before it was kept.
    public fileprivate(set) var libraryPath: String?
    public let volumeUUID: String?
    public let sessionID: UUID
    public let date: Date
    /// Who a written file is for, when the writer said (an artist picture's
    /// player key). Absent from records written before it existed.
    public let subject: String?
    /// Audio only: the date the file had on the device right after the write.
    /// nil in records from before it was kept.
    public let modified: Date?

    public init(relativePath: String, kind: Kind, role: String, size: Int64? = nil, sha256: String? = nil,
                backupFile: String? = nil, libraryPath: String? = nil, volumeUUID: String? = nil,
                sessionID: UUID, date: Date = Date(), subject: String? = nil, modified: Date? = nil) {
        relativeKey = DeviceWritePolicy.key(forRelativePath: relativePath)
        self.relativePath = relativePath
        self.kind = kind
        self.role = role
        self.size = size
        self.sha256 = sha256
        self.backupFile = backupFile
        self.libraryPath = libraryPath
        self.volumeUUID = volumeUUID
        self.sessionID = sessionID
        self.date = date
        self.subject = subject
        self.modified = modified
    }

    /// The file's date is not the one this write left on it, so something
    /// else wrote to it or took its place since. FAT keeps local time to two
    /// seconds, which reads shifted by whole quarter hours after a change of
    /// time zone, so a difference such a shift explains does not count. A
    /// record without the date can only tell that a file is far too new.
    func wasChanged(nowDated now: Date?) -> Bool {
        guard let now else { return false }
        let longestShift: TimeInterval = 15 * 3600, rounding: TimeInterval = 3
        guard let modified else { return now.timeIntervalSince(date) > longestShift }
        let difference = abs(now.timeIntervalSince(modified))
        let beyondShift = abs(difference.remainder(dividingBy: 900))
        return difference > longestShift + rounding || beyondShift > rounding
    }
}

/// What CrateDigger wrote to one device, kept on the Mac: the proof of
/// ownership a writer needs before it may replace or delete a file (spec
/// invariant I3), and the backups that make a replace or delete reversible.
///
/// `<AppSupport>/CrateDigger/DeviceJournal/<profileID>/journal.jsonl`, one
/// JSON record per line, appended and flushed; backups under
/// `backups/<sessionID>/<relativePath>`. A line of another shape says library
/// files moved (`repointLibraryPaths`). A line cut off by a crash is
/// skipped on load, so the file it described reads as not ours: the safe way
/// to be wrong.
public final class DeviceWriteJournal: @unchecked Sendable {
    public static let fileName = "journal.jsonl"
    public static let backupsFolder = "backups"

    /// `<dir>/<profileID>/`.
    public let folder: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private var allRecords: [DeviceFileRecord] = []
    /// Every non-`tempIntent` record per key, oldest first, as indices into `allRecords`.
    private var historyByKey: [String: [Int]] = [:]
    /// The records that name each library path, likewise.
    private var recordsByLibraryPath: [String: [Int]] = [:]
    /// Every `tempIntent` per key: which volume and session announced it.
    private var intentsByKey: [String: [(volumeUUID: String?, sessionID: UUID)]] = [:]

    /// One instance per profile and folder for the whole app, so every
    /// writer sees every record the others appended.
    private static let sharedLock = NSLock()
    private static var sharedJournals: [String: DeviceWriteJournal] = [:]

    /// The app's one journal for `profileID` (loaded on first use, so call
    /// it off the main actor the first time).
    public static func shared(profileID: UUID, directory: URL? = nil) -> DeviceWriteJournal {
        let folder = (directory ?? defaultDirectory).appendingPathComponent(profileID.uuidString, isDirectory: true)
        sharedLock.lock()
        defer { sharedLock.unlock() }
        if let journal = sharedJournals[folder.path] { return journal }
        let journal = DeviceWriteJournal(profileID: profileID, directory: directory)
        sharedJournals[folder.path] = journal
        return journal
    }

    public static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return support.appendingPathComponent("CrateDigger/DeviceJournal", isDirectory: true)
    }

    public init(profileID: UUID, directory: URL? = nil, fileManager: FileManager = .default) {
        folder = (directory ?? Self.defaultDirectory)
            .appendingPathComponent(profileID.uuidString, isDirectory: true)
        self.fileManager = fileManager
        load()
    }

    var journalURL: URL { folder.appendingPathComponent(Self.fileName) }

    /// The latest record for `key`, if our last act there was a write. With
    /// a `volumeUUID`, records made on another volume are not ours here: a
    /// profile can match two devices, and the same path on each is a
    /// different file. A record or a caller with no UUID cannot tell, and
    /// matches.
    public func ownedRecord(forKey key: String, volumeUUID: String? = nil) -> DeviceFileRecord? {
        lock.lock()
        defer { lock.unlock() }
        return ownedRecord(in: historyByKey[DeviceWritePolicy.key(forRelativePath: key)] ?? [], volumeUUID: volumeUUID)
    }

    /// The caller holds the lock.
    private func ownedRecord(in history: [Int], volumeUUID: String?) -> DeviceFileRecord? {
        guard let last = history.last(where: { Self.sameVolume(allRecords[$0].volumeUUID, volumeUUID) }),
              allRecords[last].kind == .created || allRecords[last].kind == .replaced
        else { return nil }
        return allRecords[last]
    }

    /// True unless both UUIDs are known and differ.
    public static func sameVolume(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return true }
        return a == b
    }

    /// The files of one role on this volume that are ours, by the rule of
    /// `ownedRecord`, one record each and in no order. Whether a file is still
    /// the one recorded is for the caller to check (`size`, `sha256`).
    public func ownedRecords(role: DeviceFileRole, volumeUUID: String?) -> [DeviceFileRecord] {
        lock.lock()
        defer { lock.unlock() }
        return historyByKey.values.compactMap { ownedRecord(in: $0, volumeUUID: volumeUUID) }
            .filter { $0.role == role.rawValue }
    }

    public func ownedAudioRecords(volumeUUID: String?) -> [DeviceFileRecord] {
        ownedRecords(role: .audio, volumeUUID: volumeUUID)
    }

    /// Which library track the last audio file written at each path was a copy
    /// of: device key to library path. A path whose file has been deleted
    /// since is in it too, since a play of that file may still wait in the
    /// player's log. No proof that anything is on the device, or ours.
    public func libraryPathHints(volumeUUID: String?) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return historyByKey.compactMapValues { history in
            history.last {
                let record = allRecords[$0]
                return record.role == DeviceFileRole.audio.rawValue && record.kind != .deleted
                    && Self.sameVolume(record.volumeUUID, volumeUUID)
            }.flatMap { allRecords[$0].libraryPath }
        }
    }

    /// Every record, in the order written (temp intents included).
    public var records: [DeviceFileRecord] {
        lock.lock()
        defer { lock.unlock() }
        return allRecords
    }

    public func records(sessionID: UUID) -> [DeviceFileRecord] {
        records.filter { $0.sessionID == sessionID }
    }

    /// Where a session's copies of replaced or deleted files go:
    /// `backups/<sessionID>` in this journal's folder, on the Mac.
    public func backupFolder(sessionID: UUID) -> URL {
        folder.appendingPathComponent(Self.backupsFolder, isDirectory: true)
            .appendingPathComponent(sessionID.uuidString, isDirectory: true)
    }

    /// The session's backup folder when the session kept a copy of anything
    /// (one of its records names a backup) and the folder is there; nil
    /// otherwise, so a summary offers Show Copies in Finder only when there
    /// is something to show.
    public func backupFolderIfUsed(sessionID: UUID) -> URL? {
        guard records(sessionID: sessionID).contains(where: { $0.backupFile != nil }) else { return nil }
        let url = backupFolder(sessionID: sessionID)
        var isFolder: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        return url
    }

    /// Whether a session other than `sessionID` said it would make a temp at
    /// `key` on this volume (`sameVolume`): only such a temp is ever cleared
    /// as stale. Indexed, so a long journal costs nothing per write.
    public func hasTempIntent(forKey key: String, volumeUUID: String?, otherThan sessionID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (intentsByKey[DeviceWritePolicy.key(forRelativePath: key)] ?? []).contains {
            $0.sessionID != sessionID && Self.sameVolume($0.volumeUUID, volumeUUID)
        }
    }

    /// Appended and flushed to disk before returning. The file is opened
    /// with `O_APPEND` and each call's lines go in one `write`, so two
    /// writers (two instances, or another process) can never interleave
    /// inside a line or overwrite each other.
    public func append(_ records: [DeviceFileRecord]) throws {
        guard !records.isEmpty else { return }
        let encoder = Self.encoder()
        let lines = try records.map { try encoder.encode($0) }

        lock.lock()
        defer { lock.unlock() }
        try appendLines(lines)
        for record in records { remember(record) }
    }

    // MARK: - Library files that move

    /// A line that says library files moved: every path at once, so a swap
    /// reads right. A build that does not know it skips it, as it does any
    /// line it cannot read.
    private struct LibraryMoves: Codable {
        let libraryMoves: [String: String]
    }

    /// Follows library files to their new paths, as `ListeningStore.repoint`
    /// does for the history. `moves` maps old `ListeningStore.key` paths to
    /// new ones. Appends one line, or none when no file here came from any of them.
    public func repointLibraryPaths(_ moves: [String: String]) throws {
        lock.lock()
        defer { lock.unlock() }
        let ours = moves.filter { $0.key != $0.value && recordsByLibraryPath[$0.key] != nil }
        guard !ours.isEmpty else { return }
        try appendLines([try Self.encoder().encode(LibraryMoves(libraryMoves: ours))])
        follow(ours)
    }

    /// The same for the journal of every device, connected or not. Reads any
    /// not loaded yet, so call it off the main actor, one call at a time and
    /// in the order the files moved. One that cannot be written is logged and
    /// keeps the old paths, which then name no track.
    public static func repointLibraryPaths(_ moves: [String: String], inEveryJournalUnder directory: URL? = nil) {
        guard !moves.isEmpty else { return }
        let base = directory ?? defaultDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        for profileID in names.compactMap(UUID.init(uuidString:)) {
            do {
                try shared(profileID: profileID, directory: base).repointLibraryPaths(moves)
            } catch {
                AppLog.library.error("A device journal could not follow moved files: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func follow(_ moves: [String: String]) {
        // Every old path let go before any new one is taken: one file's new
        // path can be another's old one.
        let moving = moves.compactMap { old, new in recordsByLibraryPath.removeValue(forKey: old).map { (new, $0) } }
        for (new, indices) in moving {
            for index in indices { allRecords[index].libraryPath = new }
            recordsByLibraryPath[new, default: []] += indices
        }
    }

    // MARK: - The file

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// One `write` and an `fsync`. The caller holds the lock.
    private func appendLines(_ lines: [Data]) throws {
        var payload = Data()
        for line in lines {
            payload.append(line)
            payload.append(0x0a)
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = journalURL
        // On the Mac, never on the device. Read too: checks the last byte.
        let fd = open(url.path, O_RDWR | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { throw Self.posixError(url) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Self.posixError(url) }
        if info.st_size > 0 {
            // A crash can leave a last line without its newline; start ours on a fresh line.
            var last: UInt8 = 0
            if pread(fd, &last, 1, off_t(info.st_size - 1)) == 1, last != 0x0a { payload.insert(0x0a, at: 0) }
        }
        let written = payload.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard written == payload.count else { throw Self.posixError(url) }
        guard fsync(fd) == 0 else { throw Self.posixError(url) }
    }

    private static func posixError(_ url: URL) -> CocoaError {
        CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path,
                                                 NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)])
    }

    /// Keeps `data` on the Mac under `backups/<sessionID>/<relativePath>` and
    /// returns that path relative to `folder`.
    public func backUp(_ data: Data, relativePath: String, sessionID: UUID) throws -> String {
        let (url, relative) = try backupDestination(relativePath: relativePath, sessionID: sessionID)
        try data.write(to: url) // on the Mac
        return relative
    }

    /// Copies the file at `url` (on the device) to the Mac; see `backUp(_:relativePath:sessionID:)`.
    public func backUp(fileAt url: URL, relativePath: String, sessionID: UUID) throws -> String {
        let (destination, relative) = try backupDestination(relativePath: relativePath, sessionID: sessionID)
        try fileManager.copyItem(at: url, to: destination) // device to Mac: reads the device only
        return relative
    }

    // MARK: - Private

    private func backupDestination(relativePath: String, sessionID: UUID) throws -> (URL, String) {
        let parts = relativePath.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0 == "." || $0 == ".." }) else {
            throw DeviceWritePolicyError.forbidden("a backup needs a plain relative path")
        }
        let base = [Self.backupsFolder, sessionID.uuidString] + parts.dropLast()
        let directory = base.reduce(folder) { $0.appendingPathComponent($1, isDirectory: true) }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // The same file backed up twice in one session keeps both copies.
        var name = parts[parts.count - 1]
        var counter = 1
        while fileManager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            counter += 1
            name = "\(parts[parts.count - 1]).\(counter)"
        }
        return (directory.appendingPathComponent(name), (base + [name]).joined(separator: "/"))
    }

    private func load() {
        guard let data = fileManager.contents(atPath: journalURL.path) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for line in data.split(separator: 0x0a) where !line.isEmpty {
            // Blank, foreign or cut-off lines are skipped: what they described reads as not ours.
            if let record = try? decoder.decode(DeviceFileRecord.self, from: Data(line)) {
                remember(record)
            } else if let moves = try? decoder.decode(LibraryMoves.self, from: Data(line)) {
                follow(moves.libraryMoves)
            }
        }
    }

    private func remember(_ record: DeviceFileRecord) {
        allRecords.append(record)
        guard record.kind != .tempIntent else {
            intentsByKey[DeviceWritePolicy.key(forRelativePath: record.relativeKey), default: []]
                .append((record.volumeUUID, record.sessionID))
            return
        }
        let index = allRecords.count - 1
        historyByKey[DeviceWritePolicy.key(forRelativePath: record.relativeKey), default: []].append(index)
        if let path = record.libraryPath { recordsByLibraryPath[path, default: []].append(index) }
    }
}
