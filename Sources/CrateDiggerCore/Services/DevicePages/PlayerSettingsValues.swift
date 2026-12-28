import Foundation

/// The settings a device was read with, and by which firmware.
public struct PlayerSettings: Codable, Equatable, Sendable {
    /// By name, only those that came from a file and that the page shows.
    public let values: [String: String]
    public let flavour: RockboxFlavour
    /// `RockboxBuildInfo.target` and `.buildDay`.
    public let target, buildDay: String?

    public init(values: [String: String], flavour: RockboxFlavour, target: String?, buildDay: String?) {
        self.values = values
        self.flavour = flavour
        self.target = target
        self.buildDay = buildDay
    }

    /// nil when its settings could not be read, or it has not started yet.
    public init?(_ firmware: DeviceFirmware) {
        guard !firmware.config.isUnreadable, !firmware.hasPodBoxNotStarted else { return nil }
        self.init(values: firmware.config.fromFiles.filter { PlayerSettingsTable.names.contains($0.key) }, flavour: firmware.flavour, target: firmware.build?.target,
                  buildDay: firmware.build?.buildDay)
    }

    func isOf(_ firmware: DeviceFirmware) -> Bool {
        (flavour, target, buildDay) == (firmware.flavour, firmware.build?.target, firmware.build?.buildDay)
    }
}

extension DeviceFirmware {
    /// Its settings file is then one that came with it.
    var hasPodBoxNotStarted: Bool { flavour == .podBox && layout == nil }
}

/// Everything the iPod Settings page is worked out from.
public struct PlayerSettingsFacts: Equatable, Sendable {
    public var device: DeviceOverviewFacts
    /// What the probe read of the device that is connected now.
    public var firmware: DeviceFirmware?

    public init(device: DeviceOverviewFacts, firmware: DeviceFirmware?) {
        self.device = device
        self.firmware = firmware
    }
}

/// What the iPod Settings page shows. It only reads.
public struct PlayerSettingsValues: Equatable, Sendable {
    public enum Mark: Equatable, Sendable {
        /// Not what PodBox comes with.
        case changed
        /// At PodBox's default, which `Row.value` names, as PodBox sets it on
        /// a new iPod (`PlayerSetting.firstSetting`), or an older default
        /// that an update wrote down (`FirmwareDefaults`): the owner chose
        /// none of them.
        ///
        /// A row with no line in the file is this too where a new iPod starts
        /// otherwise: an older iPod that never had the line cannot be told
        /// from a new one whose owner put it back.
        case usual
        /// Not in the settings file, and its default is not known here.
        case notChanged
    }

    public struct Row: Identifiable, Equatable, Sendable {
        /// Its name in the settings file: not for the owner to read.
        public let id: String
        public let name, value: String
        public let mark: Mark
        /// Where it is on the iPod, from "Settings" on. Empty when that is not
        /// known, or when `note` says it.
        public let path: [String]
        /// The iPod shows it there only after what `menuNote` says.
        public let isHiddenInMenus: Bool
        /// Under the value: what it means, or why it is as it is.
        public let note: String?
    }

    public struct Group: Identifiable, Equatable, Sendable {
        public let title: String
        public let rows: [Row]
        public var id: String { title }
    }

    public let title: String
    /// Why there are no settings to show, or that they are of an earlier day.
    public let message: DevicePageMessage?
    /// How to change one. Empty when there are no groups.
    public let lead: String
    /// What an update leaves alone; nil unless CrateDigger can install one.
    public let updateLine: String?
    /// What the rows without a setting of their own say on a PodBox newer
    /// than the table; nil on any other.
    public let newerNote: String?
    public let groups: [Group]
    /// How to get at the hidden rows; nil when none is.
    public let menuNote: String?
    /// Which PodBox the paths are of; nil without paths.
    public let source: String?
    /// The advice that has its place on this page.
    public let notes: [PodBoxNote]
    private let noun: String

