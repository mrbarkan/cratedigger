import XCTest
@testable import CrateDiggerCore

/// What the iPod Settings page shows, in each state a device can be in.
final class PlayerSettingsValuesTests: XCTestCase {
    private typealias Values = PlayerSettingsValues
    private let utc = TimeZone(identifier: "UTC")!
    /// 24 Dec 2026, 12:00 UTC.
    private let christmasEve = Date(timeIntervalSince1970: 1_798_113_600)
    private let choose = DevicePageKey(title: "Choose…", action: .chooseRoot, isOn: true)

    private func firmware(_ config: String = "", _ target: String? = "ipodvideo", _ version: String? = "-261223",
                          flavour: RockboxFlavour = .podBox, layout: Int? = 5, unreadable: Bool = false) -> DeviceFirmware {
        DeviceFirmware(flavour: flavour, layout: layout, build: RockboxBuildInfo(target: target, version: version),
                       config: PodBoxConfig(defaultConfig: nil, config: config, isUnreadable: unreadable))
    }

    private func device(connected: Bool = true, matched: Bool = true, isIPod: Bool = true) -> DeviceOverviewFacts {
        DeviceOverviewFacts(kind: isIPod ? .rockboxIPod : .sdCard, deviceName: "IPOD", isConnected: connected,
                            isMatchedByUUID: matched)
    }

    private func values(_ firmware: DeviceFirmware?, isIPod: Bool = true,
                        _ change: (inout DeviceOverviewFacts) -> Void = { _ in }) -> Values {
        var device = device(isIPod: isIPod)
        change(&device)
        return Values(PlayerSettingsFacts(device: device, firmware: firmware), timeZone: utc)
    }

    private func rows(_ values: Values) -> [Values.Row] { values.groups.flatMap(\.rows) }

    private func row(_ id: String, in values: Values, line: UInt = #line) throws -> Values.Row {
        try XCTUnwrap(rows(values).first { $0.id == id }, id, line: line)
    }

    /// The row of the setting that `line` is about.
    private func row(_ line: String, _ target: String? = "ipodvideo", _ version: String? = "-261223") throws -> Values.Row {
        try row(String(line.prefix { $0 != ":" }), in: values(firmware(line, target, version)))
    }

    // MARK: Values

    func testValuesInPlainWords() throws {
        for (line, words) in [
            ("volume limit: -5", "−5 dB"), ("volume limit: 6", "+6 dB"), ("volume limit: 0", "0 dB"),
            ("volume adjustment mode: direct", "The same number of dB per step"),
            ("volume adjustment mode: perceptual", "Steps that sound equally big"), ("eq enabled: on", "On"),
            ("sound profile: Sennheiser", "Sennheiser"), ("eq headphone correction: Sennheiser HD 600.txt", "Sennheiser HD 600"),
            ("replaygain type: track shuffle", "Per song when shuffling"), ("replaygain type: off", "Off"),
            ("dock and car sound: same", "Same sound as headphones"), ("crossfade: auto track change", "When a song ends by itself"),
            ("hearing correction: medium", "Medium"), ("bass: 15", "+15 dB"), ("treble: -3", "−3 dB"),
            ("balance: 0", "In the middle"), ("balance: -20", "20% to the left"), ("balance: 100", "100% to the right"),
            ("channels: swap", "Left and right swapped"), ("channels: mono left", "Left channel only"),
            ("channels: mono right", "Right channel only"), ("crossfeed: virtual", "Like speakers in front of you"),
            ("theme: /.rockbox/themes/scrim.cfg", "scrim"), ("theme: scrim", "scrim"),
            ("font: /.rockbox/fonts/18-noto-sans.fnt", "18-noto-sans"), ("font: -", "The built-in one"),
            ("brightness: 20", "20 of 32"),
            ("backlight timeout: on", "Always"), ("backlight timeout: off", "Never"), ("backlight timeout: 90", "1 min 30 s"),
            ("backlight timeout: 0", "Always"), ("backlight timeout: -1", "Never"), ("backlight timeout: 30", "30 s"),
            ("backlight timeout: 5400", "1 h 30 min"),
            ("idle poweroff: 0", "Never"), ("idle poweroff: 10", "10 min"), ("idle poweroff: 60", "1 h"),
            ("lang: /.rockbox/langs/deutsch.lng", "Deutsch"),
            ("play log: last.fm", "On, also for Last.fm"),
            ("database scan paths: /", "The whole iPod"), ("database scan paths: /Music:/Podcasts/", "/Music, /Podcasts"),
            ("database scan paths: /<HDD0>/Music", "/Music"), ("database scan paths:", "No folder"),
            ("playlist catalog directory: /<HDD0>/Mixes", "/Mixes"),
            ("repeat: ab", "Between two marks"), ("autoresume enable: on", "On"), ("settings mode: everything", "Everything"),
        ] {
            XCTAssertEqual(try row(line).value, words, line)
        }
        XCTAssertEqual(try row("bass: 15", "ipod6g").value, "+1.5 dB")
        XCTAssertEqual(try row("treble: -105", "ipod6g").value, "−10.5 dB")
        XCTAssertEqual(try row("bass: 120", "ipod6g").value, "+12 dB")
        XCTAssertEqual(try row("volume limit: 12", "ipod6g").value, "+12 dB")
        XCTAssertEqual(try row("brightness: 20", "ipod6g").value, "20 of 63")
        XCTAssertEqual(try row("bass: 15", "erosqnative").value, "+15 dB", "whole dB on every PodBox player but the Classic")
        XCTAssertEqual(try row("lang", in: values(firmware())).value, "English")
        XCTAssertEqual(try row("theme", in: values(firmware())).value, "None")
        XCTAssertEqual(try row("database scan paths", in: values(firmware("database scan paths: /"), isIPod: false) {
            $0.kind = .sdCard
        }).value, "The whole device")
    }

