import Foundation

/// What a run is busy with, for the sheet. When something wrote to the live
/// folder meanwhile, the run starts over once: then it goes from `switching`,
/// or from any phase before it, back to `backingUp`, and can be stopped again.
public enum FirmwarePhase: Equatable, Sendable {
    case downloading, checkingDisk, backingUp, preparing, checking, switching
    /// A folder the owner removes.
    case removing

    /// Cancel and Quit wait until this phase is over. The disk check is not
    /// killed, which could leave the iPod unmounted, so that is up to 10
    /// minutes and has to be said; the switch takes seconds.
    public var makesAStopWait: Bool { self == .checkingDisk || self == .switching }

    /// How long this phase may go without a sign of life before the iPod
    /// counts as not answering. The disk check says nothing until it is done
    /// and gives up by itself after 10 minutes; a download does not ask the
    /// iPod anything. Every other phase answers for each file and each 1 MB.
    var patience: TimeInterval {
        switch self {
        case .downloading: return .infinity
        case .checkingDisk: return 11 * 60
        case .backingUp, .preparing, .checking, .switching, .removing: return 20
        }
    }
}

/// Every single change on the iPod, announced right before it is made. Paths
/// begin with the folder's name in the root. The `._` file macOS may add to
/// something new, and which is taken away again at once, belongs to its step.
public enum FirmwareStep: Equatable, Sendable {
    case makeFolder(String)
    /// A new file, written whole.
    case write(String)
    case rename(from: String, to: String)
    case undoRename(from: String, to: String)
    /// A file, or a folder that is empty by then.
    case remove(String)
    case flush, remount

    /// How long a step may be silent that is a single call and gives up by
    /// itself before that; nil: as long as its phase. A new mount is asked for
    /// more than once, and each answer has 20 s (`MountedFirmwareVolume`).
    var patience: TimeInterval? {
        switch self {
        case .flush: return 30
        case .remount: return 2 * 60
        case .makeFolder, .write, .rename, .undoRename, .remove: return nil
        }
    }
}

/// How a run is stopped, and how the app sees that it is alive. One for each
/// run; the app keeps it and the installer asks it before every change.
public final class FirmwareRunToken: @unchecked Sendable {
    private enum State {
        case running, stopped
        /// Between the renames nothing may stop the run.
        case switching(stopsAfter: Bool)
        case switched
    }

    private let lock = NSLock()
    private var state = State.running
    private var phase: FirmwarePhase?
    /// Of the call that is being waited for, when it has its own.
    private var patience: TimeInterval?
    private var activity = Date()

    public init() {}

    /// Cancel, Quit, sleep, or given up on: the run makes no further change on
    /// the iPod, however late it wakes up. While it is switching this waits
    /// for the end of that, which takes seconds.
    public func stop() {
        lock.withLock {
            if case .switching = state { state = .switching(stopsAfter: true) } else { state = .stopped }
        }
    }

    /// Throws `CancellationError` once the run was stopped.
    public func checkpoint() throws {
        try lock.withLock {
            activity = Date()
            patience = nil
            if case .stopped = state { throw CancellationError() }
        }
    }

    /// true once, and only when the run was not stopped. From then on `stop()`
    /// has no effect until `endSwitching()`.
    public func beginSwitching() -> Bool {
        lock.withLock {
            guard case .running = state else { return false }
            state = .switching(stopsAfter: false)
            return true
        }
    }

    public func endSwitching() {
        lock.withLock {
            guard case .switching(let stopsAfter) = state else { return }
            state = stopsAfter ? .stopped : .switched
        }
    }

    /// Moved by every checkpoint and by every new phase.
    public var lastActivity: Date { lock.withLock { activity } }

    /// The iPod has been silent for longer than the present phase explains.
    public func isWithoutAnswer(at now: Date = Date()) -> Bool {
        lock.withLock { phase.map { now.timeIntervalSince(activity) >= patience ?? $0.patience } ?? false }
    }

    /// The installer's, right before it makes `step`.
    func begin(_ step: FirmwareStep) {
        lock.withLock {
            activity = Date()
            patience = step.patience
        }
    }

