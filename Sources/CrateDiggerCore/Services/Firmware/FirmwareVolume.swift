import Darwin
import DiskArbitration
import Foundation

/// What a disk check found.
public enum FirmwareDiskVerdict: Equatable, Sendable {
    case clean
    /// What a pulled cable leaves: it does not stand in the way, and Disk
    /// Utility can tidy it afterwards. The check's own lines.
    case harmless([String])
    case faulty(String)

    /// The faults that do not block: lost clusters and a wrong `..` entry. The
    /// free count is only a note beside them, wrong after any cut-off write.
    private static let pulledCableFaults = [
        "^Found orphan cluster\\(s\\)$",
        "^Found [0-9]+ orphaned clusters?$",
        "^`\\.\\.' entry in .+ has incorrect start cluster$",
        "^Free space in FSInfo block \\([0-9]+\\) not correct \\([0-9]+\\)$",
    ]

    /// Reads what `diskutil verifyVolume` said; `status` is its exit status.
    /// Only fsck's own lines count, and one that is not known here makes the
    /// disk faulty. A volume that could not be unmounted was not checked.
    static func reading(_ output: String, status: Int32) throws -> FirmwareDiskVerdict {
        guard status != 0 else { return .clean }
        if output.contains("Volume could not be unmounted") || output.contains("Unable to unmount volume") {
            throw FirmwareVolumeError.inUse
        }
        let lines = output.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { $0.hasPrefix("Performing fsck_msdos") }),
              let end = lines[start...].firstIndex(where: { $0.hasPrefix("File system check exit code is") })
        else { return .faulty(output.trimmingCharacters(in: .whitespacesAndNewlines)) }

        let findings = lines[(start + 1)..<end].compactMap(finding)
        let others = findings.filter { line in
            !pulledCableFaults.contains { line.range(of: $0, options: .regularExpression) != nil }
        }
        guard others.isEmpty else { return .faulty(others.joined(separator: "\n")) }
        // A failure that names no fault is one we do not understand.
        return findings.isEmpty ? .faulty(output.trimmingCharacters(in: .whitespacesAndNewlines)) : .harmless(findings)
    }

    /// One line of fsck's report, or nil when it names nothing: a phase, the
    /// closing count, or a question and the "no" that `-n` answers it with.
    private static func finding(in line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("Warning:") {
            text = String(text.dropFirst("Warning:".count)).trimmingCharacters(in: .whitespaces)
        }
        let isNoise = text.isEmpty || text.hasPrefix("**") || text == ": no"
            || ["Fix?", "Correct?", "MARK FILE SYSTEM CLEAN?"].contains(text)
            || text.range(of: "^[0-9]+ files?, ", options: .regularExpression) != nil
        return isNoise ? nil : text
    }
}

public enum FirmwareVolumeError: Error, Equatable, LocalizedError {
    case inUse, notMounted, gone, otherVolume, noAnswer
    /// Why the check could not be run to its end.
    case checkFailed(String)

    public var errorDescription: String? {
        switch self {
        case .inUse:
            return "Another app is using the iPod. Close it and try again."
        case .notMounted:
            return "The iPod did not mount again. Unplug it and connect it again."
        case .gone:
            return "The iPod is no longer connected. Connect it again."
        case .otherVolume:
            return "Another disk is where the iPod was. Connect the iPod again."
        case .noAnswer:
            return "The iPod stopped answering. Unplug it, hold Menu + Select until the logo shows, "
                + "and connect it again."
        case .checkFailed(let reason):
            return "The disk of the iPod could not be checked: \(reason.trimmingCharacters(in: .punctuationCharacters)). "
                + "Check it with First Aid in Disk Utility, then try again."
        }
    }
}

/// What the installer asks of the iPod's volume beside reading and writing
/// files. A protocol, so a test can stand in for the disk.
public protocol FirmwareVolume: AnyObject, Sendable {
    var uuid: String { get }
    /// Where the volume with this UUID is mounted now; read fresh each time.
    func root() throws -> URL
    func clusterSize() throws -> Int
    func freeBytes() throws -> Int64
    /// Unmounts without force or eject and mounts again, so that what is read
    /// next comes from the disk. The new place is `root()`.
    func remount() throws
    func checkDisk() throws -> FirmwareDiskVerdict
    /// Everything written so far, down to the disk itself, before this returns.
    func flush() throws
}

/// A mounted volume, known by its UUID. Unmount and mount go through
/// DiskArbitration, the disk check through `diskutil` (the raw disk belongs to
/// root, so `fsck_msdos` cannot be run on it directly).
///
/// A device that stops answering can hold a call for ever, so every call into
/// it runs on a thread of its own and is given up on after 20 s with
/// `noAnswer`; the check has 10 minutes.
public final class MountedFirmwareVolume: FirmwareVolume, @unchecked Sendable {
    private struct Mounted: Sendable {
        /// "disk4s1". Only a hint: a replugged disk gets another name.
        let device: String
        let mountPoint: String
        /// Mounted `nobrowse`, and to be mounted that way again.
        let isHidden: Bool
    }

