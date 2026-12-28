import Foundation

public enum FirmwarePlanError: Error, Equatable, LocalizedError {
    /// One side has a file where the other has a folder, or two files of the
    /// old folder have one name as FAT compares them.
    case clash(String)
    /// A file the settings or the theme name, which the new folder would lack.
    case themeFileLost(String)

    public var errorDescription: String? {
        switch self {
        case .clash(let path):
            return "\(path) has the same name as another file or folder, so the new firmware cannot be "
                + "put together. Rename \(path) on the iPod, then try again."
        case .themeFileLost(let path):
            return "The update would lose \(path), which your settings or theme use. "
                + "Choose another theme on the iPod, then try again."
        }
    }
}

/// The newest version of one theme the owner has, from the source's theme
/// collection.
public struct FirmwareTheme: Sendable {
    /// What a theme zip may hold, all of it under `.rockbox/`.
    fileprivate static let folders: Set<String> = ["themes", "wps", "fonts", "icons", "backdrops"]

    public let name: String
    public let files: [FirmwarePackage.File]
    public let zip: FirmwareZip

    /// The zip passes the package's checks of names, holds only a theme,
    /// `themes/<name>.cfg` among it, and unpacks. Writes nothing.
    public init(name: String, zip: FirmwareZip) throws {
        try FirmwarePackage.checkNames(zip.entries)
        let refused = FirmwarePackageError.notTheme(name)
        var files: [FirmwarePackage.File] = []
        for entry in zip.entries where !entry.isFolder {
            let parts = entry.path.split(separator: "/").map(String.init)
            // A "._" file is a Mac's own metadata, never part of a theme.
            if parts.last?.hasPrefix("._") == true { continue }
            guard parts.count > 2, parts[0] == ".rockbox", Self.folders.contains(parts[1].lowercased()),
                  (try? zip.contents(of: entry)) != nil
            else { throw refused }
            files.append(FirmwarePackage.File(path: parts.dropFirst().joined(separator: "/"), entry: entry))
        }
        let cfg = FirmwareTree.key("themes/\(name).cfg")
        guard files.contains(where: { FirmwareTree.key($0.path) == cfg }) else { throw refused }
        self.name = name
        self.files = files
        self.zip = zip
    }
}

/// What a firmware folder about to be built will hold, and where each file
/// comes from. A value: making one writes nothing.
public struct FirmwareInstallPlan: Sendable {
    public enum Origin: Equatable, Sendable {
        /// Its path in the old folder.
        case old(String)
        /// An index into the package's files.
        case package(Int)
        /// A theme, and an index into its files.
        case theme(Int, Int)
        case text(Data)
    }

    public struct Item: Sendable {
        /// Inside the new folder.
        public let path: String
        public let size: Int64
        public let origin: Origin
    }

    /// Sorted by name as FAT compares it, as are the folders.
    public let items: [Item]
    /// Empty ones too.
    public let folders: [String]
    public let addedDefaults: [ChangedDefault]
    /// What the owner is told when it is done.
    public let notes: [String]

    static let ignoreMarker = "database.ignore"
    /// Both are read by the player, which at its start takes a `.new` one for
    /// its settings.
    private static let settingsFiles = ["config.cfg", "config.cfg.new"]
    private static let buildInfoFile = "rockbox-info.txt"

    /// The files of the old folder whose contents `update` must be given.
    public static func filesToRead(in old: FirmwareTree) -> [String] {
        let wanted = Set(settingsFiles + [buildInfoFile])
        return old.files.map(\.path).filter {
            let key = FirmwareTree.key($0)
            return wanted.contains(key) || isThemeFile(key, ".cfg")
        }
    }

