import Foundation

/// One thing waiting on a device, with the key that sees to it.
public struct DeviceCard: Identifiable, Equatable, Sendable {
    /// Worst first.
    public enum Level: Int, Comparable, Sendable {
        case cutOffFirmware = 1, knownByName, syncCannotRemove, featureStopped, firmwareUpdate, playsWaiting,
             firstTry, stepOnIPod

        public static func < (one: Level, other: Level) -> Bool { one.rawValue < other.rawValue }
    }

    public enum Action: Equatable, Sendable {
        case openPage(DevicePage)
        /// The row of that name on the iPod Settings page (`PlayerSettingsValues.Row.id`).
        case openSetting(String)
        case firmware(FirmwareAction)
        case showFirmwareTry, importPlays, cleanUpMacFiles, chooseRoot
        /// The Setup page at Where it is.
        case openPlace
        /// The card of that try, on its page.
        case showTry(DeviceFirstTry)
    }

    public let id: String
    public let level: Level
    public let title: String
    public let text: String
    /// Where on the device to do it.
    public let menuPath: String?
    /// nil, with `action`, when there is nothing to press.
    public let key: String?
    public let action: Action?
    /// The key is off while the device is away or held.
    public let needsDevice: Bool

    init(id: String, level: Level, title: String, text: String, menuPath: String? = nil,
         key: String? = nil, action: Action? = nil, needsDevice: Bool = false) {
        self.id = id
        self.level = level
        self.title = title
        self.text = text
        self.menuPath = menuPath
        self.key = key
        self.action = action
        self.needsDevice = needsDevice
    }

    /// The page it is about, whether its key leads there or not.
    var page: DevicePage {
        switch level {
        case .cutOffFirmware, .firmwareUpdate: return .firmware
        case .knownByName: return .setup
        case .syncCannotRemove, .playsWaiting: return .music
        case .stepOnIPod: return .artwork
        case .featureStopped, .firstTry:
            // Mac leftovers are cleared from the card itself; Setup has the same key.
            switch action {
            case .openPage(let page): return page
            case .openSetting: return .settings
            default: return .setup
            }
        }
    }
}

/// Everything the Overview and the bar under each page are worked out from.
public struct DeviceOverviewFacts: Equatable, Sendable {
    public var kind: ExternalDeviceKind
    /// One saved as another kind is an iPod all the same when the build on it
    /// is for one, or was when it was last seen.
    public var hasBuildForIPod = false
    public var deviceName: String
    public var isConnected: Bool
    public var isMatchedByUUID: Bool
    /// CrateDigger knows which disk it is, by its ID or where it was mounted.
    /// Until then only its name can bring it here.
    public var hasPlace = true
    public var lastSeen = DeviceLastSeen()
    /// What the look at its firmware found. nil until then, and while it is away.
    public var found: DeviceLastSeen.Connection?
    /// On it now; nil until its music was read.
    public var songs: Int?
    /// nil only until the firmware was looked at. A device without one, or
    /// that could not be listed, has `FirmwareActions` that say so.
    public var firmwareActions: FirmwareActions?
    /// The check of the firmware that is in use now.
    public var firmwareRecord: FirmwareCheckRecord?
    public var notes: [PodBoxNote] = []
    /// What the next Sync would do.
    public var work = DeviceSyncWork()
    /// What was sent by hand and waits for it.
    public var queue = DeviceSyncQueueSummary.empty
    /// How its queue is converted: "MP3 192 kbps".
    public var convertsTo = ""
    /// Tracks for it that wait in CNVRT.
    public var waitingSend: Int?
    /// What runs now, on this device or another.
    public var job: DeviceJob?
    /// How full it is now.
    public var room: DeviceRoom?
    /// Its space by kind, measured since it was connected.
    public var measuredSpace: DeviceSpaceUse?
    public var preferences = PodBoxPreferences()
    public var writesCoverJPG = false
    /// `DeviceCapabilities.playlistCatalog`.
    public var takesPlaylists = false
    /// `DeviceCapabilities.centralPeopleArtwork`.
    public var takesArtistPictures = false
    /// The menu path of a step left on the device.
    public var nextStep: String?
    /// Set while firmware work holds the iPod.
    public var firmwareHoldLine: String?

    public init(kind: ExternalDeviceKind, deviceName: String, isConnected: Bool, isMatchedByUUID: Bool) {
        self.kind = kind
        self.deviceName = deviceName
        self.isConnected = isConnected
        self.isMatchedByUUID = isMatchedByUUID
    }

    public var isIPod: Bool { kind == .rockboxIPod || hasBuildForIPod }

    var noun: String { isIPod ? "iPod" : "device" }

    /// It is, or was when it was last seen.
    var runsRockbox: Bool {
        let connection = isConnected ? found ?? lastSeen.connected?.value : lastSeen.connected?.value
        return kind == .rockboxIPod || connection?.hasRockboxFolder == true
    }
}

