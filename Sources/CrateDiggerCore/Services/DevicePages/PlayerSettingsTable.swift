import Foundation

/// One setting of the player as the iPod Settings page shows it.
struct PlayerSetting: Sendable {
    /// What PodBox uses when its settings file has no line for it, from the
    /// first build that did.
    struct Default: Sendable {
        let firstDay: String
        let video, classic: String

        init(_ value: String, from day: String = PlayerSettingsTable.firstDay) {
            self.init(video: value, classic: value, from: day)
        }

        init(video: String, classic: String, from day: String = PlayerSettingsTable.firstDay) {
            firstDay = day
            self.video = video
            self.classic = classic
        }
    }

    enum Appears: Equatable, Sendable {
        case always
        /// Only while it says something other than its default.
        case whenChanged
        /// As in PodBox's menus: only while this other one is on.
        case whenOn(String)
    }

    /// Its name in the settings file.
    let id: String
    let name: String
    let wording: PlayerSettingWording
    /// Oldest first.
    let defaults: [Default]
    /// What PodBox writes into the settings file of a new iPod, whatever its default is.
    var firstSetting: String?
    /// Rows on the iPod, in its own words. Empty for one that is not in its Settings.
    var path: [String] = []
    /// PodBox hides the row until Settings Mode is Everything.
    var isHidden = false
    /// Stock Rockbox has one of the same name.
    var isInRockbox = true
    /// The first build that has it; nil when the first one read did.
    var firstDay: String?
    var appears = Appears.always
    /// PodBox leaves it out of some of its players, or gives its row another
    /// name there, by what they can do.
    var dependsOnModel = false
    var note: String?
    /// What to say under a value, by the words it is shown in.
    var valueNotes: [String: String] = [:]
    /// What PodBox holds a number to, by model. Sound settings are not held,
    /// but the volume limit stops at what the player can play.
    var ranges: [String: ClosedRange<Int>] = [:]

    static func range(video: ClosedRange<Int>, classic: ClosedRange<Int>) -> [String: ClosedRange<Int>] {
        ["ipodvideo": video, "ipod6g": classic]
    }

    /// What the iPod makes of `value` from its settings file, as PodBox's
    /// `string_to_cfg` reads a line. nil when it leaves the setting as it was.
    func used(_ value: String, target: String?) -> String? {
        /// As C's `atoi`: the digits it starts with, and 0 without any.
        func number() -> Int {
            let text = value.drop(while: \.isWhitespace)
            let sign = text.first == "-" ? -1 : 1
            let digits = (text.first == "-" || text.first == "+" ? text.dropFirst() : text)
                .prefix { $0.isASCII && $0.isNumber }
            return sign * digits.reduce(0) { min($0 * 10 + ($1.wholeNumberValue ?? 0), Int(Int32.max)) }
        }
        switch wording {
        case .choice(let words):
            return words[value] == nil ? nil : value
        case .light:
            // Anything below 0 is never on, as -1 is.
            return ["off", "on"].contains(value) ? value : String(max(number(), -1))
        case .decibels, .balance, .brightness, .minutes:
            guard let range = ranges[target ?? ""] else { return String(number()) }
            return String(min(max(number(), range.lowerBound), range.upperBound))
        case .file, .language, .folder, .folders, .text:
            return value
        }
    }

    /// nil for a build whose source was not read, or another model.
    func defaultValue(target: String?, buildDay: String?) -> String? {
        guard let buildDay, PlayerSettingsTable.firstDay...PlayerSettingsTable.lastDay ~= buildDay,
              let value = defaults.last(where: { $0.firstDay <= buildDay })
        else { return nil }
        switch target {
        case "ipodvideo": return value.video
        case "ipod6g": return value.classic
        default: return nil
        }
    }

    /// nil on another model, and for a build before those that were read. The
    /// settings file outlives an update, so it holds for the later ones too.
    func firstSetting(target: String?, buildDay: String?) -> String? {
        guard PlayerSettingsTable.models.contains(target ?? ""), (buildDay ?? PlayerSettingsTable.lastDay) >= PlayerSettingsTable.firstDay
        else { return nil }
        return firstSetting
    }
}

