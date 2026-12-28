import Foundation

/// The job that keeps a Sync from starting now, on whichever device it is.
public enum DeviceJob: Equatable, Sendable {
    public struct Progress: Equatable, Sendable {
        public var done, total: Int

        public init(done: Int, total: Int) {
            self.done = done
            self.total = total
        }
    }

    public enum SyncStage: Equatable, Sendable {
        /// It looks and asks; nothing is written yet.
        case starting
        case copying(Progress), removing(Progress)
        case ending
    }

    /// `of`: the device's name, nil for the one on screen.
    case sync(of: String?, SyncStage)
    case rip, download, convert(Progress), send(Progress?)
    case clearingMacFiles, addingCovers, writingExtras, reading
    /// Of another device than the one on screen.
    case firmware(of: String)

    /// It works from the queue of the device on screen.
    var isSyncOfThisDevice: Bool {
        if case .sync(of: nil, _) = self { return true }
        return false
    }

    var line: String {
        func text(_ what: String, _ progress: Progress? = nil) -> String {
            guard let progress, progress.total > 0 else { return what }
            return "\(what), \(progress.done) of \(progress.total) done"
        }
        switch self {
        case .sync(let name, let stage):
            let device = name.map { " " + $0 } ?? ""
            switch stage {
            case .starting: return "Getting ready to sync" + device
            case .copying(let progress): return text("Syncing" + device, progress)
            case .removing(let progress): return text("Removing music" + (name.map { " from " + $0 } ?? ""), progress)
            case .ending: return "Finishing the sync" + (name.map { " of " + $0 } ?? "")
            }
        case .rip: return "Ripping a disc"
        case .download: return "Downloading"
        case .convert(let progress): return text("Converting", progress)
        case .send(let progress): return text("Sending to a device", progress)
        case .clearingMacFiles: return "Clearing Mac leftovers"
        case .addingCovers: return "Adding covers"
        case .writingExtras: return "Writing pictures or playlists"
        case .reading: return "Reading the device"
        case .firmware(let name): return "Working on the firmware of \(name)"
        }
    }
}

/// What the bar under every page of a device says: how full it is, what a
/// Sync would do, the last one, and which keys can be pressed.
public struct DeviceBar: Equatable, Sendable {
    public let headline: String
    /// Under the headline.
    public let note: String?
    public let warnings: [String]
    /// The long form, on hover.
    public let tip: String
    /// nil until the device was seen.
    public let space: DeviceSpaceParts?
    /// Tracks for it wait in CNVRT.
    public let hasWaitingSend: Bool
    public let hasQueue: Bool
    public let canClearQueue: Bool
    /// Pressing Sync does something.
    public let canSync: Bool
    /// It is known that there is something for it to do, or that only it can tell.
    public let isSyncLit: Bool
    /// The ticks have changed, and are being compared with what is on the device.
    public let isComparing: Bool

    public init(_ facts: DeviceOverviewFacts) {
        let queue = facts.queue
        let isHeld = facts.firmwareHoldLine != nil
        hasWaitingSend = (facts.waitingSend ?? 0) > 0
        hasQueue = !queue.isEmpty
        canClearQueue = hasQueue && facts.job?.isSyncOfThisDevice != true
        canSync = facts.isConnected && !isHeld && facts.job == nil
            && (hasQueue || !facts.preferences.keepRules.isEmpty || facts.preferences.importsPlaysOnSync)
        isComparing = canSync && !hasWaitingSend && Self.isComparing(facts)
        isSyncLit = canSync && !hasWaitingSend && Self.hasKnownWork(facts)
        space = DeviceSpaceParts(room: facts.isConnected ? facts.room : nil,
                                 measured: facts.measuredSpace ?? facts.lastSeen.space?.value)

        var warnings: [String] = []
        if queue.missingSourceCount > 0 { warnings.append("\(queue.missingSourceCount) WILL FAIL") }
        if !facts.isConnected, hasQueue || hasWaitingSend { warnings.append("NOT CONNECTED") }
        self.warnings = warnings

        if let held = facts.firmwareHoldLine {
            headline = "Sync waits for the firmware"
            // Said by the page too, but for those that ask for something.
            note = held == FirmwareSheetText.paneLine(isSilent: false) ? nil : held + "."
        } else if let job = facts.job {
            headline = job.line
            note = job.isSyncOfThisDevice ? nil : "Sync can start when this is done."
        } else if let count = facts.waitingSend, count > 0 {
            headline = "\(Self.songs(count)) ready to send"
            note = "Choose the format in CNVRT, then press SEND there."
                + (hasQueue ? " \(queue.totalCount) more \(queue.totalCount == 1 ? "is" : "are") queued." : "")
        } else {
            headline = Self.waiting(facts)
            note = Self.history(facts)
        }
        tip = isHeld || facts.job != nil ? "Sync is off while this runs." : Self.tip(facts)
    }