    public let uuid: String
    private let runner: any CommandRunning
    private let checkLimit: TimeInterval
    private let lock = NSLock()
    private var lastSeen: Mounted

    private static let patience: TimeInterval = 20
    /// How long an unmount that is refused is tried again.
    private static let refusalPatience: TimeInterval = 5
    private static let checkPatience: TimeInterval = 600
    private static let callbacks = DispatchQueue(label: "com.cratedigger.firmware-volume")

    public convenience init(volumeRoot: URL, uuid: String) throws {
        try self.init(volumeRoot: volumeRoot, uuid: uuid,
                      runner: ProcessCommandRunner(timeoutSeconds: Self.checkPatience))
    }

    /// `runner` runs the disk check; a test hands in its own.
    init(volumeRoot: URL, uuid: String, runner: any CommandRunning,
         checkLimit: TimeInterval = MountedFirmwareVolume.checkPatience) throws {
        let found = try Self.answer(within: Self.patience) { () throws -> (entry: Mounted, uuid: String?) in
            guard let real = realpath(volumeRoot.path, nil) else { throw FirmwareVolumeError.notMounted }
            defer { free(real) }
            let path = String(cString: real)
            guard let entry = Self.mountTable().first(where: { $0.mountPoint == path }) else {
                throw FirmwareVolumeError.notMounted
            }
            return (entry, Self.uuid(ofDisk: entry.device))
        }
        guard found.uuid?.caseInsensitiveCompare(uuid) == .orderedSame else { throw FirmwareVolumeError.otherVolume }
        self.uuid = uuid
        self.runner = runner
        self.checkLimit = checkLimit
        lastSeen = found.entry
    }

    public func root() throws -> URL {
        URL(fileURLWithPath: try now().mountPoint, isDirectory: true)
    }

    public func clusterSize() throws -> Int { try sizes().cluster }

    public func freeBytes() throws -> Int64 { try sizes().free }

    public func flush() throws {
        try Self.answer(within: Self.patience) {
            let path = try self.current().mountPoint
            let result = sync_volume_np(path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT)
            guard result == 0 else {
                throw DeviceFileIOError(operation: "Flush", path: path, code: result > 0 ? result : errno)
            }
        }
    }

    public func remount() throws {
        let before = try now()
        try unmount()
        try mount(at: before.mountPoint, hidden: before.isHidden)
    }

    public func checkDisk() throws -> FirmwareDiskVerdict {
        let before = try now()
        let started = Date()
        let said: CommandOutput
        do {
            said = try runner.run(executableURL: URL(fileURLWithPath: "/usr/sbin/diskutil"),
                                  arguments: ["verifyVolume", "/dev/" + before.device])
        } catch {
            throw FirmwareVolumeError.checkFailed(error.localizedDescription)
        }
        // The check unmounts and mounts again by itself. If it did not, one try.
        if try Self.answer(within: Self.patience, { self.mounted() }) == nil {
            try mount(at: before.mountPoint, hidden: before.isHidden)
        }
        // A check that was killed for taking too long says nothing about the disk.
        if said.terminationStatus != 0, Date().timeIntervalSince(started) >= checkLimit {
            throw FirmwareVolumeError.checkFailed("it did not finish in time")
        }
        return try FirmwareDiskVerdict.reading(said.standardOutput + "\n" + said.standardError,
                                               status: said.terminationStatus)
    }

    // MARK: Unmount and mount