/// The settings the page shows, in its order. Names, defaults, words and paths
/// are those of `docs/superpowers/specs/2026-12-26-podbox-settings-facts.md`:
/// change them there first, against PodBox's source.
enum PlayerSettingsTable {
    /// The builds whose source was read, by day. The menus are those of the last.
    static let firstDay = "2026-11-14"
    static let lastDay = "2026-12-25"
    /// The models whose defaults were read.
    static let models: Set<String> = ["ipodvideo", "ipod6g"]

    static let groups: [(title: String, settings: [PlayerSetting])] = [
        ("Sound", sound), ("Look and power", look), ("Music and plays", music), ("Menus", menus),
    ]

    static let settings = groups.flatMap(\.settings)
    static let names = Set(settings.map(\.id))

    /// The settings that are either on or off.
    static let onOffNames = Set(settings.filter { $0.wording == .onOff }.map(\.id))

    static let settingsMode = "settings mode"
    static let showEverything = "Settings ▸ Settings Mode ▸ Everything"

    static func areAllMenusShown(_ values: [String: String]) -> Bool { values[settingsMode] == "everything" }

    /// "Settings ▸ Playback Settings ▸ Logging (Settings Mode: Everything)",
    /// for the notes that say where to change one.
    static func menuPath(_ id: String) -> String? {
        guard let setting = settings.first(where: { $0.id == id }), !setting.path.isEmpty else { return nil }
        return setting.path.joined(separator: " ▸ ") + (setting.isHidden ? " (Settings Mode: Everything)" : "")
    }

