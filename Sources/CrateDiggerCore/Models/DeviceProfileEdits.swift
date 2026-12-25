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

    /// Trims slashes and spaces. Blank is the top of the disk. false, and
    /// nothing changed, for a path with a `..` component.
    public mutating func setMusicFolder(_ path: String) -> Bool {
        let components = path.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !components.contains("..") else { return false }
        musicDirectorySubpath = Self.normalizedSubpath(path)
        return true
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
    /// allow writing.
    public mutating func bind(bookmark: Data?, path: String, volumeUUID: String?) {
        if forgetsTries(ifVolume: volumeUUID) { changePodBox { $0.passedChecks = [] } }
        rootBookmark = bookmark
        rootDisplayPath = path
        self.volumeUUID = volumeUUID
    }

    /// Whether `bind` to this disk would clear `passedChecks`. false when none
    /// were passed.
    public func forgetsTries(ifVolume uuid: String?) -> Bool {
        !podBoxPreferences.passedChecks.isEmpty && (uuid == nil || uuid != volumeUUID)
    }

    /// Whether `bind` to this disk would leave the device known only by its
    /// name and path, when its disk had an ID.
    public func losesDiskID(ifVolume uuid: String?) -> Bool {
        volumeUUID != nil && uuid == nil
    }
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