    func testAMissingLineIsTheDefaultOfThatBuild() throws {
        func limit(_ target: String?, _ version: String?) throws -> Values.Row {
            try row("volume limit", in: values(firmware("", target, version)))
        }
        for (target, version, value) in [("ipodvideo", "-261130", "+6 dB"), ("ipod6g", "-261130", "+12 dB"),
                                         ("ipod6g", "abc1234-261225", "0 dB")] {
            let row = try limit(target, version)
            XCTAssertEqual(row.value, value)
            XCTAssertEqual(row.mark, .usual)
        }
        for (target, version) in [("ipodvideo", "-261113"), ("ipodvideo", nil), ("ipodvideo", "v4.0"),
                                  ("ipod4g", "-261223"), (nil, "-261223")] as [(String?, String?)] {
            let row = try limit(target, version)
            XCTAssertEqual(row.value, "Not changed", "\(target ?? "") \(version ?? "")")
            XCTAssertEqual(row.mark, .notChanged)
        }
        // What the player writes only because it differs is a change there too.
        XCTAssertEqual(try row("volume limit: 0", "ipodvideo", "-270101").mark, .changed)
    }

    func testALineThatSaysTheDefaultIsNotAChange() throws {
        for line in ["eq enabled: off", "volume limit: 0", "backlight timeout: 15", "font: -", "database scan paths: /",
                     "lang: /.rockbox/langs/english.lng", "playlist catalog directory: /<HDD0>/Playlists/",
                     // The iPod's own reset leaves it empty, which it reads as its default.
                     "playlist catalog directory:"] {
            XCTAssertEqual(try row(line).mark, .usual, line)
        }
        XCTAssertEqual(try row("playlist catalog directory:").value, "/Playlists")
        XCTAssertEqual(try row("eq enabled: on").mark, .changed)
    }

    /// `themes/default-config.cfg` on a new PodBox, which it then writes into its own file.
    func testWhatANewPodBoxStartsWithIsNoChange() throws {
        let firsts = ["theme: /.rockbox/themes/scrim.cfg", "font: /.rockbox/fonts/18-noto-sans.fnt", "dynamic colors: on",
                      "database artist art: on", "database album art: on", "replaygain type: off"]
        for line in firsts {
            // The file stays when PodBox is updated, so a later build does not matter.
            for version in ["-261114", "-261225", "-270101", nil] {
                XCTAssertEqual(try row(line, "ipod6g", version).mark, .usual, "\(line) \(version ?? "")")
            }
            XCTAssertEqual(try row(line, "ipodvideo", "-261113").mark, .changed, "\(line): not read")
            XCTAssertEqual(try row(line, "ipodcolor").mark, .changed, "\(line): others start with other themes")
        }
        XCTAssertEqual(try row("theme: scrim").value, "scrim")
        for line in ["theme: /.rockbox/themes/scrim160.cfg", "font: /.rockbox/fonts/20-noto-sans.fnt", "database album art: off",
                     "replaygain type: album"] {
            XCTAssertEqual(try row(line).mark, .changed, line)
        }
        // Without the line it is at its built-in default, which is as usual.
        XCTAssertEqual(try row("replaygain type", in: values(firmware())).mark, .usual)
        XCTAssertEqual(try row("replaygain type", in: values(firmware("replaygain type: off", flavour: .stockRockbox, layout: nil))).mark,
                       .changed)
    }

