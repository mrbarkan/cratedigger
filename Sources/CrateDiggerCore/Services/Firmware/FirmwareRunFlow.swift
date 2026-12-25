import Foundation

/// One run of `FirmwareInstaller`, as the sheet asks for it.
public enum FirmwareJob: Equatable, Sendable {
    case update
    /// A folder on the iPod goes live: Switch To, Go Back, Finish, Put Back.
    case switchTo(String, acceptsUnproven: Bool = false)
    /// The copy with this `info.folderName`.
    case putBack(String, acceptsDamagedLive: Bool = false)
    /// One folder, and those to remove after it, each in a run of its own.
    case remove(String, then: [String] = [], acceptsNoCopy: Bool = false)
    case removeUnfinished

    /// In the order the installer goes through them.
    public var phases: [FirmwarePhase] {
        switch self {
        case .update: return [.downloading, .checkingDisk, .backingUp, .preparing, .checking, .switching]
        case .switchTo: return [.checkingDisk, .checking, .backingUp, .switching]
        case .putBack: return [.checkingDisk, .backingUp, .preparing, .checking, .switching]
        case .remove: return [.checkingDisk, .backingUp, .removing]
        case .removeUnfinished: return [.checkingDisk, .removing]
        }
    }

    /// The question that `error` is after this job; nil when it is a failure,
    /// also once the owner has said yes.
    func question(in error: Error) -> FirmwareQuestion? {
        switch (self, error) {
        case (.switchTo(_, acceptsUnproven: false), FirmwareInstallError.unproven(let folder)):
            return .unproven(folder)
        case (.putBack(_, acceptsDamagedLive: false), FirmwareTreeError.unreadable(let files)):
            return .damagedLive(files)
        case (.remove(let folder, _, acceptsNoCopy: false), FirmwareTreeError.unreadable(let files)):
            return .noCopy(folder, files)
        default:
            return nil
        }
    }

    /// The same once more, after a yes.
    var accepting: FirmwareJob {
        switch self {
        case .switchTo(let folder, _): return .switchTo(folder, acceptsUnproven: true)
        case .putBack(let copy, _): return .putBack(copy, acceptsDamagedLive: true)
        case .remove(let folder, let rest, _): return .remove(folder, then: rest, acceptsNoCopy: true)
        case .update, .removeUnfinished: return self
        }
    }

    /// What comes after it. A yes was about one folder only.
    var next: FirmwareJob? {
        guard case .remove(_, let rest, _) = self, let first = rest.first else { return nil }
        return .remove(first, then: Array(rest.dropFirst()))
    }
}

/// An error of the installer that only the owner can decide about. Nothing on
/// the iPod has changed when it is asked.
public enum FirmwareQuestion: Equatable, Sendable {
    /// Nothing vouches for this folder.
    case unproven(String)
    /// These files of the live folder cannot be read, so it cannot be copied.
    case damagedLive([String])
    /// The same of a folder that is to be removed.
    case noCopy(String, [String])
}

/// The project published another release after the owner was asked about one.
/// Not a failure: the sheet asks again.
public struct FirmwareReleaseChanged: Error {
    public let release: FirmwareRelease

    public init(release: FirmwareRelease) {
        self.release = release
    }
}