    private static let sound: [PlayerSetting] = [
        .init(id: "volume limit", name: "Volume stops at", wording: .decibels(tenthsOnClassic: false),
              defaults: [.init(video: "6", classic: "12"), .init("0", from: "2026-12-01")],
              path: ["Settings", "Sound Settings", "Maximum Volume Limit"],
              valueNotes: ["0 dB": "0 dB is full volume."],
              ranges: PlayerSetting.range(video: -90...6, classic: -60...12)),
        .init(id: "volume adjustment mode", name: "Volume steps",
              wording: .choice(["direct": "The same number of dB per step", "perceptual": "Steps that sound equally big"]),
              defaults: [.init("direct"), .init("perceptual", from: "2026-12-01")],
              path: ["Settings", "System", "Volume Adjustment Mode"], isHidden: true),
        .init(id: "eq enabled", name: "Equalizer (EQ)", wording: .onOff, defaults: [.init("off")],
              path: ["Settings", "Sound Settings", "Equalizer", "Enable EQ"]),
        .init(id: "sound profile", name: "Sound profile last loaded", wording: .text, defaults: [.init("")],
              path: ["Settings", "Sound Settings", "Sound Profiles"], isInRockbox: false,
              firstDay: "2026-11-29", appears: .whenChanged,
              note: "What was changed after it was loaded is not part of it."),
        .init(id: "eq headphone correction", name: "Headphone correction", wording: .file(ending: ".txt", none: "Off"),
              defaults: [.init("")], path: ["Settings", "Sound Settings", "Equalizer", "Headphone Correction"],
              isInRockbox: false, firstDay: "2026-12-03", appears: .whenChanged),
        .init(id: "replaygain type", name: "Even out loudness",
              wording: .choice(["track": "Per song", "album": "Per album", "track shuffle": "Per song when shuffling",
                                "off": "Off"]),
              defaults: [.init("track shuffle")], firstSetting: "off",
              path: ["Settings", "Playback Settings", "Replaygain", "Replaygain Type"]),
        .init(id: "dock and car sound", name: "Dock and car",
              wording: .choice(["same": "Same sound as headphones", "own": "A sound of its own",
                                "off": "Plain, without your sound settings"]),
              defaults: [.init("off")],
              path: ["Settings", "Sound Settings", "Outputs", "Dock and Car Sound", "Dock and Car Sound"],
              isInRockbox: false, firstDay: "2026-11-29", dependsOnModel: true),
        .init(id: "crossfade", name: "Fade between songs",
              wording: .choice(["off": "Off", "auto track change": "When a song ends by itself",
                                "man track skip": "When you skip", "shuffle": "When shuffling",
                                "shuffle or man track skip": "When shuffling, or when you skip", "always": "Always"]),
              defaults: [.init("off")], path: ["Settings", "Playback Settings", "Crossfade", "Enable Crossfade"]),
        .init(id: "loudness", name: "Loudness when quiet", wording: .onOff, defaults: [.init("off")],
              path: ["Settings", "Sound Settings", "Loudness Compensation"], isInRockbox: false,
              firstDay: "2026-12-01"),
        .init(id: "loudness reference", name: "Loudness starts below", wording: .decibels(tenthsOnClassic: false),
              defaults: [.init("-10")], path: ["Settings", "Sound Settings", "Reference Volume"],
              isInRockbox: false, firstDay: "2026-12-01", appears: .whenOn("loudness"),
              ranges: PlayerSetting.range(video: -60...6, classic: -60...12)),
        .init(id: "hearing correction", name: "Hearing correction",
              wording: .choice(["off": "Off", "light": "Light", "medium": "Medium", "strong": "Strong"]),
              defaults: [.init("off")], path: ["Settings", "Sound Settings", "Hearing", "Hearing Correction"],
              isInRockbox: false, firstDay: "2026-12-13", appears: .whenChanged),
        .init(id: "bass", name: "Bass", wording: .decibels(tenthsOnClassic: true), defaults: [.init("0")],
              path: ["Settings", "Sound Settings", "Bass"]),
        .init(id: "treble", name: "Treble", wording: .decibels(tenthsOnClassic: true), defaults: [.init("0")],
              path: ["Settings", "Sound Settings", "Treble"]),
        .init(id: "balance", name: "Balance", wording: .balance, defaults: [.init("0")],
              path: ["Settings", "Sound Settings", "Balance"]),
        .init(id: "channels", name: "Channels",
              wording: .choice(["stereo": "Stereo", "mono": "Mono", "custom": "Stereo, with a width of your own",
                                "mono left": "Left channel only", "mono right": "Right channel only",
                                "karaoke": "Karaoke", "swap": "Left and right swapped"]),
              defaults: [.init("stereo")], path: ["Settings", "Sound Settings", "Effects", "Channels"]),
        .init(id: "crossfeed", name: "Crossfeed",
              wording: .choice(["off": "Off", "meier": "Simple", "custom": "Your own",
                                "virtual": "Like speakers in front of you"]),
              defaults: [.init("off")],
              path: ["Settings", "Sound Settings", "Effects", "Spatial", "Crossfeed", "Type"],
              note: "Mixes a little of each side into the other, so headphones sound more like speakers."),
    ]

