import CryptoKit
import XCTest
@testable import CrateDiggerCore

/// A firmware folder, a package and themes made of literals, and the plan that
/// comes of them.
private struct Planned {
    let old: [String: Data]
    let tree: FirmwareTree
    let zip: FirmwareZip
    let package: FirmwarePackage
    let themes: [FirmwareTheme]
    let plan: FirmwareInstallPlan

    var paths: [String] { plan.items.map(\.path) }

    func origin(_ path: String) -> FirmwareInstallPlan.Origin? {
        plan.items.first { $0.path == path }?.origin
    }

    /// What the installer would write there.
    func bytes(_ path: String) throws -> Data? {
        guard let item = plan.items.first(where: { $0.path == path }) else { return nil }
        switch item.origin {
        case .old(let from): return old[from]
        case .package(let index): return try zip.contents(of: package.files[index].entry)
        case let .theme(theme, file):
            return try themes[theme].zip.contents(of: themes[theme].files[file].entry)
        case .text(let data): return data
        }
    }

    func text(_ path: String) throws -> String? {
        try bytes(path).map { String(decoding: $0, as: UTF8.self) }
    }
}

private enum Make {
    static let date = Date(timeIntervalSince1970: 1_700_000_000)

    static func info(_ day: String) -> String { "Target: ipodvideo\nVersion: \(day)\n" }

    static func tree(_ files: [String: Data], folders: [String] = []) -> FirmwareTree {
        var all = Set(folders)
        for path in files.keys {
            var parts = path.split(separator: "/").map(String.init)
            while parts.count > 1 {
                parts.removeLast()
                all.insert(parts.joined(separator: "/"))
            }
        }
        return FirmwareTree(files: files.map {
            FirmwareTree.File(path: $0.key, size: Int64($0.value.count), modified: date)
        }, folders: Array(all))
    }

    /// `extra` is laid over the files every package must have.
    static func package(_ extra: [String: String] = [:], folders: [String] = []) throws
        -> (FirmwareZip, FirmwarePackage) {
        var files: [String: Data] = [
            "rockbox-info.txt": Data(info("-261223").utf8),
            "rockbox.ipod": RockboxImageTests.image(),
        ]
        for name in ["mpa", "aac", "alac", "flac", "vorbis"] {
            files["codecs/\(name).codec"] = FirmwareFixtures.codec()
        }
        for (path, text) in extra { files[path] = Data(text.utf8) }
        let items = folders.map { ZipMaker.Item(".rockbox/\($0)/") }
            + files.sorted { $0.key < $1.key }.map { ZipMaker.Item(".rockbox/\($0.key)", $0.value) }
        let zip = try FirmwareZip(data: ZipMaker.zip(items))
        return (zip, try FirmwarePackage(zip: zip, target: "ipodvideo"))
    }

    static func theme(_ name: String, _ files: [String: String] = [:]) throws -> FirmwareTheme {
        var all = files
        if !all.keys.contains(where: { FirmwareTree.key($0) == FirmwareTree.key("themes/\(name).cfg") }) {
            all["themes/\(name).cfg"] = "theme's own \(name)"
        }
        let items = all.sorted { $0.key < $1.key }.map { ZipMaker.Item(".rockbox/\($0.key)", $0.value) }
        return try FirmwareTheme(name: name, zip: FirmwareZip(data: ZipMaker.zip(items)))
    }

    static func planned(_ old: [String: String], folders: [String] = [], package extra: [String: String] = [:],
                        packageFolders: [String] = [], themes: [FirmwareTheme] = [],
                        defaults: [ChangedDefault] = FirmwareDefaults.podBox) throws -> Planned {
        let bytes = old.mapValues { Data($0.utf8) }
        let tree = tree(bytes, folders: folders)
        let (zip, package) = try package(extra, folders: packageFolders)
        let configs = Dictionary(uniqueKeysWithValues:
            FirmwareInstallPlan.filesToRead(in: tree).map { ($0, bytes[$0]!) })
        let plan = try FirmwareInstallPlan.update(old: tree, package: package, themes: themes,
                                                  configs: configs, defaults: defaults)
        return Planned(old: bytes, tree: tree, zip: zip, package: package, themes: themes, plan: plan)
    }
}

final class FirmwareInstallPlanTests: XCTestCase {
    // MARK: - The rules

    func testTheOldFolderComesAlongAndThePackageIsLaidOver() throws {
        let made = try Make.planned(
            ["rockbox.ipod": "old image", "my notes.txt": "mine", "docs/help.txt": "old help"],
            package: ["docs/help.txt": "new help", "docs/more.txt": "more"])

        XCTAssertEqual(made.origin("my notes.txt"), .old("my notes.txt"))
        XCTAssertEqual(try made.text("docs/help.txt"), "new help")
        XCTAssertEqual(try made.text("docs/more.txt"), "more")
        XCTAssertEqual(try made.bytes("rockbox.ipod"), RockboxImageTests.image())
        XCTAssertEqual(made.paths, made.paths.sorted { FirmwareTree.key($0) < FirmwareTree.key($1) })
        for item in made.plan.items {
            XCTAssertEqual(item.size, Int64(try XCTUnwrap(made.bytes(item.path)).count), item.path)
        }
    }

