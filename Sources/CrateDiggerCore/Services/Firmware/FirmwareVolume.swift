import Darwin
import DiskArbitration
import Foundation
import IOKit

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
        "^Free space in FSInfo block (is unset|\\(-?[0-9]+\\) not correct) \\(.+\\)$",
    ]

    /// fsck's last line on a disk it went all the way through.
    private static let closingCount = "^[0-9]+ files?, "

    /// Reads what `diskutil verifyVolume` said; `status` is its exit status.
    /// Only fsck's own lines count, and one that is not known here makes the
    /// disk faulty. So does a check that did not come to its closing count: the
    /// rest of the disk was not read. A volume that could not be unmounted was
    /// not checked at all.
    static func reading(_ output: String, status: Int32) throws -> FirmwareDiskVerdict {
        guard status != 0 else { return .clean }
        if output.contains("Volume could not be unmounted") || output.contains("Unable to unmount volume") {
            throw FirmwareVolumeError.inUse
        }
        let lines = output.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { $0.hasPrefix("Performing fsck_msdos") }),
              let end = lines[start...].firstIndex(where: { $0.hasPrefix("File system check exit code is") })
        else { return .faulty(output.trimmingCharacters(in: .whitespacesAndNewlines)) }

        let report = lines[(start + 1)..<end].map(withoutWarning)
        let findings = report.filter { !isNoise($0) }
        let others = findings.filter { line in
            !pulledCableFaults.contains { line.range(of: $0, options: .regularExpression) != nil }
        }
        guard others.isEmpty else { return .faulty(others.joined(separator: "\n")) }
        let cameToItsEnd = report.contains { $0.range(of: closingCount, options: .regularExpression) != nil }
        // A failure that names no fault is one we do not understand.
        guard cameToItsEnd, !findings.isEmpty else {
            return .faulty(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return .harmless(findings)
    }

    /// macOS 13 writes the same lines without the "Warning:".
    private static func withoutWarning(_ line: String) -> String {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("Warning:") else { return text }
        return String(text.dropFirst("Warning:".count)).trimmingCharacters(in: .whitespaces)
    }

    /// A line that names no fault: a phase, the closing count, or a question and
    /// the "no" that `-n` answers it with. macOS 27 puts that answer on a line
    /// of its own, older systems behind the question.
    private static func isNoise(_ text: String) -> Bool {
        text.isEmpty || text.hasPrefix("**") || text == ": no"
            || text.range(of: "^(Fix|Correct|MARK FILE SYSTEM CLEAN)\\?( no)?$", options: .regularExpression) != nil
            || text.range(of: closingCount, options: .regularExpression) != nil
    }
}

public enum FirmwareVolumeError: Error, Equatable, LocalizedError {
    case inUse
    /// Our own unmount, after which the mount was refused.
    case notMounted
    /// Unplugged, or unmounted by somebody else. macOS unmounts a disk a moment
    /// before a pulled cable shows, so the two look the same, and what to do is
    /// the same as well.
    case gone
    case otherVolume, noAnswer
    /// Two mounted disks have the iPod's volume ID.
    case twoAlike
    /// Why the check could not be run to its end.
    case checkFailed(String)