    /// The installer's, as each phase begins; the app's while it downloads.
    public func enter(_ phase: FirmwarePhase) {
        lock.withLock {
            self.phase = phase
            patience = nil
            activity = Date()
        }
    }
}

/// What a run means to do, kept on the Mac from right before it changes
/// anything on the iPod until that is done. The folders tell what state the
/// iPod is in; this adds what was being done, and which of them was to go live.
public struct FirmwareRunRecord: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case update, switchTo, putBack, add }

    public let volumeUUID: String
    public let startedAt: Date
    public let kind: Kind
    /// The `info.folderName` of the copy that is put back.
    public let copy: String?
    /// The renames have begun. Until then a new folder is being built.
    public let isSwitching: Bool
    /// The folder that is to become `.rockbox`. After an `add`, which makes
    /// none live, the one that is to be parked.
    public let goesLive: String
    /// What the live folder is to be called; nil when there is none, or when
    /// it is not known yet.
    public let livesOnAs: String?

    public init(volumeUUID: String, startedAt: Date, kind: Kind, copy: String? = nil, isSwitching: Bool = true,
                goesLive: String, livesOnAs: String?) {
        self.volumeUUID = volumeUUID
        self.startedAt = startedAt
        self.kind = kind
        self.copy = copy
        self.isSwitching = isSwitching
        self.goesLive = goesLive
        self.livesOnAs = livesOnAs
    }
}

/// The open records, at most one for each iPod.
public struct FirmwareRunRecordStore: Sendable {
    public let folder: URL

    /// `folder` is on the Mac and holds nothing else.
    public init(folder: URL) {
        self.folder = folder
    }

    public func record(volumeUUID: String) -> FirmwareRunRecord? {
        (try? Data(contentsOf: file(volumeUUID))).flatMap { try? JSONDecoder().decode(FirmwareRunRecord.self, from: $0) }
    }

    public func save(_ record: FirmwareRunRecord) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: file(record.volumeUUID), options: .atomic)
    }

    /// One that stays by mistake does no harm: it is closed at the next look
    /// at an iPod whose firmware is in place.
    public func close(volumeUUID: String) {
        try? FileManager.default.removeItem(at: file(volumeUUID))
    }

    private func file(_ volumeUUID: String) -> URL {
        folder.appendingPathComponent(volumeUUID.uppercased() + ".json")
    }
}

/// What a run that ended well leaves.
public struct FirmwareRunReport: Equatable, Sendable {
    /// The folder that was live before; nil when there was none.
    public let parkedAs: String?
    /// "PodBox", and "build of 23 Dec 2026" or "" when it does not say.
    public let liveTitle, liveBuild: String
    /// Sentences for the owner. The app adds what its downloads had to say.
    public var notes: [String]
    /// The iPod is in Apple's disk mode: there was no firmware that starts, or
    /// it was the second half of a switch to another one.
    public let wasWithoutLive: Bool
    /// Older installs of the same source that CrateDigger built, which the
    /// owner may want to remove.
    public let removable: [String]
    /// Another one that can be switched to is on the iPod.
    public let hasAnother: Bool
    /// The one that is live now has never run, so it has to find the music first.
    public let isUnused: Bool

    public init(parkedAs: String?, liveTitle: String, liveBuild: String, notes: [String], wasWithoutLive: Bool,
                removable: [String], hasAnother: Bool, isUnused: Bool) {
        self.parkedAs = parkedAs
        self.liveTitle = liveTitle
        self.liveBuild = liveBuild
        self.notes = notes
        self.wasWithoutLive = wasWithoutLive
        self.removable = removable
        self.hasAnother = hasAnother
        self.isUnused = isUnused
    }
}

/// What adding a firmware beside the live one leaves.
public struct FirmwareAddReport: Equatable, Sendable {
    /// Where it is parked.
    public let folderName: String
    /// As in `FirmwareRunReport`.
    public let title, build: String
    /// Sentences for the owner.
    public let notes: [String]

    public init(folderName: String, title: String, build: String, notes: [String]) {
        self.folderName = folderName
        self.title = title
        self.build = build
        self.notes = notes
    }
}

