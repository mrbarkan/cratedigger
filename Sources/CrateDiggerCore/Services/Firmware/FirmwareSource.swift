import Foundation

/// A project that publishes Rockbox builds, and what CrateDigger needs to know
/// to find the newest one. Adding a firmware is a new entry here.
public struct FirmwareSource: Identifiable, Sendable {
    public enum Tag: Sendable {
        /// One release that is replaced by each build.
        case fixed(String)
        /// The repository's latest release.
        case newest
    }

    /// How a release and a build on the iPod are compared.
    public enum BuildMark: Sendable { case day, version }

    public let id, name: String
    /// "owner/name" on GitHub.
    public let repository: String
    public let tag: Tag
    public let flavour: RockboxFlavour
    public let buildMark: BuildMark
    /// `rockbox-info.txt` target to the release's file names, best first.
    public private(set) var assetNames: [String: [String]]
    public let homepage: URL
    /// How this firmware finds the music on the iPod.
    public let musicNote: String
    /// Settings a newer build takes differently when the owner never set them.
    public let changedDefaults: [ChangedDefault]
    /// The models it was seen to start on, by hand (`docs/PODBOX_CHECKS.md`).
    /// Before any other is tried the owner is told that it was not.
    let startsOn: Set<String>
    /// "owner/name" of a release with one zip for each theme.
    public let themeRepository: String?
    /// The heading in the release notes where what changed begins, for a
    /// project that puts how to install first.
    let notesStart: String?

    init(id: String, name: String, repository: String, tag: Tag, flavour: RockboxFlavour,
         buildMark: BuildMark, assetNames: [String: [String]], musicNote: String,
         notesStart: String? = nil, changedDefaults: [ChangedDefault] = [],
         themeRepository: String? = nil, startsOn: Set<String> = []) {
        self.id = id
        self.name = name
        self.repository = repository
        self.tag = tag
        self.flavour = flavour
        self.buildMark = buildMark
        self.assetNames = assetNames
        homepage = URL(string: "https://github.com/\(repository)")!
        self.musicNote = musicNote
        self.notesStart = notesStart
        self.changedDefaults = changedDefaults
        self.themeRepository = themeRepository
        self.startsOn = startsOn
    }

    /// For a folder that has `tools/`, which an update takes from the package
    /// alone: the zips that have them come first.
    public var preferringTools: FirmwareSource {
        var source = self
        source.assetNames = assetNames.mapValues { names in
            func lacksTools(_ name: String) -> Bool { name.contains("-no-tools") }
            return names.filter { !lacksTools($0) } + names.filter(lacksTools)
        }
        return source
    }
}

/// The firmwares CrateDigger knows. The iPod Video only, for now.
public enum FirmwareCatalogue {
    public static let sources: [FirmwareSource] = [
        FirmwareSource(id: "podbox", name: "PodBox", repository: "anthonyfletcher/podbox",
                       tag: .fixed("latest"), flavour: .podBox, buildMark: .day,
                       // Without the Windows tools first: the same firmware, smaller.
                       assetNames: ["ipodvideo": ["rockbox-ipodvideo-5g-no-tools.zip", "rockbox-ipodvideo-5g.zip"]],
                       musicNote: "PodBox builds its own library from the files on the iPod.",
                       notesStart: "### Before you update",
                       changedDefaults: FirmwareDefaults.podBox,
                       themeRepository: "anthonyfletcher/podbox-themes",
                       startsOn: ["ipodvideo"]),
        FirmwareSource(id: "rockpod", name: "RockPod", repository: "nuxcodes/rockpod",
                       tag: .newest, flavour: .stockRockbox, buildMark: .day,
                       assetNames: ["ipodvideo": ["rockbox-ipodvideo-5g.zip", "rockbox-5g.zip"]],
                       musicNote: "RockPod has a music library of its own. Open Database on the iPod and answer Yes to build it. "
                           + "Your files are not touched."),
        FirmwareSource(id: "rockwheel", name: "RockWheel", repository: "ssarkisy/RockWheel",
                       tag: .newest, flavour: .stockRockbox, buildMark: .version,
                       assetNames: ["ipodvideo": ["rockbox.zip"]],
                       musicNote: "RockWheel adds the songs to a library of its own when it first starts."),
    ]

    public static func source(id: String) -> FirmwareSource? { sources.first { $0.id == id } }
}