    public var errorDescription: String? {
        switch self {
        case .inUse:
            return "Another app is using the iPod. Close it and try again."
        case .notMounted:
            return "The iPod did not mount again. Unplug it and connect it again."
        case .gone:
            return "The iPod was disconnected. Connect it again. CrateDigger will show what is left to do."
        case .otherVolume:
            return "Another disk is where the iPod was. Connect the iPod again."
        case .noAnswer:
            return "The iPod stopped answering. Unplug it, hold Menu + Select until the logo shows, "
                + "and connect it again."
        case .twoAlike:
            return "Two connected disks have the same ID, as when one was copied onto the other, so CrateDigger "
                + "cannot tell them apart. Disconnect the other one, then try again."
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

/// A mounted volume, for one run. Unmount and mount go through DiskArbitration,
/// the disk check through `diskutil` (the raw disk belongs to root, so
/// `fsck_msdos` cannot be run on it directly).
///
/// It is found by its UUID, and from then on it is that very disk of that very
/// connection: a card copied onto another one has the same UUID, and a run must
/// never go on with another iPod. So one that is unplugged stays `gone`, also
/// when it is connected again.
///
/// A device that stops answering can hold a call for ever, so every call into
/// it runs on a thread of its own and is given up on after 20 s with
/// `noAnswer`; the check has 10 minutes.
public final class MountedFirmwareVolume: FirmwareVolume, @unchecked Sendable {
    private struct Mounted: Sendable {
        /// "disk4s1", its name for as long as it is connected.
        let device: String
        let mountPoint: String
        /// Mounted `nobrowse`, and to be mounted that way again.
        let isHidden: Bool
        let fileSystem: String
    }

    public let uuid: String
    private let runner: any CommandRunning
    private let checkLimit: TimeInterval
    private let device: String
    /// Of the disk in the I/O registry: given once, and never to another one,
    /// while a name such as "disk4s1" goes to the next disk.
    private let connection: UInt64
    private let lock = NSLock()
    private var lastSeen: Mounted

    private static let patience: TimeInterval = 20
    /// How long an unmount or a mount that is refused is tried again.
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
        let (found, connection) = try Self.answer(within: Self.patience) { () throws -> (Mounted, UInt64) in
            guard let real = realpath(volumeRoot.path, nil) else { throw FirmwareVolumeError.gone }
            defer { free(real) }
            let path = String(cString: real)
            let table = Self.mountTable()
            guard let entry = table.first(where: { $0.mountPoint == path }) else { throw FirmwareVolumeError.gone }
            guard Self.uuid(ofDisk: entry.device, is: uuid) else { throw FirmwareVolumeError.otherVolume }
            // Copies and records go by the UUID as well.
            guard !table.contains(where: { $0.device != entry.device && Self.uuid(ofDisk: $0.device, is: uuid) })
            else { throw FirmwareVolumeError.twoAlike }
            guard let connection = Self.connection(ofDisk: entry.device) else { throw FirmwareVolumeError.gone }
            return (entry, connection)
        }
        self.uuid = uuid
        self.runner = runner
        self.checkLimit = checkLimit
        self.connection = connection
        device = found.device
        lastSeen = found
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
        try unmount(before.device)
        try mount(before.device, at: before.mountPoint, hidden: before.isHidden)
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
        // The check unmounts and mounts again by itself, most of the time.
        if try !isMounted() {
            try mount(before.device, at: before.mountPoint, hidden: before.isHidden)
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
    func unmount(_ device: String) throws {
        try insist(on: device, mounted: false, else: .inUse) { disk, reply in
            DADiskUnmount(disk, DADiskUnmountOptions(kDADiskUnmountOptionDefault), Self.answered, reply)
        }
    }

    /// Mounts the unmounted volume. `place` is where it was.
    func mount(_ device: String, at place: String, hidden: Bool) throws {
        let path = Self.mountPath(for: place).map { $0 as CFURL }
        try insist(on: device, mounted: true, else: .notMounted) { disk, reply in
            let noBrowse = "nobrowse" as CFString
            var arguments: [Unmanaged<CFString>?] = hidden ? [.passUnretained(noBrowse), nil] : [nil]
            withExtendedLifetime(noBrowse) {
                arguments.withUnsafeMutableBufferPointer {
                    DADiskMountWithArguments(disk, path, DADiskMountOptions(kDADiskMountOptionDefault),
                                             Self.answered, reply, $0.baseAddress!)
                }
            }
        }
    }

    /// Asks until the volume is mounted, or is not, as wanted. Another program
    /// may refuse for a moment, so it is asked again for 5 s, then `refused` is
    /// thrown. What counts is the look afterwards, not the answer. `device` is
    /// only a name, which another disk may have by now: that it is still this
    /// one is looked at each time, so that never another disk is asked.
    private func insist(on device: String, mounted wanted: Bool, else refused: FirmwareVolumeError,
                        _ request: (DADisk, UnsafeMutableRawPointer) -> Void) throws {
        let deadline = Date().addingTimeInterval(Self.refusalPatience)
        while true {
            guard isThisVolume(device) else { throw FirmwareVolumeError.gone }
            try ask(device, request)
            if try isMounted() == wanted { return }
            guard Date() < deadline else { throw refused }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    /// Under /Volumes macOS picks the place itself (it removed the folder on
    /// unmount); anywhere else the old place has to be asked for.
    static func mountPath(for oldPlace: String) -> URL? {
        oldPlace.hasPrefix("/Volumes/") ? nil : URL(fileURLWithPath: oldPlace, isDirectory: true)
    }

    private static let answered: DADiskUnmountCallback = { _, _, context in
        guard let context else { return }
        Unmanaged<Reply<Void>>.fromOpaque(context).takeRetainedValue().send(())
    }

    /// Makes one DiskArbitration request and waits until it was granted or refused.
    private func ask(_ device: String, _ request: (DADisk, UnsafeMutableRawPointer) -> Void) throws {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, device) else { throw FirmwareVolumeError.gone }
        DASessionSetDispatchQueue(session, Self.callbacks)
        defer { DASessionSetDispatchQueue(session, nil) }
        let reply = Reply<Void>()
        // The callback releases it. One that never comes leaks this small box.
        request(disk, Unmanaged.passRetained(reply).toOpaque())
        try reply.wait(Self.patience)
    }

    // MARK: Finding the volume

    /// Whether a disk is mounted there, by the system's list: this asks no
    /// disk anything, so it never waits for one that hangs.
    public static func isMounted(at place: URL) -> Bool {
        mountTable().contains { $0.mountPoint == place.path }
    }

    /// Where the volume with this UUID is mounted now, nil when it is not. The
    /// same way: an iPod that was restarted may be mounted at another place.
    public static func place(ofVolume uuid: String) -> URL? {
        mountTable().first { Self.uuid(ofDisk: $0.device, is: uuid) }
            .map { URL(fileURLWithPath: $0.mountPoint, isDirectory: true) }
    }

    /// "msdos", "apfs", read the same way; nil when nothing is mounted there.
    public static func fileSystemType(at place: URL) -> String? {
        mountTable().first { $0.mountPoint == place.path }?.fileSystem
    }

    private func now() throws -> Mounted {
        try Self.answer(within: Self.patience) { try self.current() }
    }

    private func isMounted() throws -> Bool {
        try Self.answer(within: Self.patience) { self.mounted() != nil }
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
        // The same iPod connected again is not another disk to the owner.
        let isAnotherThere = Self.mountTable().contains {
            $0.mountPoint == last.mountPoint && !Self.uuid(ofDisk: $0.device, is: uuid)
        }
        throw isAnotherThere ? FirmwareVolumeError.otherVolume : .gone
    }

    private func mounted() -> Mounted? {
        guard let found = Self.mountTable().first(where: { $0.device == device }), isThisVolume(device)
        else { return nil }
        lock.withLock { lastSeen = found }
        return found
    }

    /// The disk of that name is the one this was made for.
    private func isThisVolume(_ name: String) -> Bool {
        Self.connection(ofDisk: name) == connection && Self.uuid(ofDisk: name, is: uuid)
    }

    /// As DiskArbitration knows it, which it does for an unmounted disk too.
    private static func uuid(ofDisk device: String, is uuid: String) -> Bool {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, device),
              let description = DADiskCopyDescription(disk) as? [String: Any],
              let value = description[kDADiskDescriptionVolumeUUIDKey as String] else { return false }
        let found = CFUUIDCreateString(nil, (value as! CFUUID)) as String
        return found.caseInsensitiveCompare(uuid) == .orderedSame
    }

    private static func connection(ofDisk device: String) -> UInt64? {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, device) else { return nil }
        let media = DADiskCopyIOMedia(disk)
        guard media != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(media) }
        var id: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS ? id : nil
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
                           isHidden: entry.f_flags & UInt32(MNT_DONTBROWSE) != 0, fileSystem: text(entry.f_fstypename))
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
