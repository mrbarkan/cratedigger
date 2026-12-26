import CrateDiggerCore
import Foundation

/// What CrateDigger did on a device, by its own records, and the playlists that
/// were made on it, as looked up since it was connected.
struct DeviceDoneNow: Equatable {
    let device: MountedDevice
    let tried: Set<DeviceFirstTry>
    let playersOwn: [DevicePlaylistFile]
}

extension KnownDevices {
    func musicPage(of profile: ExternalDeviceProfile, facts: DeviceOverviewFacts) -> MusicPageFacts {
        var page = MusicPageFacts(device: facts)
        page.isLibraryConnected = isLibraryConnected
        page.lastImport = lastImports[profile.id]
        guard let device = mounted[profile.id] else { return page }
        page.takesPlays = capabilities[device.id]?.contains(.playbackLogImport) == true
        page.tried = foundRight.tries(profileID: profile.id, volumeUUID: device.volumeUUID)
        // Of another disk in its place, nothing is known yet.
        if let done = done[profile.id], done.device == device {
            page.tried.formUnion(done.tried)
            page.madeOnIPod = done.playersOwn
        }
        return page
    }
}

extension DeviceOverviewValues {
    /// What was done on it may have changed since `before`, or can be read only
    /// now: another device, one that came back, PodBox was found, a job ended.
    func isDoneDue(after before: DeviceOverviewValues?) -> Bool {
        guard let device, !isHeld, !isBusy else { return false }
        guard let before, before.profile.id == profile.id, before.device == device, !before.isHeld, !before.isBusy
        else { return true }
        return music?.playlists != nil && before.music?.playlists == nil
    }
}
