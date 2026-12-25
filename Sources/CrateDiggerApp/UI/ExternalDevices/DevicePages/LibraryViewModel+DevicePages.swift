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
        devicePages.press = { [weak self] in self?.press($0) }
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
            $syncQueueSummaries.map { _ in }.eraseToAnyPublisher(),
            devicePages.noted.eraseToAnyPublisher(),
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
        knownDevices.values(of: profile, lastSeen: devicePages.lastSeen(of: profile))
    }

    private var knownDevices: KnownDevices {
        var known = KnownDevices()
        for device in mountedDevices {
            guard let profile = deviceProfile(for: device), known.mounted[profile.id] == nil else { continue }
            known.mounted[profile.id] = device
            known.capabilities[device.id] = capabilities(for: device)
            known.songs[device.id] = deviceSongCount(device)
            known.work[profile.id] = syncWork(for: profile)
            known.queuedBytes[profile.id] = syncQueueSummaries[profile.id]?.transferBytes
        }
        known.firmware = deviceFirmware
        known.firmwareStates = firmwareStates
        known.firmwareLooks = firmwareLooks
        known.notes = deviceNotes
        known.nextSteps = pendingIPodStep
        known.held = iPodHeldByFirmware.map {
            ($0.id, FirmwareSheetText.paneLine(isSilent: isIPodSilent, isRestarting: firmwareRestart != nil))
        }
        return known
    }

    // MARK: - What is noted for when it is away

    /// After the look at its firmware, and again with PodBox's notes.
    func noteConnection(profileID: UUID) {
        note(profileID) { $0.connectionNote(of: $1, at: Date()) }
    }

    /// After its music was read or changed.
    func noteMusic(on device: MountedDevice) {
        refreshDevicePages()
        guard let profileID = deviceProfile(for: device)?.id else { return }
        note(profileID) { $0.musicNote(of: $1, at: Date()) }
    }

    func noteSpace(_ space: DeviceSpaceUse, profileID: UUID) {
        note(profileID) { _, profile in
            { $0.space = .init(space, at: Date(), volumeUUID: profile.volumeUUID) }
        }
    }

    /// Also of a device that was unplugged during it.
    func noteSyncEnd(_ end: DeviceLastSeen.SyncEnd, of device: MountedDevice) {
        guard let profile = deviceProfile(for: device), profile.isMatchedByUUID(device) else { return }
        devicePages.note(profile) { $0.lastSync = .init(end, at: Date(), volumeUUID: profile.volumeUUID) }
    }

    /// Never for a device that could be another one than the saved one.
    private func note(_ profileID: UUID, _ make: (KnownDevices, ExternalDeviceProfile) -> KnownDevices.Note?) {
        guard let device = mountedDevice(forProfileID: profileID), let profile = deviceProfile(for: device),
              profile.isMatchedByUUID(device), let change = make(knownDevices, profile) else { return }
        devicePages.note(profile, change)
    }

    // MARK: - What the keys of the Overview do

    private func press(_ key: DeviceOverviewPress) {
        guard let profileID = devicePages.overview?.profile.id else { return }
        let device = mountedDevice(forProfileID: profileID)
        switch key {
        case .sendVideos: device.map(sendVideos(to:))
        case .eject: if let device { ejectDevice(device) }
        case .card(let action):
            switch action {
            case .openPage(let page): openDevicePage(page, profileID: profileID)
            case .firmware(let action): openFirmwareSheet(action, profileID: profileID)
            case .showFirmwareTry: openDevicePage(.firmware, profileID: profileID)
            case .importPlays: importDevicePlays(profileID: profileID)
            case .cleanUpMacFiles: if let device { cleanUpMacFiles(device: device, scope: nil) }
            case .chooseRoot: chooseMountedRoot(profileID: profileID)
            }
        }
    }
}
