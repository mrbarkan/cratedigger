import Foundation

/// What stands beside the picture on the Overview: which device it is and what
/// is on it, now or when it was last seen.
public struct DeviceGlance: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public enum ID: Sendable { case firmware, songs, videos, lists }
        public let id: ID
        public let name: String
        public let value: String
        /// "as of 24 Dec", for one that was noted on another day than is shown.
        public let asOf: String?
    }

    public let model: String
    /// "Connected", "Last seen 24 Dec" or "Not connected".
    public let status: String
    /// Why keys are off while it is away or held.
    public let note: String?
    /// None for a device that is away and was never seen.
    public let rows: [Row]
    public let sendsVideos: Bool
    /// Why videos can only go to a folder on the Mac.
    public let videoLimit: String?

    public init(_ facts: DeviceOverviewFacts, now: Date = Date()) {
        let seen = facts.lastSeen
        let connection = facts.isConnected ? facts.found ?? seen.connected?.value : seen.connected?.value
        let runsRockbox = facts.runsRockbox
        model = connection?.model ?? facts.kind.title
        sendsVideos = runsRockbox
        videoLimit = runsRockbox ? connection?.videoLimit.map { $0.hasSuffix(".") ? $0 : $0 + "." } : nil
        status = Self.status(isConnected: facts.isConnected, lastSeen: seen)
        if facts.firmwareHoldLine != nil {
            note = "Its firmware is being worked on. The keys here are off until that is done."
        } else {
            note = facts.isConnected ? nil : "Keys that need the \(facts.noun) are off until you connect it."
        }

        /// A note says from when it is, unless that is today, or the day the
        /// device was last seen, which is said already.
        let known = facts.isConnected ? now : seen.connected?.at
        func noted<Value>(_ part: DeviceLastSeen.Dated<Value>?, _ text: (Value) -> String) -> (value: String, asOf: String?)? {
            guard let part else { return nil }
            let day = Self.day(part.at)
            return (text(part.value), known.map(Self.day) == day ? nil : "as of \(day)")
        }
        func row(_ id: Row.ID, _ name: String, now: String?, noted: (value: String, asOf: String?)?, unknown: String) -> Row? {
            if facts.isConnected, let now { return Row(id: id, name: name, value: now, asOf: nil) }
            if let noted { return Row(id: id, name: name, value: noted.value, asOf: noted.asOf) }
            return facts.isConnected ? Row(id: id, name: name, value: unknown, asOf: nil) : nil
        }
        rows = [
            runsRockbox ? row(.firmware, "Firmware", now: facts.found.map(Self.firmware),
                              noted: noted(seen.connected, Self.firmware), unknown: "Not looked at yet") : nil,
            row(.songs, "Songs", now: facts.songs.map { $0.formatted() },
                noted: noted(seen.music) { $0.songs.formatted() }, unknown: "Not read yet"),
            runsRockbox ? row(.videos, "Videos", now: facts.measuredSpace.map { $0.videos.formatted() },
                              noted: noted(seen.space) { $0.videos.formatted() }, unknown: "Not counted yet") : nil,
            row(.lists, "Lists kept on it", now: facts.preferences.keepRules.sources.count.formatted(),
                noted: noted(seen.music) { $0.lists.formatted() }, unknown: ""),
        ].compactMap { $0 }
    }

    public static func status(isConnected: Bool, lastSeen: DeviceLastSeen) -> String {
        isConnected ? "Connected" : lastSeen.connected.map { "Last seen \(day($0.at))" } ?? "Not connected"
    }

    private static func firmware(_ found: DeviceLastSeen.Connection) -> String {
        guard let name = found.firmwareName else { return "None" }
        guard let day = found.firmwareBuildDay.flatMap(FirmwareText.day(ofISO:)) else { return name }
        return "\(name), \(FirmwareText.day(day, "d MMM yyyy"))"
    }

    private static func day(_ date: Date) -> String { FirmwareText.day(date, "d MMM", timeZone: .current) }
}

