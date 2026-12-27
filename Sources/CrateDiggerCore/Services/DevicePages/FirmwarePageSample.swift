#if DEBUG
import Foundation

/// Made-up facts for `CRATEDIGGER_DEVICE_PAGE=firmware:<state>`.
public enum FirmwarePageSample: String, CaseIterable, Sendable {
    case update, parked
    case beforeTry = "try"
    case tryOpen = "try-open"
    case inTry = "in-try"
    case backAgain = "back-again"
    case cutOff = "cut-off"
    case none
    case notStarted = "not-started"
    case checking, failed
    case byName = "by-name"
    case unplugged
    case neverSeen = "never-seen"
    case held
    case notAnIPod = "not-an-ipod"
    case otherModel = "other-model"

    public var facts: FirmwarePageFacts {
        let isAway = self == .unplugged || self == .neverSeen
        let target = self == .otherModel ? "ipod6g" : "ipodvideo"
        let live = Self.install(".rockbox", target: target, version: self == .otherModel ? "-261223" : "-261113", source: nil)
        let rockPod = Self.install(".rockbox-cd-rockpod-5.5", target: target, version: "-260801", source: "rockpod")
        var installs = [live]
        var situation = FirmwareSituation.Found(hasLive: true)
        switch self {
        case .parked, .held, .unplugged:
            installs.append(rockPod)
        case .none:
            installs = []
            situation.hasLive = false
        case .cutOff:
            situation.hasNew = true
        case .inTry:
            let away = FirmwareInstall(folderName: ".rockbox-away", firmware: live.firmware, receipt: nil)
            installs = [away, rockPod]
            situation.hasLive = false
            situation.parked = installs.map(\.folderName)
        default:
            break
        }

        var facts = FirmwarePageFacts(deviceName: self == .notAnIPod ? "Demo player" : "Demo iPod", isIPod: self != .notAnIPod,
                                      isConnected: !isAway, isMatchedByUUID: self != .byName)
        if ![.beforeTry, .tryOpen, .inTry, .backAgain, .neverSeen, .none, .notAnIPod].contains(self) {
            facts.passed = [FirmwareActions.m16aCheck]
            facts.copies = [Self.copy]
        }
        if self != .neverSeen { facts.releases = Self.releases }
        if self == .unplugged {
            facts.lastSeen.connected = .init(.init(installs: installs, firmware: nil, hasFirmwareCopy: true,
                                                   situation: .decide(situation, record: nil), notes: []),
                                             at: Self.day.addingTimeInterval(-4 * 86_400), volumeUUID: nil)
        }
        guard !isAway else { return facts }

        facts.volume = URL(fileURLWithPath: "/Volumes/DEMO", isDirectory: true)
        facts.installs = installs
        facts.firmware = installs.first(where: \.isLive)?.firmware
        facts.situation = .decide(situation, record: nil)
        facts.isChecking = self == .checking
        facts.hasOpenedTry = self == .tryOpen
        facts.hasSeenAway = self == .inTry || self == .backAgain
        if self == .held { facts.holdLine = FirmwarePageValues.holdLine(isSilent: false, isRestarting: false) }
        if self == .notStarted {
            facts.notes = [PodBoxNote(kind: .notBooted, text: "Start PodBox once on the iPod, so that it sets itself up.")]
        }
        if self == .parked || self == .inTry { facts.sizes = [rockPod.folderName: 31_400_000] }
        if let live = facts.live, self != .checking {
            let answer: FirmwareUpdateAnswer = self == .failed ? .failed("This Mac is offline.")
                : self == .otherModel ? .upToDate : .newer
            facts.record = FirmwareCheckRecord(checkedAt: Self.day, installKey: live.installKey, answer: answer,
                                               release: Self.podBox)
        }
        facts.wasLookAskedFor = true
        facts.actions = .available(installs: installs, record: facts.record, previous: [], copies: facts.copies,
                                   situation: facts.situation, passed: facts.passed,
                                   isMatchedByUUID: facts.isMatchedByUUID, isIPod: facts.isIPod)
        return facts
    }

    /// Now, so that "today" is said of it.
    private static let day = Date()

    private static func install(_ folder: String, target: String, version: String, source: String?) -> FirmwareInstall {
        FirmwareInstall(
            folderName: folder,
            firmware: DeviceFirmware(flavour: source == nil ? .podBox : .stockRockbox, layout: source == nil ? 5 : nil,
                                     build: RockboxBuildInfo(target: target, version: version)),
            receipt: source.map {
                FirmwareReceipt(installID: UUID(), sourceID: $0, build: version, packageSHA256: "demo", imageSHA256: "demo",
                                builtFrom: nil, builtFromImageSHA256: nil, files: [])
            })
    }

    private static let copy = FirmwareCopy(
        folder: URL(fileURLWithPath: "/Demo/PodBox of 28 Sep 2026", isDirectory: true),
        info: .init(folderName: "PodBox of 28 Sep 2026", volumeUUID: "", deviceName: "Demo iPod", title: "PodBox",
                    sourceID: "podbox", build: "-260928", buildDay: "2026-09-28", installID: nil, imageSHA256: "demo",
                    createdAt: Date(timeIntervalSince1970: 1_794_657_600), isFirst: true,
                    tree: FirmwareTree(files: [.init(path: "rockbox.ipod", size: 303_000_000, modified: Date())], folders: []),
                    parkedAs: nil, isKept: nil))

    private static let podBox = release("podbox", tag: "latest", size: 24_800_000, day: 1_797_000_000, notes: """
        ### Before you update

        Start the iPod once after the update and let it look at your music.

        ### New

        - The clock can show in the status bar of every screen.
        - Playlists open faster when they hold many songs. See [the list](https://example.com) for all changes.
        - Artist photos no longer flicker while you scroll.

        ### Fixed

        - The volume no longer jumps when the wheel is turned slowly.
        - A video with no poster shows its name.
        """)

    private static let releases: FirmwareGuideReleases = {
        var releases = FirmwareGuideReleases()
        releases.add(podBox, at: day)
        releases.add(release("rockpod", tag: "v5.5", size: 11_900_000, day: 1_785_542_400), at: day)
        releases.add(release("rockwheel", tag: "v3.0.1", size: 9_700_000, day: 1_795_000_000), at: day)
        return releases
    }()

    private static func release(_ source: String, tag: String, size: Int, day: TimeInterval, notes: String = "") -> FirmwareRelease {
        FirmwareRelease(sourceID: source, title: tag, tag: tag, notes: notes, assetName: "rockbox.zip",
                        assetURL: URL(fileURLWithPath: "/rockbox.zip"), size: size, sha256: source == "rockpod" ? "demo" : nil,
                        fileDate: Date(timeIntervalSince1970: day))
    }
}
#endif
