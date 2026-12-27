import Combine
import CrateDiggerCore
import Foundation

/// Keeping a device in step with what is ticked for it, wired. What to add,
/// what may go and what to remember are Core's (`DeviceKeepPlanner`), every
/// deletion goes through the write door (`DeviceKeepRemover`), and SYNC
/// (`+DeviceSync`) runs it all. A mount only reads: it works out DEVICES' line.
@MainActor
extension LibraryViewModel {
    /// One look at a device against its ticks.
    struct DeviceKeepLook {
        let plan: DeviceKeepPlan
        let summary: DeviceKeepSummary
        /// nil when the device's files could not be listed.
        fileprivate let listing: DeviceMusicListing?

        /// The catalog is not what is on the device, which could be listed.
        var canBeReadAgain: Bool { listing != nil && plan.stops.contains(.catalogOutOfDate) }
    }

    // MARK: - What SYNC would do

    /// Everything SYNC would do for `profile`'s device, for the line on
    /// DEVICES and the SYNC keys.
    func syncWork(for profile: ExternalDeviceProfile) -> DeviceSyncWork {
        var work = deviceKeepWork[profile.id] ?? DeviceSyncWork()
        work.queued = syncQueueCounts[profile.id] ?? 0
        let plays = devicePlays[profile.id]
        work.newPlays = plays?.newPlays ?? 0
        work.bringsPlaysBack = profile.podBoxPreferences.importsPlaysOnSync && plays?.lastImport != nil
        return work
    }

