import Foundation

/// Everything the Music page is worked out from, but for the list of what can
/// be ticked (`DeviceKeepChoices`), which follows the library and the filter.
public struct MusicPageFacts: Equatable, Sendable {
    public struct LastImport: Equatable, Sendable {
        public var date: Date
        public var plays, skips: Int

        public init(date: Date, plays: Int, skips: Int) {
            self.date = date
            self.plays = plays
            self.skips = skips
        }
    }

    public var device: DeviceOverviewFacts
    public var isLibraryConnected = true
    /// `DeviceCapabilities.playbackLogImport`.
    public var takesPlays = false
    /// The one Undo takes back.
    public var lastImport: LastImport?
    /// `DeviceFirstTry.done` of the disk that is connected now, with
    /// `DeviceTriesFoundRight.tries`.
    public var tried: Set<DeviceFirstTry> = []
    /// `DeviceTriesUnproven.tries` of it.
    public var unproven: Set<DeviceFirstTry> = []
    /// `DevicePlaylistPlanner.playersOwn`.
    public var madeOnIPod: [DevicePlaylistFile] = []

    public init(device: DeviceOverviewFacts) {
        self.device = device
    }
}

/// What the Music page shows beside the ticks.
public struct MusicPageValues: Equatable, Sendable {
    /// What the next Sync does for the ticks, list by list.
    public struct NextSync: Equatable, Sendable {
        public struct Add: Identifiable, Equatable, Sendable {
            /// A track that several ticks ask for counts for the first.
            public let id: DeviceKeepSource
            public let songs: Int
        }

        public struct Removal: Identifiable, Equatable, Sendable {
            public let id: DeviceAlbumIdentity
            public let album, artist: String
            public let songs: Int
            /// "3 of 12 songs", for a part of an album.
            public let part: String?
            public let why: String
        }

        /// Why nothing is listed. nil when something is.
        public let line: DevicePageMessage?
        /// The ticks have changed, and the next comparison follows by itself.
        public let isComparing: Bool
        public let adds: [Add]
        public let removals: [Removal]
        /// "46 songs to add, about 412 MB. 12 songs to remove, 90 MB."
        /// The bar under the page says as much, so only `line` goes by it.
        let total: String?
        /// What waits for the first try of a removal.
        public let heldBack: String?
        /// Why some of what is ticked does not come, each with what to do.
        public let unsent: [String]
        /// Why nothing is removed, each with what to do.
        public let stops: [DevicePageMessage]
    }

    public struct Plays: Equatable, Sendable {
        /// "38 new plays on the iPod." nil when that is not known.
        public let waiting: String?
        public let text: String
        public let importPlays: DevicePageKey
        /// Why that is off.
        public let whyNot: String?
        /// "12 Dec 2026, 37 plays and 2 skips". nil, with `undo`, without one.
        public let lastImport: String?
        public let undo: DevicePageKey?
        /// `PodBoxPreferences.importsPlaysOnSync`.
        public let onSync: DevicePageSwitch
    }

    public struct Playlists: Equatable, Sendable {
        public struct Made: Identifiable, Equatable, Sendable {
            public let id: String
            public let name: String
            public let importIt: DevicePageKey
        }

        public let text: String
        /// Write Now. nil until the try is passed: its card has Write One Playlist.
        public let write: DevicePageKey?
        /// Why that is off.
        public let whyNot: String?
        /// Made on the iPod, and never changed by CrateDigger.
        public let made: [Made]
        /// Why none of them can be imported.
        public let madeWhyNot: String?

        public static let madeText = "Import makes a new playlist here of the songs your library has. "
            + "The one on the iPod stays as it is."
    }

    /// Firmware work, that it is away, or that it is known only by its name.
    public let message: DevicePageMessage?
    /// The ticks do not count as the whole choice until the owner says so. The
    /// line and its key are in `nextSync.stops`.
    public let hasIncompleteTicks: Bool
    /// Why the ticks are off. nil when they are not.
    public let whyLocked: String?
    public let nextSync: NextSync
    /// nil for a device without PodBox, as `playlists`.
    public let plays: Plays?
    public let playlists: Playlists?
    /// Those the device can have, passed ones too.
    public let tries: [DeviceTryCard]
    public let notes: [PodBoxNote]
    /// Of the one key on the page that is lit: what matters most now. nil when
    /// nothing is waiting.
    public let mainKey: DevicePageAction?

    public var isLocked: Bool { whyLocked != nil }

    public static let lead = "Sync copies what you tick. When you untick something it offers to remove what it copied, "
        + "shows the list and asks. What you put there yourself stays."

