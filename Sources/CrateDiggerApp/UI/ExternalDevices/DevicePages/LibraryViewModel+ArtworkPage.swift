import CrateDiggerCore
import Foundation

/// What the keys of the Artwork page start. Pictures are planned and written
/// as from the Artist Pictures sheet, through the write door.
@MainActor
extension LibraryViewModel {
    /// Send One Picture: works out whose goes first, then asks.
    func sendOnePicture(profileID: UUID) {
        guard let (profile, device) = deviceForPictures(profileID: profileID) else { return }
        isReadingDevice = true
        Task { @MainActor in
            let planning = await planArtistPictures(device: device, profile: profile, findMissing: false, automatic: false)
            isReadingDevice = false
            guard let planned = planning.planned else { return notSent(planning.reason) }
            guard let artist = ArtistPictureSession.firstArtist(planned.plan, artists: planned.artists) else {
                return nothingSent(planned.plan, to: device, profileID: profileID)
            }
            // Until the owner says yes, the card keeps the one that was sent before.
            if devicePages.overview?.canPass(.picture) != true { nameFirstArtist(artist, on: device, profileID: profileID) }
            let question = DeviceTryCard.sendQuestion(artist: artist, deviceName: name(of: device))
            appAlert = .actionable(title: question.title, message: question.message, actionTitle: DeviceTryCard.sendKey) { [weak self] in
                self?.sendPicture(of: artist, to: device, profileID: profileID)
            }
        }
    }

    /// That artist's and no other, to the device that was asked about.
    private func sendPicture(of artist: String, to asked: MountedDevice, profileID: UUID) {
        guard let (profile, device) = deviceForPictures(profileID: profileID) else { return }
        guard device == asked else { return notSent("Another \(profile.name) is connected now. Press Send One Picture again.") }
        oledView = .devices
        Task { @MainActor in
            let result = await writePressedPictures(device: device, profile: profile) {
                ArtistPictureSession.operation(for: artist, in: $0.plan).map { [$0] } ?? []
            }
            guard let plan = result.plan else { return notSent(result.reason) }
            guard result.failed == 0 else {
                return notSent("The picture of \(artist) could not be written to \(name(of: device)). "
                    + "Check that it is still connected and has room, then try again.")
            }
            guard result.written > 0 else { return nothingSent(plan, to: device, profileID: profileID) }
            nameFirstArtist(artist, on: device, profileID: profileID)
            appAlert = .actionable(title: "The picture of \(artist) is on \(name(of: device))",
                                   message: result.nextSteps.joined(separator: " ") + " Then open \(artist) there. "
                                       + "If the picture shows up, press It Shows Up here.",
                                   actionTitle: "Eject", cancelTitle: "OK") { [weak self] in self?.ejectDevice(device) }
        }
    }

    private func nameFirstArtist(_ artist: String, on device: MountedDevice, profileID: UUID) {
        devicePages.pictureArtists[profileID] = DevicePictureArtist(device: device, name: artist)
        refreshDevicePages()
    }

    /// One that is right already counts as sent.
    private func nothingSent(_ plan: ArtistPicturePlan, to device: MountedDevice, profileID: UUID) {
        if plan.isAlreadyRight, let there = plan.alreadyHasPicture.first {
            devicePages.foundRight.add(.picture, profileID: profileID, volumeUUID: device.volumeUUID)
            nameFirstArtist(there, on: device, profileID: profileID)
        }
        let text = DeviceTryCard.nothingSent(plan, deviceName: name(of: device))
        appAlert = .info(title: text.title, message: text.message)
    }

    private func notSent(_ reason: String?) {
        appAlert = .error(title: "No picture was sent", message: reason ?? "Check that the iPod is still connected and try again.")
    }

    /// As saved and as mounted now. nil, once the owner was told, when it is away or busy.
    private func deviceForPictures(profileID: UUID) -> (ExternalDeviceProfile, MountedDevice)? {
        guard let profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }),
              let device = mountedDevice(forProfileID: profileID) else {
            notSent("Connect the iPod first.")
            return nil
        }
        guard !isDeviceBusy, syncingQueueProfileID == nil else {
            showDeviceBusyAlert("Send a picture")
            return nil
        }
        return (profile, device)
    }

    func askToRemoveAddedPictures(profileID: UUID) {
        let question = ArtworkPageValues.Pictures.removeQuestion
        appAlert = .actionable(title: question.title, message: question.message, actionTitle: question.key) { [weak self] in
            self?.removeArtistPicturesCrateDiggerAdded(profileID: profileID)
        }
    }
}