/// The line on top of the Overview and the cards under it.
public struct DeviceOverview: Equatable, Sendable {
    public let line: String
    public let cards: [DeviceCard]

    /// The pages with something waiting: their keys carry a lamp.
    public var waitingPages: Set<DevicePage> {
        cards.isEmpty ? [] : Set(cards.map(\.page)).union([.overview])
    }

    public init(_ facts: DeviceOverviewFacts) {
        // In the order of the levels.
        let cards = [Self.cutOffFirmware(facts), Self.firmwareFolderAway(facts), Self.knownByName(facts), Self.syncCannotRemove(facts)]
            .compactMap { $0 }
            + Self.stoppedFeatures(facts)
            + [Self.firmwareUpdate(facts), Self.playsWaiting(facts)].compactMap { $0 }
            + Self.firstTries(facts)
            + [Self.stepOnIPod(facts)].compactMap { $0 }
        self.cards = cards
        line = Self.line(facts, cards)
    }

    static func line(_ facts: DeviceOverviewFacts, _ cards: [DeviceCard]) -> String {
        if let held = facts.firmwareHoldLine { return held }
        let noun = facts.noun
        guard facts.isConnected else {
            guard facts.hasPlace else { return "CrateDigger does not know which disk your \(noun) is yet." }
            let start = "Your \(noun) is not connected. "
            guard let seen = facts.lastSeen.connected?.at else { return start + "Connect it to see this." }
            return start + "Last seen \(FirmwareText.day(seen, "d MMM", timeZone: .current))."
        }
        let urgent = cards.filter { $0.level <= .featureStopped }.count
        if urgent > 0 {
            let others = cards.count - urgent
            return (urgent == 1 ? "1 thing on your \(noun) needs you." : "\(urgent) things on your \(noun) need you.")
                + (others == 0 ? "" : others == 1 ? " 1 other thing can wait." : " \(others) other things can wait.")
        }
        // The bar under the page says what is queued or runs.
        let isIdle = facts.queue.isEmpty && (facts.waitingSend ?? 0) == 0 && facts.job == nil
        let waiting = cards.isEmpty ? (isIdle ? " Nothing is waiting." : "")
            : cards.count == 1 ? " 1 thing is waiting." : " \(cards.count) things are waiting."
        // Only a firmware that was seen can be called fine.
        guard let actions = facts.firmwareActions, actions.wasLookedAt else {
            return notSeen(facts, "your \(noun)") + (cards.isEmpty ? "" : waiting)
        }
        if facts.isIPod, let empty = actions.emptyLine { return empty + waiting }
        return "Your \(noun) is fine." + waiting
    }

    /// Why nothing is known of the firmware on a connected device now.
    private static func notSeen(_ facts: DeviceOverviewFacts, _ object: String) -> String {
        facts.firmwareActions?.caption ?? "CrateDigger is still looking at \(object)."
    }

    private static func cutOffFirmware(_ facts: DeviceOverviewFacts) -> DeviceCard? {
        let title = "The firmware is not finished"
        guard facts.isConnected, let actions = facts.firmwareActions, actions.wasLookedAt else {
            guard facts.lastSeen.connected?.value.hasUnfinishedFirmware == true else { return nil }
            return DeviceCard(id: "cutOffFirmware", level: .cutOffFirmware, title: title,
                              text: "The firmware on this \(facts.noun) was not finished when it was last seen. "
                                  + (facts.isConnected ? notSeen(facts, "it") : "Connect it to see what is left to do."),
                              needsDevice: true)
        }
        guard let finish = actions.finish else { return nil }
        let text = "A firmware change on this \(facts.noun) stopped before it was finished."
        // It is off only for an iPod known by its name.
        guard finish.isOn else {
            return DeviceCard(id: "cutOffFirmware", level: .cutOffFirmware, title: title,
                              text: text + " Choose where it is first, then CrateDigger shows what is left to do.",
                              key: "Choose…", action: .chooseRoot, needsDevice: true)
        }
        return DeviceCard(id: "cutOffFirmware", level: .cutOffFirmware, title: title, text: text,
                          key: finish.title, action: .firmware(finish.action), needsDevice: true)
    }

    /// Without that folder it cannot start its firmware.
    private static func firmwareFolderAway(_ facts: DeviceOverviewFacts) -> DeviceCard? {
        guard facts.isConnected, let actions = facts.firmwareActions, actions.isInFirstTry else { return nil }
        guard facts.isIPod else {
            return DeviceCard(id: "firmwareFolderAway", level: .cutOffFirmware, title: "Its firmware folder has another name",
                              text: actions.caption ?? "", key: "Open \(DevicePage.firmware.title)", action: .openPage(.firmware))
        }
        return DeviceCard(id: "firmwareFolderAway", level: .cutOffFirmware, title: "Its firmware folder is away",
                          text: "You are checking whether this iPod connects without it. It cannot start its firmware "
                              + "until you put the folder back.",
                          key: "Show the Steps", action: .showFirmwareTry, needsDevice: true)
    }

