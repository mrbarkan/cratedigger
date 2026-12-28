import CrateDiggerCore
import Foundation

/// The changes on the Setup page that ask first or have to wait, apart from
/// `LibraryViewModel`: a question can stay open for as long as the owner
/// likes, so whether it may still be done is asked again with the answer.
@MainActor
struct DeviceSetupKeys {
    let prefs: PreferencesStore
    /// It syncs, or firmware work has it.
    let isHeld: (UUID) -> Bool
    /// A job runs, on this device or another.
    let isAnythingRunning: () -> Bool
    let hasAlbums: (ExternalDeviceProfile) -> Bool
    let ask: (DeviceSetupChange.Question, @escaping @MainActor () -> Void) -> Void
    /// Says that this can be done once the job has ended.
    let refuse: (String) -> Void

    func make(_ change: DeviceSetupChange, profileID: UUID) {
        guard let device = saved(profileID), mayMake(change, profileID) else { return }
        guard let question = change.question(for: device, hasAlbums: hasAlbums(device)) else { return save(change, profileID) }
        ask(question) {
            guard mayMake(change, profileID) else { return }
            save(change, profileID)
        }
    }

    func remove(profileID: UUID, _ question: DeviceSetupChange.Question, forget: @escaping @MainActor (UUID) -> Void) {
        guard mayRemove(profileID) else { return }
        ask(question) {
            guard saved(profileID) != nil, mayRemove(profileID) else { return }
            forget(profileID)
        }
    }

    private func saved(_ id: UUID) -> ExternalDeviceProfile? { prefs.savedExternalDeviceProfiles.first { $0.id == id } }

    private func save(_ change: DeviceSetupChange, _ profileID: UUID) {
        prefs.changeExternalDeviceProfile(profileID) { change.apply(to: &$0) }
    }

    private func mayMake(_ change: DeviceSetupChange, _ profileID: UUID) -> Bool {
        guard change.waitsForSync, isHeld(profileID) else { return true }
        refuse("Change the kind")
        return false
    }

    private func mayRemove(_ profileID: UUID) -> Bool {
        guard isHeld(profileID) || isAnythingRunning() else { return true }
        refuse("Remove it")
        return false
    }
}

/// The Setup page, wired. Nothing here writes to a device but Clear Now…,
/// which is what SOURCES starts too.
@MainActor
extension LibraryViewModel {
    var setupKeys: DeviceSetupKeys {
        DeviceSetupKeys(
            prefs: prefs,
            isHeld: { [self] in isDeviceHeldStill($0) },
            isAnythingRunning: { [self] in isDeviceBusy || isPreparingConversion || syncingQueueProfileID != nil },
            hasAlbums: { [self] in hasDeviceCatalog(forProfile: $0) },
            ask: { [self] question, answer in
                appAlert = .actionable(title: question.title, message: question.message, actionTitle: question.key, action: answer)
            },
            refuse: { [self] in showDeviceBusyAlert($0) })
    }

    /// Called once: what the fields of the page need to know and ask.
    func wireSetupPage() {
        let fields = devicePages.textFields
        fields.isSyncing = { [weak self] in self?.isDeviceHeldStill($0) ?? false }
        fields.question = { [weak self] in self?.musicFolderQuestion($0, to: $1) }
        fields.ask = { [weak self] question, answer in
            // Another one is open and is not to be lost.
            guard let self, appAlert == nil else { return false }
            appAlert = .actionable(title: question.title, message: question.message, actionTitle: question.key, action: answer)
            return true
        }
    }

    /// What becomes of the converted songs that wait for the device on screen,
    /// off the main actor, whenever something it depends on changed.
    func lookAtWaitingSongs(again: Bool = false) {
        guard let profile = browsedDeviceProfile else { return }
        let id = profile.id
        guard let queue = syncQueueSummaries[id], queue.stagedCount > 0 else {
            devicePages.waitingSongs[id] = nil
            devicePages.waitingLooks[id] = nil
            return
        }
        let look = WaitingSongsLook(queue: queue, settings: profile.transferSettings, isLibraryConnected: !isLibraryDisconnected)
        guard again || look != devicePages.waitingLooks[id] else { return }
        // What was said of other settings does not hold for these.
        if look != devicePages.waitingLooks[id] { devicePages.waitingSongs[id] = nil }
        devicePages.waitingLooks[id] = look
        let entries = syncQueueStore.load(profileID: id)
        Task { @MainActor in
            let songs = await Task.detached(priority: .userInitiated) {
                DeviceWaitingSongs.look(at: entries, settings: look.settings) {
                    FileManager.default.fileExists(atPath: $0.path) ? Self.modificationDate(of: $0) : nil
                }
            }.value
            guard devicePages.waitingLooks[id] == look, devicePages.waitingSongs[id] != songs else { return }
            devicePages.waitingSongs[id] = songs
            refreshDevicePages()
        }
    }

    /// By what CrateDigger has noted: nothing is read on the device.
    private func musicFolderQuestion(_ profile: ExternalDeviceProfile, to folder: String) -> DeviceSetupChange.Question? {
        var changed = profile
        changed.musicDirectorySubpath = folder
        // Where the disk is, or was when it was last seen.
        let disk = mountedDevice(forProfileID: profile.id)?.volumeURL
            ?? profile.rootDisplayPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let known = songsLastSeen(on: profile)
        let paths = disk.flatMap { disk in known?.compactMap { DeviceMusicListing.relativePath(of: $0.track.fileURL, under: disk) } }
        // It was seen somewhere else then, so its paths tell nothing.
        let isElsewhere = paths?.isEmpty == true && known?.isEmpty == false
        let sent = DeviceWriteJournal.shared(profileID: profile.id).ownedAudioRecords(volumeUUID: profile.volumeUUID)
        return KnownDeviceMusic(songs: isElsewhere ? nil : paths, wasRead: known != nil, sent: sent.map(\.relativePath))
            .question(from: musicSubpath(for: profile), to: musicSubpath(for: changed), deviceName: profile.name)
    }

    /// A Sync of it runs, its questions included, or firmware work has it. Its
    /// kind, place and music folder stay as they are until then.
    func isDeviceHeldStill(_ profileID: UUID) -> Bool {
        syncingQueueProfileID == profileID || iPodHeldByFirmware.flatMap(deviceProfile(for:))?.id == profileID
    }

    func askToRemoveDevice(profileID: UUID) {
        guard let question = devicePages.overview?.setup?.upkeep.removeQuestion else { return }
        setupKeys.remove(profileID: profileID, question) { [self] in forgetDevice(id: $0) }
    }

    func askAgainAboutAlbums(profileID: UUID) {
        DeviceLeftAloneStore().clear(profileID: profileID)
        devicePages.leftAlone[profileID] = nil
        refreshDevicePages()
    }

    func lookDailyForFirmware(_ isOn: Bool) {
        prefs.checksForFirmware = isOn
        if isOn { checkDueFirmware() }
        refreshDevicePages()
    }
}
