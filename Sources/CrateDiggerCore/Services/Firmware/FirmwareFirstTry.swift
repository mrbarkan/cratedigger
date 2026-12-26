import Foundation

/// For which iPods Show Me How was opened, until the app quits. By device and
/// disk: another iPod in the same saved device has to be tried by itself.
public struct FirmwareTryOpened: Equatable, Sendable {
    private struct Device: Hashable, Sendable {
        let profileID: UUID
        let volumeUUID: String
    }

    private var devices: Set<Device> = []

    public init() {}

    /// Nothing for a disk with no ID, which cannot be told from another.
    public mutating func open(profileID: UUID, volumeUUID: String?) {
        guard let volumeUUID else { return }
        devices.insert(Device(profileID: profileID, volumeUUID: volumeUUID))
    }

    public func contains(profileID: UUID, volumeUUID: String?) -> Bool {
        volumeUUID.map { devices.contains(Device(profileID: profileID, volumeUUID: $0)) } ?? false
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

    /// Try Again.
    public mutating func takeBackFirmwareTry() {
        changePodBox { $0.passedChecks.remove(FirmwareActions.m16aCheck) }
    }
}
