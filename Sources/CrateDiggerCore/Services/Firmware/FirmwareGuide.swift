import Foundation

/// The guide to the four firmwares on the Firmware page: what each project
/// says of itself, never what CrateDigger found out. Whoever changes a line
/// reads its page again, and moves `readOn` once all of them were read.
/// What was corrected or left out, and why, is in
/// `docs/superpowers/specs/2026-12-25-firmware-guide-facts.md`.
public enum FirmwareGuide {
    /// One claim and the page it was read from.
    public struct Said: Equatable, Sendable {
        public let text: String
        public let page: URL
    }

    /// A release that is not looked up.
    public struct Release: Equatable, Sendable {
        public let version: String
        /// "2025-04-01".
        public let day: String
        /// nil when its page does not say.
        public let size: String?
        public let page: URL
    }

    public struct Entry: Identifiable, Equatable, Sendable {
        /// As in `FirmwareCatalogue`, and "rockbox".
        public let id, name: String
        /// Whom it is for, in a few words.
        public let wish: String
        public let what: Said
        public let goodAt, goodToKnow: [Said]
        /// The players it runs on.
        public let models: Said
        /// What its page key opens.
        public let homepage: URL
        /// Rockbox only: its servers ask automated visitors to stay away.
        public let handWritten: Release?
    }

    /// One row of the comparison.
    public struct Row: Identifiable, Equatable, Sendable {
        public let id, title: String
        /// By `Entry.id`. One that is missing is not on the project's pages.
        public let cells: [String: Said]

        public func text(for entryID: String) -> String { cells[entryID]?.text ?? FirmwareGuide.notStated }
    }

    /// The day all pages were read.
    public static let readOn = "2026-12-26"
    public static let notStated = "Not stated"

    /// Two short paragraphs, true of any player. `canChange`: CrateDigger adds
    /// and switches firmwares on this one.
    public static func whatIsAFirmware(canChange: Bool) -> [String] {
        ["A firmware is the software that runs the player itself: the menus, the music and everything you see on its screen.",
         (canChange ? "CrateDigger can keep several and change between them. Your music stays where it is. " : "")
             + "Each has its own settings, plays and music list, so things can look different after a change."]
    }

    /// For an iPod with another firmware on it only.
    public static let applesSoftware = Said(
        text: "To start Apple's own software once, slide the Hold switch on as the iPod starts. With PodBox's own "
            + "starter program (the small one that runs first and starts a firmware), hold Menu instead.",
        page: PodBox.installGuide)
    /// The same in the drawing.
    public static let applesSoftwareShort = Said(text: "Starts with the Hold switch on", page: PodBox.installGuide)

    public static let entries = [podBox, rockPod, rockWheel, rockbox]

    public static func entry(id: String) -> Entry? { entries.first { $0.id == id } }

    // MARK: The pages

    private enum PodBox {
        static let home = URL(string: "https://github.com/anthonyfletcher/podbox")!
        static let installGuide = URL(string: "https://github.com/anthonyfletcher/podbox/blob/master/docs/podbox/ipod-install-guide.md")!
        static let release = URL(string: "https://github.com/anthonyfletcher/podbox/releases/tag/latest")!
    }

    private enum RockPod {
        static let home = URL(string: "https://github.com/nuxcodes/rockpod")!
        static let releases = URL(string: "https://github.com/nuxcodes/rockpod/releases")!
    }

    private enum RockWheel {
        static let home = URL(string: "https://github.com/ssarkisy/RockWheel")!
        static let advanced = URL(string: "https://github.com/ssarkisy/RockWheel/blob/main/docs/advanced.md")!
        static let releases = URL(string: "https://github.com/ssarkisy/RockWheel/releases")!
    }

    private enum Rockbox {
        static let home = URL(string: "https://www.rockbox.org/")!
        static let why = URL(string: "https://www.rockbox.org/wiki/WhyRockbox")!
        static let notes = URL(string: "https://www.rockbox.org/wiki/ReleaseNotes400")!
        static let video = URL(string: "https://www.rockbox.org/wiki/PluginMpegplayer")!
        static let database = URL(string: "https://www.rockbox.org/wiki/DataBase")!
    }

    private static func said(_ page: URL, _ texts: String...) -> [Said] { texts.map { Said(text: $0, page: page) } }

    // MARK: The four