    /// A choice it has no word for leaves the setting at what it was.
    func testAWordTheIPodDoesNotKnowLeavesItsDefault() throws {
        for (line, words) in [("crossfeed: later", "Off"), ("eq enabled: On", "Off"), ("repeat: forever", "Off"),
                              ("volume adjustment mode: ", "Steps that sound equally big")] {
            let row = try row(line)
            XCTAssertEqual(row.value, words, line)
            XCTAssertEqual(row.mark, .usual, line)
        }
        // A newer PodBox, another firmware and a build with no date may know more words than CrateDigger.
        for version in ["-270101", nil] {
            XCTAssertEqual(try row("crossfeed: later", "ipodvideo", version).value, "later")
        }
        let rockbox = values(firmware("crossfeed: later", flavour: .stockRockbox, layout: nil))
        XCTAssertEqual(try row("crossfeed", in: rockbox).value, "later")
        XCTAssertEqual(try row("crossfeed", in: rockbox).mark, .changed)
        // A later line it does not know leaves the earlier one.
        XCTAssertEqual(try row("replaygain type", in: values(firmware("replaygain type: album\nreplaygain type: loud"))).value,
                       "Per album")
        XCTAssertEqual(try row("eq enabled", in: values(firmware("eq enabled: on\neq enabled: yes"))).value, "On")
    }

    /// It reads a number as far as it goes, and holds all but the sound settings to their range.
    func testNumbersAreReadAsTheIPodReadsThem() throws {
        for (line, words) in [
            ("brightness: 99", "32 of 32"), ("brightness: bright", "1 of 32"), ("idle poweroff: 99999999999999999999", "1 h"),
            ("idle poweroff: -3", "Never"), ("volume limit: 40", "+6 dB"), ("volume limit: -200", "−90 dB"),
            ("loudness reference: 20\nloudness: on", "+6 dB"), ("backlight timeout: -7", "Never"),
            ("backlight timeout: soon", "Always"), ("balance: 1.5", "1% to the right"), ("balance: 500", "500% to the right"),
            ("bass: 30", "+30 dB"), ("treble: loud", "0 dB"), ("bass:", "0 dB"),
        ] {
            let id = String(line.prefix { $0 != ":" })
            let name = line.contains("loudness reference") ? "loudness reference" : id
            XCTAssertEqual(try row(name, in: values(firmware(line))).value, words, line)
        }
        for (line, words) in [("brightness: 99", "63 of 63"), ("volume limit: 40", "+12 dB"), ("volume limit: -200", "−60 dB")] {
            XCTAssertEqual(try row(line, "ipod6g").value, words, line)
        }
        XCTAssertEqual(try row("brightness: 99", "ipodvideo", "-270101").value, "99", "its range may be another")
    }

    func testAValueIsShownSoThatItCanBeRead() throws {
        for (line, words) in [("sound profile: **bold** [link](https://example.com)", "**bold** [link](https://example.com)"),
                              ("sound profile: Lo\u{7}ud\u{202E}er now", "Louder now")] {
            XCTAssertEqual(try row(line).value, words, line)
        }
        XCTAssertEqual(try row("sound profile: " + String(repeating: "a", count: 60)).value, String(repeating: "a", count: 60))
        XCTAssertEqual(try row("sound profile: " + String(repeating: "a", count: 5_000)).value,
                       String(repeating: "a", count: 59) + "…")
        XCTAssertNil(rows(values(firmware("sound profile: \u{7}"))).first { $0.id == "sound profile" }, "nothing is left of it")
    }

    /// Nothing is known of how another firmware's player counts its decibels.
    func testOnAPlayerThatIsNotKnownNoUnitIsGuessed() throws {
        func value(_ line: String) throws -> String {
            let found = values(firmware(line, "sansaclipzip", flavour: .stockRockbox, layout: nil))
            return try row(String(line.prefix { $0 != ":" }), in: found).value
        }
        XCTAssertEqual(try value("bass: 15"), "Turned up")
        XCTAssertEqual(try value("treble: -15"), "Turned down")
        XCTAssertEqual(try value("bass: 0"), "0 dB")
        XCTAssertEqual(try value("volume limit: -60"), "Below full volume")
        XCTAssertEqual(try value("volume limit: 6"), "Above full volume")
        XCTAssertEqual(try value("volume limit: 0"), "0 dB")
    }

