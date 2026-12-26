import AppKit
import CrateDiggerCore
import Foundation

/// What the Firmware page asks for that the old section in Preferences does not
/// have. Nothing here writes to the iPod.
@MainActor
extension LibraryViewModel {
    /// Show Me How: the steps count as seen for the disk that is connected now.
    func showFirmwareTry(profileID: UUID) {
        if let device = mountedDevice(forProfileID: profileID), let profile = deviceProfile(for: device),
           profile.isMatchedByUUID(device) {
            devicePages.openedTries.open(profileID: profileID, volumeUUID: device.volumeUUID)
        }
        devicePages.isShowingFirmwareTry = true
        openDevicePage(.firmware, profileID: profileID)
        refreshDevicePages()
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

    /// The newest release of each firmware in the guide, one after another.
    /// Nobody is told of one that could not be read.
    func lookUpFirmwareReleases(profileID: UUID) {
        #if DEBUG
        guard devicePages.sample == nil else { return }
        #endif
        guard !devicePages.isLookingUpReleases else { return }
        let sources = FirmwareGuideLook.dueSources(devicePages.releases, now: Date())
        guard !sources.isEmpty else { return }
        let target = firmwareStates[profileID]?.live?.firmware.build?.target
        devicePages.isLookingUpReleases = true
        Task { @MainActor in
            defer { devicePages.isLookingUpReleases = false }
            for source in sources {
                do {
                    let release = try await Self.firmwareFetcher.release(
                        for: source, target: FirmwareGuideLook.target(target, of: source))
                    devicePages.releases.add(release, at: Date())
                } catch {
                    devicePages.releases.failed(source.id, error, at: Date())
                }
                prefs.firmwareGuideReleases = devicePages.releases
                refreshDevicePages()
            }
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