    private static let podBox = Entry(
        id: "podbox", name: "PodBox", wish: "Covers and artist photos in the menus",
        what: Said(text: "Rockbox, reworked: covers and artist photos beside every list, and colours taken from "
                       + "what is playing.", page: PodBox.home),
        goodAt: said(PodBox.home,
                     "Radio stations, moods and playlists from your own music",
                     "A yearly report of what you listened to",
                     "Audiobooks and podcasts go on where you stopped",
                     "Lyrics that follow the song, once you add them",
                     "Videos with posters, on the iPod Video and Classic"),
        goodToKnow: said(PodBox.home,
                         "Rockbox's starter program has to be on the iPod first",
                         "Rockbox's games are gone. Its own do not run on the iPod mini",
                         "It is slow at first, while it builds its library and covers",
                         "Moods need a very long look at your music on the iPod first",
                         "Most videos have to be converted before they play"),
        models: Said(text: "iPod Video, Classic, photo and color, the iPod 4G with a grey screen, the first iPod mini "
                         + "and, less tested, the HiFi Walker H2.", page: PodBox.home),
        homepage: PodBox.home, handWritten: nil)

    private static let rockPod = Entry(
        id: "rockpod", name: "RockPod", wish: "Flip through your albums",
        what: Said(text: "A version of Rockbox with a Cover Flow like Apple's, and colours taken from the cover of "
                       + "the song.", page: RockPod.home),
        goodAt: said(RockPod.home,
                     "Flip through your albums as in Apple's Cover Flow",
                     "The colours change with the cover of the song playing",
                     "All of Rockbox's own menus are there",
                     "Songs show their title without the track number"),
        goodToKnow: said(RockPod.home,
                         "Digital sound through the dock works on the iPod Classic only",
                         "Its battery and flash card gains are for the iPod Classic only",
                         "Rockbox's starter program has to be on the iPod first"),
        models: Said(text: "iPod Video (5th and 5.5th generation) and iPod Classic (6th and 7th generation).",
                     page: RockPod.home),
        homepage: RockPod.home, handWritten: nil)

    private static let rockWheel = Entry(
        id: "rockwheel", name: "RockWheel", wish: "The feel of Apple's own menus",
        what: Said(text: "Looks and works like Apple's own menus, is built on Rockbox, and still syncs with Finder "
                       + "or iTunes.", page: RockWheel.home),
        goodAt: said(RockWheel.home,
                     "Sync with Finder or iTunes, or drag folders onto the iPod",
                     "Cover Flow, and large lyrics for songs that have timed ones",
                     "Smart playlists, mixes and a listening history",
                     "Plays films and shows you sync, on the iPod Video and Classic",
                     "Every theme has a dark version"),
        goodToKnow: said(RockWheel.advanced, "Videos you copy by hand are not in its Videos menu")
            + said(RockWheel.home,
                   "Copy protected songs and videos do not play",
                   "Covers of music you drag on may need converting with its app",
                   "Its maker has not tried the iPod Video with 60 or 80 GB",
                   "It asks for about 230 MB of free space on an iPod Video"),
        models: Said(text: "iPod Video (5th and 5.5th generation), iPod Photo and the 4th generation with a colour "
                         + "screen, iPod Classic (beta).", page: RockWheel.home),
        homepage: RockWheel.home, handWritten: nil)

    private static let rockbox = Entry(
        id: "rockbox", name: "Rockbox", wish: "The original, to make your own",
        what: Said(text: "Free software for a great many music players, written by its users and begun in 2001.",
                   page: Rockbox.why),
        goodAt: said(Rockbox.why,
                     "Plays more than 30 kinds of music files, FLAC too",
                     "Ten band equalizer, and albums without gaps between songs",
                     "Make your own themes, or use those of others",
                     "Many games and small apps",
                     "Menus in many languages, also spoken aloud"),
        goodToKnow: said(Rockbox.video, "On the iPod Video, videos play very badly")
            + said(Rockbox.notes,
                   "Version 4.0 came over five years after the one before",
                   "Browsing by album artist needs that tag in your songs"),
        models: Said(text: "iPod from the 1st generation to the Classic, iPod mini, the first two iPod nano, and many "
                         + "players of other makers.", page: Rockbox.home),
        homepage: FirmwareTryList.rockboxPage,
        handWritten: Release(version: "4.0", day: "2025-04-01", size: nil, page: FirmwareTryList.rockboxPage))

    // MARK: Side by side

