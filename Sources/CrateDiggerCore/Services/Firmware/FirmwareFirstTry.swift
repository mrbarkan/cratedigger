import Foundation

/// How far the first try of each iPod is, until the app quits. By device and
/// disk: another iPod in the same saved device has to be tried by itself.
public struct FirmwareTryOpened: Equatable, Sendable {
    private struct Device: Hashable, Sendable {
        let profileID: UUID
        let volumeUUID: String
    }

    private var opened: Set<Device> = []
    private var seenAway: Set<Device> = []

    public init() {}

    /// Show Me How. Nothing for a disk with no ID, which cannot be told from
    /// another.
    public mutating func open(profileID: UUID, volumeUUID: String?) {
        if let device = device(profileID, volumeUUID) { opened.insert(device) }
    }

    /// After each look at the firmware folders of an iPod.
    public mutating func looked(_ situation: FirmwareSituation?, profileID: UUID, volumeUUID: String?) {
        guard situation?.isInFirstTry == true, let device = device(profileID, volumeUUID) else { return }
        seenAway.insert(device)
    }

    /// Check Again.
    public mutating func startOver(profileID: UUID) {
        opened = opened.filter { $0.profileID != profileID }
        seenAway = seenAway.filter { $0.profileID != profileID }
    }

    public func contains(profileID: UUID, volumeUUID: String?) -> Bool {
        device(profileID, volumeUUID).map(opened.contains) ?? false
    }

    public func hasSeenAway(profileID: UUID, volumeUUID: String?) -> Bool {
        device(profileID, volumeUUID).map(seenAway.contains) ?? false
    }

    private func device(_ profileID: UUID, _ volumeUUID: String?) -> Device? {
        volumeUUID.map { Device(profileID: profileID, volumeUUID: $0) }
    }
}

extension ExternalDeviceProfile {
    /// The owner saw the iPod come back without its firmware folder.
    /// `volumeUUID` is the disk that is connected now. false, and nothing
    /// changed, when it is not the one this device is saved with.
    public mutating func passFirmwareTry(on volumeUUID: String?) -> Bool {
        guard let volumeUUID, volumeUUID == self.volumeUUID else { return false }
        changePodBox { $0.passedChecks.insert(FirmwareActions.m16aCheck) }
        return true
    }

    /// Check Again.
    public mutating func takeBackFirmwareTry() {
        changePodBox { $0.passedChecks.remove(FirmwareActions.m16aCheck) }
    }
}