    func testDecodersAndToolsComeFromThePackageAlone() throws {
        let old = ["codecs/old.codec": "old", "Codecs/mpa.codec": "old", "tools/old.exe": "old"]
        let without = try Make.planned(old)
        XCTAssertEqual(without.paths.filter { $0.lowercased().hasPrefix("codecs/") }.count, 5)
        XCTAssertFalse(without.paths.contains("codecs/old.codec"))
        XCTAssertFalse(without.plan.folders.contains("tools"))
        XCTAssertEqual(without.plan.notes, ["This firmware comes without the tools folder, so yours stays "
                                            + "with the previous one."])

        let with = try Make.planned(old, package: ["tools/new.exe": "new"])
        XCTAssertEqual(with.paths.filter { $0.hasPrefix("tools/") }, ["tools/new.exe"])
        XCTAssertEqual(with.plan.notes, [])
        XCTAssertEqual(try Make.planned([:]).plan.notes, [])
    }

    func testTheReceiptIsNotCarriedOver() throws {
        let made = try Make.planned([FirmwareReceipt.fileName: "{}"])
        XCTAssertFalse(made.paths.contains(FirmwareReceipt.fileName))
        // Nor one a zip brings: the installer writes its own at that path.
        let brought = try Make.planned([:], package: ["CrateDigger.json": "{}"])
        XCTAssertFalse(brought.paths.contains { FirmwareTree.key($0) == FirmwareReceipt.fileName })
    }

    /// Every name that holds the owner's choices.
    private static let owners = [
        "themes/jive.usercfg", "themes/scrim.preferences", "config.cfg", "config.cfg.new", "config.cfg.old",
        ".resume.cfg", ".resume.cfg.new", ".resume.cfg.old", "fixed.cfg", ".playlist_control",
        ".playlist_control.old", "tagnavi_user.config", "tagnavi_custom.config", "langs/overrides.cfg",
        "sound-usb-dac.cfg", "sound-dock.cfg", "sound-bluetooth.cfg", "eq_fits.dat", "hearing.txt",
        "shortcuts.txt", "eqs/mine.cfg", "eqs/headphones/hd600.txt", "library/format.dat",
        "library/user/trim.txt", "logs/upgrade.log", "notes/a.txt", "games/scores/a.sco", "games/saves/a.sus",
        "games/options/spike.cfg", "games/data/cart/name.json", "sound/Car.cfg", "stations.dat", "keyremap.kmf",
        "bt_last.dat", "most-recent.bmark", "video/resume-00000001.dat", "cue/a.cue",
    ]

    func testTheOwnersFilesWin() throws {
        let brought = Dictionary(uniqueKeysWithValues: Self.owners.map { ($0, "brought") })
        let theme = try Make.theme("jive", brought.filter { $0.key.hasPrefix("themes/") })
        let kept = try Make.planned(Dictionary(uniqueKeysWithValues: Self.owners.map { ($0, "owner") }),
                                    package: brought, themes: [theme], defaults: [])
        for path in Self.owners {
            XCTAssertEqual(kept.origin(path), .old(path), path)
            XCTAssertEqual(try kept.text(path), "owner", path)
        }

        // What the owner does not have is laid as usual.
        let fresh = try Make.planned([:], package: brought, defaults: [])
        for path in Self.owners { XCTAssertEqual(try fresh.text(path), "brought", path) }
    }

    func testOnlyThoseNamesAreTheOwners() throws {
        let theirs = [
            "tagnavi.config", "trim.config", "default-config.cfg", "themes/scrim.cfg", "themes/sub/a.usercfg",
            "wps/a.preferences", "fonts/config.cfg", "docs/sound-dock.cfg", "sound-dock.txt", "games/spike.pbg",
            "langs/english.lng", "eqs.txt", "sound.cfg", "docs/stations.dat", "games/data.txt",
        ]
        let made = try Make.planned(Dictionary(uniqueKeysWithValues: theirs.map { ($0, "owner") }),
                                    package: Dictionary(uniqueKeysWithValues: theirs.map { ($0, "brought") }))
        for path in theirs { XCTAssertEqual(try made.text(path), "brought", path) }
    }

    func testTheOldSpellingIsKept() throws {
        let made = try Make.planned(
            ["Themes/Scrim.CFG": "old", "Fonts/a.fnt": "a", "Docs/Read Me.txt": "old",
             "wps/Caf\u{65}\u{301}.wps": "old"],
            package: ["themes/scrim.cfg": "new", "fonts/b.fnt": "b", "docs/read me.txt": "new",
                      "wps/caf\u{E9}.wps": "new"])

        XCTAssertEqual(try made.text("Themes/Scrim.CFG"), "new")
        XCTAssertEqual(try made.text("Fonts/b.fnt"), "b")
        XCTAssertEqual(try made.text("Docs/Read Me.txt"), "new")
        let wps = made.paths.filter { $0.hasPrefix("wps/") }
        XCTAssertEqual(wps.count, 1)
        XCTAssertEqual(Array(wps[0].unicodeScalars), Array("wps/Caf\u{65}\u{301}.wps".unicodeScalars))
        XCTAssertEqual(made.plan.folders.filter { $0.lowercased() == "fonts" }, ["Fonts"])
        XCTAssertFalse(made.plan.folders.contains("themes"))
    }

    func testAHalfSavedPreferencesFileCountsAsTheOwners() throws {
        let theme = try Make.theme("jive", ["themes/jive.preferences": "theme's"])
        let made = try Make.planned(
            ["Themes/jive.preferences.new": "cut off", "Themes/scrim.preferences.new": "cut off"],
            package: ["themes/scrim.preferences": "package's"], themes: [theme])

        XCTAssertFalse(made.paths.contains { $0.hasSuffix(".preferences") }, "\(made.paths)")
        XCTAssertEqual(try made.text("Themes/jive.preferences.new"), "cut off")
        XCTAssertEqual(try made.text("Themes/scrim.preferences.new"), "cut off")

        // Beside its file it is only a leftover, and the file is kept as ever.
        let both = try Make.planned(["themes/scrim.preferences": "owner", "themes/scrim.preferences.new": "x"],
                                    package: ["themes/scrim.preferences": "package's"])
        XCTAssertEqual(try both.text("themes/scrim.preferences"), "owner")
    }

