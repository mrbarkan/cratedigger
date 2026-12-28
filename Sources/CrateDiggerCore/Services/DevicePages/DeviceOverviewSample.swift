#if DEBUG
import Foundation

/// Made-up facts for `CRATEDIGGER_DEVICE_PAGE`, to see a device page without a device.
public enum DeviceOverviewSample: String, CaseIterable, Sendable {
    case fine, everything, unplugged, held, syncing
    /// A send waits for it in CNVRT.
    case sending
    case neverSeen = "never-seen"
    case notAnIPod = "not-an-ipod"

    public var facts: DeviceOverviewFacts {
        let isAway = self == .unplugged || self == .neverSeen
        var facts = DeviceOverviewFacts(kind: self == .notAnIPod ? .sdCard : .rockboxIPod,
                                        deviceName: self == .notAnIPod ? "Demo card" : "Demo iPod",
                                        isConnected: !isAway, isMatchedByUUID: self != .everything)
        facts.firmwareActions = Self.firmware(of: facts, situation: .init(hasLive: true))
        facts.preferences.keptArtists = (1...12).map { "Artist \($0)" }
        facts.preferences.passedChecks = [DeviceKeepPlanner.m15Check]
        if !isAway {
            facts.songs = 3_862
            facts.lastSeen.space = .init(Self.space, at: Self.day, volumeUUID: nil)
            facts.lastSeen.lastSync = .init(.init(outcome: .finished, added: 3, removed: 0), at: Self.day, volumeUUID: nil)
            facts.room = DeviceRoom(total: Self.space.total, free: Self.space.free)
            facts.work.comparedRules = facts.preferences.keepRules
            facts.work.toAdd = 46
            facts.work.toRemove = 12
            facts.work.bytesToAdd = 412_000_000
        }
        if !isAway, self != .notAnIPod { facts.found = Self.connection(notes: []) }
        switch self {
        case .fine, .neverSeen, .notAnIPod:
            break
        case .held:
            facts.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false)
        case .syncing:
            facts.queue = Self.queue(missing: 0)
            facts.job = .sync(of: nil, .copying(.init(done: 12, total: 49)))
        case .sending:
            facts.queue = Self.queue(missing: 0)
            facts.waitingSend = 12
        case .unplugged:
            facts.queue = Self.queue(missing: 0)
            facts.lastSeen.space = .init(Self.space, at: Self.day, volumeUUID: nil)
            facts.lastSeen.lastSync = .init(.init(outcome: .stopped, added: 3, removed: 0), at: Self.day, volumeUUID: nil)
            facts.lastSeen.connected = .init(Self.connection(notes: [Self.playLogOff]), at: Self.day, volumeUUID: nil)
            facts.lastSeen.music = .init(.init(songs: 3_862, lists: 12), at: Self.day.addingTimeInterval(-4 * 86_400),
                                         volumeUUID: nil)
        case .everything:
            facts.work.stops = [.libraryDisconnected, .ticksIncomplete]
            facts.notes = [Self.playLogOff]
            facts.work.newPlays = 84
            facts.takesArtistPictures = true
            facts.preferences.artistPictures = .artworkFolder
            facts.work.toRemove = 0
            facts.work.queued = 3
            facts.queue = Self.queue(missing: 1)
            facts.room?.free -= 900_000_000
            facts.nextStep = PodBoxNextSteps.artCacheMenuPath
        }
        return facts
    }

    public var overview: DeviceOverview {
        guard self == .everything else { return DeviceOverview(facts) }
        // A firmware that is cut off and one with an update are two states of
        // one iPod, so all eight levels take both.
        var cutOff = facts
        cutOff.firmwareActions = Self.firmware(of: facts, situation: .init(hasLive: true, hasNew: true))
        var newer = facts
        newer.firmwareRecord = Self.newerBuild
        newer.firmwareActions = Self.firmware(of: facts, situation: .init(hasLive: true), record: newer.firmwareRecord)
        return DeviceOverview(cutOff, newer)
    }

    private static let day = Date(timeIntervalSince1970: 1_798_113_600)

    private static let space: DeviceSpaceUse = {
        func track(_ genre: String?) -> LoadedTrack {
            LoadedTrack(track: AudioTrack(fileURL: URL(fileURLWithPath: "/demo.mp3"), title: "Demo"), metadata: ConversionMetadata(genre: genre))
        }
        return DeviceSpaceUse(files: [(track(nil), 22_400_000_000), (track("Audiobook"), 900_000_000)],
                              videoBytes: 6_100_000_000, videos: 14, capacity: 191_000_000_000, free: 160_000_000_000)
    }()

    private static func queue(missing: Int) -> DeviceSyncQueueSummary {
        DeviceSyncQueueSummary(stagedCount: 0, copyCount: 3, stagedBytes: 0, transferBytes: 21_000_000,
                               missingSourceCount: missing, unstagedWillConvert: true)
    }

    private static func connection(notes: [PodBoxNote]) -> DeviceLastSeen.Connection {
        .init(installs: [install], firmware: nil, hasFirmwareCopy: false, situation: .decide(.init(hasLive: true), record: nil),
              notes: notes)
    }

    private static let playLogOff = PodBoxNote(kind: .playLogOff, text: "The play log is off on this iPod, so plays cannot be imported.",
                                               menuPath: "Settings ▸ Playback Settings ▸ Logging")

    private static let install = FirmwareInstall(
        folderName: ".rockbox",
        firmware: DeviceFirmware(flavour: .podBox, layout: 5,
                                 build: RockboxBuildInfo(target: "ipodvideo", version: "-261113")),
        receipt: nil)

    private static let newerBuild = FirmwareCheckRecord(
        checkedAt: day, installKey: install.installKey, answer: .newer,
        release: FirmwareRelease(sourceID: "podbox", title: "Latest build", tag: "latest", notes: "",
                                 assetName: "rockbox.zip", assetURL: URL(fileURLWithPath: "/rockbox.zip"), size: 0,
                                 sha256: nil, fileDate: day))

    private static func firmware(of facts: DeviceOverviewFacts, situation: FirmwareSituation.Found,
                                 record: FirmwareCheckRecord? = nil) -> FirmwareActions {
        FirmwareActions.available(installs: facts.kind == .rockboxIPod ? [install] : [], record: record, previous: [],
                                  copies: [], situation: .decide(situation, record: nil),
                                  passed: [FirmwareActions.m16aCheck], isMatchedByUUID: facts.isMatchedByUUID,
                                  isIPod: facts.kind == .rockboxIPod)
    }
}

private extension DeviceOverview {
    /// The cards of both, each once.
    init(_ one: DeviceOverviewFacts, _ other: DeviceOverviewFacts) {
        let first = DeviceOverview(one)
        let more = DeviceOverview(other).cards.filter { !first.cards.contains($0) }
        cards = (first.cards + more).sorted { $0.level < $1.level }
        line = Self.line(one, cards)
    }
}
#endif
