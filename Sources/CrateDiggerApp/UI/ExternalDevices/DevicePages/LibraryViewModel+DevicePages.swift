import AppKit
import Combine
import CrateDiggerCore
import Foundation

/// The device pages, wired: which device is chosen, what is known of it, and
/// the ways onto a page. Which page shows is `DevicePagesModel`'s and Core's.
@MainActor
extension LibraryViewModel {
    // MARK: - What shows

    /// nil unless a saved device is chosen in SOURCES, connected or not, in
    /// the full layout.
    var shownDevicePage: (profile: ExternalDeviceProfile, page: DevicePage)? {
        guard !isCompactPlayer, let profile = devicePages.overview?.profile,
              let page = devicePages.page(isCovered: isDevicePageCovered) else { return nil }
        return (profile, page)
    }

    /// The browser's columns are not on screen, and INSPECTOR is not either.
    var isOnDevicePage: Bool { shownDevicePage.map { $0.page != .browse } ?? false }

    /// CNVRT and the theme picker need the right column. A collapsed browser
    /// shows its short list until a key opens it.
    private var isDevicePageCovered: Bool {
        InspectorSurface(oledView: oledView, showingThemePicker: showingThemePicker) != .inspector || browserCollapsed
    }

    // MARK: - Ways onto a page

    /// The one way in from anywhere: unfolds the full window, chooses the
    /// device, shows the page. A page not built yet opens the old tab in
    /// Preferences at that device.
    func openDevicePage(_ page: DevicePage, profileID: UUID) {
        guard devicePages.isBuilt(page) else { return PreferencesWindowController.showDevice(profileID) }
        NSApp.sendAction(Selector(("showMainWindow:")), to: nil, from: nil)
        expandToFull()
        if browsedDeviceID != profileID {
            selectSource(mountedDevice(forProfileID: profileID).map { .device(volumePath: $0.volumeURL.path) }
                         ?? .offlineDevice(profileID: profileID))
        }
        turnDevicePage(to: page)
    }

    /// A key of the row was pressed. A page takes the room back from what
    /// covers it; Browse is on screen beside CNVRT and the theme picker.
    func turnDevicePage(to page: DevicePage) {
        browserCollapsed = false
        if page != .browse {
            showingThemePicker = false
            if oledView == .conversion { oledView = .devices }
        }
        devicePages.handle(.chose(page))
    }

    // MARK: - Removing a device

    /// Everything CrateDigger keeps of a saved device goes with it. Nothing on
    /// the device itself is touched.
    func forgetDevice(id: UUID) {
        PreferencesStore.shared.removeExternalDeviceProfile(id: id)
        syncQueueStore.remove(profileID: id)
        refreshSyncQueueCounts()
        DeviceLeftAloneStore().clear(profileID: id)
        devicePages.forget(profileID: id)
    }

    // MARK: - What is known of the device

    /// Called once from `init`: the pages follow whatever the app finds out.
    func wireDevicePages() {
        let known = [
            $mountedDevices.map { _ in }.eraseToAnyPublisher(),
            $deviceFirmware.map { _ in }.eraseToAnyPublisher(),
            $firmwareStates.map { _ in }.eraseToAnyPublisher(),
            $firmwareLooks.map { _ in }.eraseToAnyPublisher(),
            $firmwareRun.map { _ in }.eraseToAnyPublisher(),
            $firmwareRestart.map { _ in }.eraseToAnyPublisher(),
            $iPodWaitedFor.map { _ in }.eraseToAnyPublisher(),
            $isIPodSilent.map { _ in }.eraseToAnyPublisher(),
            $deviceNotes.map { _ in }.eraseToAnyPublisher(),
            $deviceKeepWork.map { _ in }.eraseToAnyPublisher(),
            $devicePlays.map { _ in }.eraseToAnyPublisher(),
            $pendingIPodStep.map { _ in }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: PreferencesStore.deviceProfilesDidChange)
                .map { _ in }.eraseToAnyPublisher(),
        ]
        // `@Published` tells before the new value is in place.
        Publishers.MergeMany(known)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refreshDevicePages() } }
            .store(in: &deviceKeepCancellables)
    }

    /// Gathers what is known of the chosen device. Reads nothing on it.
    func refreshDevicePages() {
        #if DEBUG
        if let sample = devicePages.sample, sample.profile.id == browsedDeviceID { return devicePages.show(sample) }
        #endif
        devicePages.show(browsedDeviceProfile.map(deviceOverviewValues))
    }

    private func deviceOverviewValues(_ profile: ExternalDeviceProfile) -> DeviceOverviewValues {
        let device = mountedDevice(forProfileID: profile.id)
        let firmware = device.flatMap(firmware(for:))
        let capabilities = device.map(capabilities(for:)) ?? []
        let held = iPodHeldByFirmware
        var facts = DeviceOverviewFacts(kind: profile.kind, deviceName: profile.name, isConnected: device != nil,
                                        isMatchedByUUID: device.map { isMatchedByUUID($0, profile) } ?? false)
        facts.lastSeen = devicePages.lastSeen(of: profile)
        facts.firmwareActions = device.flatMap { firmwareActions(for: profile, on: $0) }
        facts.firmwareRecord = firmwareStates[profile.id]?.currentRecord
        facts.notes = device.flatMap { deviceNotes[$0.id] } ?? []
        facts.stops = syncWork(for: profile).stops
        facts.newPlays = devicePlays[profile.id]?.newPlays ?? 0
        facts.preferences = profile.podBoxPreferences
        facts.writesCoverJPG = profile.usesFolderCoverArt
        facts.takesPlaylists = capabilities.contains(.playlistCatalog)
        facts.takesArtistPictures = capabilities.contains(.centralPeopleArtwork)
        facts.nextStep = pendingIPodStep[profile.id] == nil ? nil : PodBoxNextSteps.artCacheMenuPath
        if let held, held.id == device?.id {
            facts.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: isIPodSilent,
                                                                isRestarting: firmwareRestart != nil)
        }
        let state = device == nil ? nil : firmwareStates[profile.id]
        let found = DevicePageFacts(kind: profile.kind,
                                    hasRockboxFolder: firmware != nil || state?.installs.isEmpty == false,
                                    hasFirmwareCopy: state?.copies.isEmpty == false,
                                    hasUnfinishedFirmware: state?.situation?.isUnfinished == true)
        return DeviceOverviewValues(
            profile: profile, facts: facts,
            pageFacts: found.adding(facts.lastSeen, isLookedAt: facts.firmwareActions?.wasLookedAt == true))
    }

    /// nil only until the firmware of a connected device was looked at.
    private func firmwareActions(for profile: ExternalDeviceProfile, on device: MountedDevice) -> FirmwareActions? {
        guard let look = firmwareLooks[profile.id] else { return nil }
        return (firmwareStates[profile.id] ?? FirmwareState(installs: [], situation: look.situation))
            .actions(passed: profile.podBoxPreferences.passedChecks, isMatchedByUUID: isMatchedByUUID(device, profile),
                     isIPod: profile.kind == .rockboxIPod)
    }
}
