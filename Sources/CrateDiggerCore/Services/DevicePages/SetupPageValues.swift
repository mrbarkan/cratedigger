import Foundation

/// Everything the Setup page is worked out from.
public struct SetupPageFacts: Equatable, Sendable {
    public var device: DeviceOverviewFacts
    /// As saved.
    public var profile: ExternalDeviceProfile
    /// `DeviceLeftAloneStore`.
    public var leftAloneCount = 0
    /// `DeviceCapabilities.appleDoubleSweep`: macOS leaves files on its disk.
    public var collectsMacFiles = false
    /// `MacFilesCleared.wasDone` on this very disk, or one found nothing.
    public var isClearingChecked = false
    /// `PreferencesStore.checksForFirmware`, for every iPod.
    public var looksDailyForFirmware = true

    public init(device: DeviceOverviewFacts, profile: ExternalDeviceProfile) {
        self.device = device
        self.profile = profile
    }
}

/// Clear Now… was used, by CrateDigger's own records.
public enum MacFilesCleared {
    /// A record or a disk with no ID never counts, as it could be another device.
    public static func wasDone(in records: [DeviceFileRecord], volumeUUID: String?) -> Bool {
        guard let volumeUUID else { return false }
        return records.contains {
            $0.volumeUUID == volumeUUID && $0.kind == .deleted && $0.role == DeviceDeleteReason.appleDouble.rawValue
        }
    }
}

public struct SetupPageValues: Equatable, Sendable {
    /// A setting that is only read here.
    public struct Line: Identifiable, Equatable, Sendable {
        public let title, value, note: String
        public var id: String { title }
    }

    /// For music that is sent from now on.
    public struct Sending: Equatable, Sendable {
        public let modes: [DevicePageChoice<ExternalDeviceTransferMode>]
        public let mode: ExternalDeviceTransferMode
        public let modeNote: String
        /// Empty while songs are copied as they are.
        public let formats: [DevicePageChoice<OutputFormat>]
        public let format: OutputFormat
        /// Empty for a format without one.
        public let bitrates: [DevicePageChoice<Int?>]
        public let bitrate: Int?
        /// nil while songs are copied as they are.
        public let olderIPods: DevicePageSwitch?
        /// Empty for all but a Rockbox iPod.
        public let layouts: [DevicePageChoice<RockboxLayoutPreset>]
        public let layout: RockboxLayoutPreset
        /// The folders of a made-up song.
        public let layoutNote: String
        public let setInConversion: [Line]
        /// nil when no converted song waits.
        public let waiting: Waiting?
        public let leftAloneNote: String
        /// nil with nothing left alone.
        public let askAgain: DevicePageKey?
    }

    public struct Waiting: Equatable, Sendable {
        public let title, note: String
        public let again: DevicePageKey
    }

    /// One of the first tries, and where its card is.
    public struct TryRow: Identifiable, Equatable, Sendable {
        public let title: String
        public let works: Bool
        public let key: String
        /// Leads to the card. Only the card's own key takes a try back.
        public let action: DeviceCard.Action
        public var id: String { title }
        public var state: String { works ? "Works" : "Not yet" }
    }

    public struct Device: Equatable, Sendable {
        public let title: String
        /// How CrateDigger knows it or, while a job runs, what is off meanwhile.
        public let lead: String
        public let name: String
        /// `ExternalDeviceProfile.iconID`.
        public let picture: String?
        /// Why the name matters, while nothing else tells which one it is.
        public let nameNote: String?
        public let kinds: [DevicePageChoice<ExternalDeviceKind>]
        public let kind: ExternalDeviceKind
        public let place: String
        public let choosePlace: DevicePageKey
        public let musicFolder: String
        public let musicFolderNote: String
        /// Kind, place and music folder can change now.
        public let canChange: Bool
    }

    public struct Upkeep: Equatable, Sendable {
        /// Mac files that are read as music now.
        public let macFiles: String?
        public let clears: DevicePageSwitch
        public let clearNow: DevicePageKey
        /// Why the switch is off, where nothing else on the page says it.
        public let whyNot: String?
        /// nil for a device that is no iPod.
        public let looksDaily: DevicePageSwitch?
        public let remove: DevicePageKey
        public let removeNote: String
        public let removeQuestion: DeviceSetupChange.Question
    }

    /// As for `MusicPageValues.message`. Its key is on the page, at Where it is.
    public let message: DevicePageMessage?
    public let sending: Sending
    public let tries: [TryRow]
    public let device: Device
    public let upkeep: Upkeep
    /// The one key that is lit.
    public let mainKey: DevicePageAction?