public enum FirmwareInstallError: Error, Equatable, LocalizedError {
    /// Each `device` is the iPod's name.
    case diskFault(device: String)
    case noRoom(device: String, missing: Int64)
    case noRoomOnMac(missing: Int64)
    case noFirmware(device: String)
    case otherFirmware
    case notAnInstall(String)
    /// `-ready` beside a firmware that is in place.
    case outdated(device: String)
    /// Nothing vouches for this folder. A question for the owner.
    case unproven(String)
    case unsafeName(String)
    case copyDamaged([String])
    case copyCannotStart
    case writtenWrongly
    case noRecord(String)
    /// This very package is on the iPod, parked in this folder.
    case alreadyThere(String)
    /// This very package is the firmware in use.
    case alreadyInUse
    /// More was written to the live folder since it was copied than may be
    /// read in Apple's disk mode.
    case changedTooMuch(device: String)
    /// The second half of a switch, without what the first keeps on the Mac.
    case notPrepared(device: String)
    /// The new folder could not be given its name, nor the old one its own
    /// back. After every error but this one and `unconfirmed`, the firmware on
    /// the iPod has not changed.
    case withoutFirmware(device: String)
    /// The renames may have been made: the iPod did not confirm them.
    case unconfirmed(device: String)

    /// After every other error the live folder is the one it was.
    public var mayHaveChangedTheFirmware: Bool {
        switch self {
        case .withoutFirmware, .unconfirmed: return true
        default: return false
        }
    }

    public var errorDescription: String? {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        switch self {
        case .diskFault(let device):
            return "The disk of \(device) has a fault, often from a pulled cable. "
                + "Repair it with First Aid in Disk Utility, then try again."
        case let .noRoom(device, missing):
            return "\(device) needs \(size(missing)) more for this firmware. "
                + "Remove an older firmware or some music, then try again."
        case .noRoomOnMac(let missing):
            return "This Mac needs \(size(missing)) more for a full copy of the firmware. "
                + "Free some space and try again."
        case .noFirmware(let device):
            return "\(device) has no firmware in place. Put one back first."
        case .otherFirmware:
            return "This is another firmware, so the switch is made in Apple's disk mode. "
                + "Press Switch To… beside it."
        case .notAnInstall(let name):
            return "\(name) is not a firmware folder on this iPod. Connect the iPod again and look once more."
        case .outdated(let device):
            return "\(device) may have been used since this copy was prepared. "
                + "Remove the unfinished copy and start again."
        case .unproven(let name):
            let isOurs = FirmwareFolderName(name)?.isOurs == true
            return (isOurs ? "This Mac has no copy of \(name) to compare it with. "
                           : "\(name) was not made by CrateDigger. ")
                + "It looks complete, but that cannot be proven. Switch to it only if you want to try it all the same."
        case .unsafeName(let path):
            return "The iPod cannot keep a file of this name safely: \(path). Rename it, then try again."
        case .copyDamaged(let paths):
            return "\(FirmwareTree.named(paths)) in this copy on the Mac is no longer what was copied. "
                + "Choose another copy."
        case .copyCannotStart:
            return "This copy holds no firmware that the iPod could start. Choose another copy."
        case .writtenWrongly:
            return "What was written does not match. Try another cable or port."
        case .noRecord(let reason):
            return "CrateDigger could not note on this Mac what it was about to do. \(reason)"
        case .alreadyThere:
            return "This firmware is on the iPod already. Press Switch To… beside it, "
                + "or remove it first to put it there anew."
        case .alreadyInUse:
            return "This firmware is in use on the iPod already, so there is nothing to add."
        case .changedTooMuch(let device):
            return "\(device) wrote too much since its firmware was copied to this Mac. "
                + "Restart it, connect it again and start the switch from its beginning."
        case .notPrepared(let device):
            return "This Mac does not have the copies that a switch on \(device) needs, or they are of something else. "
                + "Press Switch To… again, so that they are made first."
        case .withoutFirmware(let device):
            return "\(device) has no firmware in place now. Leave it connected, or connect it again. "
                + "CrateDigger will show what is left to do."
        case .unconfirmed(let device):
            return "\(device) stopped answering while the firmware was switched. Connect it again. "
                + "CrateDigger will show what is left to do."
        }
    }
}