    public init(_ facts: MusicPageFacts, timeZone: TimeZone = .current) {
        let device = facts.device
        message = device.pageMessage
        hasIncompleteTicks = device.preferences.keptListsAreIncomplete
        whyLocked = device.isSyncing ? "The ticks are off while this \(device.noun) syncs." : nil
        nextSync = NextSync(facts)
        plays = device.hasPodBoxBoards ? Plays(facts, timeZone: timeZone) : nil
        playlists = device.hasPodBoxBoards ? Playlists(facts) : nil
        tries = (device.hasPodBoxBoards ? [.playlists, .removal] : [.removal]).map {
            DeviceTryCard($0, device, tried: facts.tried, unproven: facts.unproven)
        }
        notes = device.notes(on: .music)
        mainKey = Self.mainKey(message: message, nextSync: nextSync, plays: plays, newPlays: device.work.newPlays, tries: tries)
    }

    private static func mainKey(message: DevicePageMessage?, nextSync: NextSync, plays: Plays?, newPlays: Int,
                                tries: [DeviceTryCard]) -> DevicePageAction? {
        let keys = [message?.key, nextSync.line?.key] + nextSync.stops.map(\.key) + [newPlays > 0 ? plays?.importPlays : nil]
            + tries.map(\.passed) + tries.filter { !$0.isPassed }.map(\.first)
        return keys.lazy.compactMap { $0 }.first(where: \.isOn)?.action
    }

    static let libraryAway = "Connect the drive with your library first."
}

private func songs(_ count: Int) -> String { "\(count.formatted()) \(count == 1 ? "song" : "songs")" }

extension MusicPageValues.NextSync {
    init(_ facts: MusicPageFacts) {
        let device = facts.device, work = device.work, rules = device.preferences.keepRules
        let isShown = device.isConnected && device.firmwareHoldLine == nil && !device.isSyncing
        // The numbers are of the ticks they were worked out for.
        let isCompared = isShown && !rules.isEmpty && work.comparedRules == rules && !work.isUnread
        isComparing = isShown && !rules.isEmpty && work.comparedRules != rules

        adds = isCompared ? work.additions.map { Add(id: $0.source, songs: $0.songs) } : []
        removals = isCompared ? work.removals.map(Removal.init) : []
        heldBack = isCompared && work.heldBack > 0
            ? "\(work.heldBack.formatted()) more \(work.heldBack == 1 ? "song waits" : "songs wait") until you say below that removing works."
            : nil
        unsent = isCompared ? DeviceKeepText.unsent(work.unsent, deviceName: device.deviceName) : []
        let totals = isCompared ? [
            work.toAdd > 0 ? "\(songs(work.toAdd)) to add, about \(DeviceSyncQueueSummary.byteLabel(work.bytesToAdd))." : nil,
            work.toRemove > 0 ? "\(songs(work.toRemove)) to remove, \(DeviceSyncQueueSummary.byteLabel(work.bytesToRemove))." : nil,
        ].compactMap { $0 } : []
        total = totals.isEmpty ? nil : totals.joined(separator: " ")
        stops = Self.stops(facts, compared: isCompared ? work.stops : [], isShown: isShown)
        line = total == nil ? Self.line(facts, isShown: isShown) : nil
    }

    private static func line(_ facts: MusicPageFacts, isShown: Bool) -> DevicePageMessage {
        let device = facts.device, work = device.work, rules = device.preferences.keepRules, noun = device.noun
        func line(_ text: String, _ key: DevicePageKey? = nil) -> DevicePageMessage { DevicePageMessage(text: text, key: key) }
        guard isShown else {
            if device.firmwareHoldLine != nil { return line("This is worked out again once the firmware is done.") }
            return line(device.isConnected ? "A Sync is running. The bar below shows how far it is."
                : "Connect the \(noun) to see what the next Sync would do.")
        }
        if rules.isEmpty {
            return line("Nothing is ticked, so Sync copies only the songs you sent and removes none. What it copied before stays. "
                + "Once you tick something again, it offers to remove the rest.")
        }
        if work.comparedRules != rules { return line("CrateDigger is comparing this \(noun) with your ticks.") }
        // A rescan would not have it compared here either.
        if work.isUnread { return line(DeviceNextSync.unread(device), work.isLeftToSync ? nil : rescan) }
        return line(DeviceNextSync.noSongs(device))
    }

    private static let rescan = DevicePageKey(title: "Rescan", action: .rescan, isOn: true)

    /// Those the look for a Sync found, and those that are known without one.
    private static func stops(_ facts: MusicPageFacts, compared: [DeviceKeepRemovalStop], isShown: Bool) -> [DevicePageMessage] {
        let device = facts.device
        var stops = compared
        func add(_ stop: DeviceKeepRemovalStop, when isSo: Bool) {
            if isSo, !stops.contains(stop) { stops.append(stop) }
        }
        let hasTicks = !device.preferences.keepRules.isEmpty
        add(.notMatchedByVolumeID, when: isShown && hasTicks && !device.isMatchedByUUID)
        add(.libraryDisconnected, when: isShown && hasTicks && !facts.isLibraryConnected)
        // The owner can look at the ticks at any time.
        add(.ticksIncomplete, when: device.preferences.keptListsAreIncomplete)
        return stops.map { message($0, device) }
    }

