import Foundation

/// Everything the Artwork page is worked out from.
public struct ArtworkPageFacts: Equatable, Sendable {
    public var device: DeviceOverviewFacts
    public var settings: ExternalDeviceTransferSettings
    /// `ExternalDeviceProfile.musicDirectorySubpath`.
    public var musicFolder: String
    /// As for `MusicPageFacts.tried`.
    public var tried: Set<DeviceFirstTry> = []
    public var unproven: Set<DeviceFirstTry> = []
    /// Whose picture goes first, or went (`ArtistPictureSession.firstArtist`).
    /// nil until that was asked for.
    public var firstArtist: String?

    public init(device: DeviceOverviewFacts, settings: ExternalDeviceTransferSettings, musicFolder: String) {
        self.device = device
        self.settings = settings
        self.musicFolder = musicFolder
    }
}

public struct ArtworkPageValues: Equatable, Sendable {
    /// Album covers in what is sent from now on.
    public struct Covers: Equatable, Sendable {
        /// For `ExternalDeviceTransferSettings.artworkMode`.
        public let choices: [DevicePageChoice<ArtworkMode>]
        public let chosen: ArtworkMode
        /// What that does.
        public let note: String
        /// Why there is nothing to choose: songs are copied as they are, or
        /// have no room for a cover.
        public let offLine: DevicePageMessage?
        /// For `artworkMaxDimension`; nil is no limit, and only among them while
        /// it is what is saved. Empty unless covers are made smaller.
        public let sizes: [DevicePageChoice<Int?>]
        public let chosenSize: Int?
        /// Large covers inside songs come out grey, and no cover.jpg is shown instead.
        public let warning: String?
        /// `writesFolderCoverArt`.
        public let coverFile: DevicePageSwitch

        /// Why they are made smaller, and what it counts for.
        public let lead: String
    }

    public struct Pictures: Equatable, Sendable {
        /// For `PodBoxPreferences.artistPictures`.
        public let choices: [DevicePageChoice<ArtistPictureDestination>]
        public let chosen: ArtistPictureDestination
        public let note: String
        /// `PodBoxPreferences.findsArtistPicturesAutomatically`.
        public let finds: DevicePageSwitch
        public let open: DevicePageKey
        public let remove: DevicePageKey
        /// Why `remove` is off.
        public let whyNot: String?

        public static let lead = "Each artist's default photo in CrateDigger, as a small square. "
            + "Artists that already have a picture on the iPod keep it."
        public static let openText = "See the picture of each artist, choose another, or keep one off the iPod."
        public static let yoursStay = "Your own pictures stay on the iPod."
        /// `remove` asks this first.
        public let removeQuestion: DevicePageQuestion
    }

    /// As for `MusicPageValues.message`.
    public let message: DevicePageMessage?
    public let covers: Covers
    /// What lands on the device, for one made-up song.
    public let example: [ArtworkExampleRow]
    /// nil for a device without PodBox.
    public let pictures: Pictures?
    public let firstTry: DeviceTryCard?
    /// Said over `stepOnIPod`.
    public static let stepText = "CrateDigger changed covers or pictures. Let the iPod draw its pictures again: on the iPod, choose:"
    /// Where on the iPod its covers are drawn again, while that is left to do.
    public let stepOnIPod: String?
    public let notes: [PodBoxNote]
    /// As for `MusicPageValues.mainKey`.
    public let mainKey: DevicePageAction?

    public init(_ facts: ArtworkPageFacts) {
        let device = facts.device
        message = device.pageMessage(away: "Not connected. What you change here is used at the next Sync.",
                                     syncing: "A Sync is running. The keys that are off wait until it is done.")
        covers = Covers(facts)
        example = ArtworkExampleRow.rows(facts)
        pictures = device.hasPodBoxBoards ? Pictures(device) : nil
        firstTry = device.hasPodBoxBoards
            ? DeviceTryCard(.picture, device, tried: facts.tried, unproven: facts.unproven, artist: facts.firstArtist) : nil
        let start = firstTry.flatMap { $0.isPassed ? nil : $0.first }
        let mainKey = [message?.key, firstTry?.passed, start].compactMap { $0 }.first(where: \.isOn)?.action
        // While the try is what comes next, its steps say it.
        stepOnIPod = mainKey == .startTry(.picture) || mainKey == .passTry(.picture) ? nil : device.nextStep
        notes = device.notes(on: .artwork)
        self.mainKey = mainKey
    }
}

extension ArtworkPageFacts {
    /// What happens to the cover inside a song that is sent, whatever is chosen.
    var modeInEffect: ArtworkMode { settings.conversionPreset?.asWritten.artworkMode ?? .preserve }
}

