import Foundation

/// The songs one tick adds.
public struct DeviceKeepAddition: Equatable, Sendable {
    public let source: DeviceKeepSource
    public let songs: Int

    public init(source: DeviceKeepSource, songs: Int) {
        self.source = source
        self.songs = songs
    }
}

/// Ticked songs that are not on the device and that no Sync can send as things
/// are now, by cause: each has another remedy (`DeviceKeepText.unsent`).
public struct DeviceKeepUnsent: Equatable, Sendable {
    public var missingOnMac = 0
    public var copyProtected = 0
    public var notInLibrary = 0
    public var waiting = 0

    public init() {}

    public init(_ plan: DeviceKeepPlan) {
        missingOnMac = plan.missingOnMac.count
        copyProtected = plan.copyProtected.count
        notInLibrary = plan.notInLibrary.count
        waiting = plan.waiting.count
    }

    public var count: Int { missingOnMac + copyProtected + notInLibrary + waiting }
}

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
    /// `toAdd` by tick, in the order of the ticks.
    public var additions: [DeviceKeepAddition] = []
    /// `toRemove` by album.
    public var removals: [DeviceKeepAlbum] = []
    /// Ticked, not on it, and in its queue already, so not in `toAdd`.
    public var tickedInQueue = 0
    public var unsent = DeviceKeepUnsent()
    /// Songs that would go too, and wait for the first try of a removal.
    public var heldBack = 0
    /// Plays in its log that were never imported.
    public var newPlays = 0
    /// SYNC imports them (`PodBoxPreferences.importsPlaysOnSync`).
    public var bringsPlaysBack = false
    /// Something is ticked for it and its files have never been read, or are
    /// not the ones that were, so there is no telling yet: SYNC reads them first.
    public var isUnread = false
    /// With `isUnread`: CrateDigger does not read this device by itself, so
    /// only SYNC compares it.
    public var isLeftToSync = false
    /// With `isUnread`: its files were read, and are not the ones there now.
    /// Only a rescan can tell what SYNC would do.
    public var isOutOfDate = false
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
        isOutOfDate = plan.stops.contains(.catalogOutOfDate)
        isUnread = isOutOfDate
        guard !isOutOfDate else { return }
        toAdd = summary.tracksToAdd
        toRemove = summary.tracksToRemove
        bytesToAdd = summary.bytesToAdd
        bytesToRemove = summary.bytesToRemove
        let asked = plan.toAdd.compactMap { plan.askedForBy[ListeningStore.key(for: $0.track.fileURL)] }
        let songs = Dictionary(asked.map { ($0, 1) }, uniquingKeysWith: +)
        additions = rules.sources.compactMap { source in songs[source].map { DeviceKeepAddition(source: source, songs: $0) } }
        removals = summary.removing
        tickedInQueue = plan.inQueue
        unsent = DeviceKeepUnsent(plan)
        heldBack = plan.heldBack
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
