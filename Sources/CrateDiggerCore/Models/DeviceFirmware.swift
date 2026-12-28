import Foundation

/// Which Rockbox a device runs, as far as its `.rockbox` folder tells.
public enum RockboxFlavour: String, Codable, Sendable {
    /// PodBox: `library/format.dat` starts `LYOT`, or the folder holds
    /// PodBox's own setup files and the player has not started on them yet.
    case podBox
    /// Stock Rockbox (or RockPod): a `rocks/` plugin folder, no PodBox layout.
    case stockRockbox
    /// A `.rockbox` folder that says neither.
    case unknownRockbox
}

/// What `rockbox-info.txt` says about the build.
public struct RockboxBuildInfo: Equatable, Codable, Sendable {
    /// The build's model name: "ipodvideo", "ipod6g", "erosqnative".
    public let target: String?
    /// Raw, e.g. "-261108" (empty hash, built 2026-11-08) or "abc1234-250101".
    public let version: String?
    /// The part before the trailing `-YYMMDD`; nil when empty or when the
    /// version carries no date (a release tag such as "v4.0").
    public let gitHash: String?
    /// Year, month and day from a trailing `-YYMMDD`, read as 20YY.
    public let buildDate: DateComponents?

    public init(target: String?, version: String?) {
        self.target = target
        self.version = version
        let parsed = version.flatMap(Self.parseVersion)
        gitHash = parsed?.hash
        buildDate = parsed?.date
    }

    /// "2026-11-13"; nil when the version carries no date.
    public var buildDay: String? {
        guard let year = buildDate?.year, let month = buildDate?.month, let day = buildDate?.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var isForIPod: Bool { target?.hasPrefix("ipod") == true }

    public var modelName: String {
        switch target {
        case nil: return "iPod"
        case "ipodvideo": return "iPod Video"
        case "ipod6g": return "iPod Classic"
        case "ipod4g": return "iPod 4G"
        case "ipodcolor": return "iPod photo"
        case "ipodmini1g": return "iPod mini"
        // One build for the HiFi Walker H2, AIGO Eros Q and Surfans F20.
        case "erosqnative": return "H2 / Eros Q / F20"
        case let other? where other.hasPrefix("ipod"): return "iPod (\(other))"
        case let other?: return other
        }
    }

    /// Whether a PodBox of this build gives a name of nothing but symbols
    /// (`!!!`) a key, as it does since its commit 20671e2f of 24 Nov 2026.
    /// An unknown date counts as newer.
    public var keysSymbolNames: Bool {
        guard let year = buildDate?.year, let month = buildDate?.month, let day = buildDate?.day else { return true }
        return (year, month, day) >= (2026, 11, 24)
    }

    /// The first PodBox that plays video on this model, by build date; nil
    /// for a model that never does. The iPods came on 22 Dec 2026 (e7be6103),
    /// the H2 a day later (df650b37).
    private var firstVideoBuild: (Int, Int, Int)? {
        switch target {
        case "ipodvideo", "ipod6g": return (2026, 12, 22)
        case "erosqnative": return (2026, 12, 23)
        default: return nil
        }
    }

    /// The model can show video, whatever build it runs now.
    public var isVideoModel: Bool { firstVideoBuild != nil }

    /// Whether a PodBox of this build plays video. An unknown date counts as newer.
    public var playsVideo: Bool {
        guard let first = firstVideoBuild else { return false }
        guard let year = buildDate?.year, let month = buildDate?.month, let day = buildDate?.day else { return true }
        return (year, month, day) >= first
    }

    /// `<git hash>-<YYMMDD>` per Rockbox's `tools/version.sh`.
    private static func parseVersion(_ version: String) -> (hash: String?, date: DateComponents)? {
        guard let dash = version.lastIndex(of: "-") else { return nil }
        let digits = version[version.index(after: dash)...]
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let chars = Array(digits)
        guard let yy = Int(String(chars[0...1])), let mm = Int(String(chars[2...3])),
              let dd = Int(String(chars[4...5])),
              (1...12).contains(mm), (1...31).contains(dd)
        else { return nil }
        let hash = String(version[..<dash])
        return (hash.isEmpty ? nil : hash, DateComponents(year: 2000 + yy, month: mm, day: dd))
    }
}

/// The player's `play log` setting.
public enum PlayLogMode: String, Sendable {
    case off, on
    case lastFM = "last.fm"
}

/// The player's settings, layered as its `settings_load` does: PodBox's
/// built-in defaults (only those CrateDigger reads), then `config.cfg`, then
/// `fixed.cfg`. `default-config.cfg` stands in for a `config.cfg` that does
/// not exist yet and is never read beside one: the player writes only
/// non-default settings to `config.cfg`, so a setting missing from it is at
/// its built-in default, whatever `default-config.cfg` says.
public struct PodBoxConfig: Equatable, Sendable {
    /// From `apps-ipod/settings/settings_list.c`.
    public static let defaults: [String: String] = [
        "play log": "on",
        "playlist catalog directory": "/Playlists",
        "database scan paths": "/",
        "year from folder": "off",
        "skip ipod games": "on",
        "database artist art": "off",
        "database album art": "on",
        "featured artists": "off",
        "playlist engine": "off",
    ]

