import Foundation

/// The words about a firmware, for the Firmware section and the DEVICES ticker.
public enum FirmwareText {
    /// "PodBox · build of 13 Nov 2026".
    public static func installLine(_ install: FirmwareInstall) -> String {
        [install.title, buildText(install)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "build of 13 Nov 2026", else "version 3.0.1"; nil when the folder says neither.
    public static func buildText(_ install: FirmwareInstall) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        if let date = install.firmware.build?.buildDate.flatMap(calendar.date(from:)) {
            return "build of " + day(date, "d MMM yyyy")
        }
        return install.firmware.build?.version.map { "version \($0)" }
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
