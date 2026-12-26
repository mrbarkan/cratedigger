import XCTest
@testable import CrateDiggerCore

/// The table of an iPod's own settings, against
/// `docs/superpowers/specs/2026-12-26-podbox-settings-facts.md`.
final class PlayerSettingsTableTests: XCTestCase {
    /// Name in the file, its default on an iPod Video and on a Classic with
    /// the build of 25 Dec 2026, its place after Settings, and `[E]`.
    private let facts: [(name: String, video: String, classic: String, path: String, isHidden: Bool)] = [
        ("volume limit", "0", "0", "Sound Settings > Maximum Volume Limit", false),
        ("volume adjustment mode", "perceptual", "perceptual", "System > Volume Adjustment Mode", true),
        ("eq enabled", "off", "off", "Sound Settings > Equalizer > Enable EQ", false),
        ("sound profile", "", "", "Sound Settings > Sound Profiles", false),
        ("eq headphone correction", "", "", "Sound Settings > Equalizer > Headphone Correction", false),
        ("replaygain type", "track shuffle", "track shuffle", "Playback Settings > Replaygain > Replaygain Type", false),
        ("dock and car sound", "off", "off", "Sound Settings > Outputs > Dock and Car Sound > Dock and Car Sound", false),
        ("crossfade", "off", "off", "Playback Settings > Crossfade > Enable Crossfade", false),
        ("loudness", "off", "off", "Sound Settings > Loudness Compensation", false),
        ("loudness reference", "-10", "-10", "Sound Settings > Reference Volume", false),
        ("hearing correction", "off", "off", "Sound Settings > Hearing > Hearing Correction", false),
        ("bass", "0", "0", "Sound Settings > Bass", false),
        ("treble", "0", "0", "Sound Settings > Treble", false),
        ("balance", "0", "0", "Sound Settings > Balance", false),
        ("channels", "stereo", "stereo", "Sound Settings > Effects > Channels", false),
        ("crossfeed", "off", "off", "Sound Settings > Effects > Spatial > Crossfeed > Type", false),
        ("theme", "", "", "Appearance > Load Theme", false),
        ("dynamic colors", "off", "off", "Appearance > Interface Colours > Dynamic Colours", false),
        ("database album art", "on", "on", "Appearance > Interface Elements > Art Rows > Album Art Rows", false),
        ("database artist art", "off", "off", "Appearance > Interface Elements > Art Rows > Artist Art Rows", false),
        ("font", "-", "-", "Appearance > Font", false),
        ("brightness", "16", "32", "Battery & Power > Brightness", false),
        ("backlight timeout", "15", "15", "Battery & Power > Backlight > On Battery", false),
        ("idle poweroff", "5", "5", "Battery & Power > Sleep After", false),
        ("lang", "", "", "System > Language & Text > Language", false),
        ("play log", "on", "on", "Playback Settings > Logging", true),
        ("playlist engine", "off", "off", "Library > Playlist Engine > Enabled", false),
        ("database scan paths", "/", "/", "Library > Database > Select Directories to Scan", true),
        ("tagcache_scan_on_eject", "on", "on", "Library > Database > Scan on Eject", true),
        ("year from folder", "off", "off", "Library > Database > Year From Folder Name", true),
        ("featured artists", "off", "off", "Library > Music > Featured Artists", false),
        ("playlist catalog directory", "/Playlists", "/Playlists", "", false),
        ("shuffle", "off", "off", "Playback Settings > Shuffle", false),
        ("repeat", "off", "off", "Playback Settings > Repeat", false),
        ("autoresume enable", "off", "off", "Playback Settings > Automatic Resume > Automatic Resume", false),
        ("settings mode", "standard", "standard", "Settings Mode", false),
    ]

    /// The same name in stock Rockbox.
    private let inRockbox: Set<String> = [
        "volume limit", "volume adjustment mode", "eq enabled", "replaygain type", "crossfade", "bass", "treble", "balance",
        "channels", "crossfeed", "font", "brightness", "backlight timeout", "idle poweroff", "lang", "play log",
        "database scan paths", "playlist catalog directory", "shuffle", "repeat", "autoresume enable",
    ]

    private func setting(_ id: String) throws -> PlayerSetting {
        try XCTUnwrap(PlayerSettingsTable.settings.first { $0.id == id }, id)
    }

