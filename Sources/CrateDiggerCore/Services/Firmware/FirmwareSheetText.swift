import Foundation

/// The words of the firmware sheet. They say what happens, what state the iPod
/// is in and what to do, in words anyone knows.
public enum FirmwareSheetText {
    public struct Asking: Equatable, Sendable {
        public let title: String
        public let lines: [String]
        /// nil where each step has its own.
        public let button: String?
    }

    // MARK: What is asked

    /// What becomes of the firmware in use when a copy takes its place.
    static let staysBeside = "What is in use now is copied to this Mac first and stays on the iPod beside it, "
        + "with its settings and plays."

    public static func asking(_ action: FirmwareAction, installs: [FirmwareInstall], copies: [FirmwareCopy],
                              situation: FirmwareSituation?, deviceName: String) -> Asking {
        let live = installs.first(where: \.isLive)
        func name(_ folder: String) -> String {
            FirmwareText.name(of: folder, among: installs, copies: copies) ?? "the other firmware"
        }
        let copied = "A full copy of what is in use goes to this Mac first."
        let untouched = "Music and playlists are not touched. Keep the iPod plugged in."
        /// Each of the two has its own.
        func settingsStay() -> String {
            let present = live.map { name($0.folderName) } ?? "the one in use"
            return "It has the settings and plays it had when it was last in use. Those of \(present) stay with that "
                + "one, and are there again when you switch back."
        }
        /// Which it is not after an older copy was put back.
        func isOlder(_ folder: String) -> Bool {
            let day = installs.first { $0.folderName == folder }?.firmware.build?.buildDay
            guard let day, let present = live?.firmware.build?.buildDay else { return false }
            return day < present
        }

        switch action {
        case .update:
            return Asking(title: "Update \(live?.title ?? "the firmware") on \(deviceName)?", lines: [untouched],
                          button: "Back Up and Update")
        case .goBack(let folder):
            return Asking(title: "Go back to \(name(folder))?",
                          lines: [isOlder(folder)
                                  ? "Settings and plays made since the update stay with the newer version, and are "
                                      + "there again when you switch to it."
                                  : settingsStay(), copied, untouched],
                          button: "Go Back")
        case .switchTo(let folder):
            return Asking(title: "Switch to \(name(folder))?", lines: [settingsStay(), copied, untouched],
                          button: "Switch")
        case .remove(let folders):
            let safe = " goes to this Mac first, so it can be put back. The firmware in use is not touched."
            guard folders.count > 1 else {
                return Asking(title: "Remove \(name(folders.first ?? "")) from \(deviceName)?",
                              lines: ["A full copy" + safe], button: "Remove")
            }
            return Asking(title: "Remove \(folders.count) older firmwares from \(deviceName)?",
                          lines: [folders.map(name).joined(separator: ", "), "A full copy of each" + safe],
                          button: "Remove")
        case .putBackACopy:
            return Asking(title: "Put back a copy on \(deviceName)?",
                          lines: [live != nil ? staysBeside : situation == nil ? FirmwareText.couldNotLook
                                  : "\(deviceName) has no firmware in place now, so nothing is replaced. If the run "
                                      + "stops half way, start it again: it goes on where it was.", untouched],
                          button: "Put Back")
        case .finish where situation == nil:
            return Asking(title: "The firmware on \(deviceName)", lines: [FirmwareText.couldNotLook], button: nil)
        case .finish where situation?.isUnfinished == false:
            // It was seen to meanwhile, perhaps by hand.
            return Asking(title: "The firmware on \(deviceName) is in order", lines: ["There is nothing left to do."],
                          button: nil)
        case .finish:
            let state = live != nil
                ? "The last run was cut off. \(deviceName) still starts the firmware it had. "
                : "\(deviceName) has no firmware in place now, so it does not start. Your music is not touched. "
            return Asking(title: "The firmware on \(deviceName) is not finished",
                          lines: [state + "Nothing happens until you choose."]
                              + (situation?.hasRootImage == true ? [FirmwareText.rootImageNote] : []),
                          button: nil)
        }
    }

    // MARK: The rows of an update

    /// What the owner asked for by name.
    public static let staysYours = "Your settings, EQ and sound profiles, themes and their options, menus, library, "
        + "plays, bookmarks and game scores come along. They are never overwritten or lost."
    public static let keepDefaults = "Keep volume and dock sound as they are now"
    /// The name is in the label itself: several stand below each other.
    public static func newestTheme(_ name: String) -> String { "Get the newest version of \(name) too" }
    public static let themesStay = "Themes come along as they are."
    public static let onlyTheNewestNotes = "These notes cover only the newest release."

