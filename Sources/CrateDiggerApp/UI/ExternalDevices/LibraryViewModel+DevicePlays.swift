import CrateDiggerCore
import Foundation

/// What is known of the plays on one saved device.
struct DevicePlaysState: Equatable {
    struct Import: Equatable {
        let date: Date
        let plays: Int
        let skips: Int
    }

    /// Waiting on the mounted device; 0 while it is not connected.
    var newPlays = 0
    /// The last import from it, which is the one Undo takes back.
    var lastImport: Import?
}

/// The Import Plays preview to open.
struct DevicePlayImportRequest: Equatable, Identifiable {
    let id = UUID()
    let deviceName: String
    let plan: DevicePlayImportPlan
    /// The crates folder the plan was made for.
    let indexFolder: URL
}

/// Plays from a PodBox iPod's log, wired. What counts, and for which track, is
/// Core's (`DevicePlayImporter`). The log is only ever read. Nothing reaches
/// the listening history without the owner pressing Import, or SYNC once they
/// have turned that on. A mount only counts what is waiting.
@MainActor
extension LibraryViewModel {
    // MARK: - What is waiting

    /// Counts the new plays on each mounted device and looks up the last
    /// import from each saved one, off the main actor. Never walks a device:
    /// without a known catalog the plays are counted unmatched.
    func refreshDevicePlays() {
        devicePlaysGeneration += 1
        let generation = devicePlaysGeneration
        let folder = cratesDirectoryURL
        let library = smartCratesModel.library
        let volumes = prefs.savedExternalDeviceProfiles.compactMap { profile in
            profile.volumeUUID.map { (profile: profile.id, uuid: $0) }
        }
        let mounted = mountedDevices.compactMap { device -> (profile: UUID, device: MountedDevice, prefix: String?)? in
            guard let profile = deviceProfile(for: device), isMatchedByUUID(device, profile),
                  capabilities(for: device).contains(.playbackLogImport),
                  DeviceSessionGate.allows(.probe, trigger: .mount, matchedByUUID: true) else { return nil }
            return (profile.id, device, firmware(for: device)?.playerPathPrefix)
        }

        Task { @MainActor in
            var catalogs: [MountedDevice.ID: [LoadedTrack]] = [:]
            for entry in mounted { catalogs[entry.device.id] = await knownDeviceCatalog(for: entry.device) }
            guard iPodHeldByFirmware == nil else { return }
            let known = catalogs
            let next = await quietDeviceRead { () -> [UUID: DevicePlaysState] in
                let ledger = DevicePlayLedger(indexDirectory: folder)
                var states: [UUID: DevicePlaysState] = [:]
                for volume in volumes {
                    guard let batch = ledger.lastBatch(volumeUUID: volume.uuid) else { continue }
                    states[volume.profile, default: .init()].lastImport = .init(
                        date: batch.importedAt, plays: batch.playCount, skips: batch.skipCount)
                }
                for entry in mounted {
                    guard let log = PlaybackLogReader.read(volumeRoot: entry.device.volumeURL) else { continue }
                    let count = DevicePlayImporter.newPlayCount(log: log, ledger: ledger) {
                        known[entry.device.id].map {
                            DevicePlayResolver(catalog: $0, library: library, mountRoot: entry.device.volumeURL,
                                               pathPrefix: entry.prefix,
                                               hints: DeviceWriteJournal.shared(profileID: entry.profile)
                                                   .libraryPathHints(volumeUUID: entry.device.volumeUUID))
                        }
                    }
                    if count > 0 { states[entry.profile, default: .init()].newPlays = count }
                }
                return states
            }
            guard generation == devicePlaysGeneration, next != devicePlays else { return }
            devicePlays = next
        }
    }

    // MARK: - Import

