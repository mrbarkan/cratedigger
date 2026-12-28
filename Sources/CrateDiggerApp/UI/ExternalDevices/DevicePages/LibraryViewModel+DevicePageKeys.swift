import CrateDiggerCore
import Foundation

/// What the Music and Artwork pages share: what was tried on the device, and
/// what their keys do. A page writes nothing to a device itself: its keys start
/// what Sync, a transfer and Preferences start.
@MainActor
extension LibraryViewModel {
    // MARK: - What was done on it

    /// Looks up what CrateDigger did on the device on screen, and which
    /// playlists were made on it, off the main actor. Never while a job or
    /// firmware work has a device.
    func lookAtWhatWasDone() {
        #if DEBUG
        guard devicePages.sample == nil else { return }
        #endif
        guard let profileID = devicePages.overview?.profile.id, let device = mountedDevice(forProfileID: profileID),
              !isDeviceBusy, syncingQueueProfileID == nil, !isLeftAloneForDiskMode(device) else { return }
        devicePages.doneLook += 1
        let look = devicePages.doneLook
        Task { @MainActor in
            let journal = await Self.sharedJournal(for: profileID)
            let (tried, lastPicture, hasCleared, hasCopied) = await Task.detached(priority: .utility) {
                let records = journal.records
                return (DeviceFirstTry.done(in: records, volumeUUID: device.volumeUUID),
                        DeviceFirstTry.lastPicture(in: records, volumeUUID: device.volumeUUID),
                        MacFilesCleared.wasDone(in: records, volumeUUID: device.volumeUUID),
                        DeviceKeepMemoryStore().hasCopied(profileID: profileID, volumeUUID: device.volumeUUID))
            }.value
            // A job that began meanwhile has the device, and its end looks again.
            guard !isDeviceBusy, syncingQueueProfileID == nil else { return }
            let playersOwn = await playersOwnPlaylists(profileID: profileID)
            guard look == devicePages.doneLook, mountedDevice(forProfileID: profileID) == device else { return }
            devicePages.done[profileID] = DeviceDoneNow(device: device, tried: tried, lastPicture: lastPicture,
                                                        playersOwn: playersOwn, hasClearedMacFiles: hasCleared,
                                                        hasCopiedForTicks: hasCopied)
            refreshDevicePages()
        }
    }

    // MARK: - What the keys do

    func press(_ action: DevicePageAction, profileID: UUID) {
        switch action {
        case .ticksAreRight:
            prefs.changeExternalDeviceProfile(profileID) { $0.changePodBox { $0.keptListsAreIncomplete = false } }
        case .chooseRoot: chooseMountedRoot(profileID: profileID)
        case .rescan:
            guard !isDeviceBusy, syncingQueueProfileID == nil else { return showDeviceBusyAlert("Read what is on it again") }
            if case .device = currentSource { refreshLibrary() }
        case .importPlays: importDevicePlays(profileID: profileID)
        case .undoPlayImport: undoLastPlayImport(profileID: profileID)
        case .writePlaylists, .startTry(.playlists): writePlaylistsNow(profileID: profileID)
        case .importPlaylist(let file): importPlayersPlaylist(file, profileID: profileID)
        case .passTry(let first): passTry(first, profileID: profileID)
        case .tryAgain(let first): askToTryAgain(first, profileID: profileID)
        case .openSetup: openDevicePage(.setup, profileID: profileID)
        case .clearMacFiles: if let device = mountedDevice(forProfileID: profileID) { cleanUpMacFiles(device: device, scope: nil) }
        case .convertAgain: convertQueueAgain(profileID: profileID)
        case .askAgainAboutAlbums: askAgainAboutAlbums(profileID: profileID)
        case .remove: askToRemoveDevice(profileID: profileID)
        case .openPictures: showArtistPictures(profileID: profileID)
        case .removeAddedPictures: askToRemoveAddedPictures(profileID: profileID)
        case .startTry(.picture): sendOnePicture(profileID: profileID)
        // A Sync is what tries a removal.
        case .startTry(.removal): break
        }
    }

    private func askToTryAgain(_ first: DeviceFirstTry, profileID: UUID) {
        guard let card = devicePages.overview?.tryCard(first), card.again?.isOn == true else { return }
        let question = card.againQuestion
        appAlert = .actionable(title: question.title, message: question.message, actionTitle: question.key) { [weak self] in
            // A Sync that began meanwhile goes by it.
            guard let self, self.devicePages.overview?.tryCard(first)?.again?.isOn == true else { return }
            self.prefs.changeExternalDeviceProfile(profileID) { $0.takeBack(first) }
        }
    }

    /// Only for the disk that is connected now, and only once it was tried there.
    private func passTry(_ first: DeviceFirstTry, profileID: UUID) {
        guard devicePages.overview?.canPass(first) == true,
              let volumeUUID = mountedDevice(forProfileID: profileID)?.volumeUUID else { return }
        prefs.changeExternalDeviceProfile(profileID) { _ = $0.pass(first, on: volumeUUID) }
    }
}