    /// The new folder is everything in the old one, with the newest themes and
    /// then the package's own files laid over it. Where both have a file and it
    /// holds the owner's choices, the owner's wins. Decoders and tools come
    /// from the package alone. `configs` holds the contents of `filesToRead`,
    /// by path, and `defaults` what is to keep its old value.
    public static func update(old: FirmwareTree, package: FirmwarePackage, themes: [FirmwareTheme],
                              configs: [String: Data],
                              defaults: [ChangedDefault]) throws -> FirmwareInstallPlan {
        let configs = Dictionary(configs.map { (FirmwareTree.key($0.key), $0.value) }) { first, _ in first }
        let unread = filesToRead(in: old).filter { configs[FirmwareTree.key($0)] == nil }
        guard unread.isEmpty else { throw FirmwareTreeError.unreadable(unread) }

        var builder = Builder()
        for folder in old.folders where !isFromThePackageAlone(FirmwareTree.key(folder) + "/") {
            _ = try builder.addFolder(folder)
        }
        var oldKeys: Set<String> = []
        for file in old.files {
            let key = FirmwareTree.key(file.path)
            // The receipt is the installer's to write.
            if isFromThePackageAlone(key) || key == FirmwareReceipt.fileName { continue }
            // Two names FAT holds apart and we do not: one would be lost.
            guard oldKeys.insert(key).inserted else { throw FirmwarePlanError.clash(file.path) }
            try builder.add(file.path, size: file.size, origin: .old(file.path))
        }

        /// The owner's file stays. So does a `.preferences` that a cut-off save
        /// left only as `.new`: a brought one would take its place.
        func isKeptFromTheOwner(_ path: String) -> Bool {
            let key = FirmwareTree.key(path)
            if isThemeFile(key, ".preferences"), oldKeys.contains(key + ".new") { return true }
            return isOwners(key) && oldKeys.contains(key)
        }
        /// A theme's zip brings the newest version of that one theme, not of
        /// another the owner has.
        func isAnotherTheme(_ path: String, than theme: FirmwareTheme) -> Bool {
            let key = FirmwareTree.key(path)
            return isThemeFile(key, ".cfg") && oldKeys.contains(key)
                && key != FirmwareTree.key("themes/\(theme.name).cfg")
        }
        for (themeIndex, theme) in themes.enumerated() {
            for (fileIndex, file) in theme.files.enumerated()
            where !isKeptFromTheOwner(file.path) && !isAnotherTheme(file.path, than: theme) {
                try builder.add(file.path, size: Int64(file.entry.size), origin: .theme(themeIndex, fileIndex))
            }
        }
        for folder in package.folders {
            _ = try builder.addFolder(folder)
        }
        // `rockbox.ipod` is nobody's choice, so it is always the package's.
        for (index, file) in package.files.enumerated() where !isKeptFromTheOwner(file.path) {
            try builder.add(file.path, size: Int64(file.entry.size), origin: .package(index))
        }
        // Without it a parked folder could be scanned for music.
        if builder.items[ignoreMarker] == nil {
            try builder.add(ignoreMarker, size: 0, origin: .text(Data()))
        }

        try checkNamedFiles(configs: configs, old: old, builder: builder)

        let day = configs[buildInfoFile].flatMap(buildDay)
        let due = defaults.filter { change in day.map { $0 < change.before } ?? false }
        var added: Set<String> = []
        for name in settingsFiles {
            guard let item = builder.items[name], let config = configs[name] else { continue }
            let changed = FirmwareDefaults.adding(due, to: config)
            guard !changed.added.isEmpty else { continue }
            builder.items[name] = Item(path: item.path, size: Int64(changed.config.count),
                                       origin: .text(changed.config))
            added.formUnion(changed.added.map(\.setting))
        }
        // `FirmwareSource.preferringTools` asks for a package that has them.
        func isTool(_ path: String) -> Bool { FirmwareTree.key(path).hasPrefix("tools/") }
        let losesTools = old.files.contains { isTool($0.path) } && !package.files.contains { isTool($0.path) }
        return builder.plan(
            addedDefaults: due.filter { added.contains($0.setting) },
            notes: losesTools ? ["This firmware comes without the tools folder, so yours stays "
                                 + "with the previous one."] : [])
    }

    /// Try Another: the package alone, with nothing of the owner's, who may
    /// have settings this firmware does not understand. Throws when the package
    /// has a folder where `database.ignore` has to be.
    public static func fresh(_ package: FirmwarePackage) throws -> FirmwareInstallPlan {
        var builder = Builder()
        for folder in package.folders { _ = try builder.addFolder(folder) }
        for (index, file) in package.files.enumerated() {
            try builder.add(file.path, size: Int64(file.entry.size), origin: .package(index))
        }
        guard builder.folders[ignoreMarker] == nil else { throw FirmwarePackageError.unsafeName(ignoreMarker) }
        if builder.items[ignoreMarker] == nil {
            try builder.add(ignoreMarker, size: 0, origin: .text(Data()))
        }
        return builder.plan(addedDefaults: [], notes: [])
    }

    /// Put Back a Copy: the folder as it was, without its receipt, which the
    /// installer writes anew.
    public static func copy(_ tree: FirmwareTree) -> FirmwareInstallPlan {
        var items = tree.files.filter { FirmwareTree.key($0.path) != FirmwareReceipt.fileName }.map {
            Item(path: $0.path, size: $0.size, origin: .old($0.path))
        }
        if !items.contains(where: { FirmwareTree.key($0.path) == ignoreMarker }) {
            items.append(Item(path: ignoreMarker, size: 0, origin: .text(Data())))
        }
        return FirmwareInstallPlan(items: items.sorted { FirmwareTree.key($0.path) < FirmwareTree.key($1.path) },
                                   folders: tree.folders, addedDefaults: [], notes: [])
    }

