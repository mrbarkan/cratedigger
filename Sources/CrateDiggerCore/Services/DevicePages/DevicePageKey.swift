import Foundation

/// What a key on the Music, Artwork and Setup pages asks for.
public enum DevicePageAction: Equatable, Sendable {
    /// The owner has checked the ticks (`PodBoxPreferences.keptListsAreIncomplete`).
    case ticksAreRight
    case chooseRoot, rescan
    case importPlays, undoPlayImport
    case writePlaylists
    /// One made on the iPod.
    case importPlaylist(DevicePlaylistFile)
    /// Setup, for what is chosen there.
    case openSetup
    /// Asks first, with what was found.
    case clearMacFiles
    /// The songs that wait converted are made anew (`DeviceSyncQueuePlanner.madeAnew`).
    case convertAgain
    case askAgainAboutAlbums
    /// Asks first: `SetupPageValues.Upkeep.removeQuestion`.
    case remove
    case openPictures
    /// Asks first: `ArtworkPageValues.Pictures.removeQuestion`.
    case removeAddedPictures
    /// Send One Picture asks first (`DeviceTryCard.sendQuestion`), Write One Playlist does not.
    case startTry(DeviceFirstTry)
    /// Only ever from a press of the owner (`ExternalDeviceProfile.pass(_:on:)`).
    case passTry(DeviceFirstTry)
    case tryAgain(DeviceFirstTry)
}

public struct DevicePageKey: Equatable, Sendable {
    public let title: String
    public let action: DevicePageAction
    public let isOn: Bool
}

/// A line, with the key that sees to it.
public struct DevicePageMessage: Equatable, Sendable {
    public let text: String
    public let key: DevicePageKey?
}

/// Asked before a key does its work.
public struct DevicePageQuestion: Equatable, Sendable {
    public let title, message, key: String
}

public struct DevicePageSwitch: Equatable, Sendable {
    public let title: String
    public let isOn: Bool
    public let canChange: Bool
    public let caption: String
}

/// One of several to choose from.
public struct DevicePageChoice<Value: Hashable & Sendable>: Identifiable, Equatable, Sendable {
    public let value: Value
    public let title: String
    public var id: Value { value }

    public init(value: Value, title: String) {
        self.value = value
        self.title = title
    }
}

extension DeviceOverviewFacts {
    /// The boards about PodBox have a place: it runs PodBox, or it is an iPod
    /// that is away and may.
    var hasPodBoxBoards: Bool { isConnected ? takesArtistPictures : kind == .rockboxIPod }

    /// A Sync of this very device runs, its questions included.
    var isSyncing: Bool { job?.isSyncOfThisDevice == true }

    /// Not passed, and something that is chosen or ticked waits for them.
    var offeredTries: [DeviceFirstTry] {
        DeviceFirstTry.allCases.filter { first in
            guard !preferences.passedChecks.contains(first.check) else { return false }
            switch first {
            case .picture: return hasPodBoxBoards && preferences.artistPictures != .off
            // Away, its catalog cannot be asked for.
            case .playlists: return hasPodBoxBoards && (takesPlaylists || !isConnected) && !preferences.keptPlaylists.isEmpty
            case .removal: return !preferences.keepRules.isEmpty
            }
        }
    }

    /// Each Sync and transfer ends with these, songs or not.
    var syncWritesPlaylists: Bool {
        takesPlaylists && isMatchedByUUID && !preferences.keptPlaylists.isEmpty
            && preferences.passedChecks.contains(DevicePlaylistPlanner.m7Check)
    }
    var syncWritesPictures: Bool {
        takesArtistPictures && isMatchedByUUID && preferences.artistPictures != .off
            && preferences.passedChecks.contains(ArtistPictureSession.m5Check)
    }

    /// Why CrateDigger changes nothing on it now.
    var whyNotNow: String? {
        if let firmwareHoldLine { return firmwareHoldLine }
        guard isConnected else { return "Connect the \(noun) first." }
        return isMatchedByUUID ? nil : "CrateDigger knows this \(noun) only by its name. Choose its disk first."
    }

    /// Why nothing else can be started on a device now: the app does one such
    /// job at a time, also for another device.
    var whyBusy: String? {
        job == nil ? nil : isSyncing ? "Wait until the Sync is done." : "Wait until the job in the bar below is done."
    }

    /// `why`, as it stands beside a key. nil when the first line of the page
    /// says it for every key: firmware work, and a Sync of this device.
    func besideKey(_ why: String?) -> String? {
        firmwareHoldLine != nil || (isSyncing && why == whyBusy) ? nil : why
    }

    static func knownByName(_ noun: String) -> String {
        "CrateDigger knows this \(noun) only by its name, and another one can have the same. "
            + "Until you choose its disk, Sync only copies to it."
    }

    /// The first line of a page: firmware work, that it is away, that it is
    /// known only by its name, or that it syncs. `away`, `syncing`: what that
    /// means on this page.
    func pageMessage(away: String? = nil, syncing: String? = nil) -> DevicePageMessage? {
        let choose = DevicePageKey(title: "Choose…", action: .chooseRoot, isOn: !isSyncing)
        if let firmwareHoldLine {
            let isAsUsual = firmwareHoldLine == FirmwareSheetText.paneLine(isSilent: false)
            return DevicePageMessage(text: "The \(noun)'s firmware is being changed. "
                + (isAsUsual ? "Keep it plugged in; this page works again afterwards." : firmwareHoldLine + "."), key: nil)
        }
        guard isConnected else {
            return DevicePageMessage(text: hasPlace ? away ?? DeviceOverview.line(self, []) : DeviceOverview.line(self, []),
                                     key: hasPlace ? nil : choose)
        }
        guard isMatchedByUUID else { return DevicePageMessage(text: Self.knownByName(noun), key: choose) }
        return isSyncing ? syncing.map { DevicePageMessage(text: $0, key: nil) } : nil
    }

    /// PodBox's notes that belong on `page`, those of the last time while it is away.
    func notes(on page: DevicePage) -> [PodBoxNote] {
        (isConnected ? notes : lastSeen.connected?.value.notes ?? [])
            .filter { DeviceNotePlaces.pages($0.kind).contains(page) }
    }
}