    // MARK: Kept from an earlier PodBox

    /// CrateDigger writes an older build's defaults into the file when it updates it.
    func testAnOlderDefaultIsNoChange() throws {
        let kept = "Kept from your earlier PodBox."
        for change in FirmwareDefaults.podBox {
            let line = "\(change.setting): \(change.oldValue)"
            for version in ["-261223", "-270101", nil] {
                let row = try row(line, "ipodvideo", version)
                XCTAssertEqual(row.mark, .usual, "\(line) \(version ?? "")")
                XCTAssertEqual(row.note, kept, line)
            }
            // CrateDigger installs on the iPod Video only, so nothing was written for another.
            XCTAssertEqual(try row(line, "ipod6g").mark, .changed, line)
            XCTAssertNil(try row(line, "ipod6g").note, line)
            let rockbox = values(firmware(line, flavour: .stockRockbox, layout: nil))
            XCTAssertNil(rows(rockbox).first { $0.id == change.setting }?.note, line)
        }
        // On a build from before the default changed it is simply the default.
        XCTAssertNil(try row("volume limit: 6", "ipodvideo", "-261130").note)
        XCTAssertEqual(try row("volume limit: -5").mark, .changed)
        let other = values(firmware("volume limit: 6")) { $0.kind = .sdCard }
        XCTAssertEqual(try row("volume limit", in: other).mark, .changed, "no iPod, so nothing was installed")
    }

    // MARK: A PodBox newer than the table

    func testANewerPodBoxKeepsTheLastKnownDefaults() throws {
        let newer = values(firmware("eq enabled: on", "ipodvideo", "-270101"))
        XCTAssertEqual(try row("volume limit", in: newer).value, "0 dB")
        XCTAssertEqual(try row("volume limit", in: newer).mark, .usual)
        XCTAssertFalse(rows(newer).contains { $0.mark == .notChanged })
        XCTAssertEqual(newer.newerNote, "This PodBox is newer than the one CrateDigger knows. Where the iPod's settings "
            + "do not say, this is what PodBox of 25 Dec 2026 starts with.")
        XCTAssertEqual(newer.source, "Menus as in PodBox of 25 Dec 2026. A menu may have moved since.")
        XCTAssertNil(values(firmware()).newerNote)
        XCTAssertNil(values(firmware("", "ipodvideo", nil)).newerNote)
        XCTAssertNil(values(firmware("", "erosqnative", "-270101")).newerNote, "its defaults are not known")
        XCTAssertNil(values(firmware("", flavour: .stockRockbox, layout: nil)).newerNote)
    }

    // MARK: Notes under a value

    func testSomeValuesSayWhatTheyMean() throws {
        XCTAssertEqual(try row("volume limit", in: values(firmware())).note, "0 dB is full volume.")
        XCTAssertNil(try row("volume limit: -5").note)
        XCTAssertEqual(try row("crossfeed", in: values(firmware())).note,
                       "Mixes a little of each side into the other, so headphones sound more like speakers.")
    }

    // MARK: Which rows

    func testAHiddenRowSaysHowToShowIt() throws {
        let standard = values(firmware())
        XCTAssertTrue(try row("play log", in: standard).isHiddenInMenus)
        XCTAssertFalse(try row("eq enabled", in: standard).isHiddenInMenus)
        XCTAssertEqual(standard.menuNote, "The iPod hides some of these. To see them there, choose "
            + "Settings ▸ Settings Mode ▸ Everything first.")
        let everything = values(firmware("settings mode: everything"))
        XCTAssertFalse(rows(everything).contains(where: \.isHiddenInMenus))
        XCTAssertNil(everything.menuNote(for: everything.groups))
        XCTAssertNil(everything.menuNote)
    }

    func testTheHiddenRowsAreOnlySpokenOfWhileOneIsShown() {
        let found = values(firmware())
        XCTAssertEqual(found.menuNote(for: found.filtered("logging", onlyChanged: false)), found.menuNote)
        XCTAssertNil(found.menuNote(for: found.filtered("bright", onlyChanged: false)))
        XCTAssertEqual(found.hiddenHint, "The iPod hides this one.")
    }