    private static func songs(_ count: Int) -> String { DevicePlayText.amount(count, "song") }

    private static func isComparing(_ facts: DeviceOverviewFacts) -> Bool {
        let rules = facts.preferences.keepRules
        return !rules.isEmpty && facts.work.comparedRules != rules
    }

    /// Playlists and pictures that may follow are not counted: whether they
    /// changed is not known.
    private static func hasKnownWork(_ facts: DeviceOverviewFacts) -> Bool {
        let work = facts.work, isCompared = !facts.preferences.keepRules.isEmpty && !isComparing(facts)
        return facts.queue.totalCount > facts.queue.missingSourceCount
            || (work.bringsPlaysBack && work.newPlays > 0)
            || (isCompared && (work.isUnread ? !work.isOutOfDate : work.hasKeepWork))
    }

    /// What the next Sync would do. Away, only what is queued: the rest would
    /// be a guess.
    private static func waiting(_ facts: DeviceOverviewFacts) -> String {
        let queue = facts.queue, work = facts.work, rules = facts.preferences.keepRules
        var parts: [String] = []
        if !queue.isEmpty {
            // Nothing to copy where every file is missing.
            let size = queue.transferBytes == 0 ? "" : " ("
                + (queue.pendingConversionCount > 0 ? "about " : "") + DeviceSyncQueueSummary.byteLabel(queue.transferBytes) + ")"
            parts.append("\(songs(queue.totalCount)) queued\(size)")
        }
        guard facts.isConnected else { return parts.first ?? "Connect the \(facts.noun) to sync" }
        /// "songs" is said once.
        func add(_ count: Int, _ rest: String) {
            guard count > 0 else { return }
            parts.append((parts.isEmpty ? songs(count) : "\(count)") + rest)
        }
        if !rules.isEmpty {
            if isComparing(facts) {
                parts.append("comparing…")
            } else if work.isOutOfDate {
                let rescan = "Rescan first to see what Sync would do"
                return parts.first.map { "\($0). \(rescan)" } ?? rescan
            } else if work.isUnread {
                parts.append("ticked music not compared yet")
            } else {
                add(work.toAdd, " to add")
                add(work.toRemove, " it offers to remove")
                if work.toAdd + work.toRemove == 0, work.hasUnnotedTicks { parts.append("ticks changed since the last sync") }
            }
        }
        if work.bringsPlaysBack, work.newPlays > 0 {
            parts.append("\(DevicePlayText.amount(work.newPlays, "new play")) to import")
        }
        // With something ticked, playlists and pictures can still follow.
        guard !parts.isEmpty else { return rules.isEmpty ? "Nothing to sync" : "No songs to sync" }
        return sentence(parts.joined(separator: ", "))
    }

    private static func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private static func history(_ facts: DeviceOverviewFacts) -> String? {
        func day(_ date: Date) -> String { FirmwareText.day(date, "d MMM", timeZone: .current) }
        var parts: [String] = []
        if let sync = facts.lastSeen.lastSync {
            switch sync.value.outcome {
            case .finished: parts.append("Last sync \(day(sync.at))")
            case .stopped: parts.append("Last sync stopped on \(day(sync.at))")
            case .failed: parts.append("Last sync failed on \(day(sync.at))")
            }
        }
        if !facts.isConnected, let space = facts.lastSeen.space { parts.append("Space as of \(day(space.at))") }
        return parts.isEmpty ? nil : parts
            // The line wraps between the two and nowhere else.
            .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: "\u{00A0}· ")
    }

    private static func tip(_ facts: DeviceOverviewFacts) -> String {
        let work = facts.work, name = facts.deviceName
        if (facts.waitingSend ?? 0) > 0 { return "These wait in CNVRT. Set the format there, then press SEND." }
        if facts.isConnected, work.hasKeepWork {
            return "Sync brings \(name) in step with what is ticked for it. You see what would be removed first."
        }
        if let detail = facts.queue.detail {
            guard facts.queue.pendingConversionCount > 0 else { return sentence(detail) }
            return "\(sentence(detail)). The format is \(facts.convertsTo). Settings opens Conversion to change it or to convert them now."
        }
        if work.bringsPlaysBack, work.newPlays > 0 { return "Sync brings the plays on \(name) into your library." }
        return "Tick music for \(name), or send tracks to it with Transfer to Device. They wait until you press Sync."
    }
}
