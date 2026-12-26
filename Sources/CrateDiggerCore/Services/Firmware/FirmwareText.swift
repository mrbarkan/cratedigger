import Foundation

/// The words about a firmware, for the Firmware section and the DEVICES ticker.
/// Those of the sheet are in `FirmwareSheetText`.
public enum FirmwareText {
    /// "PodBox of 13 Nov 2026", "PodBox 3.0.1", or only the title.
    public static func name(of install: FirmwareInstall) -> String {
        name(install.title, day: buildDay(install), version: install.firmware.build?.version)
    }

    /// What tells installs with one name apart, by folder: Put Back a Copy
    /// leaves two of one build on the iPod, each with its own settings and
    /// plays. Nothing for one whose name no other has. The copy that was made
    /// when a folder was parked says when.
    public static func marks(_ installs: [FirmwareInstall], copies: [FirmwareCopy],
                             timeZone: TimeZone = .current) -> [String: String] {
        var marks: [String: String] = [:]
        for alike in Dictionary(grouping: installs, by: name(of:)).values where alike.count > 1 {
            var undated = 0
            for install in alike {
                if install.isLive {
                    marks[install.folderName] = "in use now"
                } else if install.isUnused(copies: copies) {
                    marks[install.folderName] = "not used yet"
                } else if let copy = copies.first(where: { $0.info.parkedAs == install.folderName }) {
                    marks[install.folderName] = "used until "
                        + day(copy.info.createdAt, "d MMM yyyy, HH:mm", timeZone: timeZone)
                } else {
                    undated += 1
                    marks[install.folderName] = "\(undated)"
                }
            }
        }
        return marks
    }

    /// The name of the install in `folder`, told apart from the others; nil
    /// when it is not one of them.
    static func name(of folder: String, among installs: [FirmwareInstall], copies: [FirmwareCopy]) -> String? {
        guard let install = installs.first(where: { $0.folderName == folder }) else { return nil }
        return name(of: install) + (marks(installs, copies: copies)[folder].map { " (\($0))" } ?? "")
    }

    public static func name(of copy: FirmwareCopy) -> String {
        name(copy.info.title, day: copy.info.buildDay.flatMap(day(ofISO:)), version: copy.info.build)
    }

    /// From a report's words, "PodBox" and "build of 23 Dec 2026".
    static func name(_ title: String, build: String) -> String {
        let known = [("build of ", " of "), ("version ", " ")]
        for (start, joined) in known where build.hasPrefix(start) { return title + joined + build.dropFirst(start.count) }
        return build.isEmpty ? title : "\(title) of \(build)"
    }

    private static func name(_ title: String, day date: Date?, version: String?) -> String {
        if let date { return "\(title) of \(day(date, "d MMM yyyy"))" }
        return version.map { "\(title) \(number($0))" } ?? title
    }

    /// What tells this build from others of its maker: "13 Nov 2026" or "3.0.1".
    public static func mark(of install: FirmwareInstall) -> String? {
        buildDay(install).map { day($0, "d MMM yyyy") } ?? install.firmware.build?.version.map(number)
    }

    public static func name(of release: FirmwareRelease) -> String {
        let title = FirmwareCatalogue.source(id: release.sourceID)?.name ?? "The firmware"
        let mark = mark(of: release)
        return title + (mark.first?.isNumber == true && mark.contains(" ") ? " of " : " ") + mark
    }

    public static func mark(of release: FirmwareRelease) -> String { releaseName(release, dayFormat: "d MMM yyyy") }

    /// `FirmwareSituation` is nil: nothing is known, least of all that there
    /// is no firmware.
    static func couldNotLook(isIPod: Bool = true) -> String {
        "CrateDigger could not look at the firmware folders on this \(isIPod ? "iPod" : "device"). "
            + "Disconnect it and connect it again."
    }

    /// Why its keys stay off on a player that cannot make the first try.
    static let neverChanged = "CrateDigger does not change the firmware on this device."

    /// Up to the switch this is what every end of a run has to say.
    static func unchanged(_ deviceName: String) -> String { "The firmware on \(deviceName) has not changed." }

    /// A `rockbox.ipod` in the iPod's root.
    public static let rootImageNote = "There is also a rockbox.ipod outside the firmware folder. The iPod can start "
        + "it when the folder's own does not, and then a fault does not show. Delete it in Finder if you no longer "
        + "need it."

