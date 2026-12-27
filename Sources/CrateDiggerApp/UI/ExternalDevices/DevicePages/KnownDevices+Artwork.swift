import CrateDiggerCore
import Foundation

/// Whose picture goes first on a device, or went, as worked out when the
/// owner pressed Send One Picture.
struct DevicePictureArtist: Equatable {
    let device: MountedDevice
    let name: String
}

extension KnownDevices {
    func artworkPage(of profile: ExternalDeviceProfile, facts: DeviceOverviewFacts) -> ArtworkPageFacts {
        var page = ArtworkPageFacts(device: facts, settings: profile.transferSettings, musicFolder: profile.musicDirectorySubpath)
        guard let device = mounted[profile.id] else { return page }
        let done = doneNow(on: device, of: profile)
        page.tried = done?.tried ?? []
        page.unproven = unproven.tries(profileID: profile.id, volumeUUID: device.volumeUUID)
        // Of another disk in its place, nobody is known yet.
        let asked = pictureArtists[profile.id].flatMap { $0.device == device ? $0.name : nil }
        page.firstArtist = asked ?? done?.lastPicture
        return page
    }
}