    /// Each cell fits a quarter of the page: 44 characters at most.
    public static let compare = [
        row("look", "Look",
            podBox: Said(text: "Full of covers, colours follow them", page: PodBox.home),
            rockPod: Said(text: "Cover Flow, colours from the cover", page: RockPod.home),
            rockWheel: Said(text: "Like Apple's menus", page: RockWheel.home),
            rockbox: Said(text: "Changes with the theme you choose", page: Rockbox.why)),
        row("library", "Music library",
            podBox: Said(text: "Its own, from the tags in your songs", page: PodBox.home),
            rockPod: Said(text: "Rockbox's, called Database", page: RockPod.home),
            rockWheel: Said(text: "From Finder, iTunes or song tags", page: RockWheel.home),
            rockbox: Said(text: "Called Database, from song tags", page: Rockbox.database)),
        row("covers", "Album covers",
            podBox: Said(text: "Yes, in lists and to flip through", page: PodBox.home),
            rockPod: Said(text: "Yes, also in Cover Flow", page: RockPod.home),
            rockWheel: Said(text: "Yes, also in Cover Flow", page: RockWheel.home),
            rockbox: Said(text: "Yes, also in its PictureFlow", page: Rockbox.notes)),
        row("artistPictures", "Artist photos",
            podBox: Said(text: "Yes, once you add them", page: PodBox.home)),
        row("video", "Video",
            podBox: Said(text: "iPod Video and Classic, most converted first", page: PodBox.home),
            rockWheel: Said(text: "Synced ones, on iPod Video and Classic", page: RockWheel.home),
            rockbox: Said(text: "Old file types, bad on iPod Video", page: Rockbox.video)),
        row("playlists", "Playlists",
            podBox: Said(text: "Your own, by mood, as radio stations", page: PodBox.home),
            rockPod: Said(text: "Yes, as in Rockbox", page: RockPod.home),
            rockWheel: Said(text: "Synced, your own, smart and mixes", page: RockWheel.home),
            rockbox: Said(text: "Yes, also made on the player", page: Rockbox.why)),
        row("playCounts", "Play counts",
            podBox: Said(text: "Yes, with a yearly report", page: PodBox.home),
            rockWheel: Said(text: "Yes, with a listening history", page: RockWheel.home),
            rockbox: Said(text: "Yes, once you turn them on", page: Rockbox.database)),
        row("themes", "Themes",
            podBox: Said(text: "Two, and four for iPod Video and Classic", page: PodBox.home),
            rockPod: Said(text: "One, and one more on its page", page: RockPod.home),
            rockWheel: Said(text: "Five of its own, light and dark", page: RockWheel.home),
            rockbox: Said(text: "Your own, or shared by others", page: Rockbox.why)),
        row("extras", "Games and extras",
            podBox: Said(text: "Own games (not on the mini), books", page: PodBox.home),
            rockWheel: Said(text: "Five games, eight to add, photos", page: RockWheel.home),
            rockbox: Said(text: "Many games and small apps", page: Rockbox.why)),
        row("sound", "Sound controls",
            podBox: Said(text: "Ten band equalizer, virtual speakers", page: PodBox.home),
            rockPod: Said(text: "Rockbox's equalizer and crossfeed", page: RockPod.home),
            rockWheel: Said(text: "Ten band equalizer and effects", page: RockWheel.home),
            rockbox: Said(text: "Ten band equalizer and crossfeed", page: Rockbox.why)),
        row("updates", "New versions",
            podBox: Said(text: "One build, replaced each time", page: PodBox.release),
            rockPod: Said(text: "Many early in 2026, last in August", page: RockPod.releases),
            rockWheel: Said(text: "Several a month since Nov 2026", page: RockWheel.releases),
            rockbox: Said(text: "Far apart, test builds every night", page: Rockbox.notes)),
        row("basedOn", "Based on",
            podBox: Said(text: "Rockbox and RockPod", page: PodBox.home),
            rockPod: Said(text: "Rockbox", page: RockPod.home),
            rockWheel: Said(text: "Rockbox", page: RockWheel.home),
            rockbox: Said(text: "None, written from scratch", page: Rockbox.notes)),
    ]

    private static func row(_ id: String, _ title: String, podBox: Said? = nil, rockPod: Said? = nil,
                            rockWheel: Said? = nil, rockbox: Said? = nil) -> Row {
        let cells = ["podbox": podBox, "rockpod": rockPod, "rockwheel": rockWheel, "rockbox": rockbox]
        return Row(id: id, title: title, cells: cells.compactMapValues { $0 })
    }
}