    /// On DEVICES, before anything else.
    public static let unfinishedTicker = "FIRMWARE NOT FINISHED"

    /// "PodBox · build of 13 Nov 2026", "Unknown Rockbox build · 11 Aug 2026",
    /// and "damaged" behind one the iPod cannot start.
    public static func installLine(_ install: FirmwareInstall) -> String {
        [install.title, buildText(install), install.hasImage ? nil : "damaged"].compactMap { $0 }
            .joined(separator: " · ")
    }

    /// What the probe read of `.rockbox`, with the same word behind it.
    public static func probeLine(_ firmware: DeviceFirmware, situation: FirmwareSituation?) -> String {
        firmware.summaryLine + (situation?.hasDamagedLive == true ? " · damaged" : "")
    }

    /// For `FirmwareSituation.hasSwitched`; `live` is the one in place now.
    public static func hasSwitchedLine(_ live: FirmwareInstall) -> String {
        "The switch was made, though the iPod did not confirm it: \(installLine(live)) is in place now. "
            + "Eject the iPod to start it. If it does not start by itself, hold Menu + Select until the logo shows."
    }

    /// Why a run of the installer ended, and in what state the firmware is.
    /// `removed` older ones went before it, in a row of removals.
    public static func failure(_ error: Error, deviceName: String, removed: Int = 0, of job: FirmwareJob? = nil) -> String {
        // One that is gone or hangs is not there to be ejected.
        let isLost = [.gone, .notMounted, .otherVolume, .noAnswer].contains(error as? FirmwareVolumeError)
        let state = state(on: deviceName, removed: removed, of: isLost ? nil : job)
        switch error {
        case is CancellationError: return "Stopped. " + state
        // These say themselves what is in place.
        case FirmwareInstallError.withoutFirmware, FirmwareInstallError.unconfirmed, FirmwareInstallError.noFirmware:
            return error.localizedDescription
        default:
            let reason = error.localizedDescription
            return reason + (reason.hasSuffix(".") ? " " : ". ") + state
        }
    }

    static func state(on deviceName: String, removed: Int, of job: FirmwareJob? = nil) -> String {
        if case .finishSwitch = job {
            // In Apple's disk mode it does not start by itself.
            return unchanged(deviceName)
                + " To start it as before, eject the iPod, then hold Menu + Select until the logo shows."
        }
        guard removed > 0 else { return unchanged(deviceName) }
        return "\(removed) older firmware\(removed == 1 ? " was" : "s were") removed from \(deviceName) before that. "
            + "The one in use was not touched."
    }

    /// "build of 13 Nov 2026", else "version 3.0.1"; nil when the folder says
    /// neither. The bare day after a title that already says "build".
    public static func buildText(_ install: FirmwareInstall) -> String? {
        if let date = buildDay(install) {
            return (install.sourceID == nil ? "" : "build of ") + day(date, "d MMM yyyy")
        }
        return install.firmware.build?.version.map { "version \($0)" }
    }

    /// The same for a zip that is not installed yet.
    static func buildText(_ build: RockboxBuildInfo) -> String? {
        build.buildDay.flatMap(day(ofISO:)).map { "build of " + day($0, "d MMM yyyy") } ?? build.version.map { "version \($0)" }
    }

    /// Why there is no looking for a newer build of this install; nil when there is.
    public static func notCheckedLine(_ install: FirmwareInstall, isIPod: Bool = true) -> String? {
        guard install.updateSource == nil else { return nil }
        return install.sourceID == nil
            ? "CrateDigger does not know who made this build, so it cannot look for a newer one."
            : "CrateDigger cannot look for new firmware for this \(isIPod ? "iPod" : "device") model yet."
    }

    public static func answerLine(_ answer: FirmwareUpdateAnswer, sourceName: String,
                                  release: FirmwareRelease?) -> String {
        switch answer {
        case .upToDate:
            return "\(sourceName) is up to date."
        case .incomplete:
            return "Some of \(sourceName)'s audio decoders are not those of the newest release, so some music "
                + "may not play. An update puts them right."
        case .newer:
            let name = release.map { ": " + releaseName($0, dayFormat: "d MMM yyyy") } ?? ""
            return "A newer \(sourceName) is available\(name)."
        case .ahead:
            let date = release.map { ", from \(day($0.fileDate, "d MMM yyyy"))" } ?? ""
            return "This build is newer than \(sourceName)'s newest release\(date)."
        case .cannotTell:
            let date = release.map { " Its newest release is from \(day($0.fileDate, "d MMM yyyy"))." } ?? ""
            return "There may be a newer build of \(sourceName).\(date)"
        case .failed(let reason):
            return "Could not check. \(reason)"
        }
    }