    private static let look: [PlayerSetting] = [
        .init(id: "theme", name: "Theme", wording: .file(ending: ".cfg", none: "None"), defaults: [.init("")],
              firstSetting: "scrim", path: ["Settings", "Appearance", "Load Theme"], isInRockbox: false),
        .init(id: "dynamic colors", name: "Colours follow the cover", wording: .onOff, defaults: [.init("off")],
              firstSetting: "on", path: ["Settings", "Appearance", "Interface Colours", "Dynamic Colours"], isInRockbox: false,
              dependsOnModel: true),
        .init(id: "database album art", name: "Album covers in lists", wording: .onOff, defaults: [.init("on")],
              firstSetting: "on", path: ["Settings", "Appearance", "Interface Elements", "Art Rows", "Album Art Rows"], isInRockbox: false),
        .init(id: "database artist art", name: "Artist pictures in lists", wording: .onOff, defaults: [.init("off")],
              firstSetting: "on", path: ["Settings", "Appearance", "Interface Elements", "Art Rows", "Artist Art Rows"], isInRockbox: false),
        .init(id: "font", name: "Text", wording: .file(ending: ".fnt", none: "The built-in one"), defaults: [.init("-")],
              firstSetting: "18-noto-sans", path: ["Settings", "Appearance", "Font"]),
        .init(id: "brightness", name: "Brightness", wording: .brightness, defaults: [.init(video: "16", classic: "32")],
              path: ["Settings", "Battery & Power", "Brightness"],
              ranges: PlayerSetting.range(video: 1...32, classic: 1...63)),
        .init(id: "backlight timeout", name: "Light stays on", wording: .light, defaults: [.init("15")],
              path: ["Settings", "Battery & Power", "Backlight", "On Battery"]),
        .init(id: "idle poweroff", name: "Goes to sleep after", wording: .minutes,
              defaults: [.init("10"), .init("5", from: "2026-12-02")],
              path: ["Settings", "Battery & Power", "Sleep After"], dependsOnModel: true,
              ranges: PlayerSetting.range(video: 0...60, classic: 0...60)),
        .init(id: "lang", name: "Language", wording: .language, defaults: [.init("")],
              path: ["Settings", "System", "Language & Text", "Language"]),
    ]

    private static let music: [PlayerSetting] = [
        .init(id: "play log", name: "Remembers what you play",
              wording: .choice(["off": "Off", "on": "On", "last.fm": "On, also for Last.fm"]), defaults: [.init("on")],
              path: ["Settings", "Playback Settings", "Logging"], isHidden: true),
        .init(id: "playlist engine", name: "Playlists it makes for you", wording: .onOff, defaults: [.init("off")],
              path: ["Settings", "Library", "Playlist Engine", "Enabled"], isInRockbox: false),
        .init(id: "database scan paths", name: "Looks for music in", wording: .folders, defaults: [.init("/")],
              path: ["Settings", "Library", "Database", "Select Directories to Scan"], isHidden: true),
        .init(id: "tagcache_scan_on_eject", name: "Looks for new music after USB", wording: .onOff, defaults: [.init("on")],
              path: ["Settings", "Library", "Database", "Scan on Eject"], isHidden: true, isInRockbox: false),
        .init(id: "year from folder", name: "Year from the folder's name", wording: .onOff, defaults: [.init("off")],
              path: ["Settings", "Library", "Database", "Year From Folder Name"], isHidden: true, isInRockbox: false),
        .init(id: "featured artists", name: "Featured artists", wording: .onOff, defaults: [.init("off")],
              path: ["Settings", "Library", "Music", "Featured Artists"], isInRockbox: false),
        .init(id: "playlist catalog directory", name: "Playlists are kept in", wording: .folder,
              defaults: [.init("/Playlists")],
              note: "Not in Settings. Choose it in Files, in the menu of the folder: Manage ▸ Set As ▸ Playlist Directory."),
        .init(id: "shuffle", name: "Shuffle", wording: .onOff, defaults: [.init("off")],
              path: ["Settings", "Playback Settings", "Shuffle"]),
        .init(id: "repeat", name: "Repeat",
              wording: .choice(["off": "Off", "all": "All songs", "one": "One song", "shuffle": "All songs, shuffled again",
                                "ab": "Between two marks"]),
              defaults: [.init("off")], path: ["Settings", "Playback Settings", "Repeat"]),
        .init(id: "autoresume enable", name: "Goes back to where a song stopped", wording: .onOff, defaults: [.init("off")],
              path: ["Settings", "Playback Settings", "Automatic Resume", "Automatic Resume"]),
    ]

    private static let menus: [PlayerSetting] = [
        .init(id: settingsMode, name: "Menus show",
              wording: .choice(["standard": "The usual settings", "everything": "Everything"]), defaults: [.init("standard")],
              path: ["Settings", "Settings Mode"], isInRockbox: false),
    ]
}
