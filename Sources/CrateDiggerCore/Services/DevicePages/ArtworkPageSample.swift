#if DEBUG
import Foundation

/// Made-up facts for `CRATEDIGGER_DEVICE_PAGE=artwork:<state>`.
public enum ArtworkPageSample: String, CaseIterable, Sendable {
    /// The three choices for covers inside songs. The try is open.
    case smaller, keep
    case leaveOut = "leave-out"
    /// Songs are copied as they are.
    case copied
    /// They become a format without room for a cover.
    case noRoom = "no-room"
    /// A saved size that is none of the usual ones.
    case oddSize = "odd-size"
    case noCoverFile = "no-cover-file"
    /// Artist pictures.
    case off
    case byArtist = "by-artist"
    /// One was sent, and it showed up.
    case sent, passed
    /// The pictures that are there are all the owner's.
    case owners
    /// Notes of PodBox, and covers it has still to draw again.
    case notes
    case noPodBox = "no-podbox"
    case notAnIPod = "not-an-ipod"
    case byName = "by-name"
    case syncing, held, unplugged
    case neverSeen = "never-seen"

    public var facts: ArtworkPageFacts {
        let isPodBox = ![.noPodBox, .notAnIPod].contains(self), isAway = self == .unplugged || self == .neverSeen
        var device = DeviceOverviewFacts(kind: self == .notAnIPod ? .sdCard : .rockboxIPod,
                                         deviceName: self == .notAnIPod ? "Demo card" : "Demo iPod",
                                         isConnected: !isAway, isMatchedByUUID: !isAway && self != .byName)
        device.preferences.artistPictures = self == .off ? .off : self == .byArtist ? .artistFolders : .artworkFolder
        device.preferences.findsArtistPicturesAutomatically = self == .passed
        if [.passed, .notes, .unplugged].contains(self) { device.preferences.passedChecks = [DeviceFirstTry.picture.check] }
        device.takesArtistPictures = isPodBox && !isAway
        if !isAway {
            device.songs = 3_862
            device.room = DeviceRoom(total: 191_000_000_000, free: 160_000_000_000)
        }
        switch self {
        case .held: device.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false)
        case .syncing: device.job = .sync(of: nil, .copying(.init(done: 12, total: 58)))
        case .notes:
            device.notes = [Self.picturesOff, Self.embeddedOnly]
            device.nextStep = PodBoxNextSteps.artCacheMenuPath
        case .sent: device.nextStep = PodBoxNextSteps.artCacheMenuPath
        case .unplugged:
            device.lastSeen.connected = .init(
                .init(model: "iPod Video", firmwareName: "PodBox", firmwareBuildDay: nil, otherFirmwares: [],
                      hasRockboxFolder: true, hasFirmwareCopy: false, hasUnfinishedFirmware: false, videoLimit: nil,
                      notes: [Self.picturesOff]),
                at: Self.day, volumeUUID: nil)
        default: break
        }

        var facts = ArtworkPageFacts(device: device, settings: settings, musicFolder: "Music")
        if [.sent, .passed].contains(self) { facts.tried = [.picture] }
        if self == .owners { facts.unproven = [.picture] }
        if ![.off, .owners, .neverSeen].contains(self) { facts.firstArtist = "Nina Simone" }
        return facts
    }

    private var settings: ExternalDeviceTransferSettings {
        var settings = ExternalDeviceTransferSettings(outputFormat: self == .noRoom ? .opus : .mp3, artworkMaxDimension: 600,
                                                      writesFolderCoverArt: self != .noCoverFile)
        settings.templateConfig = FolderTemplateConfig(preset: .custom, tokenOrder: [.albumArtist, .album], separators: [.slash])
        switch self {
        case .keep, .noCoverFile: settings.artworkMode = .preserve
        case .leaveOut: settings.artworkMode = .none
        case .copied: settings.mode = .copyOriginals
        case .oddSize: settings.artworkMaxDimension = 1024
        default: break
        }
        return settings
    }

    /// 24 Dec 2026.
    private static let day = Date(timeIntervalSince1970: 1_798_113_600)

    private static let picturesOff = PodBoxNote(
        kind: .artistArtOff, text: "Artist pictures are switched off on this iPod.",
        menuPath: "Settings ▸ Appearance ▸ Interface Elements ▸ Art Rows ▸ Artist Art Rows")
    private static let embeddedOnly = PodBoxNote(
        kind: .embeddedArtOnly, text: "This iPod is set to use only the covers inside songs.",
        menuPath: "Settings ▸ Library ▸ Art Cache ▸ Album Art Source")
}
#endif