    func testTheTableSaysWhatTheFactsSay() throws {
        XCTAssertEqual(PlayerSettingsTable.settings.map(\.id), facts.map(\.name))
        for fact in facts {
            let setting = try setting(fact.name)
            XCTAssertEqual(setting.defaultValue(target: "ipodvideo", buildDay: "2026-12-25"), fact.video, fact.name)
            XCTAssertEqual(setting.defaultValue(target: "ipod6g", buildDay: "2026-12-25"), fact.classic, fact.name)
            XCTAssertEqual(setting.path, fact.path.isEmpty ? [] : ["Settings"] + fact.path.components(separatedBy: " > "),
                           fact.name)
            XCTAssertEqual(setting.isHidden, fact.isHidden, fact.name)
            XCTAssertEqual(setting.isInRockbox, inRockbox.contains(fact.name), fact.name)
        }
        XCTAssertEqual(PlayerSettingsTable.groups.map(\.title), ["Sound", "Look and power", "Music and plays", "Menus"])
        XCTAssertEqual(PlayerSettingsTable.groups.map(\.settings.count), [16, 9, 10, 1])
    }

    func testDefaultsChangedOnTheirDay() throws {
        func value(_ id: String, _ day: String?, _ target: String? = "ipodvideo") throws -> String? {
            try setting(id).defaultValue(target: target, buildDay: day)
        }
        XCTAssertEqual(try value("volume limit", "2026-11-30"), "6")
        XCTAssertEqual(try value("volume limit", "2026-11-30", "ipod6g"), "12")
        XCTAssertEqual(try value("volume limit", "2026-12-01"), "0")
        XCTAssertEqual(try value("volume limit", "2026-12-01", "ipod6g"), "0")
        XCTAssertEqual(try value("volume adjustment mode", "2026-11-30"), "direct")
        XCTAssertEqual(try value("volume adjustment mode", "2026-12-01"), "perceptual")
        XCTAssertEqual(try value("idle poweroff", "2026-12-01"), "10")
        XCTAssertEqual(try value("idle poweroff", "2026-12-02"), "5")

        XCTAssertEqual(try value("eq enabled", "2026-11-14"), "off")
        for (day, target) in [("2026-11-13", "ipodvideo"), ("2026-12-26", "ipodvideo"), (nil, "ipodvideo"),
                              ("2026-12-25", "ipod4g"), ("2026-12-25", nil)] as [(String?, String?)] {
            XCTAssertNil(try value("eq enabled", day, target), "\(day ?? "no day") \(target ?? "no model")")
        }
    }

    func testARowIsOnlyThereFromTheBuildThatHasIt() {
        let days = PlayerSettingsTable.settings.compactMap { setting in setting.firstDay.map { (setting.id, $0) } }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: days), [
            "sound profile": "2026-11-29", "dock and car sound": "2026-11-29", "loudness": "2026-12-01",
            "loudness reference": "2026-12-01", "eq headphone correction": "2026-12-03", "hearing correction": "2026-12-13",
        ])
        func rows(_ version: String) -> [String] {
            let firmware = DeviceFirmware(flavour: .podBox, layout: 5,
                                          build: RockboxBuildInfo(target: "ipodvideo", version: version),
                                          config: PodBoxConfig(defaultConfig: nil, config: "hearing correction: light"))
            let device = DeviceOverviewFacts(kind: .rockboxIPod, deviceName: "IPOD", isConnected: true, isMatchedByUUID: true)
            return PlayerSettingsValues(PlayerSettingsFacts(device: device, firmware: firmware)).groups.flatMap(\.rows).map(\.id)
        }
        for (id, before, from) in [("dock and car sound", "-261128", "-261129"), ("loudness", "-261130", "-261201"),
                                   ("hearing correction", "-261212", "-261213")] {
            XCTAssertFalse(rows(before).contains(id), id)
            XCTAssertTrue(rows(from).contains(id), id)
        }
        XCTAssertTrue(rows("-261114").contains("volume limit"))
    }

    func testNoRowIsTheCurrentVolume() {
        XCTAssertTrue(PlayerSettingsTable.names.contains("volume limit"))
        XCTAssertFalse(PlayerSettingsTable.names.contains("volume"))
    }

    func testTheMenuPathForTheNotes() {
        XCTAssertEqual(PlayerSettingsTable.menuPath("play log"),
                       "Settings ▸ Playback Settings ▸ Logging (Settings Mode: Everything)")
        XCTAssertEqual(PlayerSettingsTable.menuPath("brightness"), "Settings ▸ Battery & Power ▸ Brightness")
        XCTAssertNil(PlayerSettingsTable.menuPath("playlist catalog directory"))
        XCTAssertNil(PlayerSettingsTable.menuPath("volume"))
    }
}