    private let values: [String: String]
    /// Those that came from the player's own files, not from the defaults.
    public let fromFiles: [String: String]
    /// `config.cfg` is there but could not be read: what the owner set is
    /// unknown, and the values here are mostly PodBox's defaults. Say
    /// nothing about how the player is set.
    public let isUnreadable: Bool

    /// nil for a file that does not exist; `isUnreadable` for a `config.cfg`
    /// that does and could not be read.
    public init(defaultConfig: String?, config: String?, fixed: String? = nil, isUnreadable: Bool = false) {
        self.isUnreadable = isUnreadable
        var fromFiles: [String: String] = [:]
        for text in [isUnreadable ? nil : config ?? defaultConfig, fixed].compactMap({ $0 }) {
            for (name, value) in DeviceFirmwareProbe.configLines(text)
            where Self.accepts(value, for: name, over: fromFiles[name]) {
                fromFiles[name] = value
            }
        }
        self.fromFiles = fromFiles
        values = Self.defaults.merging(fromFiles) { _, set in set }
    }

    /// The player leaves a setting as it was when a line gives it a word it
    /// does not know: for an on/off one anything but those, in lower case, and
    /// for a choice a word that would take the place of one it does know.
    private static func accepts(_ value: String, for name: String, over earlier: String?) -> Bool {
        if PlayerSettingsTable.onOffNames.contains(name) || ["on", "off"].contains(defaults[name] ?? "") {
            return ["on", "off"].contains(value) || (name == "play log" && value == PlayLogMode.lastFM.rawValue)
        }
        guard case .choice(let words) = PlayerSettingsTable.settings.first(where: { $0.id == name })?.wording,
              let earlier else { return true }
        return words[value] != nil || words[earlier] == nil
    }

    public func value(_ key: String) -> String? { values[key] }

    public var playLogMode: PlayLogMode {
        value("play log").flatMap { PlayLogMode(rawValue: $0.lowercased()) } ?? .on
    }

    /// Relative to the volume root, without the leading "/"; "" is the root
    /// itself. nil when the device's setting is not a plain folder on that
    /// volume: it must start with one "/" and hold no `.`, `..`, empty or
    /// `<volume>` component, since it is read from a file anyone can edit.
    public var playlistDirectory: String? {
        let raw = value("playlist catalog directory") ?? "/Playlists"
        guard raw.hasPrefix("/"), !raw.hasPrefix("//") else { return nil }
        var parts = raw.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        if parts.last == "" { parts.removeLast() } // one trailing "/" is fine
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.hasPrefix("<") }) else {
            return nil
        }
        return parts.joined(separator: "/")
    }

    /// Colon separated in the setting, as Rockbox stores its path lists. Here
    /// as the iPod Settings page names them, without the player's own disk.
    /// Empty when the line is: the player then scans nothing.
    public var scanPaths: [String] {
        (value("database scan paths") ?? "/")
            .split(separator: ":")
            .map { PlayerSettingWording.clean(String($0)) }
            .filter { !$0.isEmpty }
            .map(PlayerSettingWording.folder)
    }

    public var yearFromFolder: Bool { isOn("year from folder") }
    public var artistArt: Bool { isOn("database artist art") }
    public var featuredArtists: Bool { isOn("featured artists") }

    private func isOn(_ key: String) -> Bool { value(key)?.lowercased() == "on" }
}

/// Everything a mount-time probe learned about a Rockbox device. Read-only:
/// producing one never writes to the device.
public struct DeviceFirmware: Equatable, Sendable {
    /// The PodBox library layout this build of CrateDigger was written against.
    public static let knownLayout = 5

    public let flavour: RockboxFlavour
    /// `format.dat`'s u16; nil = never booted, or not PodBox.
    public let layout: Int?
    public let build: RockboxBuildInfo?
    public let config: PodBoxConfig
    /// "/<HDD0>", learned from the player's own files.
    public let playerPathPrefix: String?
    public let playerName: String?
    /// Lines of `unreadable.txt` naming a "._" file.
    public let unreadableAppleDoubleCount: Int
    /// `/.scrobbler.log` exists at the volume root (stat only, never opened by the probe).
    public let scrobblerLogPresent: Bool

    public init(flavour: RockboxFlavour, layout: Int?, build: RockboxBuildInfo?,
                config: PodBoxConfig = PodBoxConfig(defaultConfig: nil, config: nil),
                playerPathPrefix: String? = nil, playerName: String? = nil,
                unreadableAppleDoubleCount: Int = 0, scrobblerLogPresent: Bool = false) {
        self.flavour = flavour
        self.layout = layout
        self.build = build
        self.config = config
        self.playerPathPrefix = playerPathPrefix
        self.playerName = playerName
        self.unreadableAppleDoubleCount = unreadableAppleDoubleCount
        self.scrobblerLogPresent = scrobblerLogPresent
    }