    /// Import Plays…: reads the log and opens the preview. Changes nothing.
    func importDevicePlays(profileID: UUID) {
        guard !refuseWhileLibraryDisconnected(), !refuseBlockedPlayImports() else { return }
        guard let profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }),
              let device = mountedDevice(forProfileID: profileID) else {
            appAlert = .error(title: "No plays were imported", message: "Connect the iPod first.")
            return
        }
        guard !isDeviceBusy else { return showDeviceBusyAlert("Import plays") }
        if let refusal = DevicePlayImporter.refusal(capabilities: capabilities(for: device), trigger: .userAction,
                                                    matchedByUUID: isMatchedByUUID(device, profile)) {
            appAlert = .error(title: "No plays were imported", message: refusal)
            return
        }
        isReadingDevice = true
        Task { @MainActor in
            defer { isReadingDevice = false }
            guard let catalog = await currentDeviceCatalog(for: device) else {
                appAlert = .error(title: "No plays were imported",
                                  message: "\(device.name) could not be read. Check that it is still connected and try again.")
                return
            }
            oledView = .devices
            let job = beginBusyJob(.scan, on: .devices, labels: BusyLabels(source: "IPOD", target: "PLAYS"))
            let folder = cratesDirectoryURL
            let read = await readDevicePlays(device: device, profileID: profileID, catalog: catalog)
            endBusyJob(job, read.plan == nil ? .failed : .completed)
            guard let plan = read.plan else {
                appAlert = .error(title: "No plays were imported", message: read.problem ?? "")
                return
            }
            guard !plan.items.isEmpty || !plan.unmatched.isEmpty || !plan.ambiguous.isEmpty else {
                appAlert = .info(title: "No new plays on \(device.name)",
                                 message: (["Every play and skip in its log is already in CrateDigger."]
                                     + DevicePlayText.notes(plan)).joined(separator: " "))
                return
            }
            devicePlayImportRequest = DevicePlayImportRequest(deviceName: device.name, plan: plan, indexFolder: folder)
        }
    }

    /// The preview's Import.
    func applyDevicePlayImport(_ request: DevicePlayImportRequest) {
        guard !refuseWhileLibraryDisconnected(), !refuseBlockedPlayImports() else { return }
        guard request.indexFolder.path == cratesDirectoryURL.path else {
            appAlert = .error(title: "No plays were imported",
                              message: "The crates folder changed while the preview was open. Choose Import Plays… again.")
            return
        }
        let plan = withoutMovedTracks(request.plan)
        do {
            let batch = try countDevicePlays(plan)
            let text = DevicePlayText.imported(batch, from: request.deviceName,
                                               moved: request.plan.items.count - plan.items.count)
            appAlert = .info(title: text.title, message: text.message)
        } catch {
            reportPlayImportFailure(error, title: "The plays were not imported")
        }
    }

    /// The plays a SYNC brings back when the owner has turned that on, before
    /// it writes anything. The line for its summary, or nil when there is
    /// nothing to say. Never fails the sync.
    func bringPlaysBackOnSync(device: MountedDevice, profile: ExternalDeviceProfile,
                              catalog: [LoadedTrack]) async -> String? {
        guard profile.podBoxPreferences.importsPlaysOnSync, !isReadingDevice else { return nil }
        guard !isLibraryDisconnected else {
            return "Plays were not brought back: your library is disconnected."
        }
        guard !devicePlayImportsBlocked else { return "Plays were not brought back: restart CrateDigger first." }
        if let refusal = DevicePlayImporter.refusal(capabilities: capabilities(for: device), trigger: .userAction,
                                                    matchedByUUID: isMatchedByUUID(device, profile)) {
            return refusal
        }
        isReadingDevice = true
        defer { isReadingDevice = false }
        let folder = cratesDirectoryURL
        let read = await readDevicePlays(device: device, profileID: profile.id, catalog: catalog)
        guard let plan = read.plan.map(withoutMovedTracks) else {
            return "Plays were not brought back. \(read.problem ?? "")"
        }
        guard folder.path == cratesDirectoryURL.path, !isLibraryDisconnected else {
            return "Plays were not brought back: the crates folder changed during the sync."
        }
        // The history of a crates folder that has seen no import by hand yet.
        guard DevicePlayLedger(indexDirectory: folder).lastBatch(volumeUUID: plan.volumeUUID) != nil else {
            return DevicePlayImporter.waitsForFirstImport
        }
        do {
            return DevicePlayText.synced(try countDevicePlays(plan), plan: plan)
        } catch {
            noteBlockedPlayImports(error)
            AppLog.library.error("Plays were not brought back on a sync: \(error.localizedDescription, privacy: .private)")
            return "Plays were not brought back. \(error.localizedDescription)"
        }
    }

    /// Reads the log and matches it, off the main actor. No plan comes with
    /// the reason and what to do about it.
    private func readDevicePlays(device: MountedDevice, profileID: UUID,
                                 catalog: [LoadedTrack]) async -> (plan: DevicePlayImportPlan?, problem: String?) {
        // So the library below is the one on disk now, not the last one counted.
        refreshCrateCounts()
        let library = smartCratesModel.library
        let folder = cratesDirectoryURL
        let volume = device.volumeURL
        let firmware = firmware(for: device)
        guard let uuid = device.volumeUUID else { return (nil, DevicePlayImporter.needsVolumeID) }
        let journal = await Self.sharedJournal(for: profileID)
        return await Task.detached(priority: .userInitiated) { () -> (DevicePlayImportPlan?, String?) in
            let ledger = DevicePlayLedger(indexDirectory: folder)
            guard !ledger.isUnreadable else {
                return (nil, DevicePlayLedgerError.unreadable(path: ledger.fileURL.path).localizedDescription)
            }
            guard let log = PlaybackLogReader.read(volumeRoot: volume) else {
                return (nil, "The iPod has no play log. "
                    + (firmware?.config.playLogMode == .off
                        ? "Turn on Settings ▸ Playback Settings ▸ Logging on it, play something, and try again."
                        : "It keeps one when music is played with Settings ▸ Playback Settings ▸ Logging on."))
            }
            let resolver = DevicePlayResolver(catalog: catalog, library: library, mountRoot: volume,
                                              pathPrefix: firmware?.playerPathPrefix,
                                              hints: journal.libraryPathHints(volumeUUID: uuid))
            return (DevicePlayImporter.plan(log: log, resolver: resolver, ledger: ledger, volumeUUID: uuid), nil)
        }.value
    }

    /// Files may have moved since the plan was made (Move Music Files, tags
    /// saved with auto-organise on), and the history moved with them.
    private func withoutMovedTracks(_ plan: DevicePlayImportPlan) -> DevicePlayImportPlan {
        let store = currentTrackStore()
        return plan.leavingOutMovedTracks { store.track(path: $0) != nil }
    }

    /// Writes the listening history. The caller has checked that the library
    /// is connected.
    private func countDevicePlays(_ plan: DevicePlayImportPlan) throws -> DevicePlayBatch? {
        var ledger = DevicePlayLedger(indexDirectory: cratesDirectoryURL)
        defer { importedPlaysChanged() }
        let batch = try DevicePlayImporter.apply(plan, to: currentListeningStore(), ledger: &ledger)
        if let batch {
            AppLog.library.notice("Imported \(batch.playCount, privacy: .public) play(s) and \(batch.skipCount, privacy: .public) skip(s) from a device")
        }
        return batch
    }

    // MARK: - Undo

    /// Undo Last Import…: asks with the counts. The device need not be connected.
    func undoLastPlayImport(profileID: UUID) {
        guard !refuseWhileLibraryDisconnected(), !refuseBlockedPlayImports() else { return }
        guard let profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }),
              let uuid = profile.volumeUUID,
              let batch = DevicePlayLedger(indexDirectory: cratesDirectoryURL).lastBatch(volumeUUID: uuid) else {
            appAlert = .info(title: "Nothing to undo", message: "No plays have been imported from this device.")
            return
        }
        let counts = DevicePlayText.counts(plays: batch.playCount, skips: batch.skipCount)
        let date = batch.importedAt.formatted(date: .abbreviated, time: .shortened)
        appAlert = .actionable(
            title: "Undo the last import from \(profile.name)?",
            message: "The \(counts) imported on \(date) come out of your listening history. Nothing on the iPod "
                + "changes, so they will read as new there."
                + (profile.podBoxPreferences.importsPlaysOnSync
                    ? " “Bring plays back when I sync” is turned off too, or the next SYNC would import them again." : ""),
            actionTitle: "Undo Import"
        ) { [weak self] in
            self?.takeBackLastPlayImport(profileID: profileID, volumeUUID: uuid)
        }
    }

    private func takeBackLastPlayImport(profileID: UUID, volumeUUID: String) {
        guard !refuseWhileLibraryDisconnected(), !refuseBlockedPlayImports() else { return }
        var ledger = DevicePlayLedger(indexDirectory: cratesDirectoryURL)
        defer { importedPlaysChanged() }
        do {
            let batch = try DevicePlayImporter.undoLastImport(volumeUUID: volumeUUID, from: currentListeningStore(),
                                                             ledger: &ledger)
            if var profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }),
               profile.podBoxPreferences.importsPlaysOnSync {
                var preferences = profile.podBoxPreferences
                preferences.importsPlaysOnSync = false
                profile.podBox = preferences
                prefs.upsertExternalDeviceProfile(profile)
            }
            if batch != nil { showOLEDNotice("IMPORT UNDONE") }
        } catch {
            reportPlayImportFailure(error, title: "The import was not undone")
        }
    }

    // MARK: - After either

    /// Everything that shows listening figures reads them again.
    private func importedPlaysChanged() {
        smartCrateListeningChanged()
        markListeningSummaryStale()
        objectWillChange.send()   // the inspector and the track list read the store directly
        refreshDevicePlays()
    }

    private func reportPlayImportFailure(_ error: Error, title: String) {
        noteBlockedPlayImports(error)
        AppLog.library.error("\(title, privacy: .public): \(error.localizedDescription, privacy: .private)")
        appAlert = .error(title: title, message: error.localizedDescription)
    }

    private func noteBlockedPlayImports(_ error: Error) {
        if case DevicePlayImportError.countedButNotRecorded = error { devicePlayImportsBlocked = true }
    }

    private func refuseBlockedPlayImports() -> Bool {
        guard devicePlayImportsBlocked else { return false }
        appAlert = .error(title: "Restart CrateDigger first",
                          message: "The last import could not be recorded properly, so importing or undoing now could "
                              + "count plays twice. Check that the disk with your crates folder is connected and has room, "
                              + "then quit and reopen CrateDigger.")
        return true
    }
}