/// What the next Sync would do, in a few numbers. nil while the device is away
/// or held, as that would be a guess, and during its own Sync, which the bar
/// counts.
public struct DeviceNextSync: Equatable, Sendable {
    public struct Figure: Equatable, Sendable {
        /// "+46" or "412 MB".
        public let amount: String
        public let text: String
    }

    public let figures: [Figure]
    /// Why there are none, or none for what is ticked.
    public let line: String?

    public init?(_ facts: DeviceOverviewFacts) {
        guard facts.isConnected, facts.firmwareHoldLine == nil, facts.job?.isSyncOfThisDevice != true else { return nil }
        let work = facts.work, rules = facts.preferences.keepRules
        let isCompared = !rules.isEmpty && work.comparedRules == rules && !work.isUnread
        let toAdd = isCompared ? work.toAdd : 0, toRemove = isCompared ? work.toRemove : 0
        let bytes = facts.queue.transferBytes + (isCompared ? work.bytesToAdd : 0)

        func songs(_ count: Int, _ sign: String, _ rest: String) -> Figure? {
            count == 0 ? nil : Figure(amount: sign + count.formatted(), text: (count == 1 ? "song " : "songs ") + rest)
        }
        figures = [
            songs(toAdd, "+", "to add"),
            songs(work.queued, "+", "you sent"),
            songs(toRemove, "\u{2212}", "it offers to remove"),
            bytes > 0 ? Figure(amount: DeviceSyncQueueSummary.byteLabel(bytes), text: "to copy") : nil,
        ].compactMap { $0 }

        if rules.isEmpty {
            line = work.queued > 0 ? nil : "Nothing is ticked for this \(facts.noun), so Sync adds and removes no songs."
        } else if work.comparedRules != rules {
            line = "CrateDigger has not compared this \(facts.noun) with your ticks yet."
        } else if work.isUnread {
            line = Self.unread(facts)
        } else {
            let unsent = work.unsent.count
            let lines = [
                figures.isEmpty ? Self.noSongs(facts) : nil,
                unsent > 0 ? "\(DevicePlayText.amount(unsent, "ticked song")) cannot be sent. The Music page says why." : nil,
            ].compactMap { $0 }
            line = lines.isEmpty ? nil : lines.joined(separator: " ")
        }
    }

    // MARK: - Said on the Music page too

    /// Why there is no telling what the ticks would add or remove.
    static func unread(_ facts: DeviceOverviewFacts) -> String {
        facts.work.isOutOfDate
            ? "The files on this \(facts.noun) have changed since CrateDigger last read it. Rescan first to see what Sync would do."
            : facts.work.isLeftToSync
            ? "CrateDigger leaves this \(facts.noun) alone until you press Sync, which compares it with your ticks first."
            : "CrateDigger has not read what is on this \(facts.noun) yet. Sync reads it first."
    }

    /// The ticks were compared, and add and remove nothing. What a Sync still
    /// writes is said as far as it is known.
    static func noSongs(_ facts: DeviceOverviewFacts) -> String {
        let work = facts.work
        let ticks = work.tickedInQueue > 0 ? "The ticked songs still missing on it are among those you sent."
            : work.unsent.count == 0 && work.stops.isEmpty ? "Every song you ticked is on it." : nil
        let sync = work.queued > 0 ? "Sync copies only the songs you sent."
            : work.stops.isEmpty ? "Sync has no songs to add or remove." : "Sync has no songs to add."
        let extras = [facts.syncWritesPlaylists ? "your ticked playlists" : nil,
                      facts.syncWritesPictures ? "the artist pictures" : nil].compactMap { $0 }
        return [ticks, sync, extras.isEmpty ? nil : "It also brings \(extras.joined(separator: " and ")) up to date."]
            .compactMap { $0 }.joined(separator: " ")
    }
}