    /// As `FirmwareTree.room`.
    public func room(clusterSize: Int) -> Int64 {
        FirmwareTree.room(sizes: items.map(\.size), folders: folders.count, clusterSize: clusterSize)
    }

    // MARK: - Whose a file is

    /// Whether the file of this key holds the owner's choices: settings, sound,
    /// menus, theme options, library, plays, stations, bookmarks and what games
    /// keep. These are the places PodBox writes to.
    static func isOwners(_ key: String) -> Bool {
        let folders = ["eqs/", "sound/", "library/", "logs/", "notes/", "video/", "cue/",
                       "games/scores/", "games/saves/", "games/options/", "games/data/"]
        if folders.contains(where: key.hasPrefix) { return true }
        if isThemeFile(key, ".usercfg") || isThemeFile(key, ".preferences") { return true }
        if key == "langs/overrides.cfg" { return true }
        guard !key.contains("/") else { return false }
        let names = ["fixed.cfg", "tagnavi_user.config", "tagnavi_custom.config", "eq_fits.dat", "hearing.txt",
                     "stations.dat", "keyremap.kmf", "bt_last.dat", "most-recent.bmark"]
        let starts = ["config.cfg", ".resume.cfg", ".playlist_control", "shortcuts"]
        return names.contains(key) || starts.contains(where: key.hasPrefix)
            || (key.hasPrefix("sound-") && key.hasSuffix(".cfg"))
    }

    /// Old decoders must not stay beside new firmware, nor old tools.
    static func isFromThePackageAlone(_ key: String) -> Bool {
        key.hasPrefix("codecs/") || key.hasPrefix("tools/")
    }

    /// A file directly in `themes`.
    static func isThemeFile(_ key: String, _ suffix: String) -> Bool {
        let parts = key.split(separator: "/")
        return parts.count == 2 && parts[0] == "themes" && parts[1].hasSuffix(suffix)
    }

    // MARK: - Private

    /// Every `/.rockbox/…` file that a line of the active settings or of the
    /// active theme names, and the old folder had, is in the new one.
    private static func checkNamedFiles(configs: [String: Data], old: FirmwareTree, builder: Builder) throws {
        func lines(_ name: String) -> [(name: String, value: String)]? {
            configs[name].map { DeviceFirmwareProbe.configLines(String(decoding: $0, as: UTF8.self)) }
        }
        /// The path inside the folder that a value names.
        func inside(_ value: String) -> String? {
            let folder = "/.rockbox/"
            return value.lowercased().hasPrefix(folder) ? String(value.dropFirst(folder.count)) : nil
        }
        var named = lines("config.cfg.new") ?? lines("config.cfg") ?? []
        if let theme = named.last(where: { $0.name == "theme" }).flatMap({ inside($0.value) }) {
            named += lines(FirmwareTree.key(theme)) ?? []
        }
        let had = Set((old.files.map(\.path) + old.folders).map(FirmwareTree.key))
        for path in named.compactMap({ inside($0.value) }) {
            let key = FirmwareTree.key(path)
            if had.contains(key), builder.items[key] == nil, builder.folders[key] == nil {
                throw FirmwarePlanError.themeFileLost(path)
            }
        }
    }

    /// "2026-11-13", from the old folder's `rockbox-info.txt`.
    private static func buildDay(_ rockboxInfo: Data) -> String? {
        DeviceFirmwareProbe.buildInfo(rockboxInfo: String(decoding: rockboxInfo, as: UTF8.self)).buildDay
    }

    /// Files and folders by name as FAT compares it. The first spelling of a
    /// name stays, so what is added first decides it: the old folder's.
    private struct Builder {
        var items: [String: Item] = [:]
        var folders: [String: String] = [:]

        /// Makes the folder and those above it, and gives the plan's spelling.
        mutating func addFolder(_ path: String) throws -> String {
            var spelled = ""
            for part in path.split(separator: "/") {
                let next = spelled.isEmpty ? String(part) : "\(spelled)/\(part)"
                let key = FirmwareTree.key(next)
                guard items[key] == nil else { throw FirmwarePlanError.clash(next) }
                spelled = folders[key] ?? next
                folders[key] = spelled
            }
            return spelled
        }

        /// A file already there is replaced, under its own name.
        mutating func add(_ path: String, size: Int64, origin: Origin) throws {
            var parts = path.split(separator: "/").map(String.init)
            let name = parts.removeLast()
            let folder = try addFolder(parts.joined(separator: "/"))
            let spelled = folder.isEmpty ? name : "\(folder)/\(name)"
            let key = FirmwareTree.key(spelled)
            guard folders[key] == nil else { throw FirmwarePlanError.clash(folders[key] ?? spelled) }
            items[key] = Item(path: items[key]?.path ?? spelled, size: size, origin: origin)
        }

