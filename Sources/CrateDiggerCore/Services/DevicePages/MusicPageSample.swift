#if DEBUG
import Foundation

/// Made-up facts for `CRATEDIGGER_DEVICE_PAGE=music:<state>`.
public enum MusicPageSample: String, CaseIterable, Sendable {
    /// Much to add and to remove.
    case fine
    case allThere = "all-there"
    /// Nothing ticked, never and no longer.
    case none
    case copiedBefore = "copied-before"
    case gone
    case comparing, unread
    /// Compared by Sync alone.
    case onlySync = "only-sync"
    /// Ticked songs that cannot be sent.
    case cannotSend = "cannot-send"
    /// Why nothing can be removed.
    case byName = "by-name"
    case incomplete
    case libraryAway = "library-away"
    case outOfDate = "out-of-date"
    case damaged, newer, emptied
    case partly = "partly-there"
    /// Plays waiting, and imported once.
    case plays
    /// Tries not done, done, and passed.
    case tries
    case tried, passed
    /// The list that is there is not CrateDigger's.
    case owners
    case noLog = "no-log"
    case noPodBox = "no-podbox"
    case noCatalog = "no-catalog"
    case notAnIPod = "not-an-ipod"
    case syncing, held, unplugged
    case neverSeen = "never-seen"

    public static let playlists: [(name: String, songs: Int)] = [
        ("Late Night", 48), ("Morning Coffee", 36), ("On the Bike", 62), ("Sunday Records", 71), ("Dinner With Friends", 54),
        ("Deep Focus", 90)]
    public static let crates: [(name: String, songs: Int)] = [
        ("Personal Crate", 86), ("New Arrivals", 210), ("Road Trip", 118), ("Vinyl Rips", 164), ("Jazz Shelf", 388)]
    public static let smartCrates: [(name: String, songs: Int)] = [
        ("Loved Lately", 50), ("Not Heard This Year", 412), ("Best Quality", 640), ("Added This Month", 85)]
    public static let artists: [(name: String, songs: Int)] = [
        ("Alice Coltrane", 74), ("Björk", 131), ("Fela Kuti", 88), ("Milton Nascimento", 97), ("Nina Simone", 142),
        ("Radiohead", 155), ("Stereolab", 120), ("Tom Zé", 66)]

    public var facts: MusicPageFacts {
        let isPodBox = ![.noPodBox, .notAnIPod].contains(self), isAway = self == .unplugged || self == .neverSeen
        var device = DeviceOverviewFacts(kind: self == .notAnIPod ? .sdCard : .rockboxIPod,
                                         deviceName: self == .notAnIPod ? "Demo card" : "Demo iPod",
                                         isConnected: !isAway, isMatchedByUUID: !isAway && self != .byName)
        device.preferences = preferences
        device.takesArtistPictures = isPodBox && !isAway
        device.takesPlaylists = isPodBox && !isAway && self != .noCatalog
        if !isAway {
            device.songs = 3_862
            device.room = DeviceRoom(total: 191_000_000_000, free: 160_000_000_000)
            device.work = work
        }
        switch self {
        case .held: device.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false)
        case .syncing: device.job = .sync(of: nil, .copying(.init(done: 12, total: 58)))
        case .noLog: device.notes = [Self.playLogOff]
        case .unplugged:
            device.lastSeen.connected = .init(
                .init(model: "iPod Video", firmwareName: "PodBox", firmwareBuildDay: nil, otherFirmwares: [],
                      hasRockboxFolder: true, hasFirmwareCopy: false, hasUnfinishedFirmware: false, videoLimit: nil,
                      notes: [Self.playLogOff]),
                at: Self.day, volumeUUID: nil)
        default: break
        }

