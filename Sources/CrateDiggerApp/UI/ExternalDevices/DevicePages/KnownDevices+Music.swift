import CrateDiggerCore
import Foundation

/// What CrateDigger did on a device, by its own records, and the playlists that
/// were made on it, as looked up since it was connected.
struct DeviceDoneNow: Equatable {
    let device: MountedDevice
    let tried: Set<DeviceFirstTry>
    /// Whose picture was sent last.
    var lastPicture: String?
    let playersOwn: [DevicePlaylistFile]
    /// Clear Now… removed something on it.
    var hasClearedMacFiles = false
}

extension KnownDevices {
    func musicPage(of profile: ExternalDeviceProfile, facts: DeviceOverviewFacts) -> MusicPageFacts {
        var page = MusicPageFacts(device: facts)
        page.isLibraryConnected = isLibraryConnected
        page.lastImport = lastImports[profile.id]
        guard let device = mounted[profile.id] else { return page }
        page.takesPlays = capabilities[device.id]?.contains(.playbackLogImport) == true
        page.tried = tried(on: device, of: profile)
        page.madeOnIPod = doneNow(on: device, of: profile)?.playersOwn ?? []
        return page
    }

    func tried(on device: MountedDevice, of profile: ExternalDeviceProfile) -> Set<DeviceFirstTry> {
        foundRight.tries(profileID: profile.id, volumeUUID: device.volumeUUID)
            .union(doneNow(on: device, of: profile)?.tried ?? [])
    }

    /// nil for another disk in its place: of that nothing is known yet.
    func doneNow(on device: MountedDevice, of profile: ExternalDeviceProfile) -> DeviceDoneNow? {
        done[profile.id].flatMap { $0.device == device ? $0 : nil }
    }
}

extension DeviceOverviewValues {
    /// The owner can say of this try that it worked.
    func canPass(_ first: DeviceFirstTry) -> Bool {
        ((music?.tries ?? []) + [artwork?.firstTry].compactMap { $0 }).first { $0.id == first }?.passed.isOn == true
    }

    /// What was done on it may have changed since `before`, or can be read only
    /// now: another device, one that came back, PodBox was found, a job ended.
    func isDoneDue(after before: DeviceOverviewValues?) -> Bool {
        guard let device, !isHeld, !isBusy else { return false }
        guard let before, before.profile.id == profile.id, before.device == device, !before.isHeld, !before.isBusy
        else { return true }
        return music?.playlists != nil && before.music?.playlists == nil
    }
}