/// What the firmware sheet shows from its question to the end, and what
/// Cancel, Quit, sleep and an iPod that hangs do to a run. The app feeds it
/// and obeys it; the run itself is stopped with its `FirmwareRunToken`.
public struct FirmwareRunFlow: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        case asking
        /// No phase yet while the app lets go of the iPod.
        case running(FirmwarePhase?, Double?)
        case question(FirmwareQuestion)
        case done(FirmwareEnding)
        case failed(String)
    }

    public enum StopReason: Equatable, Sendable { case owner, quit, sleep }

    /// How a run ended well.
    public enum Outcome: Equatable, Sendable {
        case installed(FirmwareRunReport)
        /// With the installer's sentences.
        case removed([String])
    }

    public private(set) var stage = Stage.asking
    public private(set) var stopReason: StopReason?
    /// The iPod has been silent for too long. The run may still hang.
    public private(set) var isWithoutAnswer = false
    private var job: FirmwareJob?
    /// Of the folders removed before this one.
    private var removed = 0
    private var notes: [String] = []

    public init() {}

    // MARK: What happens to it

    public mutating func start(_ job: FirmwareJob) {
        if case .remove = job, case .remove = self.job, isRunning { // one after another
        } else if case .question = stage {
        } else {
            removed = 0
            notes = []
        }
        self.job = job
        stopReason = nil
        isWithoutAnswer = false
        stage = .running(nil, nil)
    }

    /// A sign of life. Ignored once the run is over, and moves the bar only in
    /// steps one can see.
    public mutating func show(_ phase: FirmwarePhase, _ fraction: Double?) {
        guard case .running(let oldPhase, let oldFraction) = stage else { return }
        isWithoutAnswer = false
        if phase == oldPhase, let fraction, let oldFraction, fraction != 1, abs(fraction - oldFraction) < 0.005 { return }
        stage = .running(phase, fraction)
    }

    /// The first reason stays.
    public mutating func stop(_ reason: StopReason) {
        if isRunning, stopReason == nil { stopReason = reason }
    }

    public mutating func noAnswer() {
        if isRunning { isWithoutAnswer = true }
    }

    /// `before` names the firmware that was live. Gives the run that follows
    /// this one at once, which `start` has to be called for.
    @discardableResult
    public mutating func end(_ result: Result<Outcome, Error>, on deviceName: String, before: String?) -> FirmwareJob? {
        guard isRunning, let job else { return nil }
        isWithoutAnswer = false
        switch result {
        case .success(.installed(let report)):
            stage = .done(.installed(report, deviceName: deviceName, before: before))
        case .success(.removed(let sentences)):
            if case .remove = job { removed += 1 }
            notes += sentences.filter { !notes.contains($0) }
            if let next = job.next, stopReason == nil { return next }
            stage = .done(.removed(removed, notes: notes, deviceName: deviceName))
        case .failure(let error):
            if stopReason == nil, let question = job.question(in: error) {
                stage = .question(question)
            } else if error is FirmwareReleaseChanged {
                self = FirmwareRunFlow()
            } else if error is CancellationError, stopReason == .sleep {
                stage = .failed("The Mac went to sleep, so CrateDigger stopped. "
                                + FirmwareText.unchanged(deviceName))
            } else {
                stage = .failed(FirmwareText.failure(error, deviceName: deviceName))
            }
        }
        return nil
    }

    /// The answer to a question. Gives the run to start after a yes.
    public mutating func answer(goesOn: Bool) -> FirmwareJob? {
        guard case .question = stage, let job else { return nil }
        if !goesOn { askAgain() }
        return goesOn ? job.accepting : nil
    }

    /// Back to what the sheet asked at first.
    public mutating func askAgain() {
        if canClose { self = FirmwareRunFlow() }
    }

    /// It could not even begin.
    public mutating func refuse(_ problem: String) {
        stage = .failed(problem)
    }

    /// The iPod did not confirm the switch, and a look found that it was made.
    /// false when nobody is being told of a failure here.
    public mutating func wasSwitched(_ line: String) -> Bool {
        guard case .failed = stage else { return false }
        stage = .done(FirmwareEnding(title: "The firmware is in place", lines: [line], offersEject: true))
        return true
    }

    // MARK: What can be done with it

    public var isRunning: Bool {
        if case .running = stage { return true }
        return false
    }

    public var phase: FirmwarePhase? {
        if case .running(let phase, _) = stage { return phase }
        return nil
    }

    /// Cancel works until SWITCHING, and again when the run went back from it.
    public var canStop: Bool { isRunning && stopReason == nil && phase != .switching && !isWithoutAnswer }

    /// Never while the run goes on, except from an iPod that hangs.
    public var canClose: Bool { !isRunning || isWithoutAnswer }

    /// Quit has to wait. Not for an iPod that hangs: it may never answer.
    public var keepsTheAppOpen: Bool { isRunning && !isWithoutAnswer }

    /// What becomes of a stop that was asked for.
    public var stopLine: String? {
        guard isRunning, stopReason != nil else { return nil }
        switch phase {
        case .checkingDisk: return "This stops when the disk check is over. That can take up to 10 minutes."
        case .switching: return "The switch is finished first. That takes seconds."
        default: return "Stopping…"
        }
    }

    /// For an iPod that hangs: what to do, and what is known of its firmware.
    public func noAnswerLine(on deviceName: String) -> String {
        FirmwareVolumeError.noAnswer.localizedDescription + " "
            + (phase == .switching ? "CrateDigger will show what is left to do." : FirmwareText.unchanged(deviceName))
    }

    /// Why no run can start now; nil when one can.
    public static func startProblem(lastRunHangs: Bool, isDeviceBusy: Bool, isConnected: Bool, isKnown: Bool,
                                    deviceName: String) -> String? {
        if lastRunHangs { return "The last run is still waiting for the iPod. Unplug it." }
        if !isConnected { return "\(deviceName) is not connected. Connect it and try again." }
        if !isKnown {
            return "CrateDigger is not certain that this is the right iPod. "
                + "Choose its mounted root again in Preferences > Devices, then press Save."
        }
        return isDeviceBusy ? "Another job is running on the device. Try again once it has finished." : nil
    }
}

/// What the sheet says once a run ended well.
public struct FirmwareEnding: Equatable, Sendable {
    public let title: String
    public let lines: [String]
    /// From the installer: disk faults, themes that stayed as they were.
    public let notes: [String]
    public let offersEject: Bool
    /// Older installs the owner may want to remove.
    public let removable: [String]

    init(title: String, lines: [String], notes: [String] = [], offersEject: Bool, removable: [String] = []) {
        self.title = title
        self.lines = lines
        self.notes = notes
        self.offersEject = offersEject
        self.removable = removable
    }

    /// `before` names what was live.
    static func installed(_ report: FirmwareRunReport, deviceName: String, before: String?) -> FirmwareEnding {
        var lines = [report.wasWithoutLive
            ? "Press Eject, then hold Menu + Select until the logo shows."
            : "Press Eject. The iPod asks to restart: answer Yes. It may also restart by itself. "
                + "Until it has, music may not play."]
        if let before, report.parkedAs != nil { lines.append("\(before) is still on the iPod, as it was.") }
        return FirmwareEnding(title: "\(FirmwareText.name(report.liveTitle, build: report.liveBuild)) is on \(deviceName)",
                              lines: lines, notes: report.notes, offersEject: true, removable: report.removable)
    }

    /// `count` 0: only what an unfinished run left.
    static func removed(_ count: Int, notes: [String], deviceName: String) -> FirmwareEnding {
        switch count {
        case 0: return FirmwareEnding(title: "What was unfinished is gone from \(deviceName)",
                                      lines: ["Nothing else on it was touched."], notes: notes, offersEject: false)
        case 1: return FirmwareEnding(title: "The firmware was removed from \(deviceName)",
                                      lines: ["The one in use was not touched."], notes: notes, offersEject: false)
        default: return FirmwareEnding(title: "\(count) older firmwares were removed from \(deviceName)",
                                       lines: ["The one in use was not touched."], notes: notes, offersEject: false)
        }
    }
}
