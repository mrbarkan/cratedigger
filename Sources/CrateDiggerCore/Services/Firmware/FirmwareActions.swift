import Foundation

/// What the owner can ask for about the firmware on an iPod. Each opens the
/// firmware sheet; none starts anything by itself.
public enum FirmwareAction: Hashable, Sendable {
    case update
    /// The firmware parked in this folder, of whatever maker.
    case switchTo(String)
    /// The one the live firmware was built from.
    case goBack(String)
    /// These parked folders.
    case remove([String])
    case putBackACopy
    /// Another firmware beside the live one, and then a switch to it.
    case tryAnother
    /// See what a run that was cut off left.
    case finish
}

/// Which buttons the Firmware section shows for one iPod, and why they are off.
public struct FirmwareActions: Equatable, Sendable {
    /// "Verified on this iPod": the owner has seen it come back without a
    /// firmware folder. Kept in the profile's `passedChecks`, and only ever
    /// put there by the owner.
    public static let m16aCheck = "M16a"

    public struct Button: Equatable, Sendable {
        public let action: FirmwareAction
        public let title: String
        public let isOn: Bool
    }

    /// Update, or a switch to that very release when it is on the iPod already.
    public private(set) var main: Button?
    public private(set) var goBack: Button?
    public private(set) var putBackACopy: Button?
    /// Only beside a firmware that works, and for a model somebody else makes
    /// one for.
    public private(set) var tryAnother: Button?
    /// The first thing to do when a run was cut off, and then the only one.
    public private(set) var finish: Button?
    /// Those of each parked folder.
    public private(set) var parked: [String: [Button]] = [:]
    /// In place of the firmware in use, when there is none. In the middle of
    /// the first try there is no button beside it.
    public private(set) var emptyLine: String?
    /// The folder has the name the steps of the first try give it.
    public private(set) var isInFirstTry = false
    /// false when the device could not be looked at, and `caption` says so.
    public private(set) var wasLookedAt = true
    /// One line under the buttons: why they are off, or what is the matter.
    public private(set) var caption: String?

    /// `installs` and `previous` (the folders the live one may have been built
    /// from) as `FirmwareInstallFinder` gives them, `record` the check of the
    /// live one, `copies` those of this iPod. `situation` is nil when the iPod
    /// could not be looked at, which says nothing about its firmware. PodBox also
    /// runs on players that are not iPods, hence `isIPod`, for the words.
    public static func available(installs: [FirmwareInstall], record: FirmwareCheckRecord?, previous: [String],
                                 copies: [FirmwareCopy], situation: FirmwareSituation?, passed: Set<String>,
                                 isMatchedByUUID: Bool, isIPod: Bool) -> FirmwareActions {
        var actions = FirmwareActions()
        guard let situation else {
            actions.wasLookedAt = false
            actions.caption = FirmwareText.couldNotLook(isIPod: isIPod)
            return actions
        }
        let noun = isIPod ? "iPod" : "device"
        let unknown = "CrateDigger knows this \(noun) only by its name, so it does not change its firmware. "
            + "Choose its mounted root again under Device."
        guard !situation.isInFirstTry else {
            actions.isInFirstTry = true
            actions.emptyLine = isIPod ? "You are checking this iPod, so its firmware folder is away."
                : "The firmware folder on this device has another name."
            actions.caption = isIPod ? "Go on with the steps of the check. Step 5 puts the folder back."
                : "Name the folder \(FirmwareFolderName.away.name) \(FirmwareFolderName.live.name) again to start it."
            return actions
        }
        guard !situation.isUnfinished else {
            // Whatever the check says: this is how the iPod gets a firmware back.
            actions.finish = Button(action: .finish, title: "See What Is Left to Do…", isOn: isMatchedByUUID)
            actions.caption = isMatchedByUUID ? "The firmware on this \(noun) is not finished." : unknown
            return actions
        }

        let live = installs.first(where: \.isLive)
        // The check is about an iPod left without a firmware. One that has none
        // is in that state already.
        let mayInstall = isMatchedByUUID && (live == nil || passed.contains(m16aCheck))
        if let live {
            if let record, record.answer == .newer || record.answer == .incomplete, live.updateSource != nil {
                if let release = record.release, let there = parked(release, in: installs, copies: copies) {
                    actions.main = Button(action: .switchTo(there.folderName),
                                          title: "Switch to \(FirmwareText.mark(of: release))…", isOn: mayInstall)
                } else {
                    actions.main = Button(action: .update, title: "Update…", isOn: mayInstall)
                }
            }
            if previous.count == 1 {
                actions.goBack = Button(action: .goBack(previous[0]), title: "Go Back…", isOn: mayInstall)
            }
            for install in installs where !install.isLive {
                var buttons = [Button(action: .remove([install.folderName]), title: "Remove…", isOn: isMatchedByUUID)]
                if install.hasImage {
                    buttons.insert(Button(action: .switchTo(install.folderName), title: "Switch To…", isOn: mayInstall),
                                   at: 0)
                }
                actions.parked[install.folderName] = buttons
            }
            if !FirmwareTryList.sources(for: live).isEmpty {
                actions.tryAnother = Button(action: .tryAnother, title: "Try Another Firmware…", isOn: mayInstall)
            }
        } else {
            actions.emptyLine = "This \(noun) has no Rockbox or PodBox in place."
        }
        if !putBackable(copies).isEmpty {
            actions.putBackACopy = Button(action: .putBackACopy, title: "Put Back a Copy…", isOn: mayInstall)
        }

        if !isMatchedByUUID {
            if actions.hasButtons { actions.caption = unknown }
        } else if actions.hasButtonsThatAreOff {
            actions.caption = "CrateDigger can only install once you have checked that this \(noun) still connects to "
                + "the Mac without its firmware folder."
        }
        return actions
    }

    /// The parked install that is this very release. Installing it anew would
    /// give a second one, without the settings and plays of the first. Of
    /// several the one that was used last, by the copy made when it was parked.
    public static func parked(_ release: FirmwareRelease, in installs: [FirmwareInstall],
                              copies: [FirmwareCopy]) -> FirmwareInstall? {
        guard let published = release.sha256?.lowercased() else { return nil }
        func usedUntil(_ install: FirmwareInstall) -> Date {
            copies.first { $0.info.parkedAs == install.folderName }?.info.createdAt ?? .distantPast
        }
        return installs.filter {
            !$0.isLive && $0.hasImage && $0.sourceID == release.sourceID
                && $0.receipt?.packageSHA256?.lowercased() == published
        }.max { (usedUntil($0), $0.folderName) < (usedUntil($1), $1.folderName) }
    }

    /// The copies that hold something to start.
    public static func putBackable(_ copies: [FirmwareCopy]) -> [FirmwareCopy] {
        copies.filter { !$0.info.imageSHA256.isEmpty }
    }

    private var buttons: [Button] {
        [main, goBack, putBackACopy, tryAnother, finish].compactMap { $0 } + parked.values.flatMap { $0 }
    }
    private var hasButtons: Bool { !buttons.isEmpty }
    private var hasButtonsThatAreOff: Bool { buttons.contains { !$0.isOn } }
}