    public init(_ facts: PlayerSettingsFacts, timeZone: TimeZone = .current) {
        let device = facts.device
        let settings = Self.settings(facts)
        noun = device.noun
        title = "Set on the \(noun) itself"
        updateLine = settings.flatMap { settings in
            Self.canInstall(device, target: settings.target)
                ? "An update keeps your EQ presets and the themes you added. Another firmware has its own; "
                    + "yours are there again when you switch back."
                : nil
        }
        let isNewer = settings.map(Self.hasNewerDefaults) ?? false
        newerNote = isNewer
            ? "This PodBox is newer than the one CrateDigger knows. Where the \(device.noun)'s settings do not say, "
                + "this is what PodBox of \(Self.tableDay) starts with."
            : nil
        message = Self.message(facts, hasSettings: settings != nil, timeZone)
        groups = settings.map { Self.groups($0, device) } ?? []
        notes = device.firmwareHoldLine == nil ? device.notes(on: .settings) : []
        guard let settings else {
            lead = ""
            menuNote = nil
            source = nil
            return
        }
        guard settings.flavour == .podBox else {
            lead = "To change one, open Settings there."
            menuNote = nil
            source = nil
            return
        }
        lead = "You change these on the \(device.noun). Open Settings there and follow the line under each one."
        menuNote = groups.flatMap(\.rows).contains(where: \.isHiddenInMenus)
            ? "The \(device.noun) hides some of these. To see them there, choose \(PlayerSettingsTable.showEverything) first."
            : nil
        source = Self.source(settings)
    }

    /// What a row that the iPod hides is called where its mark cannot be seen.
    public var hiddenHint: String { "The \(noun) hides this one." }

    /// `menuNote`, while one of `shown` is hidden.
    public func menuNote(for shown: [Group]) -> String? {
        shown.flatMap(\.rows).contains(where: \.isHiddenInMenus) ? menuNote : nil
    }

    /// The rows whose name, value, menu path or notes have `text`, and only the
    /// changed ones if asked. A group that is left empty is gone.
    public func filtered(_ text: String, onlyChanged: Bool) -> [Group] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func isWanted(_ row: Row) -> Bool {
            guard !onlyChanged || row.mark == .changed else { return false }
            let shown = [row.name, row.value, row.path.joined(separator: " ▸ "), row.note ?? "", advice(for: row) ?? ""]
            return text.isEmpty || shown.contains {
                $0.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
        return groups.map { Group(title: $0.title, rows: $0.rows.filter(isWanted)) }.filter { !$0.rows.isEmpty }
    }

    /// What to say when `filtered` leaves nothing; nil when it leaves something.
    public func nothingFound(_ text: String, onlyChanged: Bool) -> String? {
        guard !groups.isEmpty, filtered(text, onlyChanged: onlyChanged).isEmpty else { return nil }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "Nothing is changed on this \(noun)." }
        return (onlyChanged ? "Nothing that was changed matches" : "Nothing matches") + " “\(text)”."
    }

    /// The groups in columns of about the same height, each in the shortest so far.
    public func columns(_ groups: [Group], count: Int) -> [[Group]] {
        var columns = [[Group]](repeating: [], count: max(1, count))
        var heights = [Int](repeating: 0, count: columns.count)
        for group in groups {
            let shortest = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            columns[shortest].append(group)
            heights[shortest] += group.rows.map(height).reduce(Self.boardHeight, +)
        }
        return columns
    }

    /// What of `notes` is about `row`.
    public func advice(for row: Row) -> String? {
        guard let note = notes.first(where: { DeviceNotePlaces.setting($0.kind) == row.id }) else { return nil }
        // The note names the folders that are scanned, as the row's value does.
        return note.kind == .musicNotScanned ? "Your music folder is not scanned, so your music will not appear." : note.text
    }

    // MARK: - Private

