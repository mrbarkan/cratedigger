import Foundation

/// The firmwares the Firmware page names, each with one line on what it is
/// like. Everything else about them is on Quitanda.
public enum FirmwareGuide {
    public struct Entry: Identifiable, Equatable, Sendable {
        /// As in `FirmwareCatalogue`, and "rockbox".
        public let id, name: String
        /// What it is like, in a few words.
        public let wish: String
        /// Its project's own page.
        public let homepage: URL
    }

    public static let entries = [
        Entry(id: "podbox", name: "PodBox", wish: "Covers and artist photos in the menus",
              homepage: URL(string: "https://github.com/anthonyfletcher/podbox")!),
        Entry(id: "rockpod", name: "RockPod", wish: "Flip through your albums",
              homepage: URL(string: "https://github.com/nuxcodes/rockpod")!),
        Entry(id: "rockwheel", name: "RockWheel", wish: "The feel of Apple's own menus",
              homepage: URL(string: "https://github.com/ssarkisy/RockWheel")!),
        Entry(id: "rockbox", name: "Rockbox", wish: "The original, to make your own",
              homepage: FirmwareTryList.rockboxPage),
    ]

    public static func entry(id: String) -> Entry? { entries.first { $0.id == id } }
}

/// The owner's catalogue of iPod firmwares, where the pages here lead. It is
/// about iPods only, and CrateDigger reads nothing from it.
public enum Quitanda {
    /// All firmwares.
    public static let shelf = URL(string: "https://quitanda.mrbarkan.com/")!
    /// From Apple's software to the first firmware.
    public static let start = URL(string: "https://quitanda.mrbarkan.com/start/ipod-users/")!

    /// `id`: `FirmwareGuide.Entry.id`, which is the page's name there too.
    public static func page(ofFirmware id: String) -> URL { shelf.appendingPathComponent("firmware/\(id)/") }
}