    func testDatabaseIgnoreIsAlwaysThere() throws {
        let made = try Make.planned([:])
        XCTAssertEqual(made.origin("database.ignore"), .text(Data()))

        let owned = try Make.planned(["Database.Ignore": ""])
        XCTAssertEqual(owned.paths.filter { FirmwareTree.key($0) == "database.ignore" }, ["Database.Ignore"])
    }

    func testEmptyFoldersOfBothAreKept() throws {
        let made = try Make.planned([:], folders: ["eqs", "my stuff/inner", "my stuff", "codecs/sub", "tools"],
                                    packageFolders: ["backdrops", "EQS", "speech"])
        XCTAssertEqual(made.plan.folders, ["backdrops", "codecs", "eqs", "my stuff", "my stuff/inner", "speech"])
    }

    func testAFileWhereTheOtherSideHasAFolder() {
        func assertClash(_ path: String, line: UInt = #line, _ make: () throws -> Planned) {
            XCTAssertThrowsError(try make(), line: line) {
                XCTAssertEqual(($0 as? FirmwarePlanError), .clash(path), line: line)
            }
        }
        assertClash("docs") { try Make.planned(["docs": "a file"], package: ["docs/help.txt": "x"]) }
        assertClash("docs") { try Make.planned(["docs/mine.txt": "x"], package: ["docs": "a file"]) }
        assertClash("Docs") { try Make.planned([:], folders: ["Docs"], package: ["docs": "a file"]) }
        assertClash("fonts") {
            try Make.planned(["fonts": "a file"], themes: [try Make.theme("jive", ["fonts/a.fnt": "a"])])
        }
        XCTAssertEqual(FirmwarePlanError.clash("docs").errorDescription,
                       "docs has the same name as another file or folder, so the new firmware cannot be "
                       + "put together. Rename docs on the iPod, then try again.")
    }

    /// FAT cannot hold both, so this only guards against our comparing more
    /// loosely than the disk does: one of the two would be lost.
    func testTwoOldFilesWithOneNameAreNotMerged() {
        XCTAssertThrowsError(try Make.planned(["a.txt": "one", "A.TXT": "two"])) {
            guard case .clash? = $0 as? FirmwarePlanError else { return XCTFail("\($0)") }
        }
    }

    func testAThemeGoesOverTheOldFolderAndUnderThePackage() throws {
        let jive = try Make.theme("jive", ["wps/jive.wps": "newest", "fonts/both.fnt": "theme's",
                                           "themes/jive.cfg": "newest cfg"])
        let made = try Make.planned(
            ["themes/jive.cfg": "old cfg", "wps/jive.wps": "old", "fonts/both.fnt": "old"],
            package: ["fonts/both.fnt": "package's"], themes: [try Make.theme("other"), jive])

        XCTAssertEqual(try made.text("themes/jive.cfg"), "newest cfg")
        XCTAssertEqual(try made.text("wps/jive.wps"), "newest")
        XCTAssertEqual(try made.text("fonts/both.fnt"), "package's")
        guard case .theme(1, _)? = made.origin("wps/jive.wps") else {
            return XCTFail("\(String(describing: made.origin("wps/jive.wps")))")
        }
    }

    /// A theme's zip brings its own look, not a newer version of another.
    func testAThemeDoesNotReplaceAnotherThemeOfTheOwners() throws {
        let jive = try Make.theme("jive", ["themes/Jive.cfg": "newest jive", "themes/mine.cfg": "brought",
                                           "themes/extra.cfg": "brought"])
        let made = try Make.planned(["themes/Mine.cfg": "owner", "themes/jive.cfg": "old"], themes: [jive])
        XCTAssertEqual(try made.text("themes/Mine.cfg"), "owner")
        XCTAssertEqual(try made.text("themes/jive.cfg"), "newest jive")
        XCTAssertEqual(try made.text("themes/extra.cfg"), "brought")

        // Ticked as well, it gets its newest version from its own zip, in either order.
        let mine = try Make.theme("mine")
        for themes in [[jive, mine], [mine, jive]] {
            let both = try Make.planned(["themes/Mine.cfg": "owner"], themes: themes)
            XCTAssertEqual(try both.text("themes/Mine.cfg"), "theme's own mine")
        }
    }

    // MARK: - The files the settings and the theme name

    func testAFileTheSettingsOrTheThemeNameMustNotBeLost() throws {
        func assertLost(_ path: String, _ old: [String: String], line: UInt = #line) {
            XCTAssertThrowsError(try Make.planned(old), line: line) {
                XCTAssertEqual($0 as? FirmwarePlanError, .themeFileLost(path), line: line)
            }
        }
        // Only what is under codecs/ and tools/ is ever left behind.
        assertLost("tools/a.fnt", ["config.cfg": "font: /.rockbox/tools/a.fnt\n", "tools/a.fnt": "a"])
        assertLost("Tools/A.fnt", ["config.cfg": "theme: /.rockbox/themes/mine.cfg\n", "tools/a.fnt": "a",
                                   "themes/mine.cfg": "font: /.ROCKBOX/Tools/A.fnt\r\n"])
        // At its next start the player takes config.cfg.new for its settings.
        assertLost("tools/a.fnt", ["config.cfg": "", "config.cfg.new": "font: /.rockbox/tools/a.fnt",
                                   "tools/a.fnt": "a"])

        // One that was already missing does not stop anything.
        XCTAssertNoThrow(try Make.planned(["config.cfg": "font: /.rockbox/tools/gone.fnt\n"]))
        // Nor does a comment, another theme's file, or a path outside the folder.
        XCTAssertNoThrow(try Make.planned([
            "config.cfg": "# font: /.rockbox/tools/a.fnt\nwps: /Music/a.wps\n", "tools/a.fnt": "a",
            "themes/unused.cfg": "font: /.rockbox/tools/a.fnt\n",
        ]))
        // A folder counts too, as long as the new one has it.
        XCTAssertNoThrow(try Make.planned(["config.cfg": "icons: /.rockbox/icons/jive\n", "icons/jive/a.bmp": "a"]))
        assertLost("tools/icons", ["config.cfg": "icons: /.rockbox/tools/icons\n", "tools/icons/a.bmp": "a"])
        XCTAssertEqual(FirmwarePlanError.themeFileLost("tools/a.fnt").errorDescription,
                       "The update would lose tools/a.fnt, which your settings or theme use. "
                       + "Choose another theme on the iPod, then try again.")
    }

