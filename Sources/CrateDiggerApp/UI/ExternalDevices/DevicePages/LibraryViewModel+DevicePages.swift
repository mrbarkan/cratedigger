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
    /// device, shows the page.
    func openDevicePage(_ page: DevicePage, profileID: UUID) {
        NSApp.sendAction(Selector(("showMainWindow:")), to: nil, from: nil)
        let way = DevicePageWay(to: profileID, layout: playerLayout, chosen: browsedDeviceID,
                                mountedAt: mountedDevice(forProfileID: profileID)?.volumeURL.path)
        if way.unfolds { expandToFull() }
        if let source = way.source { selectSource(source) }
        turnDevicePage(to: page)
    }

    /// Setup, at the row that says which disk the device is.
    func openWhereItIs(profileID: UUID) {
        devicePages.bringUp(.place, profileID: profileID)
        openDevicePage(.setup, profileID: profileID)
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

    // MARK: - The list in Preferences

    var devicesListRows: [DevicesListRow] {
        DevicesListRow.rows(prefs.savedExternalDeviceProfiles,
                            connected: Set(mountedDevices.compactMap { deviceProfile(for: $0)?.id }),
                            lastSeen: devicePages.lastSeen(of:))
    }

    // MARK: - Adding and removing a device

    /// What is connected and not added yet, for the + menus. Never looked for
    /// while firmware work has an iPod.
    func devicesToAdd() async -> [ExternalDeviceProfile] {
        guard iPodHeldByFirmware == nil else { return [] }
        let saved = prefs.savedExternalDeviceProfiles, detector = deviceDetector
        let discs = Set(mountedCDs.map(\.volumeURL.path))
        return await answer(within: 4, or: []) {
            DeviceProfileSuggester.newDevices(
                among: detector.detectDevices().filter { !discs.contains($0.volumeURL.path) }, saved: saved)
        }
    }

    /// Saves it, chooses it in SOURCES and shows its Overview.
    func addDevice(_ profile: ExternalDeviceProfile) {
        prefs.addExternalDeviceProfile(profile)
        refreshDevices()
        objectWillChange.send()   // SOURCES reads the saved devices directly
        openDevicePage(.overview, profileID: profile.id)
    }

    /// Everything CrateDigger keeps of a saved device goes with it. Nothing on
    /// the device itself is touched.
    func forgetDevice(id: UUID) {
        PreferencesStore.shared.removeExternalDeviceProfile(id: id)
        syncQueueStore.remove(profileID: id)
        refreshSyncQueueCounts()
        DeviceLeftAloneStore().clear(profileID: id)
        // What waits in CNVRT to be sent to it has nowhere to go.
        if pendingDeviceConversion?.profileID == id { clearPendingDeviceConversion() }
        devicePages.forget(profileID: id)
    }

    // MARK: - What is known of the device

    /// Called once from `init`: the pages follow whatever the app finds out.
    func wireDevicePages() {
        devicePages.press = { [weak self] in self?.press($0) }
        devicePages.releases = prefs.firmwareGuideReleases
        wireSetupPage()
        wireMusicPage()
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
        let jobs = [
            $deviceSyncProgress.map { _ in }.eraseToAnyPublisher(),
            $conversionProgress.map { _ in }.eraseToAnyPublisher(),
            $isDeviceTransferRunning.map { _ in }.eraseToAnyPublisher(),
            $isCleaningDeviceFiles.map { _ in }.eraseToAnyPublisher(),
            $isFixingDeviceArt.map { _ in }.eraseToAnyPublisher(),
            $isWritingDeviceExtras.map { _ in }.eraseToAnyPublisher(),
            $isReadingDevice.map { _ in }.eraseToAnyPublisher(),
            $pendingDeviceConversion.map { _ in }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: Self.syncingDeviceChangedNotification)
                .map { _ in }.eraseToAnyPublisher(),
        ]
        // `@Published` tells before the new value is in place.
        Publishers.MergeMany(known)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refreshDevicePages() } }
            .store(in: &deviceKeepCancellables)
        // Progress can come many times a second.
        Publishers.MergeMany(jobs)
            .throttle(for: .seconds(0.25), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refreshDevicePages() } }
            .store(in: &deviceKeepCancellables)
        // Something else may have written to the device, or moved a song, meanwhile.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.lookAtDeviceSpace()
                    self?.lookAtWaitingSongs(again: true)
                }
            }
            .store(in: &deviceKeepCancellables)
    }

    /// Gathers what is known of the chosen device. Reads nothing on it.
    func refreshDevicePages() {
        #if DEBUG
        if let sample = devicePages.sample, sample.profile.id == browsedDeviceID { return devicePages.show(sample) }
        #endif
        let before = devicePages.overview
        if let profileID = browsedDeviceID, devicePages.leftAlone[profileID] == nil {
            devicePages.leftAlone[profileID] = DeviceLeftAloneStore().load(profileID: profileID).count
        }
        lookAtWaitingSongs()
        devicePages.show(browsedDeviceProfile.map(deviceOverviewValues))
        if let now = devicePages.overview, now.isSpaceDue(after: before) { lookAtDeviceSpace() }
        if let now = devicePages.overview, now.isDoneDue(after: before) { lookAtWhatWasDone() }
        if let now = devicePages.overview, before?.profile.id != now.profile.id || before?.isConnected != now.isConnected {
            readFirmwareCopies(of: now)
        }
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
        }
        known.queues = syncQueueSummaries
        known.waitingSend = pendingDeviceConversion.map { ($0.profileID, $0.tracks.count) }
        known.jobs = deviceJobs
        known.space = devicePages.space
        known.firmware = deviceFirmware
        known.firmwareStates = firmwareStates
        known.firmwareLooks = firmwareLooks
        known.notes = deviceNotes
        known.nextSteps = pendingIPodStep
        known.openedTries = devicePages.openedTries
        known.askedLooks = devicePages.askedLooks
        known.copiesOfThoseAway = devicePages.copiesOfThoseAway
        known.releases = devicePages.releases
        known.isLibraryConnected = !isLibraryDisconnected
        known.lastImports = devicePlays.compactMapValues(\.lastImport)
            .mapValues { .init(date: $0.date, plays: $0.plays, skips: $0.skips) }
        known.done = devicePages.done
        known.unproven = devicePages.unproven
        known.pictureArtists = devicePages.pictureArtists
        known.leftAlone = devicePages.leftAlone
        known.foundNoMacFiles = devicePages.foundNoMacFiles
        known.waitingSongs = devicePages.waitingSongs
        known.songsMadeAnew = devicePages.songsMadeAnew
        known.looksDailyForFirmware = prefs.checksForFirmware
        known.held = iPodHeldByFirmware.map {
            let profile = deviceProfile(for: $0)
            return (profile?.id, profile?.name ?? $0.name,
                    FirmwareSheetText.paneLine(isSilent: isIPodSilent, isRestarting: firmwareRestart != nil))
        }
        known.firmwareHoldLine = FirmwarePageValues.holdLine(isSilent: isIPodSilent, isRestarting: firmwareRestart != nil)
        return known
    }

    private var deviceJobs: DeviceJobs {
        var jobs = DeviceJobs()
        jobs.syncing = syncingQueueProfileID.map { id in
            (id, prefs.savedExternalDeviceProfiles.first { $0.id == id }?.name ?? "a device")
        }
        jobs.syncProgress = deviceSyncProgress
        jobs.conversion = conversionProgress
        jobs.conversionKind = busy.records.last {
            $0.isRunning && [.rip, .secureRead, .download, .convert, .transfer].contains($0.kind)
        }?.kind
        jobs.isTransferring = isDeviceTransferRunning
        jobs.isClearingMacFiles = isCleaningDeviceFiles
        jobs.isAddingCovers = isFixingDeviceArt
        jobs.isWritingExtras = isWritingDeviceExtras
        jobs.isReading = isReadingDevice
        return jobs
    }

    // MARK: - Space

    /// Looks how full the device on screen is, off the main actor, and
    /// measures it by kind again when that changed. Never while a job or
    /// firmware work has a device.
    func lookAtDeviceSpace() {
        #if DEBUG
        guard devicePages.sample == nil else { return }
        #endif
        guard let profileID = devicePages.overview?.profile.id else { return }
        // One look at a time for each device.
        guard devicePages.spaceLooks[profileID] == nil else { return devicePages.spaceLooks[profileID] = true }
        Task { @MainActor in
            repeat {
                devicePages.spaceLooks[profileID] = false
                await lookOnceAtSpace(of: profileID)
            } while devicePages.spaceLooks[profileID] == true
            devicePages.spaceLooks[profileID] = nil
        }
    }

    private func lookOnceAtSpace(of profileID: UUID) async {
        guard let device = mountedDevice(forProfileID: profileID), !isDeviceBusy, syncingQueueProfileID == nil,
              !isLeftAloneForDiskMode(device) else { return }
        guard let room = await quietDeviceRead({
            DeviceFileExecutor.isVolume(device.volumeUUID, mountedAt: device.volumeURL)
                ? DeviceRoom.read(volumeRoot: device.volumeURL) : nil
        }),
              mountedDevice(forProfileID: profileID) == device else { return }
        var now = DeviceSpaceNow(device: device, room: room)
        if let earlier = devicePages.space[profileID], earlier.device == device { now.measured = earlier.measured }
        devicePages.space[profileID] = now
        refreshDevicePages()

        let last = now.measured ?? deviceProfile(for: device).flatMap { devicePages.lastSeen(of: $0).space?.value }
        guard DeviceSpaceMeasure.isDue(lastFree: last?.free, freeNow: room.free,
                                       isBusy: isDeviceBusy || syncingQueueProfileID != nil,
                                       isHeld: iPodHeldByFirmware != nil),
              let measured = await deviceSpaceUse(profileID: profileID),
              mountedDevice(forProfileID: profileID) == device else { return }
        devicePages.space[profileID] = DeviceSpaceNow(
            device: device, room: DeviceRoom(total: measured.total, free: measured.free), measured: measured)
        refreshDevicePages()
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

    // MARK: - What the keys do

    private func press(_ key: DevicePagePress) {
        guard let profileID = devicePages.overview?.profile.id else { return }
        // A key does not take the focus from a field, and a Sync goes by the
        // music folder that is on screen. While that is being asked about, the
        // key waits to be pressed again.
        if devicePages.textFields.commit(), !key.comesByItself { return }
        let device = mountedDevice(forProfileID: profileID)
        switch key {
        case .lookForFirmware: checkFirmware(profileID: profileID)
        case .lookUpReleases: lookUpFirmwareReleases(profileID: profileID)
        case .countFirmwareSizes: loadFirmwareSizes(profileID: profileID)
        case .passFirmwareTry: askWhetherItCameBack(profileID: profileID)
        case .takeBackFirmwareTry: takeBackFirmwareTry(profileID: profileID)
        case .showFirmwareCopies: showFirmwareCopies()
        case .page(let action): press(action, profileID: profileID)
        case .tick(let row, let isKept): tick(row, isKept, profileID: profileID)
        case .bringPlaysBackOnSync(let isOn): bringPlaysBackOnSync(isOn, profileID: profileID)
        case .artwork(let change): prefs.changeExternalDeviceProfile(profileID) { $0.apply(change) }
        case .setup(let change): setupKeys.make(change, profileID: profileID)
        case .looksDailyForFirmware(let isOn): lookDailyForFirmware(isOn)
        case .readArtists: readArtistsForTicks()
        case .openAddress(let address): NSWorkspace.shared.open(address)
        case .sendVideos: device.map(sendVideos(to:))
        case .eject: if let device { ejectDevice(device) }
        case .sync: syncDevice(profileID: profileID)
        case .openConversion: oledView = .conversion
        case .queueSettings:
            // The panel's key is otherwise pointed at the crate queue.
            armQueue(deviceID: profileID)
            oledView = .conversion
        case .clearQueue: clearSyncQueue(profileID: profileID)
        case .card(let action):
            switch action {
            case .openPage(let page): openDevicePage(page, profileID: profileID)
            case .openSetting(let id):
                devicePages.bringUpSetting(id, profileID: profileID)
                openDevicePage(.settings, profileID: profileID)
            case .firmware(let action): openFirmwareSheet(action, profileID: profileID)
            case .showFirmwareTry: showFirmwareTry(profileID: profileID)
            case .importPlays: importDevicePlays(profileID: profileID)
            case .cleanUpMacFiles: if let device { cleanUpMacFiles(device: device, scope: nil) }
            case .chooseRoot: chooseMountedRoot(profileID: profileID)
            case .openPlace: openWhereItIs(profileID: profileID)
            case .showTry(let first):
                devicePages.bringUp(.firstTry(first), profileID: profileID)
                openDevicePage(first == .picture ? .artwork : .music, profileID: profileID)
            }
        }
    }
}
