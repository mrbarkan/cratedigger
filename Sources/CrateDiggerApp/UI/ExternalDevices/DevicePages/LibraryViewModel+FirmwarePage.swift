import AppKit
import CrateDiggerCore
import Foundation

/// What the Firmware page asks for, apart from the changes themselves, which the
/// firmware sheet makes. Nothing here writes to the iPod.
@MainActor
extension LibraryViewModel {
    /// Show Me How: the steps count as seen for the disk that is connected now.
    func showFirmwareTry(profileID: UUID) {
        let device = mountedDevice(forProfileID: profileID)
        if let device, let profile = deviceProfile(for: device), profile.isMatchedByUUID(device) {
            devicePages.openedTries.open(profileID: profileID, volumeUUID: device.volumeUUID)
        }
        devicePages.bringUpFirmwareTry(isConnected: device != nil, profileID: profileID)
        openDevicePage(.firmware, profileID: profileID)
        refreshDevicePages()
    }

    /// After each look at its folders: the try can be passed once the folder
    /// was seen away and is back.
    func noticeFirmwareTry(_ situation: FirmwareSituation?, on device: MountedDevice, profileID: UUID) {
        guard deviceProfile(for: device)?.isMatchedByUUID(device) == true else { return }
        devicePages.openedTries.looked(situation, profileID: profileID, volumeUUID: device.volumeUUID)
    }

    /// Check Again: the steps start from the first.
    func takeBackFirmwareTry(profileID: UUID) {
        devicePages.openedTries.startOver(profileID: profileID)
        prefs.changeExternalDeviceProfile(profileID) { $0.takeBackFirmwareTry() }
        devicePages.bringUpFirmwareTry(isConnected: mountedDevice(forProfileID: profileID) != nil, profileID: profileID)
    }

    /// It Came Back. Passed only on a yes, and only for the disk that is
    /// connected while it is asked.
    func askWhetherItCameBack(profileID: UUID) {
        guard devicePages.overview?.firmware?.firstTry?.canPass == true,
              let volumeUUID = mountedDevice(forProfileID: profileID)?.volumeUUID else { return }
        appAlert = .actionable(title: FirmwarePageValues.Try.passKey + "?", message: FirmwarePageValues.Try.question,
                               actionTitle: "Yes", cancelTitle: "No") { [weak self] in
            self?.prefs.changeExternalDeviceProfile(profileID) { _ = $0.passFirmwareTry(on: volumeUUID) }
        }
    }

    /// Those of a device that is away; for a connected one they come with the
    /// look at its firmware.
    func readFirmwareCopies(of values: DeviceOverviewValues) {
        guard !values.isConnected, values.firmware != nil, let volumeUUID = values.profile.volumeUUID else { return }
        let profileID = values.profile.id
        Task { @MainActor in
            let copies = await Task.detached { FirmwareFolders.current.copies.copies(volumeUUID: volumeUUID) }.value
            guard devicePages.copiesOfThoseAway[profileID] ?? [] != copies else { return }
            devicePages.copiesOfThoseAway[profileID] = copies
            refreshDevicePages()
        }
    }

    func showFirmwareCopies() {
        let folders = devicePages.overview?.firmware?.copies?.rows.map(\.id) ?? []
        if !folders.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(folders) }
    }
}