    func testTheFilesToReadMustBeGiven() throws {
        let tree = Make.tree(["Config.cfg": Data(), "config.cfg.new": Data(), "rockbox-info.txt": Data(),
                              "themes/a.cfg": Data(), "themes/a.usercfg": Data(), "wps/a.cfg": Data()])
        XCTAssertEqual(FirmwareInstallPlan.filesToRead(in: tree),
                       ["Config.cfg", "config.cfg.new", "rockbox-info.txt", "themes/a.cfg"])
        let (_, package) = try Make.package()
        XCTAssertThrowsError(try FirmwareInstallPlan.update(
            old: tree, package: package, themes: [], configs: ["Config.cfg": Data()], defaults: [])) {
            XCTAssertEqual($0 as? FirmwareTreeError,
                           .unreadable(["config.cfg.new", "rockbox-info.txt", "themes/a.cfg"]))
        }
    }

    // MARK: - Changed defaults

    func testDefaultsAreForBuildsFromBeforeTheyChanged() throws {
        let all = ["volume limit", "volume adjustment mode", "dock and car sound", "idle poweroff"]
        let expected: [String: [String]] = [
            "-261128": all,
            "-261129": ["volume limit", "volume adjustment mode", "idle poweroff"],
            "-261130": ["volume limit", "volume adjustment mode", "idle poweroff"],
            "-261201": ["idle poweroff"],
            "-261202": [],
            "v4.0": [],
        ]
        for (version, settings) in expected {
            let made = try Make.planned(["config.cfg": "volume: -20\n", "rockbox-info.txt": Make.info(version)])
            XCTAssertEqual(made.plan.addedDefaults.map(\.setting), settings, version)
        }
        // No rockbox-info.txt: the day is not known.
        XCTAssertEqual(try Make.planned(["config.cfg": ""]).plan.addedDefaults, [])
    }

    func testTheOldValuesAreAddedAtTheEnd() throws {
        let lines = "volume limit: 6\nvolume adjustment mode: direct\ndock and car sound: same\nidle poweroff: 10\n"
        func config(_ before: String, line: UInt = #line) throws -> String? {
            try Make.planned(["config.cfg": before, "rockbox-info.txt": Make.info("-261113")]).text("config.cfg")
        }
        XCTAssertEqual(try config("volume: -20\n"), "volume: -20\n" + lines)
        XCTAssertEqual(try config("volume: -20"), "volume: -20\n" + lines)
        XCTAssertEqual(try config(""), lines)
        XCTAssertEqual(try config("volume: -20\r\n"),
                       "volume: -20\r\n" + lines.replacingOccurrences(of: "\n", with: "\r\n"))
        // A line that is there is never changed, however it is written.
        XCTAssertEqual(try config("Volume Limit:0\n  dock and car sound : off\n"),
                       "Volume Limit:0\n  dock and car sound : off\nvolume adjustment mode: direct\n"
                       + "dock and car sound: same\nidle poweroff: 10\n")
        let named = "  dock and car sound: off\nvolume limit: 0\nvolume adjustment mode: perceptual\nidle poweroff: 0\n"
        XCTAssertEqual(try config(named), named)
    }

    func testBothSettingsFilesGetTheLinesAndNoneIsMade() throws {
        let info = Make.info("-261113")
        let both = try Make.planned(["config.cfg": "a: 1\n", "config.cfg.new": "volume limit: 0\n",
                                     "config.cfg.old": "a: 0\n", "rockbox-info.txt": info])
        XCTAssertTrue(try XCTUnwrap(both.text("config.cfg")).contains("volume limit: 6\n"))
        XCTAssertFalse(try XCTUnwrap(both.text("config.cfg.new")).contains("volume limit: 6"))
        XCTAssertTrue(try XCTUnwrap(both.text("config.cfg.new")).contains("dock and car sound: same\n"))
        XCTAssertEqual(try both.text("config.cfg.old"), "a: 0\n")
        XCTAssertEqual(both.plan.addedDefaults.map(\.setting),
                       ["volume limit", "volume adjustment mode", "dock and car sound", "idle poweroff"])

        let none = try Make.planned(["rockbox-info.txt": info])
        XCTAssertFalse(none.paths.contains { $0.hasPrefix("config.cfg") })
        XCTAssertEqual(none.plan.addedDefaults, [])

        // The box in the sheet unticked.
        let unticked = try Make.planned(["config.cfg": "a: 1\n", "rockbox-info.txt": info], defaults: [])
        XCTAssertEqual(unticked.origin("config.cfg"), .old("config.cfg"))
    }