    private static func knownByName(_ facts: DeviceOverviewFacts) -> DeviceCard? {
        guard facts.isConnected else {
            guard !facts.hasPlace else { return nil }
            return DeviceCard(id: "knownByName", level: .knownByName, title: "Choose where it is",
                              text: "Connect the \(facts.noun) to this Mac, then choose its disk.",
                              key: "Open \(DevicePage.setup.title)", action: .openPlace)
        }
        guard !facts.isMatchedByUUID else { return nil }
        return DeviceCard(id: "knownByName", level: .knownByName, title: "Known only by its name",
                          text: "CrateDigger knows this \(facts.noun) only by its name, so it changes little on it. "
                              + "Choose where it is again.",
                          key: "Open \(DevicePage.setup.title)", action: .openPlace)
    }

    private static func syncCannotRemove(_ facts: DeviceOverviewFacts) -> DeviceCard? {
        guard facts.isConnected else { return nil }
        var stops = facts.work.stops
        // Also when no sync was compared, which is so with nothing ticked.
        if facts.preferences.keptListsAreIncomplete, !stops.contains(.ticksIncomplete) { stops.append(.ticksIncomplete) }
        // That has a card of its own.
        if !facts.isMatchedByUUID { stops.removeAll { $0 == .notMatchedByVolumeID } }
        guard let first = stops.first else { return nil }
        let others = stops.count - 1
        let more = others == 0 ? "" : others == 1 ? " There is 1 more reason." : " There are \(others) more reasons."
        return DeviceCard(id: "syncCannotRemove", level: .syncCannotRemove, title: "Sync cannot remove anything",
                          text: DeviceKeepText.message(first, deviceName: facts.deviceName) + more,
                          key: "Open \(DevicePage.music.title)", action: .openPage(.music))
    }

    private static func stoppedFeatures(_ facts: DeviceOverviewFacts) -> [DeviceCard] {
        let notes = facts.isConnected ? facts.notes : facts.lastSeen.connected?.value.notes ?? []
        return notes.filter {
            DeviceNotePlaces.isCard($0.kind, preferences: facts.preferences, writesCoverJPG: facts.writesCoverJPG)
        }.map { note in
            let isClearedHere = note.kind == .macFiles
            let page = DeviceNotePlaces.pages(note.kind)[0]
            let open = DeviceNotePlaces.setting(note.kind).map(DeviceCard.Action.openSetting) ?? .openPage(page)
            return DeviceCard(id: "note.\(note.kind.rawValue)", level: .featureStopped,
                              title: title(note.kind, noun: facts.noun), text: note.text, menuPath: note.menuPath,
                              key: isClearedHere ? "Clear Now…" : "Open \(page.title)",
                              action: isClearedHere ? .cleanUpMacFiles : open,
                              needsDevice: isClearedHere)
        }
    }

    private static func title(_ kind: PodBoxNote.Kind, noun: String) -> String {
        switch kind {
        case .macFiles: return "Mac leftovers are read as music"
        case .musicNotScanned: return "The \(noun) does not scan your music"
        case .playLogOff: return "The play log is off"
        case .artistArtOff: return "Artist pictures are off on the \(noun)"
        case .embeddedArtOnly: return "Only covers inside songs are used"
        case .newerLayout: return "A newer library than CrateDigger knows"
        case .notBooted: return "PodBox has not started yet"
        // These are never cards.
        case .unnameableArtists, .symbolNamesNeedUpdate, .pathTooLong, .compilationWithoutAlbumArtist: return ""
        }
    }

