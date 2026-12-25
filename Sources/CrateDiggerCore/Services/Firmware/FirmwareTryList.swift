import Foundation

/// What Try Another Firmware lists: the other firmwares CrateDigger knows for
/// this iPod, each with its newest release or why that could not be read, and
/// the zip the owner picked. What is said of all of them is in
/// `FirmwareSheetText.asking`.
public struct FirmwareTryList: Equatable, Sendable {
    /// A source's newest release, as far as it is known.
    public enum Answer: Equatable, Sendable {
        case reading
        case read(FirmwareRelease)
        /// With the reason.
        case failed(String)
    }

    /// The two others have the file's name, and the last the reason.
    public enum PickedZip: Equatable, Sendable {
        case reading(String)
        case read(FirmwarePickedZip)
        case failed(String, String)
    }

    public enum Choice: Hashable, Sendable {
        /// The source's id.
        case source(String)
        case zip

        /// What the sheet's button starts.
        public var job: FirmwareJob {
            switch self {
            case .source(let id): return .add(sourceID: id)
            case .zip: return .add(sourceID: nil)
            }
        }
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public enum Press: Equatable, Sendable {
            /// The row can be chosen, for the sheet's button to add it.
            case add
            /// This very firmware is parked in this folder. Opens Switch To.
            case switchTo(String)
        }

        public let choice: Choice
        /// The firmware's or the file's name, and what tells its build.
        public let title, text: String
        /// What to know before it is chosen.
        public let notes: [String]
        /// nil when there is nothing to press, which `text` explains.
        public let press: Press?

        public var id: Choice { choice }
    }

    /// Those CrateDigger knows, in the catalogue's order, then the picked zip.
    public let rows: [Row]
    /// A release could not be read: Try Again asks for it once more.
    public let canReadAgain: Bool

    /// `answers` by the source's id; one that is missing is still being read.
    public init(live: FirmwareInstall, installs: [FirmwareInstall], copies: [FirmwareCopy],
                answers: [String: Answer], zip: PickedZip? = nil) {
        let sources = Self.sources(for: live)
        let target = live.firmware.build?.target ?? ""
        rows = sources.map {
            Self.row(of: $0, answers[$0.id] ?? .reading, target: target, installs: installs, copies: copies)
        } + (zip.map { [Self.row(of: $0, live: live, installs: installs)] } ?? [])
        canReadAgain = sources.contains {
            if case .failed = answers[$0.id] { return true }
            return false
        }
    }

    /// The firmwares there are for this iPod beside the one in use. Empty when
    /// there is none in use.
    public static func sources(for live: FirmwareInstall?) -> [FirmwareSource] {
        guard let live, let target = live.firmware.build?.target else { return [] }
        return FirmwareCatalogue.sources.filter { $0.assetNames[target] != nil && $0.id != live.sourceID }
    }

    public func canAdd(_ choice: Choice?) -> Bool {
        rows.contains { $0.choice == choice && $0.press == .add }
    }

    /// Official Rockbox. Its download servers ask automated visitors to stay
    /// away, so the owner gets the zip there and picks it.
    public static let rockboxPage = URL(string: "https://www.rockbox.org/download/")!

    // MARK: The rows

    private static let isThere = "It is on the iPod already."

    private static func row(of source: FirmwareSource, _ answer: Answer, target: String, installs: [FirmwareInstall],
                            copies: [FirmwareCopy]) -> Row {
        func row(_ text: String, _ notes: [String] = [], _ press: Row.Press? = nil) -> Row {
            Row(choice: .source(source.id), title: source.name, text: text, notes: notes, press: press)
        }
        switch answer {
        case .reading:
            return row("Looking for its newest release…")
        case .failed(let reason):
            return row(FirmwareText.answerLine(.failed(reason), sourceName: source.name, release: nil))
        case .read(let release):
            let build = [FirmwareText.version(of: release), FirmwareText.day(release.fileDate, "d MMM yyyy")].compactMap { $0 }
            if let there = FirmwareActions.parked(release, in: installs, copies: copies) {
                return row(build.joined(separator: " · "), [isThere], .switchTo(there.folderName))
            }
            // The download would be refused.
            guard release.sha256 != nil else {
                return row(FirmwareDownloadError.noDigest(source.name).localizedDescription)
            }
            var notes: [String] = []
            if installs.contains(where: { !$0.isLive && $0.hasImage && $0.sourceID == source.id }) {
                notes.append("Another \(source.name) is on the iPod already. To keep its settings and plays, switch to that "
                             + "one and update it.")
            }
            if !source.startsOn.contains(target) {
                notes.append("CrateDigger has not seen \(source.name) start on this iPod model.")
            }
            return row((build + ["\(size(release.size)) to download"]).joined(separator: " · "), notes, .add)
        }
    }

    private static func row(of zip: PickedZip, live: FirmwareInstall, installs: [FirmwareInstall]) -> Row {
        switch zip {
        case .reading(let name):
            return Row(choice: .zip, title: name, text: "Checking it…", notes: [], press: nil)
        case .failed(let name, let reason):
            return Row(choice: .zip, title: name, text: reason, notes: [], press: nil)
        case .read(let zip):
            func row(_ text: String, _ notes: [String] = [], _ press: Row.Press? = nil) -> Row {
                Row(choice: .zip, title: zip.file.lastPathComponent, text: text, notes: notes, press: press)
            }
            func isOfThisZip(_ install: FirmwareInstall) -> Bool {
                install.hasImage && install.receipt?.packageSHA256?.lowercased() == zip.sha256
            }
            if isOfThisZip(live) { return row("This is the firmware in use now.") }
            let text = [FirmwareText.buildText(zip.package.build), size(zip.size)].compactMap { $0 }.joined(separator: " · ")
            if let there = installs.first(where: { !$0.isLive && isOfThisZip($0) }) {
                return row(text, [isThere], .switchTo(there.folderName))
            }
            return row(text, notes(on: zip, live: live), .add)
        }
    }

    /// Nobody published a checksum of this one, so its maker is only what it says.
    private static func notes(on zip: FirmwarePickedZip, live: FirmwareInstall) -> [String] {
        guard let source = zip.package.sourceID.flatMap(FirmwareCatalogue.source(id:)) else {
            return ["CrateDigger does not know who made this firmware.", "CrateDigger has not seen it start on this iPod model."]
        }
        if source.id == live.sourceID {
            return ["The zip says it is \(source.name), as the one in use is. CrateDigger cannot prove that.",
                    "It starts with settings and plays of its own. To keep yours, use Update… instead."]
        }
        return ["The zip says it is \(source.name). CrateDigger cannot prove that."]
            + (source.startsOn.contains(zip.package.build.target ?? "") ? []
                : ["CrateDigger has not seen \(source.name) start on this iPod model."])
    }

    private static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