    // MARK: - Put Back a Copy

    func testACopyIsPutBackAsItIs() {
        let tree = Make.tree(["rockbox.ipod": Data("image".utf8), "codecs/mpa.codec": Data("a".utf8),
                              "tools/a": Data(), FirmwareReceipt.fileName: Data("{}".utf8)],
                             folders: ["eqs"])
        let plan = FirmwareInstallPlan.copy(tree)

        XCTAssertEqual(plan.items.map(\.path),
                       ["codecs/mpa.codec", "database.ignore", "rockbox.ipod", "tools/a"])
        XCTAssertEqual(plan.items.map(\.origin), [.old("codecs/mpa.codec"), .text(Data()),
                                                  .old("rockbox.ipod"), .old("tools/a")])
        XCTAssertEqual(plan.folders, ["codecs", "eqs", "tools"])
        XCTAssertEqual(plan.addedDefaults, [])
        XCTAssertEqual(plan.notes, [])

        // Two files FAT holds apart are both put back, though we compare them as one.
        let both = FirmwareInstallPlan.copy(Make.tree(["k\u{131}r.txt": Data(), "kir.txt": Data()]))
        XCTAssertEqual(Set(both.items.map(\.path)), ["k\u{131}r.txt", "kir.txt", "database.ignore"])
    }

    func testTheRoomItNeeds() throws {
        let tree = Make.tree(["a": Data(count: 1), "f/b": Data(count: 4097), "database.ignore": Data()])
        XCTAssertEqual(FirmwareInstallPlan.copy(tree).room(clusterSize: 4096), tree.room(clusterSize: 4096))
        XCTAssertEqual(tree.room(clusterSize: 4096), 5 * 4096)
    }

    // MARK: - What the sheet says about the owner's folder

    func testTheThemesThatAreNotInThePackage() throws {
        let tree = Make.tree(["themes/Jive.CFG": Data(), "themes/jive.usercfg": Data(),
                              "themes/scrim.cfg": Data(), "wps/x.cfg": Data(), "themes/sub/y.cfg": Data()])
        let (_, package) = try Make.package(["themes/Scrim.cfg": "x"])
        XCTAssertEqual(FirmwareUpdateNotes.themes(in: tree, notIn: package), ["Jive"])
        XCTAssertEqual(FirmwareUpdateNotes.themes(in: tree, notIn: nil), ["Jive", "scrim"])
    }

    /// Under the name the owner's folder has.
    func testTheThemesACollectionHas() {
        func asset(_ name: String) -> FirmwareAsset {
            FirmwareAsset(name: name, url: URL(string: "https://github.com/a")!, size: 1, sha256: nil, fileDate: Make.date)
        }
        let found = FirmwareUpdateNotes.inCollection([asset("jive.zip"), asset("Other.zip")], of: ["Jive", "Mine"])
        XCTAssertEqual(found.map(\.name), ["Jive"])
        XCTAssertEqual(found.map(\.asset.name), ["jive.zip"])
        XCTAssertEqual(FirmwareUpdateNotes.fromElsewhere(["Jive", "Mine"], collection: [asset("jive.zip")]), ["Mine"])
        XCTAssertEqual(FirmwareUpdateNotes.fromElsewhere(["Jive", "Mine"], collection: []), ["Jive", "Mine"])
        // Offline: nothing is known of any of them.
        XCTAssertEqual(FirmwareUpdateNotes.fromElsewhere(["Jive", "Mine"], collection: nil), [])
    }

    func testASavedGameAndAVoiceFile() {
        XCTAssertEqual(FirmwareUpdateNotes.sentences(old: Make.tree(["games/scores/a.sco": Data()])), [])
        XCTAssertEqual(
            FirmwareUpdateNotes.sentences(old: Make.tree(["Games/Saves/a.SUS": Data(),
                                                          "langs/english.voice": Data()])),
            ["A game you left in the middle starts over. Finish it first, or go back to resume it.",
             "Your voice file is kept, but a new build refuses an old one. Install it again after the update."])
    }

    func testTheEditedFilesAreNamedWhenAReceiptCanTell() throws {
        let (_, package) = try Make.package(["tagnavi.config": "new", "themes/scrim.preferences": "new",
                                             "wps/a.wps": "new"])
        func file(_ path: String, _ hash: String?) -> FirmwareTree.File {
            FirmwareTree.File(path: path, size: 1, modified: Make.date, sha256: hash)
        }
        let tree = FirmwareTree(files: [
            file("TagNavi.config", "edited"), file("themes/scrim.preferences", "edited"),
            file("wps/a.wps", "same"), file("tools/x", "edited"), file("fonts/gone-in-new.fnt", "edited"),
            file("mine.txt", "edited"),
        ], folders: [])
        func receipt(packageSHA256: String?) -> FirmwareReceipt {
            FirmwareReceipt(
                installID: UUID(), sourceID: "podbox", build: "-261113", packageSHA256: packageSHA256,
                imageSHA256: "", builtFrom: nil, builtFromImageSHA256: nil,
                files: ["tagnavi.config", "themes/scrim.preferences", "wps/a.wps", "tools/x",
                        "fonts/gone-in-new.fnt", "trim.config"].map { .init(path: $0, size: 1, sha256: "SAME") })
        }

        // The owner's own files are not replaced, and one the package no longer has stays.
        XCTAssertEqual(FirmwareUpdateNotes.editedFiles(old: tree, receipt: receipt(packageSHA256: "ab"), package: package),
                       ["TagNavi.config", "tools/x"])
        XCTAssertNil(FirmwareUpdateNotes.editedFiles(old: tree, receipt: nil, package: package))
        XCTAssertNil(FirmwareUpdateNotes.editedFiles(old: tree, receipt: receipt(packageSHA256: nil),
                                                     package: package), "a copy put back of an unknown package")
    }

