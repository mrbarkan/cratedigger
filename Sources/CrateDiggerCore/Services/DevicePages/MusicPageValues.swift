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
    /// A Sync copied something for ticks to the disk that is connected now.
    public var hasCopiedForTicks = false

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
            /// "The other 9 songs stay.", for a part of an album.
            public let rest: String?
            /// "In no ticked list".
            public let why: String
        }

        /// Why nothing is listed. nil when something is, and while the device is away.
        public let line: DevicePageMessage?
        /// The ticks have changed, and the next comparison follows by itself.
        public let isComparing: Bool
        public let adds: [Add]
        public let removals: [Removal]
        /// What waits for the first try of a removal.
        public let heldBack: String?
        /// Why some of what is ticked does not come, each with what to do.
        public let unsent: [String]
        /// Why nothing is removed, each with what to do.
        public let stops: [DevicePageMessage]

        public var isEmpty: Bool { line == nil && adds.isEmpty && removals.isEmpty && unsent.isEmpty && stops.isEmpty }
    }

    public struct Plays: Equatable, Sendable {
        /// "38 new plays on the iPod." nil when that is not known.
        public let waiting: String?
        public let text: String
        /// How to have the iPod note what is played. nil while it does.
        public let logOff: PodBoxNote?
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
        /// Why that is off, and why the try cannot begin when that is the iPod's doing.
        public let whyNot: String?
        /// Made on the iPod, and never changed by CrateDigger.
        public let made: [Made]
        /// Why none of them can be imported.
        public let madeWhyNot: String?

        public static let madeText = "Import makes a new playlist here of the songs your library has. "
            + "The one on the iPod stays as it is."
    }

    /// Firmware work, that it is away or known only by its name, or its Sync.
    public let message: DevicePageMessage?
    /// The ticks do not count as the whole choice until the owner says so. The
    /// line and its key are in `nextSync.stops`.
    public let hasIncompleteTicks: Bool
    /// The ticks are off while this device syncs.
    public let isLocked: Bool
    public let nextSync: NextSync
    /// nil for a device without PodBox, as `playlists`.
    public let plays: Plays?
    public let playlists: Playlists?
    /// Those that concern something ticked, or were begun, passed ones too.
    public let tries: [DeviceTryCard]
    /// The rest of them: shown once asked for (`DeviceCard.Action.showTry`).
    public let otherTries: [DeviceTryCard]
    public let notes: [PodBoxNote]
    /// Of the one key on the page that is lit: what matters most now. nil when
    /// nothing is waiting.
    public let mainKey: DevicePageAction?

    public static let lead = "Sync copies what you tick. When you untick something it offers to remove what it copied, "
        + "shows the list and asks. What you put there yourself stays."

    public init(_ facts: MusicPageFacts, timeZone: TimeZone = .current) {
        let device = facts.device
        message = device.pageMessage(
            away: "Not connected. You can change the ticks now; they are used at the next Sync.",
            syncing: "A Sync is running. The ticks, and the keys that are off, wait until it is done.")
        hasIncompleteTicks = device.preferences.keptListsAreIncomplete
        isLocked = device.isSyncing
        nextSync = NextSync(facts)
        plays = device.hasPodBoxBoards ? Plays(facts, timeZone: timeZone) : nil
        playlists = device.hasPodBoxBoards ? Playlists(facts) : nil
        let cards = (device.hasPodBoxBoards ? [DeviceFirstTry.playlists, .removal] : [.removal]).map {
            DeviceTryCard($0, device, tried: facts.tried, unproven: facts.unproven, isLibraryConnected: facts.isLibraryConnected)
        }
        // Until PodBox can take playlists, their board says what to do.
        let hasNoCatalog = device.isConnected && !device.takesPlaylists
        let begun = facts.tried.union(facts.unproven).union(device.offeredTries)
        func isShown(_ card: DeviceTryCard) -> Bool {
            card.id == .playlists && hasNoCatalog ? false : card.isPassed || begun.contains(card.id)
        }
        tries = cards.filter(isShown)
        otherTries = cards.filter { !isShown($0) }
        let hasPlays = plays != nil
        notes = device.notes(on: .music).filter { !hasPlays || $0.kind != .playLogOff }
        mainKey = Self.mainKey(message: message, nextSync: nextSync, isOutOfDate: device.work.isOutOfDate, plays: plays,
                               newPlays: device.work.newPlays, tries: tries)
    }

    private static func mainKey(message: DevicePageMessage?, nextSync: NextSync, isOutOfDate: Bool, plays: Plays?,
                                newPlays: Int, tries: [DeviceTryCard]) -> DevicePageAction? {
        // A device that was never read is read by Sync too, which is lit then.
        let keys = [message?.key, isOutOfDate ? nextSync.line?.key : nil] + nextSync.stops.map(\.key) + [newPlays > 0 ? plays?.importPlays : nil]
            + tries.map(\.passed) + tries.filter { !$0.isPassed }.map(\.first)
        return keys.lazy.compactMap { $0 }.first(where: \.isOn)?.action
    }

    static let libraryAway = "Connect the drive with your library first."
}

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
            ? "\(work.heldBack.formatted()) more \(work.heldBack == 1 ? "song waits" : "songs wait") until you say that removing works."
            : nil
        unsent = isCompared ? DeviceKeepText.unsent(work.unsent, deviceName: device.deviceName) : []
        stops = Self.stops(facts, compared: isCompared ? work.stops : [], isShown: isShown)
        line = isCompared && work.toAdd + work.toRemove > 0 ? nil : Self.line(facts, isShown: isShown)
    }

    private static func line(_ facts: MusicPageFacts, isShown: Bool) -> DevicePageMessage? {
        let device = facts.device, work = device.work, rules = device.preferences.keepRules, noun = device.noun
        func line(_ text: String, _ key: DevicePageKey? = nil) -> DevicePageMessage { DevicePageMessage(text: text, key: key) }
        guard isShown else {
            // The top of the page and the bar say that it is away.
            guard device.isConnected else { return nil }
            return line("This is worked out again once the \(device.firmwareHoldLine == nil ? "Sync" : "firmware") is done.")
        }
        if rules.isEmpty {
            let hasQueue = work.queued > 0
            guard facts.hasCopiedForTicks else {
                return line("Tick something on the left to begin." + (hasQueue ? " Until then Sync copies only the songs you sent." : ""))
            }
            return line((hasQueue ? "Nothing is ticked, so Sync copies only the songs you sent. What it copied for your ticks before stays."
                : "Nothing is ticked. What Sync copied for your ticks before stays.")
                + " Once you tick something again, it offers to remove the rest.")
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
        add(.libraryDisconnected, when: isShown && hasTicks && !facts.isLibraryConnected)
        // The owner can look at the ticks at any time.
        add(.ticksIncomplete, when: device.preferences.keptListsAreIncomplete)
        return stops.compactMap { message($0, device) }
    }

    /// What to do comes first: the ticks are right beside it.
    private static func message(_ stop: DeviceKeepRemovalStop, _ device: DeviceOverviewFacts) -> DevicePageMessage? {
        let name = device.deviceName, nothing = "nothing is removed from \(name)"
        func message(_ text: String, _ key: DevicePageKey? = nil) -> DevicePageMessage { DevicePageMessage(text: text, key: key) }
        switch stop {
        // The top of the page says it, with Choose….
        case .notMatchedByVolumeID: return nil
        case .libraryDisconnected: return message("Connect the drive with your library. Until then \(nothing).")
        case .ticksIncomplete:
            return message("Look through the ticks and set them right. Another version of CrateDigger saved or dropped some, so \(nothing) until then.",
                           DevicePageKey(title: "The Ticks Are Right", action: .ticksAreRight, isOn: !device.isSyncing))
        case .memoryDamaged:
            return message("Press Sync to start a new list of what it copied: the old one could not be read. "
                + "What is on \(name) already stays, and what Sync copies from now on can be removed again.")
        case .memoryFromNewerVersion:
            return message("Update CrateDigger. A newer version has synced \(name), so this one removes nothing from it.")
        case .catalogOutOfDate:
            return message("Rescan first. The files on \(name) have changed since CrateDigger last read it, so nothing is removed.", rescan)
        case .sourceNotFound(let source):
            return message("Untick “\(source.name)” on the left if it is gone or has a new name. "
                + "It could not be found in your library, so \(nothing).")
        case .sourceEmptied(let source):
            return message("Untick “\(source.name)” on the left if it is meant to be empty. It has no songs now, so \(nothing).")
        case .sourceIncomplete(let source):
            return message("Take the missing files out of “\(source.name)”, or add them again. "
                + "It lists some that are neither in your library nor on this Mac, so \(nothing).")
        }
    }
}

