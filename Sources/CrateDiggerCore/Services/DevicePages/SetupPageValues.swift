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
    /// nil until the originals of the converted songs were looked at.
    public var waiting: DeviceWaitingSongs?
    /// nil unless Convert Again was just used.
    public var madeAnew: DeviceSongsMadeAnew?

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
    /// Beside the heading of `tries`.
    public static let triesNote = "Each starts small until you say it works."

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
        /// nil where it would do nothing, whatever is saved.
        public let olderIPods: DevicePageSwitch?
        /// Empty for all but a Rockbox iPod.
        public let layouts: [DevicePageChoice<RockboxLayoutPreset>]
        public let layout: RockboxLayoutPreset
        /// The folders of a made-up song.
        public let layoutNote: String
        public let setInConversion: [Line]
        /// nil when no converted song waits, nor was just thrown away.
        public let waiting: Waiting?
        public let leftAloneNote: String
        /// nil with nothing left alone.
        public let askAgain: DevicePageKey?
    }

    public struct Waiting: Equatable, Sendable {
        public let title, note: String
        /// nil where it would change nothing.
        public let again: DevicePageKey?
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
        /// Mac leftovers that are read as music now.
        public let macFiles: String?
        /// What they are, and where Clear Now… looks for them.
        public let macLeftovers: String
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
            // Sync in the bar below is lit while it can be pressed.
            mainKey = upkeep.macFiles != nil && upkeep.clearNow.isOn && !DeviceBar(device).canSync ? .clearMacFiles : nil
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
            bitrates = [.init(value: nil, title: "Automatic")] + rates.map { .init(value: $0, title: "\($0) kbps") }
        } else {
            bitrates = []
        }
        bitrate = settings.bitrateKbps
        olderIPods = Self.whatOlderIPodsGet(settings).map {
            DevicePageSwitch(title: "Only what older iPods can play", isOn: settings.deviceProfile == .ipodLegacySafe,
                             canChange: true, caption: $0)
        }

        let folders = Self.folders(facts)
        layout = settings.folderLayout
        if facts.profile.kind == .rockboxIPod {
            layouts = [.init(value: .podBoxRecommended, title: "With year"), .init(value: .artistAlbum, title: "Without")]
                + (layout == .custom ? [.init(value: .custom, title: "My own")] : [])
        } else {
            layouts = []
        }
        layoutNote = layout == .custom ? "\(folders). \(Self.setWhileSending) Choosing here replaces it." : folders

        var lines: [SetupPageValues.Line] = []
        if layouts.isEmpty {
            lines.append(.init(title: "Folder layout", value: folders,
                               note: converts ? Self.setWhileSending : "Only for a device that converts can it be changed."))
        }
        if converts, format.fixedSampleRateHz == nil {
            lines.append(.init(title: "Sample rate",
                               value: settings.sampleRateHz.map(AudioEncodingSettings.kilohertz) ?? "As in your library",
                               note: Self.setWhileSending))
        }
        setInConversion = lines

        waiting = SetupPageValues.Waiting(facts)
        let count = facts.leftAloneCount
        leftAloneNote = count == 0 ? "None" : "\(count) album\(count == 1 ? "" : "s") you said not to ask about again"
        askAgain = count == 0 ? nil : DevicePageKey(title: "Ask Again", action: .askAgainAboutAlbums, isOn: true)
    }

    private static let setWhileSending = "Set while you send music, on the conversion screen (Open CNVRT)."

    /// What `DeviceProfile.ipodLegacySafe` changes in a song made with these
    /// settings (`conversionPreset`, `ArtworkService.prepareCompatibleArtwork`).
    /// nil for nothing.
    private static func whatOlderIPodsGet(_ settings: ExternalDeviceTransferSettings) -> String? {
        guard let preset = settings.conversionPreset?.asWritten else { return nil }
        let covers = preset.artworkMode != .compatReembed ? nil
            : preset.artworkMaxDimension == nil ? "covers no larger than 600 pixels" : "covers of about 300 KB at most"
        guard preset.outputFormat == .mp3 else { return covers.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." } }
        return "One steady bitrate" + (covers.map { ", and " + $0 } ?? "") + "."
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
    init?(_ facts: SetupPageFacts) {
        let settings = facts.profile.transferSettings, converts = settings.mode == .convertDuringTransfer
        if let answer = facts.madeAnew, answer.count > 0 { self.init(answer, converts: converts) } else {
            let count = facts.device.queue.stagedCount
            guard count > 0 else { return nil }
            // One look behind the queue tells nothing of it.
            self.init(count: count, facts.waiting.flatMap { $0.count == count ? $0 : nil },
                      format: converts ? settings.outputFormat : nil, isOn: facts.device.job == nil)
        }
    }

    /// `format` nil: the device takes songs as they are.
    private init(count: Int, _ songs: DeviceWaitingSongs?, format: OutputFormat?, isOn: Bool) {
        let isOne = count == 1, them = isOne ? "it" : "them", they = isOne ? "It" : "They"
        title = isOne ? "1 converted song is waiting" : "\(count) converted songs are waiting"
        guard let songs else {
            note = isOne ? "It goes with the next Sync." : "They go with the next Sync."
            again = nil
            return
        }
        let key = format == nil ? "Send Originals" : "Convert Again"
        if songs.withoutOriginal == count {
            note = isOne ? "Your own file was not found, so this one goes as it is." : "Your own files were not found, so these go as they are."
            again = DevicePageKey(title: key, action: .convertAgain, isOn: false)
            return
        }
        var lines: [String] = []
        if songs.madeAnew > 0 {
            let which = songs.madeAnew == count ? them : "\(songs.madeAnew) of them"
            lines.append(format.map { "The next Sync makes \(which) anew in \($0.displayName), as the format or the song was changed since." }
                ?? (songs.madeAnew == count ? "The next Sync copies your own file\(isOne ? "" : "s") in \(isOne ? "its" : "their") place."
                    : "The next Sync copies your own files in place of \(which)."))
        }
        if songs.changeable > 0 {
            let areAll = songs.changeable == count
            if format == nil {
                lines.append(areAll ? "\(they) \(isOne ? "was" : "were") converted before." : "\(songs.changeable) were converted before.")
                lines.append("Send Originals copies your own file\(isOne ? "" : "s") in \(isOne ? "its" : "their") place.")
            } else {
                lines.append(!areAll ? "\(songs.changeable) stay as they were made." : isOne ? "It stays as it was made." : "They stay as they were made.")
                lines.append("Convert Again makes \(areAll ? them : "those") anew as set above.")
            }
        }
        if songs.withoutOriginal > 0 { lines.append(Self.kept(songs.withoutOriginal, isMore: false)) }
        note = lines.isEmpty ? "The next Sync copies \(them) as \(isOne ? "it is" : "they are")." : lines.joined(separator: " ")
        again = songs.changeable > 0 ? DevicePageKey(title: key, action: .convertAgain, isOn: isOn) : nil
    }

    /// What the key did, in the row it stood in.
    private init(_ answer: DeviceSongsMadeAnew, converts: Bool) {
        let isOne = answer.count == 1, verb = isOne ? "is" : "are"
        title = converts ? "\(answer.count) song\(isOne ? "" : "s") \(verb) to be converted again"
            : "\(answer.count) original\(isOne ? "" : "s") \(verb) to be sent"
        note = (converts ? "The next Sync makes \(isOne ? "it" : "them") anew as set above."
            : "The next Sync copies your own file\(isOne ? "" : "s").")
            + (answer.kept == 0 ? "" : " " + Self.kept(answer.kept, isMore: true))
        again = nil
    }

    private static func kept(_ count: Int, isMore: Bool) -> String {
        let more = isMore ? " more" : ""
        return count == 1 ? "1\(more) goes as it is, as your own file was not found."
            : "\(count)\(more) go as they are, as your own files were not found."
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
        macLeftovers = device.isConnected && !facts.collectsMacFiles
            ? "macOS leaves them only on disks in the FAT or exFAT format. This one has another."
            : "Small hidden files that macOS leaves. Clear Now… looks on the whole disk and asks first. A copy is kept on this Mac."
        clears = DevicePageSwitch(
            title: "Clear Mac leftovers after each Sync", isOn: isOn,
            canChange: isOn || (device.isMatchedByUUID && facts.collectsMacFiles && facts.isClearingChecked),
            caption: "Only in the folders music was sent to.")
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
            message: "CrateDigger forgets its settings, what you ticked for it and what you tried on it. " + waiting
                + "If you add it again, Sync no longer removes what it copied before. " + untouched,
            key: "Remove")
    }
}
