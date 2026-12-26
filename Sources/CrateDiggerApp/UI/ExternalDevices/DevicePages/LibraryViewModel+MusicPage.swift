import Combine
import CrateDiggerCore
import Foundation

/// The Music page, wired: the library's lists for its ticks, and the ticks.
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

    // MARK: - What the owner changes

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
