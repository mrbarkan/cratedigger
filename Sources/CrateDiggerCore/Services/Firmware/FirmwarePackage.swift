import Foundation

public enum FirmwarePackageError: Error, Equatable, LocalizedError {
    /// Both are `rockbox-info.txt` targets, such as "ipodvideo".
    case wrongModel(found: String, wanted: String)
    case ownBootloader
    case notFirmware
    case damaged(String)
    case unsafeName(String)
    case tooLarge
    case decodersDisagree
    case decoderMissing(String)
    /// The theme's name.
    case notTheme(String)

    public var errorDescription: String? {
        switch self {
        case let .wrongModel(found, wanted):
            func model(_ target: String) -> String { RockboxBuildInfo(target: target, version: nil).modelName }
            return "This firmware is for the \(model(found)). This iPod is an \(model(wanted))."
        case .ownBootloader:
            return "This firmware needs its own bootloader, which CrateDigger does not install."
        case .notFirmware:
            return "This zip is not a Rockbox firmware. Choose the zip made for this iPod."
        case .damaged(let name):
            return "\(name) in this firmware is damaged. Download it again."
        case .unsafeName(let name):
            return "This firmware holds a file the iPod cannot keep safely: \(name). Choose another zip."
        case .tooLarge:
            return "This file is too large to be a firmware. Choose another zip."
        case .decodersDisagree:
            return "This firmware's audio decoders do not match each other, so music would not play. "
                + "Download it again."
        case .decoderMissing(let name):
            return "This firmware has no \(name), so it could not play all your music. Download it again."
        case .notTheme(let name):
            return "The theme \(name) is damaged or holds more than a theme, so it stays as it was."
        }
    }
}

/// One firmware zip that passed every check: what would go into `.rockbox`.
/// Making one reads every file it takes, and writes nothing.
public struct FirmwarePackage: Sendable {
    public struct File: Hashable, Sendable {
        /// Inside `.rockbox`.
        public let path: String
        public let entry: FirmwareZip.Entry
    }

    public let files: [File]
    /// The folders the zip names inside `.rockbox`, some of them empty.
    public let folders: [String]
    /// Files of the zip that are not installed, as the zip names them.
    public let leftOut: [String]
    public let build: RockboxBuildInfo
    /// Who made it, as the zip says and as `FirmwareInstall` will read it from
    /// the folder. Nothing proves it.
    public let sourceID: String?

    private static let folder = ".rockbox/"
    static let neededDecoders = ["mpa", "aac", "alac", "flac", "vorbis"].map { "codecs/\($0).codec" }