    public static func replacedRow(_ sourceName: String) -> String { "\(sourceName)'s own files." }

    public static func firstRow(bytes: Int64) -> String { "A full copy goes to this Mac (\(size(bytes)))." }

    /// `files` nil: nothing on the iPod tells which the owner changed.
    public static func editedLine(_ files: [String]?, sourceName: String) -> String? {
        guard let files else {
            return "If you changed one of \(sourceName)'s own files, your change stays with the version you have now."
        }
        guard !files.isEmpty else { return nil }
        return "You changed \(FirmwareTree.named(files)). Your change\(files.count == 1 ? " stays" : "s stay") "
            + "with the version you have now."
    }

    /// The same for a theme whose newest version comes along.
    public static func editedThemesLine(_ files: [String]?) -> String? {
        guard let files else {
            return "If you changed a file of a theme that gets its newest version, your change stays with the version "
                + "you have now."
        }
        guard !files.isEmpty else { return nil }
        return "You changed \(FirmwareTree.named(files)). If \(files.count == 1 ? "its theme gets its" : "a theme gets its") "
            + "newest version, your change\(files.count == 1 ? " stays" : "s stay") with the version you have now."
    }

    /// Themes that neither the firmware nor its collection has.
    public static func otherThemesLine(_ names: [String], source: FirmwareSource) -> String? {
        guard !names.isEmpty else { return nil }
        return "\(names.joined(separator: ", ")): made for an older \(source.name). "
            + "If \(names.count == 1 ? "it" : "one") looks wrong, choose "
            + (source.id == "podbox" ? "Scrim." : "another theme.")
    }

    public static func themeStays(_ name: String, _ error: Error) -> String {
        "\(name) stays as it was. \(error.localizedDescription)"
    }

    /// The owner said yes to another one.
    public static func releaseChanged(_ release: FirmwareRelease) -> String {
        let name = FirmwareCatalogue.source(id: release.sourceID)?.name ?? "The project"
        return "\(name) published another build just now, of \(FirmwareText.mark(of: release)). "
            + "Look it over, then press again."
    }

    /// Before another firmware takes over: its folder has its own play log.
    public static func playsLine(_ newPlays: Int) -> String? {
        guard newPlays > 0 else { return nil }
        return newPlays == 1
            ? "1 play on the iPod is not in your library yet. Import it first: it stays with the version in use now."
            : "\(newPlays) plays on the iPod are not in your library yet. Import them first: they stay with the "
                + "version in use now."
    }