    func testHearingCorrectionAndReferenceAreOnlyThereWhenTheMenuHasThem() throws {
        func ids(_ config: String) -> [String] { rows(values(firmware(config))).map(\.id) }
        let optional: Set = ["hearing correction", "loudness reference", "sound profile", "eq headphone correction"]
        XCTAssertTrue(optional.isDisjoint(with: ids("")))
        XCTAssertTrue(optional.isDisjoint(with: ids("hearing correction: off\nloudness: off\nloudness reference: -20")))
        XCTAssertTrue(ids("hearing correction: light").contains("hearing correction"))
        let reference = try row("loudness reference", in: values(firmware("loudness: on")))
        XCTAssertEqual(reference.value, "−10 dB")
        XCTAssertEqual(reference.mark, .usual)
        XCTAssertTrue(ids("sound profile: Car").contains("sound profile"))
    }

    /// The H2 and the greyscale iPods lack some, and the source for them was not compared.
    func testOnAnotherModelNothingIsSaidOfWhatItMayNotHave() throws {
        let mayLack: Set = ["dock and car sound", "dynamic colors", "idle poweroff"]
        XCTAssertTrue(mayLack.isDisjoint(with: rows(values(firmware("", "ipod4g"))).map(\.id)))
        XCTAssertTrue(mayLack.isSubset(of: rows(values(firmware())).map(\.id)))
        let sleep = try row("idle poweroff: 20", "erosqnative")
        XCTAssertEqual(sleep.value, "20 min")
        XCTAssertEqual(sleep.path, [])
        XCTAssertEqual(try row("play log", in: values(firmware("", "erosqnative"))).path,
                       ["Settings", "Playback Settings", "Logging"])
    }

    func testOtherFirmwaresGetNamesAndValuesOnly() throws {
        let config = "play log: on\nbacklight timeout: on\ntheme: x\nplaylist engine: on\nsettings mode: everything"
        for flavour in [RockboxFlavour.stockRockbox, .unknownRockbox] {
            let found = values(firmware(config, flavour: flavour, layout: nil))
            XCTAssertNil(found.message)
            XCTAssertEqual(Set(rows(found).map(\.id)), Set(PlayerSettingsTable.settings.filter(\.isInRockbox).map(\.id)))
            for row in rows(found) {
                XCTAssertEqual(row.path, [], row.id)
                XCTAssertFalse(row.isHiddenInMenus, row.id)
                XCTAssertNil(row.note, row.id)
                XCTAssertNotEqual(row.mark, .usual, row.id)
            }
            XCTAssertEqual(try row("play log", in: found).value, "On")
            XCTAssertEqual(try row("play log", in: found).mark, .changed)
            XCTAssertEqual(try row("eq enabled", in: found).value, "Not changed")
            XCTAssertEqual(found.lead, "To change one, open Settings there.")
            XCTAssertNil(found.menuNote)
            XCTAssertNil(found.source)
            XCTAssertEqual(found.groups.map(\.title), ["Sound", "Look and power", "Music and plays"])
        }
    }

    func testChangedAndFilter() {
        let found = values(firmware("eq enabled: on\nlang: /.rockbox/langs/français.lng\nplay log: off"))
        func ids(_ text: String, onlyChanged: Bool = false) -> [String] {
            found.filtered(text, onlyChanged: onlyChanged).flatMap(\.rows).map(\.id)
        }
        XCTAssertEqual(found.filtered("", onlyChanged: false), found.groups)
        XCTAssertEqual(found.filtered("  ", onlyChanged: false), found.groups)
        XCTAssertEqual(ids("", onlyChanged: true), ["eq enabled", "lang", "play log"])
        XCTAssertEqual(ids("BRIGHT"), ["brightness"], "by name")
        XCTAssertEqual(ids("FRANCAIS"), ["lang"], "by value")
        XCTAssertEqual(ids("spatial"), ["crossfeed"], "by path")
        XCTAssertEqual(ids("playback ▸ logging"), [])
        XCTAssertEqual(ids("playback settings ▸ logging"), ["play log"])
        XCTAssertEqual(found.filtered("spatial", onlyChanged: false).map(\.title), ["Sound"], "a group left empty is gone")
        XCTAssertEqual(ids("spatial", onlyChanged: true), [])
        XCTAssertTrue(found.filtered("nothing has this", onlyChanged: false).isEmpty)
    }