    public init(_ facts: SetupPageFacts) {
        let device = facts.device
        if !device.isConnected, device.hasPlace, device.firmwareHoldLine == nil {
            message = DevicePageMessage(
                text: "Your \(device.noun) is not connected. What you change here is saved all the same.", key: nil)
        } else {
            // Its key is at Where it is.
            message = device.pageMessage.map { DevicePageMessage(text: $0.text, key: nil) }
        }
        sending = Sending(facts)
        tries = TryRow.rows(device)
        self.device = Device(facts)
        upkeep = Upkeep(facts)
        if device.pageMessage?.key?.isOn == true {
            mainKey = .chooseRoot
        } else {
            mainKey = upkeep.macFiles != nil && upkeep.clearNow.isOn ? .clearMacFiles : nil
        }
    }
}

extension SetupPageValues.Sending {
    public static let lead = "Counts for what you send next."

    init(_ facts: SetupPageFacts) {
        let settings = facts.profile.transferSettings, converts = settings.mode == .convertDuringTransfer
        let format = settings.outputFormat
        modes = [.init(value: .convertDuringTransfer, title: "Convert"), .init(value: .copyOriginals, title: "Copy as they are")]
        mode = settings.mode
        modeNote = converts ? "Made to fit on the way. Your library stays as it is." : "The same files as in your library."

        formats = converts ? OutputFormat.allCases.map { .init(value: $0, title: $0.displayName) } : []
        self.format = format
        if converts, format.usesBitrate {
            // What is saved is shown, also when it is none of the usual ones.
            let rates = Set(OutputFormat.bitrateOptions + [settings.bitrateKbps].compactMap { $0 }).sorted()
            bitrates = (settings.bitrateKbps == nil ? [.init(value: nil, title: "Automatic")] : [])
                + rates.map { .init(value: $0, title: "\($0) kbps") }
        } else {
            bitrates = []
        }
        bitrate = settings.bitrateKbps
        olderIPods = converts ? DevicePageSwitch(
            title: "Only what older iPods can play", isOn: settings.deviceProfile == .ipodLegacySafe, canChange: true,
            caption: "One steady bitrate in MP3s, and covers no larger than 600 pixels.") : nil

        let folders = Self.folders(facts)
        layout = settings.folderLayout
        if facts.profile.kind == .rockboxIPod {
            layouts = [.init(value: .podBoxRecommended, title: "With year"), .init(value: .artistAlbum, title: "Without")]
                + (layout == .custom ? [.init(value: .custom, title: "My own")] : [])
        } else {
            layouts = []
        }
        layoutNote = layout == .custom ? "\(folders). Set in CNVRT. Choosing here replaces it." : folders

        var lines: [SetupPageValues.Line] = []
        if layouts.isEmpty {
            lines.append(.init(title: "Folder layout", value: folders,
                               note: converts ? "Set in CNVRT." : "Set in CNVRT, for a device that converts."))
        }
        if converts, format.fixedSampleRateHz == nil {
            lines.append(.init(title: "Sample rate",
                               value: settings.sampleRateHz.map(AudioEncodingSettings.kilohertz) ?? "As in your library",
                               note: "Set in CNVRT."))
        }
        setInConversion = lines

        waiting = SetupPageValues.Waiting(count: facts.device.queue.stagedCount, converts: converts, isOn: facts.device.job == nil)
        let count = facts.leftAloneCount
        leftAloneNote = count == 0 ? "None" : "\(count) album\(count == 1 ? "" : "s") you said not to ask about again"
        askAgain = count == 0 ? nil : DevicePageKey(title: "Ask Again", action: .askAgainAboutAlbums, isOn: true)
    }

    /// The folders one made-up song is put in, without the music folder.
    private static func folders(_ facts: SetupPageFacts) -> String {
        let settings = facts.profile.transferSettings
        switch settings.folderStructureMode {
        case .sourceRelative: return "As in your library"
        case .flat: return "No folders"
        case .metadataTemplate:
            let path = ArtworkExampleRow.songPath(.init(device: facts.device, settings: settings, musicFolder: "")).dropLast()
            return path.isEmpty ? "No folders" : path.joined(separator: ", then ")
        }
    }
}

extension SetupPageValues.Waiting {
    init?(count: Int, converts: Bool, isOn: Bool) {
        guard count > 0 else { return nil }
        let isOne = count == 1, key = converts ? "Convert Again" : "Send Originals"
        title = isOne ? "1 converted song is waiting" : "\(count) converted songs are waiting"
        note = (isOne ? "It keeps the format it was made in. " : "They keep the format they were made in. ")
            + (converts ? "\(key) makes \(isOne ? "it" : "them") anew with the next Sync."
                : "\(key) copies your own file\(isOne ? "" : "s") with the next Sync.")
        again = DevicePageKey(title: key, action: .convertAgain, isOn: isOn)
    }
}