    public init(zip: FirmwareZip, target: String) throws {
        try Self.checkNames(zip.entries)

        /// CrateDigger writes its own at these names, so a zip cannot bring one.
        func isOurNote(_ inside: String) -> Bool {
            let name = inside.split(separator: "/").first.map { FirmwareTree.key(String($0)) }
            return name == FirmwareReceipt.fileName || name == FirmwareInstaller.marker
        }
        var files: [File] = []
        var leftOut: [String] = []
        let folders = zip.entries.filter { $0.isFolder && $0.path.hasPrefix(Self.folder) }
            .map { String($0.path.dropFirst(Self.folder.count).dropLast()) }
            .filter { !$0.isEmpty && !isOurNote($0) }
        for entry in zip.entries where !entry.isFolder {
            let name = entry.path.split(separator: "/").last.map { $0.lowercased() } ?? ""
            let isInFolder = entry.path.hasPrefix(Self.folder)
            if !isInFolder, name.hasPrefix("bootloader") { throw FirmwarePackageError.ownBootloader }
            let inside = String(entry.path.dropFirst(Self.folder.count))
            // A "._" file is a Mac's own metadata, never part of a firmware.
            if isInFolder, !name.hasPrefix("._"), !isOurNote(inside) {
                files.append(File(path: inside, entry: entry))
            } else {
                leftOut.append(entry.path)
            }
        }

        var build: RockboxBuildInfo?
        var distribution: String?
        var hasImage = false
        var decoders: [String: RockboxCodecHeader] = [:]
        var damaged: String?
        for file in files {
            guard let contents = try? zip.contents(of: file.entry) else {
                throw FirmwarePackageError.damaged(file.path)
            }
            let path = file.path.lowercased() // as FAT compares names
            if path == "rockbox-info.txt" {
                let text = String(decoding: contents, as: UTF8.self)
                build = DeviceFirmwareProbe.buildInfo(rockboxInfo: text)
                distribution = DeviceFirmwareProbe.configValues(text)["distribution"]
            } else if path == "rockbox.ipod" {
                hasImage = true
                if !RockboxImage.isIntact(contents, target: target) { damaged = file.path }
            } else if FirmwareUpdateCheck.isCompared(path) {
                guard let header = RockboxCodecHeader(contents) else {
                    throw FirmwarePackageError.damaged(file.path)
                }
                decoders[path] = header
            }
        }

        // The model first: another model's image is also not this one's.
        guard hasImage, let build, let found = build.target else { throw FirmwarePackageError.notFirmware }
        guard found == target else { throw FirmwarePackageError.wrongModel(found: found, wanted: target) }
        if let damaged { throw FirmwarePackageError.damaged(damaged) }
        if let missing = Self.neededDecoders.first(where: { decoders[$0] == nil }) {
            throw FirmwarePackageError.decoderMissing(String(missing.dropFirst("codecs/".count)))
        }
        guard Set(decoders.values).count == 1 else { throw FirmwarePackageError.decodersDisagree }

        self.files = files
        self.folders = folders
        self.leftOut = leftOut
        self.build = build
        // As the probe lists an installed one: the names in the folder, and one below it.
        let names = Set((files.map(\.path) + folders).map { path in
            let isHelp = path.lowercased() == "docs/settings-help.txt"
            return isHelp ? path : String(path.prefix { $0 != "/" })
        })
        sourceID = FirmwareInstall.sourceID(
            distribution: distribution, flavour: DeviceFirmwareProbe.flavour(layout: nil, rockboxEntries: names))
    }

    /// No link, no path that leaves its folder or is too long, no name FAT
    /// cannot hold, and no two names that are one name there (FAT ignores
    /// letter case).
    static func checkNames(_ entries: [FirmwareZip.Entry]) throws {
        var spellings: [String: (path: String, isFolder: Bool)] = [:]
        for entry in entries {
            let refused = FirmwarePackageError.unsafeName(entry.path)
            // The whole path, so that a very deep one is not worked through below.
            guard entry.path.utf16.count <= FATName.maximumComponentUnits else { throw refused }
            var parts = entry.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if entry.isFolder { parts.removeLast() }
            guard !entry.isLink, !parts.isEmpty, parts.allSatisfy(isSafe) else { throw refused }

            for depth in parts.indices {
                let path = parts[...depth].joined(separator: "/")
                let isFolder = entry.isFolder || depth < parts.count - 1
                let key = path.precomposedStringWithCanonicalMapping.uppercased().lowercased()
                if let seen = spellings[key] {
                    // Only a folder may be named again, and in the same letters.
                    guard isFolder, seen.isFolder, seen.path.utf8.elementsEqual(path.utf8) else { throw refused }
                } else {
                    spellings[key] = (path, isFolder)
                }
            }
        }
    }

    /// An empty part is what "/x" and "a//b" leave; "." and ".." end in a dot.
    static func isSafe(_ name: String) -> Bool {
        !name.isEmpty && !name.hasSuffix(".") && !name.hasSuffix(" ")
            && !name.unicodeScalars.contains {
                $0.value < 0x20 || $0.value == 0x7F || "\\:*?\"<>|".unicodeScalars.contains($0)
            }
    }
}