    /// "PODBOX 23 DEC AVAILABLE", only when a newer release is certain.
    public static func ticker(_ answer: FirmwareUpdateAnswer, release: FirmwareRelease?) -> String? {
        guard answer == .newer, let release,
              let source = FirmwareCatalogue.source(id: release.sourceID) else { return nil }
        return "\(source.name) \(releaseName(release, dayFormat: "d MMM")) available".uppercased()
    }

    /// A paragraph of a release's notes; an empty one is a gap.
    public struct NoteLine: Equatable, Sendable {
        public internal(set) var text: String
        public let isHeading: Bool
    }

    /// A release's notes as plain text to read: no Markdown signs, link
    /// addresses or tables (they list files to download), and one line per
    /// paragraph, so that the text wraps to the window.
    public static func readableNotes(_ notes: String, sourceID: String) -> String {
        noteLines(notes, sourceID: sourceID).map(\.text).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func noteLines(_ notes: String, sourceID: String) -> [NoteLine] {
        var text = notes.replacingOccurrences(of: "\r\n", with: "\n")
        if let start = FirmwareCatalogue.source(id: sourceID)?.notesStart, let range = text.range(of: start) {
            text = String(text[range.lowerBound...])
        }
        text = text.replacingOccurrences(of: #"\[([^\]\n]*)\]\([^)\n]*\)"#, with: "$1", options: .regularExpression)
        for sign in ["**", "`"] { text = text.replacingOccurrences(of: sign, with: "") }

        var paragraphs: [NoteLine] = [], joinsNext = false
        func add(_ text: String, isHeading: Bool = false) { paragraphs.append(NoteLine(text: text, isHeading: isHeading)) }
        for line in text.components(separatedBy: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.isEmpty || line.hasPrefix("|") {
                if paragraphs.last?.text.isEmpty == false { add("") }
                joinsNext = false
            } else if line.hasPrefix("#") {
                add(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces), isHeading: true)
                joinsNext = false
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                add("• " + line.dropFirst(2))
                joinsNext = true
            } else if joinsNext {
                paragraphs[paragraphs.count - 1].text += " " + line
            } else {
                add(line)
                joinsNext = true
            }
        }
        return paragraphs
    }

    /// The first paragraphs of readable notes, each of them whole; nil when
    /// that is all there is. PodBox's run to a hundred lines.
    public static func opening(ofNotes notes: String, limit: Int = 700) -> String? {
        var opening: [String] = [], length = 0
        for paragraph in notes.components(separatedBy: "\n") {
            // Never only the heading.
            let hasText = opening.filter { !$0.isEmpty }.count > 1
            if hasText, !paragraph.isEmpty, length + paragraph.count > limit {
                return opening.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            opening.append(paragraph)
            length += paragraph.count
        }
        return nil
    }

    /// What tells releases apart: the version for a firmware that has one,
    /// else the day of the file.
    private static func releaseName(_ release: FirmwareRelease, dayFormat: String) -> String {
        guard FirmwareCatalogue.source(id: release.sourceID)?.buildMark == .version else {
            return day(release.fileDate, dayFormat)
        }
        return number(release.tag)
    }

    /// "5.5"; nil for a project that keeps replacing one release.
    static func version(of release: FirmwareRelease) -> String? {
        guard case .newest = FirmwareCatalogue.source(id: release.sourceID)?.tag else { return nil }
        return number(release.tag)
    }

    /// A project writes "v5.5" as its tag and in its builds, or not.
    private static func number(_ tag: String) -> String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }

    /// A build's day is a day in UTC.
    private static func buildDay(_ install: FirmwareInstall) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return install.firmware.build?.buildDate.flatMap(calendar.date(from:))
    }

    /// Of "2026-11-13".
    static func day(ofISO text: String) -> Date? {
        ISO8601DateFormatter().date(from: text + "T00:00:00Z")
    }

    static func day(_ date: Date, _ format: String, timeZone: TimeZone? = TimeZone(identifier: "UTC")) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