    func testTheFilterReadsTheNotesToo() {
        let found = values(firmware("play log: off")) { $0.notes = [PodBoxNote(kind: .playLogOff, text: "Plays are lost.")] }
        func ids(_ text: String) -> [String] { found.filtered(text, onlyChanged: false).flatMap(\.rows).map(\.id) }
        XCTAssertEqual(ids("like speakers"), ["crossfeed"])
        XCTAssertEqual(ids("plays are lost"), ["play log"])
        XCTAssertEqual(ids("Manage ▸ Set As"), ["playlist catalog directory"])
    }

    func testNothingFoundIsSaid() {
        let found = values(firmware())
        XCTAssertNil(found.nothingFound("", onlyChanged: false))
        XCTAssertNil(found.nothingFound("bright", onlyChanged: false))
        XCTAssertEqual(found.nothingFound(" ", onlyChanged: true), "Nothing is changed on this iPod.")
        XCTAssertEqual(found.nothingFound(" xyz ", onlyChanged: false), "Nothing matches “xyz”.")
        XCTAssertEqual(found.nothingFound("bright", onlyChanged: true), "Nothing that was changed matches “bright”.")
        XCTAssertNil(values(nil).nothingFound("xyz", onlyChanged: true), "the message says why there is nothing")
    }

    func testTheGroupsShareTheColumns() {
        func titles(_ groups: [Values.Group], _ count: Int) -> [[String]] {
            values(firmware()).columns(groups, count: count).map { $0.map(\.title) }
        }
        let found = values(firmware())
        XCTAssertEqual(titles(found.groups, 3), [["Sound"], ["Look and power", "Menus"], ["Music and plays"]])
        XCTAssertEqual(titles(found.groups, 2), [["Sound", "Menus"], ["Look and power", "Music and plays"]])
        XCTAssertEqual(titles(found.groups, 1), [found.groups.map(\.title)])
        // A few that were found stay as wide as they were.
        XCTAssertEqual(titles(found.filtered("playback", onlyChanged: false), 3), [["Sound"], ["Music and plays"], []])
        XCTAssertEqual(titles([], 2), [[], []])
    }

    /// By how tall they are drawn, not by how many rows they have.
    func testAColumnOfTallRowsGetsFewerGroups() {
        func group(_ title: String, rows: Int, note: String? = nil) -> Values.Group {
            Values.Group(title: title, rows: (0..<rows).map {
                Values.Row(id: "\(title)\($0)", name: "Name", value: "On", mark: .usual, path: [], isHiddenInMenus: false,
                           note: note)
            })
        }
        let groups = [group("Tall", rows: 3, note: String(repeating: "words ", count: 60)), group("Short", rows: 5),
                      group("Last", rows: 1)]
        XCTAssertEqual(values(firmware()).columns(groups, count: 2).map { $0.map(\.title) }, [["Tall"], ["Short", "Last"]])
    }

    // MARK: Around the rows

    func testAdviceStandsInItsRow() throws {
        let found = values(firmware("play log: off")) {
            $0.notes = [PodBoxNote(kind: .playLogOff, text: "The log is off."), PodBoxNote(kind: .musicNotScanned, text: "Not scanned.")]
        }
        XCTAssertEqual(found.advice(for: try row("play log", in: found)), "The log is off.")
        // The row's value names the folders already.
        XCTAssertEqual(found.advice(for: try row("database scan paths", in: found)),
                       "Your music folder is not scanned, so your music will not appear.")
        XCTAssertNil(found.advice(for: try row("shuffle", in: found)))
        // Each has a row to stand in.
        let ids = Set(rows(values(firmware())).map(\.id))
        for kind in PodBoxNote.Kind.allCases where DeviceNotePlaces.pages(kind)[0] == .settings {
            XCTAssertTrue(ids.contains(try XCTUnwrap(DeviceNotePlaces.setting(kind))), kind.rawValue)
        }
    }