extension MusicPageValues.NextSync.Removal {
    init(_ album: DeviceKeepAlbum) {
        id = album.id
        self.album = album.album
        artist = album.artist
        songs = album.trackCount
        let others = album.albumTrackCount - album.trackCount
        rest = album.isWhole ? nil : others == 1 ? "The other song stays." : "The other \(others.formatted()) songs stay."
        why = "In no ticked list"
    }
}

extension MusicPageValues.Plays {
    init(_ facts: MusicPageFacts, timeZone: TimeZone) {
        let device = facts.device, isOn = device.preferences.importsPlaysOnSync, new = device.work.newPlays
        let canRead = device.isConnected && device.firmwareHoldLine == nil && facts.takesPlays
        logOff = device.notes(on: .music).first { $0.kind == .playLogOff }.map {
            PodBoxNote(kind: $0.kind, text: "The iPod does not note what you play. To turn that on, choose on the iPod:",
                       menuPath: $0.menuPath)
        }
        waiting = !canRead || (new == 0 && logOff != nil) ? nil : new > 0 ? "\(DevicePlayText.amount(new, "new play")) on the iPod." : "No new plays on the iPod."
        text = "Import counts what you played and skipped on the iPod in your library. You see the list first, "
            + "and the iPod is only read."
        let cannotImport = device.whyNotNow
            ?? (!facts.takesPlays ? "PodBox on this iPod has no plays CrateDigger can read. Start PodBox once, or update it." : nil)
            ?? (facts.isLibraryConnected ? nil : MusicPageValues.libraryAway) ?? device.whyBusy
        whyNot = device.besideKey(cannotImport)
        importPlays = DevicePageKey(title: "Import…", action: .importPlays, isOn: cannotImport == nil)
        lastImport = facts.lastImport.map {
            "\(FirmwareText.day($0.date, "d MMM yyyy", timeZone: timeZone)), \(DevicePlayText.counts(plays: $0.plays, skips: $0.skips))"
        }
        undo = facts.lastImport.map { _ in
            DevicePageKey(title: "Undo…", action: .undoPlayImport, isOn: facts.isLibraryConnected)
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
        let playFirst = device.isConnected && !device.takesPlaylists ? DeviceTryCard.playFirst : nil
        let libraryAway = facts.isLibraryConnected ? nil : MusicPageValues.libraryAway
        let cannotWrite = device.whyNotNow ?? playFirst ?? libraryAway ?? device.whyBusy
        whyNot = isPassed || (cannotWrite != nil && cannotWrite == playFirst) ? device.besideKey(cannotWrite) : nil
        write = isPassed ? DevicePageKey(title: "Write Now", action: .writePlaylists, isOn: cannotWrite == nil) : nil
        // Also from one known only by its name: the iPod is only read.
        let cannotImport = device.firmwareHoldLine ?? (device.isConnected ? nil : "Connect the \(device.noun) first.")
            ?? libraryAway ?? device.whyBusy
        madeWhyNot = device.besideKey(cannotImport)
        let canImport = cannotImport == nil
        made = facts.madeOnIPod.map {
            Made(id: $0.relativePath, name: $0.name,
                 importIt: DevicePageKey(title: "Import", action: .importPlaylist($0), isOn: canImport))
        }
    }
}