    /// How the owner finds out what that switch asks (M16a in
    /// `docs/PODBOX_CHECKS.md`). `volume` is where the iPod is mounted now.
    public static func checkSteps(volume: URL, deviceName: String) -> [String] {
        func quoted(_ name: String) -> String {
            "'" + volume.appendingPathComponent(name).path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let live = quoted(".rockbox"), away = quoted(".rockbox-away")
        return [
            "Copy these steps first: they are not shown while the iPod is away.",
            "1. In Disk Utility press Unmount for \(deviceName), then Mount. Do not eject. The iPod must stay on its USB "
                + "screen.",
            "2. In Terminal:\nmv \(live) \(away)",
            "3. Eject the iPod and restart it: hold Menu + Select until the logo shows. It cannot start its firmware "
                + "now, and that is meant.",
            "4. Connect it. It must appear on the Mac. If it does not: hold Menu + Select until the logo shows, then "
                + "hold Select + Play until it says that it can be disconnected.",
            "5. In Terminal:\nmv \(away) \(live)",
            "6. Eject and restart it once more. If it appeared in step 4 and all is as before, turn the switch on and "
                + "press Save. If it did not appear, leave the switch off.",
        ]
    }

    /// Under the "Verified on this iPod" switch, which is saved with the profile.
    public static func checkCaption(isTicked: Bool, isSaved: Bool) -> String? {
        isTicked == isSaved ? nil : "Press Save to use it."
    }

    // MARK: Copies on this Mac

    public static func copiesLine(_ copies: [FirmwareCopy]) -> String {
        "Copies on this Mac: \(copies.count) · \(size(copies.reduce(0) { $0 + $1.info.tree.bytes }))"
    }

    /// Under the copy's name in the list.
    public static func copyLine(_ copy: FirmwareCopy, timeZone: TimeZone = .current) -> String {
        "\(copy.info.deviceName) · copied "
            + FirmwareText.day(copy.info.createdAt, "d MMM yyyy, HH:mm", timeZone: timeZone)
    }

    // MARK: The run

    public static func runningTitle(_ job: FirmwareJob, deviceName: String) -> String {
        switch job {
        case .update: return "Updating the Firmware on \(deviceName)"
        case .switchTo: return "Switching the Firmware on \(deviceName)"
        case .putBack: return "Putting Back a Copy on \(deviceName)"
        case .remove: return "Removing a Firmware from \(deviceName)"
        case .removeUnfinished: return "Tidying \(deviceName)"
        }
    }

    public static func word(_ phase: FirmwarePhase) -> String {
        switch phase {
        case .downloading: return "DOWNLOADING"
        case .checkingDisk: return "DISK CHECK"
        case .backingUp: return "BACKING UP"
        case .preparing: return "PREPARING"
        case .checking: return "CHECKING"
        case .switching: return "SWITCHING"
        case .removing: return "REMOVING"
        }
    }

    /// `withThemes`: the newest version of some comes too.
    public static func sentence(_ phase: FirmwarePhase, hasLive: Bool, withThemes: Bool = false) -> String {
        switch phase {
        case .downloading:
            return withThemes ? "The new version and the themes you ticked come to this Mac first."
                : "The new version comes to this Mac first."
        case .checkingDisk: return "macOS looks for faults on the iPod's disk. This can take up to 10 minutes."
        case .backingUp: return "A full copy goes to this Mac and is compared with the iPod."
        case .preparing: return hasLive ? "The other version is put together beside the one in use."
            : "The firmware is put together on the iPod."
        case .checking: return "All of it is read back from the iPod."
        case .switching: return "It takes its place now. This takes seconds and cannot be stopped."
        case .removing: return "The folder is taken off the iPod."
        }
    }

    /// The line on DEVICES while a run goes on.
    public static func ticker(_ phase: FirmwarePhase?, _ fraction: Double?) -> String {
        guard let phase else { return "GETTING READY" }
        return word(phase) + (fraction.map { " · \(Int($0 * 100))%" } ?? "")
    }

    /// The same line for an iPod that stopped answering.
    public static let silentTicker = "THE IPOD DOES NOT ANSWER"

    /// Under the iPod's name on DEVICES, and in the sheet: an iPod that hangs
    /// has to be unplugged, any other must not be.
    public static func paneLine(isSilent: Bool) -> String {
        isSilent ? "Unplug it, then restart it" : "Keep it plugged in"
    }

    /// Why the app is still open after Quit.
    public static func quitNotice(_ phase: FirmwarePhase?) -> String {
        switch phase {
        case .checkingDisk: return "FINISHING DISK CHECK"
        case .switching: return "FINISHING FIRMWARE"
        default: return "STOPPING FIRMWARE"
        }
    }

    // MARK: The questions

    public struct Question: Equatable, Sendable {
        public let title: String
        public let lines: [String]
        /// The safe answer, which is the default.
        public let no: String
        public let yes: String
    }

    public static func question(_ question: FirmwareQuestion, installs: [FirmwareInstall], copies: [FirmwareCopy],
                                deviceName: String) -> Question {
        func name(_ folder: String) -> String {
            FirmwareText.name(of: folder, among: installs, copies: copies) ?? "the new firmware"
        }
        func unreadable(_ files: [String], of what: String) -> String {
            "\(files.count == 1 ? "This file" : "These files") of \(what) cannot be read: "
                + "\(FirmwareTree.named(files)). So it cannot be copied to this Mac whole."
        }
        switch question {
        case .unproven(let folder):
            let unproven = "This Mac has nothing to compare \(name(folder)) with. It looks complete, but "
                + "CrateDigger cannot tell whether it is undamaged."
            guard installs.contains(where: \.isLive) else {
                return Question(title: "Use it without proof?",
                                lines: [unproven, "If it does not start: hold Menu + Select until the logo shows, "
                                        + "connect the iPod, and choose something else in Preferences > Devices."],
                                no: "Do Not Use It", yes: "Use It All the Same")
            }
            return Question(title: "Switch to it without proof?",
                            lines: [unproven,
                                    "If it does not start: hold Menu + Select until the logo shows, connect the iPod, "
                                    + "and press Switch To… beside the one you have now in Preferences > Devices."],
                            no: "Keep the One in Use", yes: "Switch All the Same")
        case .damagedLive(let files):
            return Question(title: "Go on without a full copy?",
                            lines: [unreadable(files, of: "the firmware in use"),
                                    "It stays on the iPod as it is, beside the copy that is put back."],
                            no: "Stop Here", yes: "Put Back All the Same")
        case .noCopy(let folder, let files):
            return Question(title: "Remove it without a copy?",
                            lines: [unreadable(files, of: name(folder)), "Once it is removed it cannot be put back."],
                            no: "Keep It", yes: "Remove All the Same")
        }
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
