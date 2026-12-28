import Foundation

/// A choice on the Setup page. Each changes one thing on the device as it is
/// saved at that moment (`PreferencesStore.changeExternalDeviceProfile`).
public enum DeviceSetupChange: Equatable, Sendable {
    /// To and from a Rockbox iPod the cover choices move with it.
    case kind(ExternalDeviceKind)
    case layout(RockboxLayoutPreset)
    case mode(ExternalDeviceTransferMode)
    case format(OutputFormat)
    /// nil lets the encoder choose.
    case bitrate(Int?)
    case compatibility(DeviceProfile)
    /// `ExternalDeviceProfile.iconID`; nil is the usual picture.
    case picture(String?)
    /// `PodBoxPreferences.appleDoubleCleanup`.
    case cleansAfterTransfer(Bool)

    /// Refused from pressing SYNC until that ends.
    public var waitsForSync: Bool {
        if case .kind = self { return true }
        return false
    }

    /// Asked before something is changed, removed or taken.
    public struct Question: Equatable, Sendable {
        public let title, message, key: String
    }

    /// nil for a change that needs no question. `hasAlbums`: CrateDigger knows
    /// of music on the device.
    public func question(for device: ExternalDeviceProfile, hasAlbums: Bool) -> Question? {
        switch self {
        case .kind(let kind):
            guard device.changesCovers(ifKind: kind) else { return nil }
            return Question(
                title: "Change the kind to \(kind.title)?",
                message: "This also changes the covers: " + (kind == .rockboxIPod
                    ? "none inside the songs, and a cover.jpg in each album folder."
                    : "inside the songs, and no cover.jpg in the album folders."),
                key: "Change Kind")
        case .layout(let layout):
            guard hasAlbums, layout.template != nil, layout != device.transferSettings.folderLayout else { return nil }
            return Question(
                title: "Change the folder layout?",
                message: "New albums will use this layout. Albums already on the "
                    + "\(device.kind == .rockboxIPod ? "iPod" : "device") stay where they are.",
                key: "Change Layout")
        case .mode, .format, .bitrate, .compatibility, .picture, .cleansAfterTransfer:
            return nil
        }
    }

    public func apply(to device: inout ExternalDeviceProfile) {
        switch self {
        case .kind(let kind): device.setKind(kind)
        case .layout(let layout):
            // The same one again would still tidy up how it is written down.
            guard let template = layout.template, layout != device.transferSettings.folderLayout else { return }
            device.transferSettings.templateConfig = template
            device.transferSettings.folderStructureMode = .metadataTemplate
        case .mode(let mode): device.transferSettings.mode = mode
        case .format(let format): device.transferSettings.outputFormat = format
        case .bitrate(let bitrate): device.transferSettings.bitrateKbps = bitrate
        case .compatibility(let compatibility): device.transferSettings.deviceProfile = compatibility
        case .picture(let id): device.iconID = id
        case .cleansAfterTransfer(let isOn): device.changePodBox { $0.appleDoubleCleanup = isOn }
        }
    }

    /// Why the disk at `path` cannot be `device`'s: it is the one of another
    /// saved device. nil when it is not. `mounted`: where each saved device
    /// that is connected now is.
    public static func takenDisk(for device: ExternalDeviceProfile, volumeUUID: String?, path: String,
                                 saved: [ExternalDeviceProfile], mounted: [UUID: String]) -> (title: String, message: String)? {
        func holds(_ root: String?) -> Bool { root.map { path == $0 || path.hasPrefix($0 + "/") } ?? false }
        /// Without an ID of both, only where it is now can tell.
        func isDisk(of other: ExternalDeviceProfile) -> Bool {
            if let volumeUUID, let known = other.volumeUUID { return volumeUUID == known }
            return holds(mounted[other.id])
        }
        guard !isDisk(of: device), let owner = saved.first(where: { $0.id != device.id && isDisk(of: $0) }) else { return nil }
        return ("Choose another disk", "This disk belongs to \(owner.name), which CrateDigger already knows. "
            + "Open that one, or remove it first.")
    }

    /// Asked before a place is taken that forgets what was tried or the disk's
    /// ID, or stops clearing Mac leftovers. nil when nothing is lost.
    public static func anotherDisk(for device: ExternalDeviceProfile, volumeUUID: String?) -> Question? {
        var losses: [String] = []
        if device.losesDiskID(ifVolume: volumeUUID) {
            losses.append("This disk gives no ID, so CrateDigger will know \(device.name) only by its name and can do less with it.")
        }
        if device.forgetsTries(ifVolume: volumeUUID) {
            losses.append("What you tried on the last one has to be tried again.")
        }
        if device.stopsClearing(ifVolume: volumeUUID) {
            losses.append("\"Clear Mac leftovers after each Sync\" is switched off until you use Clear Now… on this one.")
        }
        guard !losses.isEmpty else { return nil }
        return Question(title: "Use this disk for \(device.name)?", message: losses.joined(separator: " "), key: "Use This Disk")
    }
}

extension ExternalDeviceTransferSettings {
    /// `.custom` too when the folders are not made from the template at all.
    var folderLayout: RockboxLayoutPreset {
        folderStructureMode == .metadataTemplate ? .matching(templateConfig) : .custom
    }
}
