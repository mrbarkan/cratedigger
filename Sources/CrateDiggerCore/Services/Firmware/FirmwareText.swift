import Foundation

/// The words about a firmware, for the Firmware section and the DEVICES ticker.
public enum FirmwareText {
    /// "PodBox · build of 13 Nov 2026", "Unknown Rockbox build · 11 Aug 2026",
    /// and "damaged" behind one the iPod cannot start.
    public static func installLine(_ install: FirmwareInstall) -> String {
        [install.title, buildText(install), install.hasImage ? nil : "damaged"].compactMap { $0 }
            .joined(separator: " · ")
    }

    /// For `FirmwareSituation.hasSwitched`; `live` is the one in place now.
    public static func hasSwitchedLine(_ live: FirmwareInstall) -> String {
        "The switch was made, though the iPod did not confirm it: \(installLine(live)) is in place now. "
            + "Eject the iPod to start it."
    }

    /// Why a run of the installer ended, and in what state the firmware is.
    public static func failure(_ error: Error, deviceName: String) -> String {
        let state = "The firmware on \(deviceName) has not changed."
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

    /// "build of 13 Nov 2026", else "version 3.0.1"; nil when the folder says
    /// neither. The bare day after a title that already says "build".
    public static func buildText(_ install: FirmwareInstall) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        if let date = install.firmware.build?.buildDate.flatMap(calendar.date(from:)) {
            return (install.sourceID == nil ? "" : "build of ") + day(date, "d MMM yyyy")
        }
        return install.firmware.build?.version.map { "version \($0)" }
    }

    /// Why there is no looking for a newer build of this install; nil when there is.
    public static func notCheckedLine(_ install: FirmwareInstall) -> String? {
        guard install.updateSource == nil else { return nil }
        return install.sourceID == nil
            ? "CrateDigger does not know who made this build, so it cannot look for a newer one."
            : "CrateDigger cannot look for new firmware for this iPod model yet."
    }

    public static func answerLine(_ answer: FirmwareUpdateAnswer, sourceName: String,
                                  release: FirmwareRelease?) -> String {
        switch answer {
        case .upToDate:
            return "\(sourceName) is up to date."
        case .incomplete:
            return "Some of \(sourceName)'s audio decoders are not those of the newest release, so some music "
                + "may not play. Copy the newest release onto the iPod again to put them right."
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

    /// A release's notes as plain text to read: no Markdown signs, link
    /// addresses or tables (they list files to download), and one line per
    /// paragraph, so that the text wraps to the window.
    public static func readableNotes(_ notes: String, sourceID: String) -> String {
        var text = notes.replacingOccurrences(of: "\r\n", with: "\n")
        if let start = FirmwareCatalogue.source(id: sourceID)?.notesStart, let range = text.range(of: start) {
            text = String(text[range.lowerBound...])
        }
        text = text.replacingOccurrences(of: #"\[([^\]\n]*)\]\([^)\n]*\)"#, with: "$1", options: .regularExpression)
        for sign in ["**", "`"] { text = text.replacingOccurrences(of: sign, with: "") }

        var paragraphs: [String] = [], joinsNext = false
        for line in text.components(separatedBy: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.isEmpty || line.hasPrefix("|") {
                if let last = paragraphs.last, !last.isEmpty { paragraphs.append("") }
                joinsNext = false
            } else if line.hasPrefix("#") {
                paragraphs.append(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                joinsNext = false
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                paragraphs.append("• " + line.dropFirst(2))
                joinsNext = true
            } else if joinsNext {
                paragraphs[paragraphs.count - 1] += " " + line
            } else {
                paragraphs.append(line)
                joinsNext = true
            }
        }
        return paragraphs.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What tells releases apart: the version for a firmware that has one,
    /// else the day of the file.
    private static func releaseName(_ release: FirmwareRelease, dayFormat: String) -> String {
        guard FirmwareCatalogue.source(id: release.sourceID)?.buildMark == .version else {
            return day(release.fileDate, dayFormat)
        }
        return release.tag.hasPrefix("v") ? String(release.tag.dropFirst()) : release.tag
    }

    private static func day(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