        var facts = MusicPageFacts(device: device)
        facts.isLibraryConnected = self != .libraryAway
        facts.takesPlays = isPodBox && !isAway
        if [.fine, .plays, .passed, .unplugged].contains(self) { facts.lastImport = .init(date: Self.day, plays: 37, skips: 2) }
        facts.hasCopiedForTicks = self == .copiedBefore
        if self == .tried { facts.tried = [.playlists, .removal] }
        if self == .owners { facts.unproven = [.playlists] }
        if isPodBox, !isAway, self != .noCatalog {
            facts.madeOnIPod = ["Train Window", "Quiet Ones"].map {
                DevicePlaylistFile(name: $0, relativePath: "Playlists/\($0).m3u8")
            }
        }
        return facts
    }

    private var preferences: PodBoxPreferences {
        var preferences = PodBoxPreferences()
        guard self != .none, self != .copiedBefore else { return preferences }
        preferences.keptPlaylists = Self.lists
        preferences.keptArtists = ["Björk", "Milton Nascimento", "Nina Simone"]
        if self == .gone {
            preferences.keptPlaylists.append(KeptPlaylist(kind: .crate, name: "Summer 2019"))
            preferences.keptArtists.append("Os Mutantes")
        }
        if [.fine, .allThere, .plays, .passed, .syncing, .held, .unplugged, .noCatalog, .noLog, .noPodBox].contains(self) {
            preferences.passedChecks = [DevicePlaylistPlanner.m7Check, DeviceKeepPlanner.m15Check]
        }
        preferences.keptListsAreIncomplete = self == .incomplete
        preferences.importsPlaysOnSync = self == .passed
        return preferences
    }

    private var work: DeviceSyncWork {
        var work = DeviceSyncWork()
        let rules = preferences.keepRules
        guard self != .comparing else { return work }
        work.comparedRules = rules
        work.isOutOfDate = self == .outOfDate
        work.isUnread = [.unread, .onlySync, .outOfDate].contains(self)
        work.isLeftToSync = self == .onlySync
        if self == .cannotSend {
            work.unsent.missingOnMac = 1
            work.unsent.copyProtected = 3
            work.unsent.notInLibrary = 2
            work.unsent.waiting = 4
        }
        if self == .plays { work.newPlays = 84 }
        if let stop { work.stops = [stop] }
        // Files on the drive that is away cannot be sent either.
        if self == .libraryAway { work.unsent.missingOnMac = 46 }
        guard ![.none, .copiedBefore, .allThere, .unread, .onlySync, .cannotSend, .outOfDate, .libraryAway].contains(self) else { return work }
        work.additions = [.init(source: .list(Self.lists[8]), songs: 42), .init(source: .list(Self.lists[7]), songs: 3),
                          .init(source: .list(Self.lists[0]), songs: 1)]
        work.toAdd = 46
        work.bytesToAdd = 412_000_000
        guard stop == nil, self != .byName, self != .incomplete else { return work }
        work.removals = [Self.album("Miles Davis", "Kind of Blue", 5, of: 5)]
        work.toRemove = 5
        work.bytesToRemove = 48_000_000
        if [.tries, .tried, .owners].contains(self) {
            work.heldBack = 21
        } else {
            work.removals.append(Self.album("Stereolab", "Dots and Loops", 3, of: 10))
            work.toRemove = 8
        }
        return work
    }

    private var stop: DeviceKeepRemovalStop? {
        switch self {
        case .gone: return .sourceNotFound(.list(KeptPlaylist(kind: .crate, name: "Summer 2019")))
        case .libraryAway: return .libraryDisconnected
        case .damaged: return .memoryDamaged
        case .newer: return .memoryFromNewerVersion
        case .emptied: return .sourceEmptied(.list(Self.lists[4]))
        case .partly: return .sourceIncomplete(.list(Self.lists[4]))
        default: return nil
        }
    }

    private static let lists = ["Late Night", "Morning Coffee", "On the Bike", "Sunday Records"].map { KeptPlaylist(kind: .playlist, name: $0) }
        + ["Personal Crate", "New Arrivals", "Jazz Shelf"].map { KeptPlaylist(kind: .crate, name: $0) }
        + ["Loved Lately", "Added This Month"].map { KeptPlaylist(kind: .smartCrate, name: $0) }

    private static func album(_ artist: String, _ album: String, _ songs: Int, of all: Int) -> DeviceKeepAlbum {
        DeviceKeepAlbum(id: DeviceAlbumIdentity(artist: artist, album: album), artist: artist, album: album,
                        trackCount: songs, albumTrackCount: all, bytes: 1)
    }

    /// 24 Dec 2026.
    private static let day = Date(timeIntervalSince1970: 1_798_113_600)

    private static let playLogOff = PodBoxNote(kind: .playLogOff, text: "The play log is off on this iPod, so plays cannot be imported.",
                                               menuPath: "Settings ▸ Playback Settings ▸ Logging")
}
#endif
