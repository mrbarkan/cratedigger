#if DEBUG
import Foundation

/// Made-up facts for `CRATEDIGGER_DEVICE_PAGE=setup:<state>`.
public enum SetupPageSample: String, CaseIterable, Sendable {
    case convert, copy
    /// Settings that no choice on the page offers.
    case ownValues = "own-values"
    /// Converted songs and albums left alone, and Mac leftovers read as music.
    case waiting
    /// The disk with the originals is away.
    case waitingWithoutOriginals = "waiting-away"
    /// Convert Again was just pressed.
    case madeAnew = "made-anew"
    case byName = "by-name"
    case syncing
    /// Another device syncs.
    case otherSyncing = "other-syncing"
    case held, unplugged
    /// Added by hand, with no disk chosen.
    case noPlace = "no-place"
    case sdCard = "sd-card"
    /// Clear Now… was never used on it either.
    case notTried = "not-tried"
    case allTried = "all-tried"

    public var facts: SetupPageFacts {
        let isAway = self == .unplugged || self == .noPlace
        let profile = profile
        var device = DeviceOverviewFacts(kind: profile.kind, deviceName: profile.name, isConnected: !isAway,
                                         isMatchedByUUID: !isAway && self != .byName)
        device.preferences = profile.podBoxPreferences
        device.hasPlace = self != .noPlace
        device.takesArtistPictures = !isAway && self != .sdCard
        if !isAway {
            device.songs = 3_862
            device.room = DeviceRoom(total: 191_000_000_000, free: 160_000_000_000)
        }
        switch self {
        case .held: device.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false)
        case .syncing: device.job = .sync(of: nil, .copying(.init(done: 12, total: 58)))
        case .otherSyncing: device.job = .sync(of: "Kitchen iPod", .copying(.init(done: 12, total: 58)))
        case .waiting:
            device.notes = [PodBoxNote(kind: .macFiles, text: DeviceCleanupSummary.mountHint(count: 3) ?? "")]
            device.queue = DeviceSyncQueueSummary(stagedCount: 12, copyCount: 2, stagedBytes: 80_000_000, transferBytes: 90_000_000,
                                                  missingSourceCount: 0, unstagedWillConvert: true)
        case .waitingWithoutOriginals:
            device.queue = DeviceSyncQueueSummary(stagedCount: 12, copyCount: 0, stagedBytes: 80_000_000, transferBytes: 80_000_000,
                                                  missingSourceCount: 0, unstagedWillConvert: true)
        case .madeAnew:
            device.queue = DeviceSyncQueueSummary(stagedCount: 2, copyCount: 10, stagedBytes: 12_000_000, transferBytes: 90_000_000,
                                                  missingSourceCount: 0, unstagedWillConvert: true)
        case .unplugged: device.lastSeen.music = .init(.init(songs: 3_862, lists: 4), at: Self.day, volumeUUID: nil)
        default: break
        }

        var facts = SetupPageFacts(device: device, profile: profile)
        facts.collectsMacFiles = !isAway && self != .sdCard
        facts.isClearingChecked = facts.collectsMacFiles && self != .notTried
        facts.leftAloneCount = self == .waiting ? 2 : 0
        facts.looksDailyForFirmware = self != .copy
        switch self {
        case .waiting: facts.waiting = DeviceWaitingSongs(count: 12, madeAnew: 3, changeable: 7, withoutOriginal: 2)
        case .waitingWithoutOriginals: facts.waiting = DeviceWaitingSongs(count: 12, madeAnew: 0, changeable: 0, withoutOriginal: 12)
        case .madeAnew: facts.madeAnew = DeviceSongsMadeAnew(count: 10, kept: 2)
        default: break
        }
        return facts
    }

    private var profile: ExternalDeviceProfile {
        var settings = ExternalDeviceTransferSettings(
            mode: self == .copy ? .copyOriginals : .convertDuringTransfer, outputFormat: .mp3, artworkMaxDimension: 600,
            deviceProfile: self == .waiting ? .ipodLegacySafe : .generic,
            templateConfig: RockboxLayoutPreset.podBoxRecommended.template!)
        if self == .ownValues {
            settings.bitrateKbps = 64
            settings.sampleRateHz = 48_000
            settings.templateConfig = FolderTemplateConfig(preset: .custom, tokenOrder: [.year, .albumArtist, .album])
        }
        var profile = ExternalDeviceProfile(
            name: self == .sdCard ? "Demo card" : "Demo iPod", kind: self == .sdCard ? .sdCard : .rockboxIPod,
            rootDisplayPath: self == .noPlace ? nil : "/Volumes/DEMO IPOD", transferSettings: settings)
        profile.changePodBox {
            $0.appleDoubleCleanup = self == .allTried
            switch self {
            case .notTried, .noPlace, .sdCard: break
            case .allTried, .copy:
                $0.passedChecks = Set(DeviceFirstTry.allCases.map(\.check) + [FirmwareActions.m16aCheck])
            default: $0.passedChecks = [DeviceFirstTry.playlists.check, DeviceFirstTry.removal.check]
            }
        }
        return profile
    }

    /// 24 Dec 2026.
    private static let day = Date(timeIntervalSince1970: 1_798_113_600)
}
#endif