        func plan(addedDefaults: [ChangedDefault], notes: [String]) -> FirmwareInstallPlan {
            FirmwareInstallPlan(items: items.sorted { $0.key < $1.key }.map(\.value),
                                folders: folders.sorted { $0.key < $1.key }.map(\.value),
                                addedDefaults: addedDefaults, notes: notes)
        }
    }
}

/// What the update sheet says about the owner's own folder. Reads names, and
/// hashes it is given.
public enum FirmwareUpdateNotes {
    /// The names of the themes the owner has that the package does not bring.
    public static func themes(in old: FirmwareTree, notIn package: FirmwarePackage?) -> [String] {
        themes(in: old, notAmong: (package?.files ?? []).map(\.path))
    }

    /// The same with the package's files by name, before it is downloaded.
    static func themes(in old: FirmwareTree, notAmong brings: [String]) -> [String] {
        let brought = Set(brings.map(FirmwareTree.key))
        return old.files.map(\.path).filter {
            let key = FirmwareTree.key($0)
            return FirmwareInstallPlan.isThemeFile(key, ".cfg") && !brought.contains(key)
        }.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    /// Which of the owner's `themes` a collection has, each with its zip.
    public static func inCollection(_ assets: [FirmwareAsset],
                                    of themes: [String]) -> [(name: String, asset: FirmwareAsset)] {
        themes.compactMap { theme in
            assets.first { FirmwareTree.key($0.name) == FirmwareTree.key(theme + ".zip") }.map { (theme, $0) }
        }
    }

    /// The themes that neither the firmware nor its collection has. `collection`
    /// is nil when it could not be read: then nothing is known of any of them.
    public static func fromElsewhere(_ themes: [String], collection: [FirmwareAsset]?) -> [String] {
        guard let collection else { return [] }
        let found = Set(inCollection(collection, of: themes).map(\.name))
        return themes.filter { !found.contains($0) }
    }

    /// What is kept and still will not work.
    public static func sentences(old: FirmwareTree) -> [String] {
        let keys = old.files.map { FirmwareTree.key($0.path) }
        var sentences: [String] = []
        if keys.contains(where: { $0.hasPrefix("games/saves/") && $0.hasSuffix(".sus") }) {
            sentences.append("A game you left in the middle starts over. "
                             + "Finish it first, or go back to resume it.")
        }
        if keys.contains(where: { $0.hasSuffix(".voice") }) {
            sentences.append("Your voice file is kept, but a new build refuses an old one. "
                             + "Install it again after the update.")
        }
        return sentences
    }

    /// The firmware's own files that were changed since CrateDigger installed
    /// them and that the update replaces. nil: it cannot be told, for want of a
    /// receipt that lists what the package brought.
    public static func editedFiles(old: FirmwareTree, receipt: FirmwareReceipt?,
                                   package: FirmwarePackage) -> [String]? {
        editedFiles(old: old, receipt: receipt, brings: package.files.map(\.path))
    }

    static func editedFiles(old: FirmwareTree, receipt: FirmwareReceipt?, brings: [String]) -> [String]? {
        let brought = Set(brings.map(FirmwareTree.key))
        return changed(old, since: receipt) { key in
            FirmwareInstallPlan.isFromThePackageAlone(key) || brought.contains(key)
        }
    }

    /// The same of files that came with a theme. The firmware leaves them
    /// alone; the newest version of their theme replaces them.
    static func editedThemeFiles(old: FirmwareTree, receipt: FirmwareReceipt?, brings: [String]) -> [String]? {
        let brought = Set(brings.map(FirmwareTree.key))
        return changed(old, since: receipt) { key in
            FirmwareTheme.folders.contains { key.hasPrefix($0 + "/") } && !brought.contains(key)
        }
    }

    /// Files that CrateDigger installed, that are no longer what they were and
    /// of which the owner's own do not win over a new one.
    private static func changed(_ old: FirmwareTree, since receipt: FirmwareReceipt?,
                                where isIncluded: (String) -> Bool) -> [String]? {
        guard let receipt, receipt.packageSHA256 != nil else { return nil }
        let installed = Dictionary(receipt.files.map { (FirmwareTree.key($0.path), $0.sha256.lowercased()) }) {
            first, _ in first
        }
        return old.files.filter { file in
            let key = FirmwareTree.key(file.path)
            guard let hash = installed[key], file.sha256 != hash else { return false }
            return isIncluded(key) && !FirmwareInstallPlan.isOwners(key)
        }.map(\.path)
    }
}