    func testTheLinesAroundTheRows() {
        let found = values(firmware())
        XCTAssertEqual(found.title, "Set on the iPod itself")
        XCTAssertEqual(values(nil, isIPod: false).title, "Set on the device itself")
        XCTAssertEqual(found.lead, "You change these on the iPod. Open Settings there and follow the line under each one.")
        XCTAssertEqual(found.updateLine, "An update keeps your EQ presets and the themes you added. Another firmware has its own; "
            + "yours are there again when you switch back.")
        XCTAssertEqual(found.source, "Menus as in PodBox of 25 Dec 2026.")
        XCTAssertNil(found.message)
        XCTAssertEqual(values(firmware("", "erosqnative", "-261226")).source, "Menus as in PodBox of 25 Dec 2026. "
            + "This PodBox is newer than the one CrateDigger knows, so a menu may have moved.")
        XCTAssertEqual(values(firmware("", "ipodvideo", nil)).source, "Menus as in PodBox of 25 Dec 2026.")
    }

    /// Only where CrateDigger is the one that would update it.
    func testWhatAnUpdateKeepsIsSaidOnlyWhereCrateDiggerInstalls() {
        XCTAssertNotNil(values(firmware("", flavour: .stockRockbox, layout: nil)).updateLine)
        for target in ["ipod6g", "erosqnative", nil] as [String?] {
            XCTAssertNil(values(firmware("", target)).updateLine, target ?? "no model")
        }
        XCTAssertNil(values(firmware()) { $0.kind = .sdCard }.updateLine)
        XCTAssertNil(values(nil).updateLine)
    }

    private func assertNothing(_ values: Values, says text: String, key: DevicePageKey? = nil, line: UInt = #line) {
        XCTAssertEqual(values.groups, [], line: line)
        XCTAssertNil(values.menuNote, line: line)
        XCTAssertNil(values.source, line: line)
        XCTAssertNil(values.updateLine, line: line)
        XCTAssertEqual(values.message, DevicePageMessage(text: text, key: key), line: line)
    }

    func testAnUnreadableFileShowsNoValues() {
        let text = "CrateDigger could not read the settings on this iPod. Eject the iPod and let it start once, then connect it again."
        assertNothing(values(firmware(unreadable: true)), says: text)
        assertNothing(values(firmware(flavour: .stockRockbox, layout: nil, unreadable: true)), says: text)
    }

    func testOneNotStartedYetShowsNoValues() {
        assertNothing(values(firmware("theme: scrim", layout: nil)), says: "PodBox has not started on this iPod yet. "
            + "Eject the iPod and let it start once, then connect it again.")
    }

    func testWithoutAFirmwareItSaysWhy() {
        func actions(_ situation: FirmwareSituation?) -> FirmwareActions {
            .available(installs: [], record: nil, previous: [], copies: [], situation: situation, passed: [],
                       isMatchedByUUID: true, isIPod: true)
        }
        assertNothing(values(nil), says: "CrateDigger is still looking at your iPod.")
        assertNothing(values(nil) { $0.firmwareActions = actions(nil) }, says: FirmwareText.couldNotLook(isIPod: true))
        assertNothing(values(nil) { $0.firmwareActions = actions(.calm) },
                      says: "This iPod has no Rockbox or PodBox in place, so there are no settings to show.")
        // The folder is away, so what was read before is not in use.
        var away = FirmwareSituation.Found(hasLive: false)
        away.parked = [FirmwareFolderName.away.name]
        assertNothing(values(firmware("eq enabled: on")) { $0.firmwareActions = actions(.decide(away, record: nil)) },
                      says: "You are checking this iPod, so its firmware folder is away. Its settings are here again once "
                          + "the folder is back.")
    }