    /// Called once from `init`: the line follows the ticks, the library, the
    /// playlists and the queue. A second's wait takes a burst of edits as one.
    func wireDeviceKeep() {
        let library = [
            $crateTrackCounts.map { _ in }.eraseToAnyPublisher(),
            $playlists.map { _ in }.eraseToAnyPublisher(),
            $syncQueueCounts.map { _ in }.eraseToAnyPublisher(),
            $libraryLocation.map { _ in }.eraseToAnyPublisher(),
            smartCratesModel.$crates.map { _ in }.eraseToAnyPublisher(),
            smartCratesModel.$summaries.map { _ in }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: PreferencesStore.deviceProfilesDidChange)
                .map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(library)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refreshDeviceKeep() } }
            .store(in: &deviceKeepCancellables)
        // A transfer has ended: what is on the device has changed too.
        $isDeviceTransferRunning.removeDuplicates().dropFirst().filter { !$0 }
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refreshDeviceKeep(readingDevices: true) } }
            .store(in: &deviceKeepCancellables)
    }

    /// Compares each mounted device that has something ticked with the
    /// library, off the main actor. Reads the device's file list, once until
    /// something is written to it, and never walks it for tags: a device
    /// CrateDigger does not know yet waits for SYNC. Writes nothing.
    func refreshDeviceKeep(readingDevices: Bool = false) {
        deviceKeepGeneration += 1
        let generation = deviceKeepGeneration
        if readingDevices { deviceKeepListings = [:] }
        let ticked = mountedDevices.compactMap { device -> (device: MountedDevice, profile: ExternalDeviceProfile)? in
            guard let profile = deviceProfile(for: device), !profile.podBoxPreferences.keepRules.isEmpty,
                  !isLeftAloneForDiskMode(device) else { return nil }
            return (device, profile)
        }
        guard !ticked.isEmpty else {
            if !deviceKeepWork.isEmpty { deviceKeepWork = [:] }
            return
        }
        Task { @MainActor in
            // The device is changing under whoever is writing to it.
            while isDeviceBusy || syncingQueueProfileID != nil {
                try? await Task.sleep(for: .seconds(2))
                guard generation == deviceKeepGeneration else { return }
            }
            var next: [UUID: DeviceSyncWork] = [:]
            for (device, profile) in ticked {
                var work = DeviceSyncWork()
                if let catalog = await knownDeviceCatalog(for: device) {
                    let look = await lookAtDevice(device, profile: profile, catalog: catalog,
                                                  listing: deviceKeepListings[device.id], quietIn: generation)
                    guard generation == deviceKeepGeneration else { return }
                    deviceKeepListings[device.id] = look.listing
                    work = DeviceSyncWork(look.plan, look.summary, rules: profile.podBoxPreferences.keepRules)
                } else {
                    work.isUnread = true
                    work.comparedRules = profile.podBoxPreferences.keepRules
                }
                next[profile.id] = work
            }
            guard generation == deviceKeepGeneration, next != deviceKeepWork else { return }
            deviceKeepWork = next
        }
    }

    /// Reads a device for the app's own sake, off the main actor, so nobody
    /// is told to wait for it: `ejectDevice` stops it and goes on. `read` asks
    /// `Task.isCancelled`.
    func quietDeviceRead<Result: Sendable>(_ read: @escaping @Sendable () -> Result) async -> Result {
        let id = UUID()
        let task = Task.detached(priority: .utility) { read() }
        quietDeviceReads[id] = {
            task.cancel()
            _ = await task.value
        }
        defer { quietDeviceReads[id] = nil }
        return await task.value
    }

    /// Lets go of every device being read quietly. An open folder keeps a
    /// volume from unmounting.
    func stopQuietDeviceReads() async {
        deviceKeepGeneration += 1   // the comparison under way starts no other read
        quietDeviceReadStops += 1   // nor does a firmware check
        for stop in Array(quietDeviceReads.values) { await stop() }
    }

    /// Gathers what the planner needs and asks it. `listing` nil reads the
    /// device's file list now. `copied`: device keys of what the sync that is
    /// ending copied for a tick, nil when none is ending. `quietIn`: the round of comparisons this look
    /// belongs to when it is the app's own and yields to Eject. Writes nothing.
    func lookAtDevice(_ device: MountedDevice, profile: ExternalDeviceProfile, catalog: [LoadedTrack],
                      listing known: DeviceMusicListing? = nil, copied: Set<String>? = nil,
                      quietIn generation: Int? = nil) async -> DeviceKeepLook {
        let preferences = profile.podBoxPreferences
        let rules = preferences.keepRules
        let subpath = musicSubpath(for: profile)
        let music = subpath.isEmpty ? device.volumeURL
            : device.volumeURL.appendingPathComponent(subpath, isDirectory: true)
        var input = DeviceKeepPlanner.Input(volumeRoot: device.volumeURL, musicFolder: music)
        guard !rules.isEmpty else {
            // Off: nothing on the device or in the library matters to it.
            let plan = DeviceKeepPlanner.plan(input)
            return DeviceKeepLook(plan: plan, summary: DeviceKeepSummary(plan: plan, catalog: [], library: [],
                                                                         settings: input.settings), listing: nil)
        }
        input.rules = rules
        input.copiedForTicks = copied ?? []
        input.endsSync = copied != nil
        input.settings = profile.transferSettings
        input.passedM15 = preferences.passedChecks.contains(DeviceKeepPlanner.m15Check)
        input.volumeUUID = isMatchedByUUID(device, profile) ? device.volumeUUID : nil
        input.catalog = catalog
        input.queued = syncQueueStore.load(profileID: profile.id).map(\.track)
        input.leftAlone = DeviceLeftAloneStore().load(profileID: profile.id)
        for (list, tracks) in await tracks(of: rules.lists) { input.tracks[.list(list)] = tracks }
        // After the wait above, so it is the library those lists were read from or a newer one.
        input.library = smartCratesModel.library
        input.isLibraryConnected = !isLibraryDisconnected
        let journal = await Self.sharedJournal(for: profile.id)

        let gathered = input
        let profileID = profile.id
        // Eject may have been pressed during the waits above.
        let isStale = generation.map { $0 != deviceKeepGeneration } ?? false
        let look = { @Sendable () -> DeviceKeepLook in
            var input = gathered
            input.tracks.merge(rules.artistTracks(in: input.library)) { list, _ in list }
            input.listing = isStale ? nil : known ?? DeviceMusicListing.read(
                musicFolder: input.musicFolder, volumeRoot: input.volumeRoot,
                isVolumeThere: { DeviceFileExecutor.isVolume(device.volumeUUID, mountedAt: device.volumeURL) },
                isCancelled: { Task.isCancelled })
            if let uuid = input.volumeUUID {
                input.sent = journal.ownedAudioRecords(volumeUUID: uuid)
                input.memory = DeviceKeepMemoryStore().read(profileID: profileID, volumeUUID: uuid)
            }
            var plan = DeviceKeepPlanner.plan(input)
            // These go with the queue.
            let queued = Set(input.queued.map { ListeningStore.key(for: $0.track.fileURL) })
            plan.toAdd.removeAll { queued.contains(ListeningStore.key(for: $0.track.fileURL)) }
            plan.toCompare.removeAll { queued.contains(ListeningStore.key(for: $0.track.fileURL)) }
            let summary = DeviceKeepSummary(plan: plan, catalog: input.catalog, library: input.library, settings: input.settings)
            return DeviceKeepLook(plan: plan, summary: summary, listing: input.listing)
        }
        return generation != nil ? await quietDeviceRead(look) : await Task.detached(priority: .userInitiated) { look() }.value
    }

    /// How the device's space is used, by kind. nil while it is not mounted,
    /// before CrateDigger has read what is on it, or while it may be in disk
    /// mode. A device is measured once at a time, whoever asks.
    func deviceSpaceUse(profileID: UUID) async -> DeviceSpaceUse? {
        if let measuring = deviceSpaceMeasures[profileID] { return await measuring.value }
        let measuring = Task { await measureDeviceSpace(profileID: profileID) }
        deviceSpaceMeasures[profileID] = measuring
        defer { deviceSpaceMeasures[profileID] = nil }
        return await measuring.value
    }

    private func measureDeviceSpace(profileID: UUID) async -> DeviceSpaceUse? {
        guard let device = mountedDevice(forProfileID: profileID), !isDeviceBusy, !isLeftAloneForDiskMode(device),
              let catalog = await knownDeviceCatalog(for: device) else { return nil }
        let space = await quietDeviceRead {
            DeviceSpaceUse.measure(volumeRoot: device.volumeURL, catalog: catalog,
                                   isVolumeThere: { DeviceFileExecutor.isVolume(device.volumeUUID, mountedAt: device.volumeURL) },
                                   isCancelled: { Task.isCancelled })
        }
        // Another iPod may have come to its place meanwhile.
        if let space, mountedDevice(forProfileID: profileID) == device { noteSpace(space, profileID: profileID) }
        return space
    }

    /// Every artist in the library as the browser names them, for the ticks.
    func libraryArtists() async -> [MusicLists.Artist] {
        let library = smartCratesModel.library
        return await Task.detached(priority: .userInitiated) {
            LibraryIndex.build(from: library).artists
                .map { .init(name: $0.name, songs: $0.albums.reduce(0) { $0 + $1.tracks.count }) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }.value
    }

    func libraryArtistNames() async -> [String] { await libraryArtists().map(\.name) }

    // MARK: - SYNC's part

    struct DeviceRemovalResult {
        var outcome = DeviceKeepRemover.Outcome()
        var notes: [String] = []
    }

    /// Removes what the owner confirmed, as far as a fresh look at the device
    /// and the library still asks for it, and corrects the catalog. The
    /// caller holds the device busy.
    func removeUnticked(_ confirmed: [DeviceKeepRemoval], device: MountedDevice, profileID: UUID,
                        door: DeviceTransferDoor, cancellation: DeviceSyncCancellation,
                        onProgress: @escaping @MainActor (Int) -> Void) async -> DeviceRemovalResult {
        var result = DeviceRemovalResult()
        guard !confirmed.isEmpty else { return result }
        guard !cancellation.isCancelled else {
            result.outcome.wasCancelled = true
            return result
        }
        // The ticks as they are now, not as they were when SYNC was pressed.
        guard let profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }) else {
            result.notes = ["Nothing was removed: \(name(of: device)) has no device profile any more."]
            return result
        }
        refreshCrateCounts()   // so the library is today's
        guard let catalog = await currentDeviceCatalog(for: device) else {
            result.notes = ["Nothing was removed: \(name(of: device)) could not be read. Check that it is still connected and sync again."]
            return result
        }
        let look = await lookAtDevice(device, profile: profile, catalog: catalog)
        let agreed = look.plan.removals(confirmed: confirmed)
        let outcome = await Task.detached(priority: .userInitiated) {
            DeviceKeepRemover(door: door).run(
                agreed, isCancelled: { cancellation.isCancelled },
                onProgress: Self.throttledProgress { done, _ in onProgress(done) })
        }.value
        result.outcome = outcome
        AppLog.conversion.notice("Keeping \(profile.name, privacy: .private) in step: removed \(outcome.removed.count) of \(confirmed.count) confirmed, \(outcome.failed.count) failed")
        if !outcome.removedPaths.isEmpty {
            await patchDeviceCatalog(for: device, adding: [], removingPaths: outcome.removedPaths)
        }
        result.notes = look.plan.stops.map { DeviceKeepText.message($0, deviceName: profile.name) }
        if look.plan.stops.isEmpty, agreed.count < confirmed.count {
            result.notes.append(DeviceKeepText.keptAfterAll(confirmed.count - agreed.count, deviceName: profile.name))
        }
        return result
    }

    /// Before a SYNC's first copy: notes what it is about to copy for the
    /// ticks, so that music it copied is still known to be CrateDigger's
    /// should the device or the app go before the last step. `copies`: device
    /// key to library path. `arrived`: what the look found of an earlier SYNC
    /// that was cut off. When it cannot be noted the SYNC goes on, and the
    /// last step says so if that fails too.
    func noteWhatSyncCopies(_ copies: [String: String], arrived: [String: DeviceKeepMemory.Covered], sentIn session: UUID,
                            device: MountedDevice, profile: ExternalDeviceProfile) async {
        guard !copies.isEmpty || !arrived.isEmpty, isMatchedByUUID(device, profile), let uuid = device.volumeUUID else { return }
        let profileID = profile.id
        await Task.detached(priority: .userInitiated) {
            guard DeviceFileExecutor.isVolume(uuid, mountedAt: device.volumeURL) else { return }
            do {
                try DeviceKeepMemoryStore().expect(copies, sentIn: session, arrived: arrived,
                                                   profileID: profileID, volumeUUID: uuid)
            } catch {
                AppLog.library.error("What a sync is about to copy was not noted: \(error.localizedDescription, privacy: .public)")
            }
        }.value
    }

    /// The last step of a SYNC: notes which files the ticks cover now, those
    /// it `copied` for them (device keys) included, from a new look at the
    /// device. Returns what went wrong, if anything did.
    func noteWhatTicksCover(device: MountedDevice, profile started: ExternalDeviceProfile,
                            copied: Set<String> = []) async -> String? {
        // The ticks as they are now, not as they were when SYNC was pressed.
        guard let profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == started.id }),
              !profile.podBoxPreferences.keepRules.isEmpty, isMatchedByUUID(device, profile), let uuid = device.volumeUUID,
              let catalog = await knownDeviceCatalog(for: device) else { return nil }
        let look = await lookAtDevice(device, profile: profile, catalog: catalog, copied: copied)
        let plan = look.plan
        let gone = "\(profile.name) could not be read once more at the end. The next Sync notes what this one copied for your ticks."
        guard look.listing != nil else { return copied.isEmpty ? nil : gone }
        guard plan.changesMemory else { return nil }
        let profileID = profile.id
        return await Task.detached(priority: .userInitiated) { () -> String? in
            guard DeviceFileExecutor.isVolume(uuid, mountedAt: device.volumeURL) else { return copied.isEmpty ? nil : gone }
            do {
                try DeviceKeepMemoryStore().save(plan.memory, profileID: profileID, volumeUUID: uuid)
                return nil
            } catch {
                AppLog.library.error("What a device keeps was not noted: \(error.localizedDescription, privacy: .public)")
                return "What this sync covered could not be noted, so nothing it copied is removed later. \(error.localizedDescription)"
            }
        }.value
    }

    /// Shows the removal window and waits for its answer. A window that
    /// cannot be shown, or goes away unanswered, is a Cancel.
    func confirmRemovals(_ summary: DeviceKeepSummary, heldBack: Int,
                         profile: ExternalDeviceProfile) async -> DeviceRemovalRequest.Choice {
        await withCheckedContinuation { continuation in
            let request = DeviceRemovalRequest(deviceName: profile.name, isIPod: profile.kind == .rockboxIPod,
                                               summary: summary, heldBack: heldBack) {
                continuation.resume(returning: $0)
            }
            deviceRemovalRequest = request
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !request.wasShown, let self else { return }
                deviceRemovalRequest = nil
                request.cancelUnshown(in: self)
            }
        }
    }
}

/// Set by Cancel while a SYNC runs, and read between its files.
final class DeviceSyncCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}