    /// No force and no eject: whoever has a file open keeps the volume mounted.
    func unmount() throws {
        let device = try now().device
        let deadline = Date().addingTimeInterval(Self.refusalPatience)
        while try ask(device, { disk, reply in
            DADiskUnmount(disk, DADiskUnmountOptions(kDADiskUnmountOptionDefault), Self.answered, reply)
        }) != nil {
            guard isThisVolume(device) else { throw FirmwareVolumeError.gone }
            guard Date() < deadline else { throw FirmwareVolumeError.inUse }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    /// Mounts the unmounted volume. `place` is where it was.
    func mount(at place: String, hidden: Bool) throws {
        let device = lock.withLock { lastSeen.device }
        guard isThisVolume(device) else { throw FirmwareVolumeError.gone }
        let path = Self.mountPath(for: place).map { $0 as CFURL }
        // A refusal needs no handling of its own: the look below finds the
        // volume mounted after all, or says that it is not.
        _ = try ask(device) { disk, reply in
            let noBrowse = "nobrowse" as CFString
            var arguments: [Unmanaged<CFString>?] = hidden ? [.passUnretained(noBrowse), nil] : [nil]
            withExtendedLifetime(noBrowse) {
                arguments.withUnsafeMutableBufferPointer {
                    DADiskMountWithArguments(disk, path, DADiskMountOptions(kDADiskMountOptionDefault),
                                             Self.answered, reply, $0.baseAddress!)
                }
            }
        }
        _ = try now()
    }

    /// Under /Volumes macOS picks the place itself (it removed the folder on
    /// unmount); anywhere else the old place has to be asked for.
    static func mountPath(for oldPlace: String) -> URL? {
        oldPlace.hasPrefix("/Volumes/") ? nil : URL(fileURLWithPath: oldPlace, isDirectory: true)
    }

    private static let answered: DADiskUnmountCallback = { _, dissenter, context in
        guard let context else { return }
        Unmanaged<Reply<DAReturn?>>.fromOpaque(context).takeRetainedValue()
            .send(dissenter.map { DADissenterGetStatus($0) })
    }

    /// Makes one DiskArbitration request and waits for its answer. nil: done.
    /// Otherwise the reason it was refused.
    private func ask(_ device: String, _ request: (DADisk, UnsafeMutableRawPointer) -> Void) throws -> DAReturn? {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, device) else { throw FirmwareVolumeError.gone }
        DASessionSetDispatchQueue(session, Self.callbacks)
        defer { DASessionSetDispatchQueue(session, nil) }
        let reply = Reply<DAReturn?>()
        // The callback releases it. One that never comes leaks this small box.
        request(disk, Unmanaged.passRetained(reply).toOpaque())
        return try reply.wait(Self.patience)
    }

    // MARK: Finding the volume

    private func now() throws -> Mounted {
        try Self.answer(within: Self.patience) { try self.current() }
    }

    private func sizes() throws -> (cluster: Int, free: Int64) {
        try Self.answer(within: Self.patience) {
            var info = statfs()
            guard statfs(try self.current().mountPoint, &info) == 0 else { throw FirmwareVolumeError.gone }
            return (Int(info.f_bsize), Int64(info.f_bavail) * Int64(info.f_bsize))
        }
    }

    /// Where it is mounted now, or why it is not.
    private func current() throws -> Mounted {
        if let found = mounted() { return found }
        let last = lock.withLock { lastSeen }
        if Self.mountTable().contains(where: { $0.mountPoint == last.mountPoint }) {
            throw FirmwareVolumeError.otherVolume
        }
        throw isThisVolume(last.device) ? FirmwareVolumeError.notMounted : .gone
    }

    private func mounted() -> Mounted? {
        let hint = lock.withLock { lastSeen.device }
        var table = Self.mountTable()
        // The disk it was on last time first.
        table.sort { ($0.device == hint ? 0 : 1) < ($1.device == hint ? 0 : 1) }
        guard let found = table.first(where: { isThisVolume($0.device) }) else { return nil }
        lock.withLock { lastSeen = found }
        return found
    }

    private func isThisVolume(_ device: String) -> Bool {
        Self.uuid(ofDisk: device)?.caseInsensitiveCompare(uuid) == .orderedSame
    }

    /// As DiskArbitration knows it, which it does for an unmounted disk too.
    private static func uuid(ofDisk device: String) -> String? {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, device),
              let description = DADiskCopyDescription(disk) as? [String: Any],
              let value = description[kDADiskDescriptionVolumeUUIDKey as String] else { return nil }
        return CFUUIDCreateString(nil, (value as! CFUUID)) as String
    }

    /// The mounted disks, from the system's table, without asking any of them.
    private static func mountTable() -> [Mounted] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var table = Array<statfs>(repeating: statfs(), count: Int(count) + 8) // `[statfs]` reads as the function
        let filled = getfsstat(&table, Int32(table.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return table.prefix(Int(max(filled, 0))).compactMap { entry in
            func text<T>(_ field: T) -> String {
                withUnsafeBytes(of: field) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            }
            let from = text(entry.f_mntfromname)
            guard from.hasPrefix("/dev/") else { return nil }
            return Mounted(device: String(from.dropFirst("/dev/".count)), mountPoint: text(entry.f_mntonname),
                           isHidden: entry.f_flags & UInt32(MNT_DONTBROWSE) != 0)
        }
    }

    // MARK: Giving up

    /// Runs `work` on another thread and waits `limit` seconds for it. A call
    /// that hangs stays behind on that thread.
    static func answer<T: Sendable>(within limit: TimeInterval,
                                    _ work: @escaping @Sendable () throws -> T) throws -> T {
        let reply = Reply<Result<T, Error>>()
        DispatchQueue.global(qos: .userInitiated).async { reply.send(Result { try work() }) }
        return try reply.wait(limit).get()
    }

    /// One answer that may never come.
    private final class Reply<Value>: @unchecked Sendable {
        private let arrived = DispatchSemaphore(value: 0)
        private var value: Value?

        func send(_ value: Value) {
            self.value = value
            arrived.signal()
        }

        func wait(_ limit: TimeInterval) throws -> Value {
            guard arrived.wait(timeout: .now() + limit) == .success, let value else {
                throw FirmwareVolumeError.noAnswer
            }
            return value
        }
    }
}