    /// About what the page draws, in points: a board's title and margins, a
    /// row with name and value only, and each further line.
    private static let boardHeight = 48, rowHeight = 35, lineHeight = 15

    /// About how tall `row` is drawn in a column of a window of 1200.
    private func height(_ row: Row) -> Int {
        func lines(_ text: String, of width: Int) -> Int { (text.count + width - 1) / width }
        var more = lines(row.path.dropFirst().joined(separator: " ▸ "), of: 44)
        // A long value goes under its name.
        if row.name.count + row.value.count > 36 { more += 1 }
        more += lines(row.note ?? "", of: 46) + lines(advice(for: row) ?? "", of: 42)
        return Self.rowHeight + more * Self.lineHeight
    }

    /// Whether CrateDigger has a firmware to install on this player, as the
    /// Firmware page offers it.
    private static func canInstall(_ device: DeviceOverviewFacts, target: String?) -> Bool {
        guard device.isIPod, let target else { return false }
        return FirmwareCatalogue.sources.contains { $0.assetNames[target] != nil }
    }

    private static func isNewer(_ settings: PlayerSettings) -> Bool {
        settings.buildDay.map { $0 > PlayerSettingsTable.lastDay } ?? false
    }

    /// A newer PodBox, on a model whose defaults the table has.
    private static func hasNewerDefaults(_ settings: PlayerSettings) -> Bool {
        settings.flavour == .podBox && isNewer(settings) && PlayerSettingsTable.models.contains(settings.target ?? "")
    }

    private static var tableDay: String {
        FirmwareText.day(ofISO: PlayerSettingsTable.lastDay).map { FirmwareText.day($0, "d MMM yyyy") } ?? ""
    }

    /// nil while they are unknown, or those of a firmware that is not in place.
    private static func settings(_ facts: PlayerSettingsFacts) -> PlayerSettings? {
        let device = facts.device
        guard device.firmwareHoldLine == nil else { return nil }
        guard device.isConnected else { return device.lastSeen.settings?.value }
        return device.firmwareActions?.isInFirstTry == true ? nil : facts.firmware.flatMap(PlayerSettings.init)
    }

    private static func message(_ facts: PlayerSettingsFacts, hasSettings: Bool, _ timeZone: TimeZone) -> DevicePageMessage? {
        let device = facts.device
        if device.firmwareHoldLine != nil || (!device.isConnected && !device.hasPlace) || (device.isConnected && hasSettings) {
            return device.pageMessage()
        }
        let text: String
        if device.isConnected {
            text = whyNone(facts)
        } else {
            text = "Your \(device.noun) is not connected. " + (device.lastSeen.settings.map {
                "Last seen \(FirmwareText.day($0.at, "d MMM", timeZone: timeZone))."
            } ?? "Connect it to see what is set on it.")
        }
        return DevicePageMessage(text: text, key: nil)
    }

    /// It is connected, and there are no settings to show.
    private static func whyNone(_ facts: PlayerSettingsFacts) -> String {
        let noun = facts.device.noun, actions = facts.device.firmwareActions
        let start = "Eject the \(noun) and let it start once, then connect it again."
        if let actions, actions.isInFirstTry, let line = actions.emptyLine {
            return line + " Its settings are here again once the folder is back."
        }
        if let firmware = facts.firmware {
            return (firmware.hasPodBoxNotStarted ? "PodBox has not started on this \(noun) yet. "
                        : "CrateDigger could not read the settings on this \(noun). ") + start
        }
        if actions?.finish != nil {
            return "The firmware on this \(noun) is not finished. The Firmware page shows what is left to do."
        }
        if actions?.emptyLine != nil {
            return "This \(noun) has no Rockbox or PodBox in place, so there are no settings to show."
        }
        if let actions, !actions.wasLookedAt, let caption = actions.caption { return caption }
        return "CrateDigger is still looking at your \(noun)."
    }