    // MARK: - A theme's zip

    func testAThemeZip() throws {
        let theme = try Make.theme("Jive", ["wps/jive.wps": "w", "fonts/a.fnt": "f", "icons/a.bmp": "i",
                                            "backdrops/a.bmp": "b", "wps/._jive.wps": "twin"])
        XCTAssertEqual(theme.name, "Jive")
        XCTAssertEqual(theme.files.map(\.path),
                       ["backdrops/a.bmp", "fonts/a.fnt", "icons/a.bmp", "themes/Jive.cfg", "wps/jive.wps"])
    }

    func testAThemeZipMayOnlyHoldATheme() {
        let cfg = ZipMaker.Item(".rockbox/themes/jive.cfg", "cfg")
        func assert(_ items: [ZipMaker.Item], _ expected: FirmwarePackageError, line: UInt = #line) {
            XCTAssertThrowsError(try FirmwareTheme(name: "jive", zip: FirmwareZip(data: ZipMaker.zip(items))),
                                 line: line) {
                XCTAssertEqual($0 as? FirmwarePackageError, expected, line: line)
            }
        }
        for path in [".rockbox/codecs/x.codec", ".rockbox/rockbox.ipod", ".rockbox/config.cfg",
                     ".rockbox/wps", "README.txt", "themes/x.cfg"] {
            assert([cfg, .init(path, "x")], .notTheme("jive"))
        }
        assert([.init(".rockbox/themes/other.cfg", "x")], .notTheme("jive"))
        assert([cfg, .init(".rockbox/wps/../x", "x")], .unsafeName(".rockbox/wps/../x"))
        var damaged = ZipMaker.Item(".rockbox/wps/jive.wps", "w")
        damaged.crc = 1
        assert([cfg, damaged], .notTheme("jive"))
        XCTAssertEqual(FirmwarePackageError.notTheme("jive").errorDescription,
                       "The theme jive is damaged or holds more than a theme, so it stays as it was.")
    }

    // MARK: - The owner's case

    /// A small folder of the shape of the owner's, with what they might add.
    func testAnUpdateOfAFolderLikeTheOwners() throws {
        try updateAFolderLikeTheOwners { $0 }
    }

    /// FAT does not tell letter case apart, so neither does the update.
    func testAnUpdateOfThatFolderInOtherLetters() throws {
        try updateAFolderLikeTheOwners { $0.uppercased() }
    }

    private func updateAFolderLikeTheOwners(_ spelled: (String) -> String) throws {
        let mine = [
            "config.cfg.old": "old settings", ".resume.cfg": "resume", ".resume.cfg.old": "resume old",
            ".playlist_control": "control", ".playlist_control.old": "control old",
            "themes/jive.usercfg": "jive options", "themes/scrim.preferences": "scrim options",
            "themes/scrim_p.preferences.new": "cut off", "themes/Jive.CFG":
                "font: /.rockbox/fonts/20-noto-sans-medium.fnt\nwps: /.rockbox/wps/jive.wps\n",
            "wps/jive.wps": "jive wps", "fonts/20-noto-sans-medium.fnt": "font",
            "eqs/Mine.cfg": "eq", "eqs/headphones/HD 600.txt": "correction", "eq_fits.dat": "fits",
            "hearing.txt": "hearing", "sound-usb-dac.cfg": "dac", "sound-dock.cfg": "dock",
            "sound-bluetooth.cfg": "bluetooth", "library/format.dat": "LYOT",
            "library/user/playback.log": "plays", "logs/upgrade.log": "log",
            "games/scores/f7.sco": "score", "games/saves/f7.sus": "save", ".DS_Store": "finder",
            "sound/Car.cfg": "profile", "stations.dat": "stations", "games/options/f7.cfg": "options",
        ]
        let config = "volume: -47\ntheme: /.rockbox/themes/jive.cfg\nwps: /.rockbox/wps/jive.wps\n"
        var files = mine
        files.merge(["config.cfg": config, "rockbox.ipod": "old image", "rockbox-info.txt": Make.info("-261113"),
                     "codecs/mpa.codec": "old", "codecs/gone.codec": "old", "tools/a.txt": "old",
                     "themes/scrim.cfg": "old scrim", "tagnavi.config": "old", "games/spike.pbg": "old",
                     "database.ignore": ""]) { first, _ in first }
        // The player reads this one by name, whatever its letters.
        let old = Dictionary(uniqueKeysWithValues: files.map { (spelled($0.key), $0.value) })
        let made = try Make.planned(old, package: [
            "themes/scrim.cfg": "new scrim", "themes/scrim.preferences": "new", "themes/scrim_p.preferences": "new",
            "tagnavi.config": "new tagnavi", "games/spike.pbg": "new game", "default-config.cfg": "defaults",
            "database.ignore": "", "sound/Car.cfg": "new", "stations.dat": "new",
        ], packageFolders: ["eqs", "backdrops"])

        for (path, content) in mine {
            XCTAssertEqual(try made.text(spelled(path)), content, path)
            XCTAssertEqual(made.origin(spelled(path)), .old(spelled(path)), path)
        }
        XCTAssertEqual(try made.text(spelled("config.cfg")),
                       config + "volume limit: 6\nvolume adjustment mode: direct\ndock and car sound: same\n"
                       + "idle poweroff: 10\n")
        XCTAssertEqual(try made.text(spelled("themes/scrim.cfg")), "new scrim")
        XCTAssertEqual(try made.text(spelled("tagnavi.config")), "new tagnavi")
        XCTAssertEqual(try made.text(spelled("games/spike.pbg")), "new game")
        let keys = Set(made.paths.map(FirmwareTree.key))
        for gone in ["themes/scrim_p.preferences", "codecs/gone.codec", "tools/a.txt"] {
            XCTAssertFalse(keys.contains(gone), gone)
        }
        XCTAssertEqual(try made.bytes("codecs/mpa.codec"), FirmwareFixtures.codec())
    }