extension ArtworkPageValues.Covers {
    init(_ facts: ArtworkPageFacts) {
        let settings = facts.settings, noun = facts.device.noun, mode = facts.modeInEffect
        let preset = settings.conversionPreset
        // PodBox can be set to show only the covers inside songs.
        let takesFile = !facts.device.notes(on: .artwork).contains { $0.kind == .embeddedArtOnly }
        let isFileShown = settings.writesFolderCoverArt && takesFile
        let isPodBox = facts.device.hasPodBoxBoards, isFirst = facts.device.runsRockbox && takesFile
        choices = [.init(value: .preserve, title: "Keep"), .init(value: .compatReembed, title: "Make smaller"),
                   .init(value: .none, title: "Leave out")]
        chosen = mode
        let setup = DevicePageKey(title: "Open \(DevicePage.setup.title)", action: .openSetup, isOn: true)
        if preset == nil {
            offLine = DevicePageMessage(text: "Songs are copied as they are, with the covers they have. "
                + "To change that, let CrateDigger convert them: that is in Setup.", key: setup)
        } else if !settings.outputFormat.carriesPicture {
            offLine = DevicePageMessage(text: "Songs are converted to \(settings.outputFormat.fileExtension.uppercased()), "
                + "which has no room for a cover. Another format is in Setup.", key: setup)
        } else {
            offLine = nil
        }

        lead = (isPodBox ? "Large covers take the \(noun) longer to get ready." : "Smaller covers leave more room for music.")
            + " What you choose counts for music you send from now on; your library stays as it is."
        switch mode {
        case .preserve: note = "Songs keep the cover they have."
        case .compatReembed: note = "Only in the copies on the \(noun)."
        case .none:
            note = isFileShown ? "Songs come without a cover inside." : "New music then shows no covers."
        }

        if mode == .compatReembed {
            // A saved size of another build is never shown as one of these.
            let sizes = Set([300, 500, 600, 800, 1000, 1400] + [settings.artworkMaxDimension].compactMap { $0 }).sorted()
            self.sizes = (settings.artworkMaxDimension == nil ? [.init(value: nil, title: "No limit")] : [])
                + sizes.map { .init(value: $0, title: "\($0) pixels") }
        } else {
            sizes = []
        }
        chosenSize = settings.artworkMaxDimension

        // PodBox draws large ones too, only slower.
        warning = mode == .preserve && facts.device.runsRockbox && !isPodBox && !isFileShown
            ? "Large covers inside songs can come out grey on the \(noun). A cover.jpg in each folder avoids that." : nil
        let size = "\(FolderCoverArtWriter.defaultMaxDimension) pixels large"
        coverFile = DevicePageSwitch(
            title: "A cover.jpg in each album folder", isOn: settings.writesFolderCoverArt, canChange: true,
            caption: settings.writesFolderCoverArt
                ? "Beside the songs, \(size)." + (isFirst ? " The \(noun) shows this one first." : "")
                : "It would stand beside the songs, \(size)" + (isFirst ? ", and the \(noun) would show it first." : "."))
    }
}

extension ArtworkPageValues.Pictures {
    init(_ device: DeviceOverviewFacts) {
        let preferences = device.preferences
        choices = [.init(value: .off, title: "Off"), .init(value: .artworkFolder, title: "One folder"),
                   .init(value: .artistFolders, title: "By artist")]
        chosen = preferences.artistPictures
        switch chosen {
        case .off: note = "No pictures are sent."
        case .artworkFolder: note = "In the iPod's own Artwork folder. Your music folders are not touched."
        case .artistFolders:
            note = "In each artist's own folder, beside their albums. Where that does not work, in the iPod's Artwork folder."
        }
        finds = DevicePageSwitch(
            title: "Look for missing ones online", isOn: preferences.findsArtistPicturesAutomatically, canChange: true,
            caption: "After each transfer and Sync, on Deezer, for artists without a photo in CrateDigger. "
                + "It sends only the artist's name.")
        // It shows what the library has too, so not only while the iPod is here.
        open = DevicePageKey(title: "Open Pictures…", action: .openPictures, isOn: device.firmwareHoldLine == nil)
        let cannotRemove = device.whyNotNow ?? device.whyBusy
        whyNot = device.besideKey(cannotRemove)
        removeQuestion = DevicePageQuestion(
            title: "Remove artist pictures CrateDigger added?",
            message: "Only pictures CrateDigger wrote and nobody has changed since are removed. "
                + "A copy of each is kept on this Mac. Your own pictures stay."
                + (device.syncWritesPictures ? " The next Sync sends them again unless Where they go is Off." : ""),
            key: "Remove")
        remove = DevicePageKey(title: "Remove Those CrateDigger Added…", action: .removeAddedPictures, isOn: cannotRemove == nil)
    }
}