    private static func source(_ settings: PlayerSettings) -> String {
        let line = "Menus as in PodBox of \(tableDay)."
        // `newerNote` has said that it is newer.
        if hasNewerDefaults(settings) { return line + " A menu may have moved since." }
        return line + (isNewer(settings) ? " This PodBox is newer than the one CrateDigger knows, so a menu may have moved." : "")
    }

    private static func groups(_ settings: PlayerSettings, _ device: DeviceOverviewFacts) -> [Group] {
        PlayerSettingsTable.groups.map { group in
            Group(title: group.title, rows: group.settings.compactMap { row($0, settings, device) })
        }.filter { !$0.rows.isEmpty }
    }

    /// nil for one this firmware has not, or has nothing to say about.
    private static func row(_ setting: PlayerSetting, _ settings: PlayerSettings, _ device: DeviceOverviewFacts) -> Row? {
        let noun = device.noun
        let isPodBox = settings.flavour == .podBox
        if isPodBox {
            // A build with no date counts as newer.
            if let first = setting.firstDay, let day = settings.buildDay, day < first { return nil }
        } else if !setting.isInRockbox {
            return nil
        }

        func words(_ value: String) -> String { setting.wording.words(for: value, target: settings.target, noun: noun) }
        // Only a PodBox that is not newer than the table is known to ignore a
        // word it has no use for, and to hold a number to a range.
        let isRead = isPodBox && settings.buildDay.map { $0 <= PlayerSettingsTable.lastDay } == true
        func used(_ value: String) -> String? { isRead ? setting.used(value, target: settings.target) : value }
        // An empty line is the default where it holds text. With no folder to
        // look in, the player looks nowhere.
        let line = settings.values[setting.id].map(PlayerSettingWording.clean).flatMap(used)
            .flatMap { $0.isEmpty && setting.wording != .folders ? nil : $0 }.map(words)

        // Without its source there is no telling whether this model has it, and where.
        let isUnsure = setting.dependsOnModel && !PlayerSettingsTable.models.contains(settings.target ?? "")
        if isUnsure, line == nil { return nil }
        switch setting.appears {
        case .always: break
        case .whenChanged: guard let line, line != setting.defaults.last.map({ words($0.video) }) else { return nil }
        case .whenOn(let other): guard settings.values[other] == "on" else { return nil }
        }

        let usual = isPodBox ? setting.defaultValue(target: settings.target, buildDay: settings.buildDay).map(words) : nil
        let path = isPodBox && !isUnsure ? setting.path : []
        // CrateDigger writes an older default down when it updates PodBox.
        let isKept = isPodBox && canInstall(device, target: settings.target) && line != nil && line != usual
            && FirmwareDefaults.podBox.contains { change in
                change.setting == setting.id && words(change.oldValue) == line
                    && settings.buildDay.map { $0 >= change.before } ?? true
            }
        // A newer PodBox most likely still starts with what the last one read did.
        let lastKnown = usual == nil && hasNewerDefaults(settings)
            ? setting.defaultValue(target: settings.target, buildDay: PlayerSettingsTable.lastDay).map(words) : nil
        let mark: Mark
        if let line {
            let first = isPodBox ? setting.firstSetting(target: settings.target, buildDay: settings.buildDay).map(words) : nil
            mark = isKept || line == usual || line == first ? .usual : .changed
        } else {
            mark = usual == nil && lastKnown == nil ? .notChanged : .usual
        }
        let value = line ?? usual ?? lastKnown ?? "Not changed"
        let notes = [setting.valueNotes[value], isPodBox ? setting.note : nil,
                     isKept ? "Kept from your earlier PodBox." : nil].compactMap { $0 }
        return Row(id: setting.id, name: setting.name, value: value, mark: mark, path: path,
                   isHiddenInMenus: setting.isHidden && !path.isEmpty && !PlayerSettingsTable.areAllMenusShown(settings.values),
                   note: notes.isEmpty ? nil : notes.joined(separator: " "))
    }
}