    // MARK: - Many folders

    /// SplitMix64, so that a failure can be seen again.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    func testNoOwnerFileIsLostInAnyOfManyFolders() throws {
        let others = [
            "tagnavi.config", "trim.config", "default-config.cfg", "database.ignore", "themes/scrim.cfg",
            "themes/jive.cfg", "wps/jive.wps", "fonts/a.fnt", "icons/a.bmp", "docs/help.txt", "mine.txt",
            "games/spike.pbg", "langs/english.lng", ".DS_Store", "rockbox.ipod", "rockbox-info.txt",
            "themes/jive.preferences.new",
        ]
        let replaced = ["codecs/old.codec", "codecs/mpa.codec", "tools/a.exe", FirmwareReceipt.fileName]
        let pool = Self.owners + others + replaced
        // Not among them: what every package made here has anyway, and a `.new`
        // that only the player writes.
        let brought = (Self.owners + others).filter {
            !$0.hasSuffix(".new") && $0 != "rockbox.ipod" && $0 != "rockbox-info.txt"
        }
        var random = Seeded(state: 20_261_224)
        func spelled(_ path: String) -> String {
            switch Int.random(in: 0..<6, using: &random) {
            case 0: return path.uppercased()
            case 1: return path.capitalized
            default: return path
            }
        }
        func some(_ paths: [String]) -> [String: String] {
            var files: [String: String] = [:]
            var taken: Set<String> = []
            // One spelling for each folder, as on a disk.
            var folders: [String: String] = [:]
            for path in paths where Bool.random(using: &random) {
                var parts = path.split(separator: "/").map(String.init)
                let name = parts.removeLast()
                var parent = ""
                for part in parts {
                    let next = parent.isEmpty ? part : parent + "/" + part
                    let folder = folders[next] ?? (parent.isEmpty ? "" : (folders[parent] ?? parent) + "/")
                        + spelled(part)
                    folders[next] = folder
                    parent = next
                }
                let full = parts.isEmpty ? spelled(name) : folders[parent]! + "/" + spelled(name)
                if taken.insert(FirmwareTree.key(full)).inserted { files[full] = "old \(full)" }
            }
            return files
        }