    public var modelName: String { build?.modelName ?? "iPod" }

    /// "PodBox · iPod Video · build 8 Nov 2026 · library layout 5".
    public var summaryLine: String {
        guard flavour == .podBox else { return "Rockbox · \(modelName)" }
        guard let layout else { return "PodBox, not started yet · \(modelName)" }
        var parts = ["PodBox", modelName]
        if let date = build?.buildDate.flatMap(Self.formatBuildDate) { parts.append("build \(date)") }
        parts.append("library layout \(layout)")
        return parts.joined(separator: " · ")
    }

    /// Why some features are held back, or nil when nothing is.
    public var layoutNotice: String? {
        guard flavour == .podBox else { return nil }
        guard let layout else { return "Start the \(playerNoun) once so PodBox can finish setting up" }
        if layout > Self.knownLayout {
            return "This \(playerNoun) runs a newer PodBox library layout (\(layout)) than CrateDigger knows (\(Self.knownLayout))"
        }
        return nil
    }

    var playerNoun: String { build?.isForIPod == true ? "iPod" : "player" }

    /// Why videos can only go to a folder on the Mac for this player, or nil
    /// when it plays them.
    public var videoNotice: String? {
        guard flavour == .podBox else {
            return "Videos need PodBox, which this \(modelName) does not run. You can still convert them to a folder on this Mac"
        }
        guard let build, build.isVideoModel else {
            return "PodBox does not play videos on this \(modelName). You can still convert them to a folder on this Mac"
        }
        guard build.playsVideo else {
            return "The PodBox on this \(modelName) is too old for videos. Update PodBox to a build from 22 Dec 2026 or later, or convert them to a folder on this Mac"
        }
        return nil
    }

    /// `videoNotice` for a device whose probe may have found no Rockbox at all.
    public static func videoNotice(for firmware: DeviceFirmware?) -> String? {
        guard let firmware else {
            return "Videos need an iPod that runs PodBox, which this device does not. You can still convert them to a folder on this Mac"
        }
        return firmware.videoNotice
    }

    private static func formatBuildDate(_ components: DateComponents) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = calendar.date(from: components) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMM yyyy"
        return formatter.string(from: date)
    }
}

/// What CrateDigger may offer for a mounted device, decided once at mount
/// from the probe and the volume's file system.
public struct DeviceCapabilities: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let appleDoubleSweep = DeviceCapabilities(rawValue: 1 << 0)
    public static let coverSidecar = DeviceCapabilities(rawValue: 1 << 1)
    public static let centralPeopleArtwork = DeviceCapabilities(rawValue: 1 << 2)
    public static let playlistCatalog = DeviceCapabilities(rawValue: 1 << 3)
    public static let playbackLogImport = DeviceCapabilities(rawValue: 1 << 4)
    public static let scrobblerLogImport = DeviceCapabilities(rawValue: 1 << 5)
    public static let lyricsSidecar = DeviceCapabilities(rawValue: 1 << 6)
    public static let video = DeviceCapabilities(rawValue: 1 << 7)

    /// `fileSystem` is the volume's type name: "msdos", "exfat", "apfs", ...
    /// A nil `firmware` means the device has no `.rockbox` folder.
    public init(firmware: DeviceFirmware?, fileSystem: String?) {
        var caps: DeviceCapabilities = []
        if let fileSystem, ["msdos", "exfat"].contains(fileSystem.lowercased()) {
            caps.insert(.appleDoubleSweep)
        }
        guard let firmware else {
            self = caps
            return
        }
        caps.insert(.coverSidecar)
        if firmware.scrobblerLogPresent { caps.insert(.scrobblerLogImport) }
        if firmware.flavour == .podBox {
            // File features: they depend on the firmware, not on its library
            // layout, so a newer or not-yet-started PodBox keeps them.
            caps.insert(.centralPeopleArtwork)
            if firmware.build?.playsVideo == true { caps.insert(.video) }
            if firmware.playerPathPrefix != nil, let playlists = firmware.config.playlistDirectory,
               !Self.isInDeniedTree(playlists) {
                caps.insert(.playlistCatalog)
            }
            // Read-back and lyrics are proven only against layout 5.
            if firmware.layout == DeviceFirmware.knownLayout {
                caps.insert(.lyricsSidecar)
                caps.insert(.playbackLogImport)
            }
        }
        self = caps
    }

    /// The playlist folder's first component names one of the player's own trees.
    private static func isInDeniedTree(_ relativePath: String) -> Bool {
        guard let first = DeviceWritePolicy.key(forRelativePath: relativePath).split(separator: "/").first
        else { return false }
        return DeviceWritePolicy.isDenied(component: String(first))
    }
}