    /// The firmware in place may be another one a moment later.
    func testNothingIsShownWhileFirmwareWorkHasIt() {
        assertNothing(values(firmware("eq enabled: on")) { $0.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false) },
                      says: "The iPod's firmware is being changed. Keep it plugged in; this page works again afterwards.")
    }

    func testOneKnownByItsNameIsStillRead() throws {
        let found = values(firmware("eq enabled: on")) { $0.isMatchedByUUID = false }
        XCTAssertEqual(found.message?.key, choose)
        XCTAssertEqual(try row("eq enabled", in: found).value, "On")
    }

    func testUnplugged() throws {
        var away = device(connected: false, matched: false)
        func values() -> Values { Values(PlayerSettingsFacts(device: away, firmware: nil), timeZone: utc) }
        assertNothing(values(), says: "Your iPod is not connected. Connect it to see what is set on it.")

        away.lastSeen.noteSettings(of: firmware("eq enabled: on", "ipod6g", "-261130"), at: christmasEve, volumeUUID: "A")
        let seen = values()
        XCTAssertEqual(seen.message, DevicePageMessage(text: "Your iPod is not connected. Last seen 24 Dec.", key: nil))
        XCTAssertEqual(try row("eq enabled", in: seen).value, "On")
        XCTAssertEqual(try row("volume limit", in: seen).value, "+12 dB")
        XCTAssertNotNil(seen.source)

        away.hasPlace = false
        XCTAssertEqual(values().message, DevicePageMessage(text: "CrateDigger does not know which disk your iPod is yet.",
                                                           key: choose))
    }

    func testNotesSitOnTheirPage() {
        let firmware = firmware("play log: off\ndatabase scan paths: /Podcasts")
        let notes = PodBoxAdvisor.deviceNotes(catalog: [], firmware: firmware, musicSubpath: "Music",
                                              volumeRoot: URL(fileURLWithPath: "/FakePodForNotes"))
        let macFiles = PodBoxNote(kind: .macFiles, text: "Elsewhere.")
        let live = values(firmware) { $0.notes = notes + [macFiles] }
        XCTAssertEqual(Set(live.notes.map(\.kind)), [.playLogOff, .musicNotScanned])
        XCTAssertTrue(live.notes.allSatisfy { $0.menuPath?.hasPrefix("Settings ▸ ") == true })

        var away = device(connected: false)
        away.lastSeen.connected = .init(.init(model: "iPod Video", firmwareName: "PodBox", firmwareBuildDay: nil,
                                              otherFirmwares: [], hasRockboxFolder: true, hasFirmwareCopy: false,
                                              hasUnfinishedFirmware: false, videoLimit: nil, notes: notes),
                                        at: christmasEve, volumeUUID: "A")
        XCTAssertEqual(Values(PlayerSettingsFacts(device: away, firmware: nil)).notes.count, 2)
    }

    func testNoWordOfTheDevelopers() {
        let changed = "loudness: on\nhearing correction: light\nsound profile: Car\neq headphone correction: A.txt"
        var texts: [String] = []
        var all: [Values] = []
        for isIPod in [true, false] {
            for flavour in [RockboxFlavour.podBox, .stockRockbox] {
                all += [values(firmware(changed, flavour: flavour), isIPod: isIPod),
                        values(firmware("", "erosqnative", "-270101", flavour: flavour), isIPod: isIPod),
                        values(firmware(flavour: flavour, layout: nil), isIPod: isIPod),
                        values(firmware(flavour: flavour, unreadable: true), isIPod: isIPod)]
            }
            all += [values(nil, isIPod: isIPod), values(nil, isIPod: isIPod) { $0.isConnected = false }]
            for found in all {
                let lines = [found.message?.text, found.lead, found.menuNote, found.hiddenHint as String?, found.newerNote,
                             found.updateLine, found.source].compactMap { $0 }
                    + rows(found).flatMap { [$0.name, $0.value, $0.note ?? ""] }
                if !isIPod { XCTAssertFalse(lines.contains { $0.contains("iPod") }, lines.joined(separator: "\n")) }
                texts += lines
            }
            all = []
        }
        // Every word the table knows, whatever a file says.
        for setting in PlayerSettingsTable.settings {
            guard case .choice(let words) = setting.wording else { continue }
            texts += words.values
        }
        XCTAssertGreaterThan(texts.count, 200)
        for text in Set(texts) {
            for word in ["cfg", "replaygain", "crossfeed type", "config", "boot"] {
                XCTAssertFalse(text.lowercased().contains(word), text)
            }
        }
    }

    #if DEBUG
    func testEverySampleShowsItsState() {
        func values(_ sample: PlayerSettingsSample) -> Values { Values(sample.facts) }
        for sample in PlayerSettingsSample.allCases {
            let isEmpty = [.unreadable, .notStarted, .neverSeen].contains(sample)
            XCTAssertEqual(values(sample).groups.isEmpty, isEmpty, sample.rawValue)
            XCTAssertEqual(values(sample).message != nil, isEmpty || sample == .unplugged, sample.rawValue)
        }
        XCTAssertFalse(values(.changed).filtered("", onlyChanged: true).isEmpty)
        XCTAssertTrue(values(.usual).filtered("", onlyChanged: true).isEmpty)
        XCTAssertNil(values(.everything).menuNote)
        XCTAssertNotNil(values(.newer).newerNote)
        XCTAssertTrue(rows(values(.changed)).contains { $0.note == "Kept from your earlier PodBox." })
        XCTAssertNil(values(.rockbox).source)
    }
    #endif
}
