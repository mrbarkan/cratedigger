#if DEBUG
import Foundation

/// Made-up facts for `CRATEDIGGER_DEVICE_PAGE`, to see a device page without a device.
public enum DeviceOverviewSample: String, CaseIterable, Sendable {
    case fine, everything, unplugged, held
    case neverSeen = "never-seen"
    case notAnIPod = "not-an-ipod"

    public var facts: DeviceOverviewFacts {
        let isAway = self == .unplugged || self == .neverSeen
        var facts = DeviceOverviewFacts(kind: self == .notAnIPod ? .sdCard : .rockboxIPod,
                                        deviceName: self == .notAnIPod ? "Demo card" : "Demo iPod",
                                        isConnected: !isAway, isMatchedByUUID: self != .everything)
        facts.firmwareActions = Self.firmware(of: facts, situation: .init(hasLive: true))
        switch self {
        case .fine, .neverSeen, .notAnIPod:
            break
        case .held:
            facts.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false)
        case .unplugged:
            facts.lastSeen.connected = .init(
                .init(model: "iPod Video", firmwareName: "PodBox", firmwareBuildDay: "2026-11-13", otherFirmwares: [],
                      hasRockboxFolder: true, hasFirmwareCopy: false, hasUnfinishedFirmware: false, videoLimit: nil,
                      notes: [Self.playLogOff]),
                at: Date(timeIntervalSince1970: 1_798_113_600), volumeUUID: nil)
        case .everything:
            facts.stops = [.libraryDisconnected, .ticksIncomplete]
            facts.notes = [Self.playLogOff]
            facts.newPlays = 84
            facts.takesArtistPictures = true
            facts.preferences.artistPictures = .artworkFolder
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

    private static let playLogOff = PodBoxNote(kind: .playLogOff, text: "This player keeps no log of what you play.",
                                               menuPath: "Settings ▸ Playback Settings ▸ Logging")

    private static let install = FirmwareInstall(
        folderName: ".rockbox",
        firmware: DeviceFirmware(flavour: .podBox, layout: 5,
                                 build: RockboxBuildInfo(target: "ipodvideo", version: "-261113")),
        receipt: nil)

    private static let newerBuild = FirmwareCheckRecord(
        checkedAt: Date(timeIntervalSince1970: 1_798_113_600), installKey: install.installKey, answer: .newer,
        release: FirmwareRelease(sourceID: "podbox", title: "Latest build", tag: "latest", notes: "",
                                 assetName: "rockbox.zip", assetURL: URL(fileURLWithPath: "/rockbox.zip"), size: 0,
                                 sha256: nil, fileDate: Date(timeIntervalSince1970: 1_798_113_600)))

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
        line = first.line
    }
}
#endif
