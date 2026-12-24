import Foundation

/// What pressing SYNC would do for one connected device, as far as it is known
/// without writing or walking anything twice.
public struct DeviceSyncWork: Equatable, Sendable {
    /// Waiting in the device's own queue.
    public var queued = 0
    /// Ticked and not on it, and on it but no longer ticked.
    public var toAdd = 0
    public var toRemove = 0
    public var bytesToAdd: Int64 = 0
    public var bytesToRemove: Int64 = 0
    /// Plays in its log that were never imported.
    public var newPlays = 0
    /// SYNC imports them (`PodBoxPreferences.importsPlaysOnSync`).
    public var bringsPlaysBack = false
    /// Something is ticked for it and its files have never been read, or are
    /// not the ones that were, so there is no telling yet: SYNC reads them first.
    public var isUnread = false
    /// Nothing to copy or remove, but the ticks changed since the last sync.
    public var hasUnnotedTicks = false
    /// Why SYNC would remove nothing.
    public var stops: [DeviceKeepRemovalStop] = []
    /// The ticks all this was worked out for. nil: not compared yet.
    public var comparedRules: DeviceKeepRules?

    public init() {}

    /// What `look` found for `rules`.
    public init(_ plan: DeviceKeepPlan, _ summary: DeviceKeepSummary, rules: DeviceKeepRules) {
        comparedRules = rules
        // Worked out against files the device no longer has, or has besides.
        isUnread = plan.stops.contains(.catalogOutOfDate)
        guard !isUnread else { return }
        toAdd = summary.tracksToAdd
        toRemove = summary.tracksToRemove
        bytesToAdd = summary.bytesToAdd
        bytesToRemove = summary.bytesToRemove
        hasUnnotedTicks = plan.changesMemory
        stops = plan.stops
    }

    /// The SYNC key has something to do.
    public var isLive: Bool { queued > 0 || hasMoreThanQueue }

    /// The ticks or the plays give SYNC something to do, whatever is queued.
    public var hasMoreThanQueue: Bool { hasKeepWork || (bringsPlaysBack && newPlays > 0) }

    /// Every track SYNC would copy or remove.
    public var trackCount: Int { queued + toAdd + toRemove }

    /// The ticks alone give SYNC something to do.
    public var hasKeepWork: Bool { toAdd > 0 || toRemove > 0 || isUnread || hasUnnotedTicks }

    /// DEVICES' line for it. nil when there is nothing to say; the queue has
    /// its own place.
    public var line: String? {
        if let line = DeviceKeepText.statusLine(toAdd: toAdd, toRemove: toRemove, newPlays: newPlays) { return line }
        if isUnread { return "TICKED MUSIC NOT COMPARED YET" }
        return hasUnnotedTicks ? "TICKS CHANGED SINCE THE LAST SYNC" : nil
    }
}