    /// The words of the app elsewhere, but for the two that lead to Preferences.
    private static func message(_ stop: DeviceKeepRemovalStop, _ device: DeviceOverviewFacts) -> DevicePageMessage {
        let name = device.deviceName
        switch stop {
        case .notMatchedByVolumeID:
            // Choose… is with the page's message.
            return DevicePageMessage(text: "Nothing is removed from \(name) while CrateDigger knows it only by its name.", key: nil)
        case .ticksIncomplete:
            return DevicePageMessage(
                text: "Nothing is removed from \(name): some ticks were saved or dropped by another version of CrateDigger. "
                    + "Look through the ticks and set them right.",
                key: DevicePageKey(title: "The Ticks Are Right", action: .ticksAreRight, isOn: !device.isSyncing))
        case .catalogOutOfDate:
            return DevicePageMessage(text: "Nothing is removed from \(name): its files have changed since CrateDigger last read it.",
                                     key: rescan)
        case .libraryDisconnected, .memoryDamaged, .memoryFromNewerVersion, .sourceNotFound, .sourceEmptied, .sourceIncomplete:
            return DevicePageMessage(text: DeviceKeepText.message(stop, deviceName: name), key: nil)
        }
    }
}

extension MusicPageValues.NextSync.Removal {
    init(_ album: DeviceKeepAlbum) {
        id = album.id
        self.album = album.album
        artist = album.artist
        songs = album.trackCount
        part = album.isWhole ? nil : "\(album.trackCount) of \(album.albumTrackCount) songs"
        why = "In no ticked list"
    }
}

extension MusicPageValues.Plays {
    init(_ facts: MusicPageFacts, timeZone: TimeZone) {
        let device = facts.device, isOn = device.preferences.importsPlaysOnSync, new = device.work.newPlays
        let canRead = device.isConnected && device.firmwareHoldLine == nil && facts.takesPlays
        waiting = !canRead ? nil : new > 0 ? "\(DevicePlayText.amount(new, "new play")) on the iPod." : "No new plays on the iPod."
        text = "Import counts what you played and skipped on the iPod in your library. You see the list first, "
            + "and the iPod is only read."
        whyNot = device.whyNotNow
            ?? (!facts.takesPlays ? "PodBox on this iPod has no plays CrateDigger can read. Start PodBox once, or update it." : nil)
            ?? (facts.isLibraryConnected ? nil : MusicPageValues.libraryAway) ?? device.whyBusy
        importPlays = DevicePageKey(title: "Import…", action: .importPlays, isOn: whyNot == nil)
        lastImport = facts.lastImport.map {
            "\(FirmwareText.day($0.date, "d MMM yyyy", timeZone: timeZone)), \(DevicePlayText.counts(plays: $0.plays, skips: $0.skips))"
        }
        undo = facts.lastImport.map { _ in
            DevicePageKey(title: "Undo Last Import…", action: .undoPlayImport, isOn: facts.isLibraryConnected)
        }
        onSync = DevicePageSwitch(
            title: "Bring plays back when I sync", isOn: isOn, canChange: isOn || facts.lastImport != nil,
            caption: facts.lastImport == nil && !isOn
                ? "Import plays once by hand first, so you have seen what is counted."
                : "Each Sync counts new plays before it copies, without showing them first, and says how many.")
    }
}

extension MusicPageValues.Playlists {
    init(_ facts: MusicPageFacts) {
        let device = facts.device
        let isPassed = DeviceTryCard(.playlists, device, tried: facts.tried).isPassed
        text = "Ticked playlists and crates, but not artists, are written to the iPod too, with the songs that are on it. "
            + (isPassed ? "They are brought up to date after each transfer and Sync. " : "")
            + "Playlists you made on the iPod are never changed, and a copy of what CrateDigger replaces is kept on this Mac."
        whyNot = !isPassed ? nil
            : device.whyNotNow ?? (device.takesPlaylists ? nil : DevicePlaylistPlanner.noCatalog) ?? device.whyBusy
        write = isPassed ? DevicePageKey(title: "Write Now", action: .writePlaylists, isOn: whyNot == nil) : nil
        // Also from one known only by its name: the iPod is only read.
        madeWhyNot = device.firmwareHoldLine ?? (device.isConnected ? nil : "Connect the \(device.noun) first.")
            ?? (facts.isLibraryConnected ? nil : MusicPageValues.libraryAway) ?? device.whyBusy
        let canImport = madeWhyNot == nil
        made = facts.madeOnIPod.map {
            Made(id: $0.relativePath, name: $0.name,
                 importIt: DevicePageKey(title: "Import", action: .importPlaylist($0), isOn: canImport))
        }
    }
}
