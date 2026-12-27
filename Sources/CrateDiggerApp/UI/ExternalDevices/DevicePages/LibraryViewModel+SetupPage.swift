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
