import Foundation

/// The edits of a saved device that have a rule. Made inside
/// `PreferencesStore.changeExternalDeviceProfile`, on the device as it is
/// saved at that moment.
extension ExternalDeviceProfile {
    /// Leaves `podBox` nil when `change` changes nothing.
    public mutating func changePodBox(_ change: (inout PodBoxPreferences) -> Void) {
        var preferences = podBoxPreferences
        change(&preferences)
        if preferences != podBoxPreferences { podBox = preferences }
    }

    /// false, and nothing changed, for a name of only spaces.
    public mutating func rename(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        self.name = name
        return true
    }

    /// The music folder somebody typed, without the slashes and spaces around
    /// its names. Blank is the top of the disk.
    public func musicFolder(typed text: String) -> TypedMusicFolder {
        func refused(_ why: String) -> TypedMusicFolder {
            let now = musicDirectorySubpath
            return .refused(why + (now.isEmpty ? " The top of the disk is still used." : " \(now) is still used."))
        }
        let typed = text.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." }
        guard !typed.contains("..") else {
            return refused("It has to be on the disk itself, so \"..\" cannot be part of it.")
        }
        // Before a name is made to fit, which takes the dot off ".rockbox".
        if let taken = typed.first(where: DeviceWritePolicy.isDenied(component:)) {
            return refused("\"\(taken)\" is not for music, so CrateDigger never writes in it.")
        }
        let names = typed.map {
            FATName.component(Self.normalizedSubpath($0), extension: nil).map(ExternalDeviceTransferPlanner.withoutShortNameMarker)
        }
        guard !names.contains(nil) else { return refused("The disk cannot hold a folder of that name.") }
        let folder = names.compactMap { $0 }.joined(separator: "/")
        // What every song sent there will be asked.
        guard (try? DeviceWritePolicy(musicSubpath: folder)
            .checkWrite((folder.isEmpty ? "" : folder + "/") + "Song.mp3", role: .audio)) != nil else {
            return refused("CrateDigger never writes there.")
        }
        return .folder(folder, isRenamed: folder != typed.joined(separator: "/"))
    }

    /// To and from a Rockbox iPod the cover choices move with the kind.
    public mutating func setKind(_ kind: ExternalDeviceKind) {
        transferSettings = transferSettings.adjustedForKind(from: self.kind, to: kind)
        self.kind = kind
    }

    /// Whether `setKind` would change what the owner chose for covers.
    public func changesCovers(ifKind kind: ExternalDeviceKind) -> Bool {
        transferSettings.adjustedForKind(from: self.kind, to: kind) != transferSettings
    }

    /// Where the device is now. Another disk, or one without an ID, has passed
    /// none of the checks the owner did on the last one, and several of them
    /// allow writing. Nor was Clear Now… looked at there, so nothing is cleared
    /// by itself.
    public mutating func bind(bookmark: Data?, path: String, volumeUUID: String?) {
        keepMusicFolder(movingTo: path, volumeUUID: volumeUUID)
        if forgetsTries(ifVolume: volumeUUID) { changePodBox { $0.passedChecks = [] } }
        if stopsClearing(ifVolume: volumeUUID) { changePodBox { $0.appleDoubleCleanup = false } }
        rootBookmark = bookmark
        rootDisplayPath = path
        self.volumeUUID = volumeUUID
    }

    /// A device saved at a folder of its disk names its music folder from
    /// there. Moved to the top of the same disk, it takes that folder along.
    private mutating func keepMusicFolder(movingTo path: String, volumeUUID uuid: String?) {
        guard volumeUUID == nil || uuid == nil || uuid == volumeUUID,
              let old = Self.foldersBelowDisk(rootDisplayPath), !old.isEmpty,
              Self.foldersBelowDisk(path)?.isEmpty == true else { return }
        musicDirectorySubpath = (old + [Self.normalizedSubpath(musicDirectorySubpath)])
            .filter { !$0.isEmpty }.joined(separator: "/")
    }

    /// The folders between a disk under /Volumes and `path`; nil elsewhere.
    private static func foldersBelowDisk(_ path: String?) -> [String]? {
        guard let parts = path.map({ ($0 as NSString).pathComponents }),
              parts.count >= 3, parts[1] == "Volumes" else { return nil }
        return Array(parts.dropFirst(3))
    }

    /// Whether `bind` to this disk would clear `passedChecks`. false when none
    /// were passed.
    public func forgetsTries(ifVolume uuid: String?) -> Bool {
        !podBoxPreferences.passedChecks.isEmpty && isAnotherDisk(uuid)
    }

    /// Whether `bind` to this disk would switch off clearing Mac leftovers after
    /// each Sync. false when it is off.
    public func stopsClearing(ifVolume uuid: String?) -> Bool {
        podBoxPreferences.appleDoubleCleanup && isAnotherDisk(uuid)
    }

    /// One without an ID may be another.
    private func isAnotherDisk(_ uuid: String?) -> Bool { uuid == nil || uuid != volumeUUID }

    /// Whether `bind` to this disk would leave the device known only by its
    /// name and path, when its disk had an ID.
    public func losesDiskID(ifVolume uuid: String?) -> Bool {
        volumeUUID != nil && uuid == nil
    }
}

/// A music folder as it was typed, read (`ExternalDeviceProfile.musicFolder(typed:)`).
public enum TypedMusicFolder: Equatable, Sendable {
    /// `isRenamed`: the disk cannot hold the name as it was typed.
    case folder(String, isRenamed: Bool)
    /// Why it cannot be the music folder.
    case refused(String)
}

extension ExternalDeviceTransferSettings {
    /// These settings with only what differs between `opened` and `edited`, for
    /// an editor that was open while they could change elsewhere. A folder
    /// layout is one choice: its tokens, separators and year rule go together.
    public func applying(from opened: ExternalDeviceTransferSettings,
                         to edited: ExternalDeviceTransferSettings) -> ExternalDeviceTransferSettings {
        var result = self
        func apply<Value: Equatable>(_ field: WritableKeyPath<ExternalDeviceTransferSettings, Value>) {
            if edited[keyPath: field] != opened[keyPath: field] { result[keyPath: field] = edited[keyPath: field] }
        }
        apply(\.mode)
        apply(\.outputFormat)
        apply(\.bitrateKbps)
        apply(\.sampleRateHz)
        apply(\.artworkMaxDimension)
        apply(\.artworkMode)
        apply(\.writesFolderCoverArt)
        apply(\.deviceProfile)
        apply(\.folderStructureMode)
        apply(\.templateConfig)
        return result
    }
}