extension SetupPageValues.TryRow {
    static func rows(_ device: DeviceOverviewFacts) -> [Self] {
        /// Known by its name it may be another one than it was passed on.
        func works(_ check: String) -> Bool {
            device.preferences.passedChecks.contains(check) && (!device.isConnected || device.isMatchedByUUID)
        }
        func row(_ title: String, _ check: String, _ action: DeviceCard.Action, passed: DeviceCard.Action? = nil) -> Self {
            let works = works(check)
            return Self(title: title, works: works, key: works ? "Try Again" : "Show Me How", action: works ? passed ?? action : action)
        }
        func first(_ title: String, _ first: DeviceFirstTry) -> Self { row(title, first.check, .showTry(first)) }
        return (device.hasPodBoxBoards ? [first("Artist pictures", .picture), first("Playlists from CrateDigger", .playlists)] : [])
            + [first("Removing music with Sync", .removal)]
            + (device.isIPod
                ? [row("Changing the firmware", FirmwareActions.m16aCheck, .showFirmwareTry, passed: .openPage(.firmware))] : [])
    }
}

extension SetupPageValues.Device {
    init(_ facts: SetupPageFacts) {
        let device = facts.device, profile = facts.profile, isHeld = device.firmwareHoldLine != nil
        title = "This \(device.noun)"
        if isHeld {
            lead = "Kind, place, music folder, Clear Now… and Remove are off until its firmware is done."
        } else if device.job == nil {
            lead = "How CrateDigger knows it."
        } else if device.isSyncing {
            lead = "Kind, place, music folder and Remove are off while this \(device.noun) syncs. Other changes count from the next Sync."
        } else {
            lead = "Clear Now… and Remove are off until the job in the bar below is done."
        }
        name = profile.name
        picture = profile.iconID
        nameNote = device.pageMessage?.key == nil ? nil : "CrateDigger finds it by this name until you choose where it is."
        kinds = ExternalDeviceKind.allCases.map { .init(value: $0, title: $0.title) }
        kind = profile.kind
        canChange = !isHeld && !device.isSyncing
        place = profile.rootDisplayPath ?? "Not chosen yet"
        choosePlace = DevicePageKey(title: "Choose…", action: .chooseRoot, isOn: canChange)
        musicFolder = profile.musicDirectorySubpath
        musicFolderNote = "Empty is the top of its disk. Music already there is not moved."
    }
}

extension SetupPageValues.Upkeep {
    init(_ facts: SetupPageFacts) {
        let device = facts.device, noun = device.noun, isOn = device.preferences.appleDoubleCleanup
        let isFree = device.firmwareHoldLine == nil && device.job == nil
        macFiles = device.isConnected ? device.notes(on: .setup).first { $0.kind == .macFiles }?.text : nil
        let hasOtherDisk = device.isConnected && !facts.collectsMacFiles
        clears = DevicePageSwitch(
            title: "Clear Mac leftovers after each Sync", isOn: isOn,
            canChange: isOn || (device.isMatchedByUUID && facts.collectsMacFiles && facts.isClearingChecked),
            caption: hasOtherDisk ? "macOS leaves them only on disks in the FAT or exFAT format. This one has another."
                : "Small hidden files, in the folders music was sent to. A copy is kept on this Mac.")
        clearNow = DevicePageKey(title: "Clear Now…", action: .clearMacFiles,
                                 isOn: device.isConnected && facts.collectsMacFiles && isFree)
        whyNot = clears.canChange || !clearNow.isOn || !device.isMatchedByUUID ? nil
            : "Press Clear Now… first and look at what it finds. Then this can be switched on."
        looksDaily = device.isIPod ? DevicePageSwitch(
            title: "Look for new firmware once a day", isOn: facts.looksDailyForFirmware, canChange: true, caption: "For every iPod.") : nil

        remove = DevicePageKey(title: "Remove This \(noun == "iPod" ? noun : noun.capitalized)…", action: .remove, isOn: isFree)
        let untouched = "Nothing on the \(noun) is touched."
        removeNote = "Forgets its settings, ticks, tries and what waits to be sent. " + untouched
        let count = device.queue.totalCount
        let waiting = count == 0 ? "" : count == 1 ? "The song that waits for it is not sent. "
            : "The \(count) songs that wait for it are not sent. "
        removeQuestion = .init(
            title: "Remove \(facts.profile.name)?",
            message: "CrateDigger forgets its settings, what you ticked for it and what you tried on it. " + waiting + untouched,
            key: "Remove")
    }
}