        for round in 0..<300 {
            var old = some(pool)
            for path in old.keys where FirmwareTree.key(path) == "rockbox-info.txt" {
                old[path] = Make.info("-261113")
            }
            let package = some(brought).mapValues { _ in "package" }
            let themes = try ["jive", "mine"].filter { _ in Bool.random(using: &random) }.map {
                try Make.theme($0, some(brought.filter { $0.hasPrefix("themes/") || $0.hasPrefix("fonts/") })
                    .mapValues { _ in "theme" }.filter { !$0.key.hasPrefix("T") && !$0.key.hasPrefix("F") })
            }
            let made = try Make.planned(old, package: package, themes: themes)

            let keys = made.paths.map(FirmwareTree.key)
            XCTAssertEqual(Set(keys).count, keys.count, "round \(round): a name twice")
            for path in made.paths + made.plan.folders {
                XCTAssertFalse(path.hasPrefix("/") || path.split(separator: "/").contains(".."), path)
            }
            let folderKeys = Set(made.plan.folders.map(FirmwareTree.key))
            for path in made.paths {
                let parent = (path as NSString).deletingLastPathComponent
                XCTAssertTrue(parent.isEmpty || folderKeys.contains(FirmwareTree.key(parent)), path)
            }
            for (path, content) in old {
                let key = FirmwareTree.key(path)
                let isLeftBehind = replaced.map(FirmwareTree.key).contains(key)
                    || key.hasPrefix("codecs/") || key.hasPrefix("tools/")
                if isLeftBehind { continue }
                let item = try XCTUnwrap(made.plan.items.first { FirmwareTree.key($0.path) == key },
                                         "round \(round): \(path) was lost")
                XCTAssertEqual(item.path, path, "round \(round): the old spelling")
                guard Self.owners.map(FirmwareTree.key).contains(key) else { continue }
                let after = try XCTUnwrap(made.text(item.path))
                if key == "config.cfg" || key == "config.cfg.new" {
                    XCTAssertTrue(after.hasPrefix(content), "round \(round): \(path)")
                } else {
                    XCTAssertEqual(after, content, "round \(round): \(path)")
                }
            }
            XCTAssertEqual(try made.bytes(made.paths.first { FirmwareTree.key($0) == "rockbox.ipod" }!),
                           RockboxImageTests.image())
            let had = Set(old.keys.map(FirmwareTree.key))
            if had.contains("themes/jive.preferences.new"), !had.contains("themes/jive.preferences") {
                XCTAssertFalse(keys.contains("themes/jive.preferences"), "round \(round)")
            }
        }
    }

    // MARK: - Another firmware

    func testAFreshFolderIsThePackageAlone() throws {
        let (zip, package) = try Make.package(["config.cfg": "its own", "library/a.txt": "a", "wps/x/y.bmp": "y"],
                                              folders: ["eqs", "fonts/big"])
        let plan = try FirmwareInstallPlan.fresh(package)
        XCTAssertEqual(Set(plan.items.map(\.path)), Set(package.files.map(\.path) + ["database.ignore"]))
        XCTAssertEqual(plan.items.count, package.files.count + 1)
        XCTAssertEqual(plan.folders, ["codecs", "eqs", "fonts", "fonts/big", "library", "wps", "wps/x"])
        XCTAssertEqual(plan.addedDefaults, [])
        XCTAssertEqual(plan.notes, [])
        for item in plan.items {
            guard case .package(let index) = item.origin else {
                XCTAssertEqual(item.origin, .text(Data()))
                XCTAssertEqual(item.path, "database.ignore")
                continue
            }
            XCTAssertEqual(package.files[index].path, item.path)
            XCTAssertEqual(try zip.contents(of: package.files[index].entry).count, Int(item.size))
        }
    }

    func testAFreshFolderKeepsThePackagesOwnIgnoreFile() throws {
        let (_, package) = try Make.package(["Database.ignore": "x"])
        let plan = try FirmwareInstallPlan.fresh(package)
        XCTAssertEqual(plan.items.map(\.path).filter { $0.lowercased() == "database.ignore" }, ["Database.ignore"])
        let (_, folder) = try Make.package(["database.ignore/a": "x"])
        XCTAssertThrowsError(try FirmwareInstallPlan.fresh(folder)) {
            XCTAssertEqual($0 as? FirmwarePackageError, .unsafeName("database.ignore"))
        }
    }

    // MARK: - A real folder and package, when they are at hand

    /// `CRATEDIGGER_FIRMWARE_REHEARSAL=<old folder>:<package zip>[:<theme zip>…]`.
    /// Reads them and writes nothing.
    func testARehearsalOnARealFolder() throws {
        let named = ProcessInfo.processInfo.environment["CRATEDIGGER_FIRMWARE_REHEARSAL"] ?? ""
        let paths = named.split(separator: ":").map(String.init)
        guard paths.count >= 2 else { throw XCTSkip("CRATEDIGGER_FIRMWARE_REHEARSAL names no folder and package") }
        let folder = URL(fileURLWithPath: paths[0], isDirectory: true)
        let tree = try FirmwareTree.read(folder: folder).hashed(folder: folder, checkpoint: {})
        let zip = try FirmwareZip(data: Data(contentsOf: URL(fileURLWithPath: paths[1])))
        let package = try FirmwarePackage(zip: zip, target: "ipodvideo")
        let themes = try paths.dropFirst(2).map {
            let url = URL(fileURLWithPath: $0)
            return try FirmwareTheme(name: url.deletingPathExtension().lastPathComponent,
                                     zip: FirmwareZip(data: Data(contentsOf: url)))
        }
        var configs: [String: Data] = [:]
        for path in FirmwareInstallPlan.filesToRead(in: tree) {
            configs[path] = try Data(contentsOf: folder.appendingPathComponent(path))
        }
        let plan = try FirmwareInstallPlan.update(old: tree, package: package, themes: themes, configs: configs,
                                                  defaults: FirmwareDefaults.podBox)

        let items = Dictionary(uniqueKeysWithValues: plan.items.map { (FirmwareTree.key($0.path), $0) })
        XCTAssertEqual(items.count, plan.items.count)
        var kept = 0, replaced: [String] = [], left: [String] = [], same = 0
        for file in tree.files {
            let key = FirmwareTree.key(file.path)
            guard let item = items[key] else { left.append(file.path); continue }
            switch item.origin {
            case .old: kept += 1
            case .text(let data):
                XCTAssertTrue(data.starts(with: configs[file.path] ?? Data()), file.path)
            case .package(let index):
                XCTAssertFalse(FirmwareInstallPlan.isOwners(key), "\(file.path) is the owner's")
                if try SHA256.hash(data: zip.contents(of: package.files[index].entry)).hexString == file.sha256 {
                    same += 1
                } else {
                    replaced.append(file.path)
                }
            case .theme:
                XCTAssertFalse(FirmwareInstallPlan.isOwners(key), "\(file.path) is the owner's")
                replaced.append(file.path)
            }
        }
        for path in left {
            let key = FirmwareTree.key(path)
            XCTAssertTrue(key.hasPrefix("codecs/") || key.hasPrefix("tools/") || key == FirmwareReceipt.fileName,
                          "\(path) would be lost")
        }
        for file in package.files {
            XCTAssertNotNil(items[FirmwareTree.key(file.path)], "\(file.path) is missing")
        }
        let owners = tree.files.filter { FirmwareInstallPlan.isOwners(FirmwareTree.key($0.path)) }
        let check = try FirmwareFolderCheck.check(folder: folder, target: "ipodvideo", copy: nil, checkpoint: {})
        print("""
            rehearsal: old folder \(tree.files.count) files, \(tree.bytes) bytes; \
            package \(package.files.count) files
            new folder \(plan.items.count) files, \(plan.folders.count) folders, \
            \(plan.room(clusterSize: 32_768)) bytes of room in 32 KB clusters
            old files kept \(kept), the same in the package \(same), replaced \(replaced.count), \
            left behind \(left.count)
            owner files: \(owners.map(\.path).joined(separator: ", "))
            replaced: \(replaced.joined(separator: ", "))
            left behind: \(left.joined(separator: ", "))
            added defaults: \(plan.addedDefaults.map(\.setting).joined(separator: ", "))
            themes not in the package: \
            \(FirmwareUpdateNotes.themes(in: tree, notIn: package).joined(separator: ", "))
            sentences: \(FirmwareUpdateNotes.sentences(old: tree).joined(separator: " "))
            folder check of the old folder: passed, proven \(check.isProven)
            """)
    }
}
