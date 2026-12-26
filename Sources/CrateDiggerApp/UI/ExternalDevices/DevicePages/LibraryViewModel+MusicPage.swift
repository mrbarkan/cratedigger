import Combine
import CrateDiggerCore
import Foundation

/// The Music page, wired: the library's lists for its ticks, what was tried on
/// the device, and what its keys do. The page writes nothing to a device: its
/// keys start what Sync, a transfer and Preferences start.
@MainActor
extension LibraryViewModel {
    /// Called once, by `wireDevicePages`.
    func wireMusicPage() {
        let library = [
            $playlists.map { _ in }.eraseToAnyPublisher(),
            $availableCrates.map { _ in }.eraseToAnyPublisher(),
            $crateTrackCounts.map { _ in }.eraseToAnyPublisher(),
            $libraryLocation.map { _ in }.eraseToAnyPublisher(),
            smartCratesModel.$crates.map { _ in }.eraseToAnyPublisher(),
            smartCratesModel.$summaries.map { _ in }.eraseToAnyPublisher(),
        ]
        // `@Published` tells before the new value is in place.
        Publishers.MergeMany(library)
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refreshMusicLists() } }
            .store(in: &deviceKeepCancellables)
        $libraryLocation.map { _ in }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refreshDevicePages() } }
            .store(in: &deviceKeepCancellables)
    }

    private func refreshMusicLists() {
        #if DEBUG
        guard devicePages.sample == nil else { return }
        #endif
        devicePages.musicLists.show(MusicLists(
            playlists: playlists, crates: availableCrates, crateCounts: crateTrackCounts,
            smartCrates: smartCrates.map(\.name), smartCounts: smartCratesModel.summaries.mapValues(\.tracks),
            isLibraryConnected: !isLibraryDisconnected))
    }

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
            let tried = await Task.detached(priority: .utility) {
                DeviceFirstTry.done(in: journal.records, volumeUUID: device.volumeUUID)
            }.value
            // A job that began meanwhile has the device, and its end looks again.
            guard !isDeviceBusy, syncingQueueProfileID == nil else { return }
            let playersOwn = await playersOwnPlaylists(profileID: profileID)
            guard look == devicePages.doneLook, mountedDevice(forProfileID: profileID) == device else { return }
            devicePages.done[profileID] = DeviceDoneNow(device: device, tried: tried, playersOwn: playersOwn)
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
        case .tryAgain(let first): prefs.changeExternalDeviceProfile(profileID) { $0.takeBack(first) }
        // The Artwork page's, and a Sync is what tries a removal.
        case .openPictures, .removeAddedPictures, .startTry(.picture), .startTry(.removal): break
        }
    }

    /// Only for the disk that is connected now, and only once it was tried there.
    private func passTry(_ first: DeviceFirstTry, profileID: UUID) {
        guard devicePages.overview?.music?.tries.first(where: { $0.id == first })?.passed.isOn == true,
              let volumeUUID = mountedDevice(forProfileID: profileID)?.volumeUUID else { return }
        prefs.changeExternalDeviceProfile(profileID) { _ = $0.pass(first, on: volumeUUID) }
    }

    /// A Sync works from the ticks it was started with.
    func tick(_ row: DeviceKeepChoices.Row, _ isKept: Bool, profileID: UUID) {
        guard syncingQueueProfileID != profileID else { return }
        prefs.setKeeps(row, isKept, profileID: profileID)
    }

    func bringPlaysBackOnSync(_ isOn: Bool, profileID: UUID) {
        prefs.changeExternalDeviceProfile(profileID) { $0.changePodBox { $0.importsPlaysOnSync = isOn } }
    }

    func readArtistsForTicks() {
        #if DEBUG
        guard devicePages.sample == nil else { return }
        #endif
        let version = devicePages.musicLists.libraryVersion
        Task { @MainActor in
            let artists = await libraryArtists()
            // Else a newer look follows.
            if version == devicePages.musicLists.libraryVersion { devicePages.musicLists.show(artists: artists) }
        }
    }
}

extension PreferencesStore {
    /// As the row's tick is pressed, on the device as it is saved now.
    @MainActor func setKeeps(_ row: DeviceKeepChoices.Row, _ isKept: Bool, profileID: UUID) {
        changeExternalDeviceProfile(profileID) { $0.changePodBox { $0.setKeeps(row, isKept) } }
    }
}