    private static func firmwareUpdate(_ facts: DeviceOverviewFacts) -> DeviceCard? {
        guard facts.isConnected, let actions = facts.firmwareActions, let main = actions.main,
              let record = facts.firmwareRecord else { return nil }
        let title: String, what: String
        if record.answer == .incomplete {
            let sourceName = record.release.flatMap { FirmwareCatalogue.source(id: $0.sourceID)?.name } ?? "The firmware"
            title = "Some sound files do not match"
            what = FirmwareText.answerLine(record.answer, sourceName: sourceName, release: record.release)
        } else {
            title = (record.release.map(FirmwareText.name(of:)) ?? "Newer firmware") + " is out"
            what = "It is newer than the one on this \(facts.noun)."
        }
        func card(_ text: String, _ key: String?, _ action: DeviceCard.Action?) -> DeviceCard {
            DeviceCard(id: "firmwareUpdate", level: .firmwareUpdate, title: title, text: text, key: key, action: action,
                       needsDevice: true)
        }
        guard facts.isMatchedByUUID else {
            return card(what + " Choose where the \(facts.noun) is first.", "Choose…", .chooseRoot)
        }
        // Off for the try alone.
        guard main.isOn else {
            // Its steps are for an iPod's keys.
            guard facts.isIPod else { return card(what + " " + FirmwareText.neverChanged, nil, nil) }
            return card(what + (actions.caption.map { " " + $0 } ?? ""), "Show Me How", .showFirmwareTry)
        }
        if case .switchTo = main.action {
            return card("It is newer than the one on this \(facts.noun), and it is on it already.", main.title,
                        .firmware(main.action))
        }
        let present = record.answer == .incomplete ? nil : facts.found?.firmwareBuildDay.flatMap(FirmwareText.day(ofISO:))
        return card((present.map { "You have the one of \(FirmwareText.day($0, "d MMM yyyy"))." } ?? what)
                        + " Your settings and plays come along.", main.title, .firmware(main.action))
    }

    private static func playsWaiting(_ facts: DeviceOverviewFacts) -> DeviceCard? {
        let count = facts.work.newPlays
        guard facts.isConnected, count > 0 else { return nil }
        return DeviceCard(id: "playsWaiting", level: .playsWaiting,
                          title: "\(DevicePlayText.amount(count, "new play")) on the \(facts.noun)",
                          text: "Import \(count == 1 ? "it" : "them") to count what you heard in your library.",
                          key: "Import…", action: .importPlays, needsDevice: true)
    }

    /// Only for what is switched on. The firmware's try is offered by the
    /// update card.
    private static func firstTries(_ facts: DeviceOverviewFacts) -> [DeviceCard] {
        let preferences = facts.preferences
        func card(_ check: String, isOn: Bool, _ title: String, _ text: String, _ page: DevicePage) -> DeviceCard? {
            guard isOn, !preferences.passedChecks.contains(check) else { return nil }
            return DeviceCard(id: "firstTry.\(check)", level: .firstTry, title: title, text: text,
                              key: "Show Me How", action: .openPage(page))
        }
        return [
            card(ArtistPictureSession.m5Check, isOn: facts.takesArtistPictures && preferences.artistPictures != .off,
                 "Try artist pictures first",
                 "Only one artist picture is sent until you have seen it show up.", .artwork),
            card(DevicePlaylistPlanner.m7Check, isOn: facts.takesPlaylists && !preferences.keptPlaylists.isEmpty,
                 "Try playlists first",
                 "No playlists are written after a transfer or Sync until you have tried one.", .music),
            card(DeviceKeepPlanner.m15Check, isOn: !preferences.keepRules.isEmpty, "Try removing music first",
                 "A Sync removes one album at most until you have tried it.", .music),
        ].compactMap { $0 }
    }

    private static func stepOnIPod(_ facts: DeviceOverviewFacts) -> DeviceCard? {
        guard let path = facts.nextStep else { return nil }
        return DeviceCard(id: "stepOnIPod", level: .stepOnIPod, title: "Let the \(facts.noun) redraw its covers",
                          text: "CrateDigger sent it new pictures. This goes away by itself once it is done. "
                              + "On the \(facts.noun), choose:",
                          menuPath: path)
    }
}

/// Which of PodBox's notes are cards on the Overview, and which pages show each.
public enum DeviceNotePlaces {
    /// Those that stop something from working. The others stay on their page,
    /// as nobody can fix them in a minute.
    public static func isCard(_ kind: PodBoxNote.Kind, preferences: PodBoxPreferences, writesCoverJPG: Bool) -> Bool {
        switch kind {
        case .macFiles, .musicNotScanned, .playLogOff, .newerLayout, .notBooted: return true
        case .artistArtOff: return preferences.artistPictures != .off
        case .embeddedArtOnly: return writesCoverJPG
        case .unnameableArtists, .symbolNamesNeedUpdate, .pathTooLong, .compilationWithoutAlbumArtist: return false
        }
    }

    /// The row of the iPod Settings page that it is about.
    static func setting(_ kind: PodBoxNote.Kind) -> String? {
        switch kind {
        case .musicNotScanned: return "database scan paths"
        case .playLogOff: return "play log"
        default: return nil
        }
    }

    /// The first is where the card's key leads.
    public static func pages(_ kind: PodBoxNote.Kind) -> [DevicePage] {
        switch kind {
        case .macFiles: return [.setup]
        case .musicNotScanned, .playLogOff: return [.settings, .music]
        case .newerLayout, .notBooted: return [.firmware]
        case .artistArtOff, .embeddedArtOnly, .unnameableArtists, .symbolNamesNeedUpdate: return [.artwork]
        case .pathTooLong, .compilationWithoutAlbumArtist: return [.music]
        }
    }
}
