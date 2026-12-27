import CrateDiggerCore
import Foundation

/// The kept playlists on a PodBox iPod, and the ones made on it, wired. What
/// is written and removed is Core's (`DevicePlaylistPlanner`), and every byte
/// goes through the device write door. Written only inside a session the owner
/// started: the end of a transfer, or Write Playlists Now.
@MainActor
extension LibraryViewModel {
    struct PlaylistWriteResult {
        var lines: [String] = []
        var changed = false
        var failed = false
        /// `DevicePlaylistPlan.isOwnersOnly`.
        var isOwnersOnly = false
        /// The session's ID, to find the copies it kept.
        var session = UUID()
    }

    // MARK: - Writing

    /// Whether a session has anything to do for playlists: some are kept, or
    /// some CrateDigger wrote may have to go.
    func hasPlaylistWork(device: MountedDevice, profile: ExternalDeviceProfile) async -> Bool {
        guard profile.podBoxPreferences.keptPlaylists.isEmpty else { return true }
        return !(await Self.sharedJournal(for: profile.id))
            .ownedRecords(role: .playlist, volumeUUID: device.volumeUUID).isEmpty
    }

    /// Brings the device's playlists in line with the kept ones. `pressed`:
    /// Write Playlists Now, which explains everything it leaves out and does
    /// not wait for check M7; a transfer's end says only what it did. The
    /// caller holds the device busy. A problem is a line, never a failure.
    func writeKeptPlaylists(device: MountedDevice, profile: ExternalDeviceProfile,
                            pressed: Bool) async -> PlaylistWriteResult {
        var result = PlaylistWriteResult()
        let kept = profile.podBoxPreferences.keptPlaylists
        let keptIsIncomplete = profile.podBoxPreferences.keptListsAreIncomplete
        let passedM7 = profile.podBoxPreferences.passedChecks.contains(DevicePlaylistPlanner.m7Check)
        if let refusal = DevicePlaylistPlanner.refusal(
            capabilities: capabilities(for: device), trigger: .userAction,
            matchedByUUID: isMatchedByUUID(device, profile), passedM7: passedM7, pressed: pressed) {
            if pressed || !kept.isEmpty { result.lines = [refusal] }
            result.failed = pressed
            return result
        }
        guard let firmware = firmware(for: device), let catalog = await currentDeviceCatalog(for: device) else {
            result.lines = ["Playlists were not written: \(name(of: device)) could not be read. Check that it is still connected."]
            result.failed = true
            return result
        }

        refreshCrateCounts()   // so `library` is today's
        let tracks = await tracks(of: kept)
        let library = smartCratesModel.library
        let journal = await Self.sharedJournal(for: profile.id)
        let policy = DevicePlaylistPlanner.policy(from: devicePolicy(for: profile, firmware: firmware), firmware: firmware)
        let volume = device.volumeURL
        let uuid = device.volumeUUID
        let session = result.session
        let (plan, operations, heldBack, outcomes) = await Task.detached(priority: .userInitiated) {
            let plan = DevicePlaylistPlanner.plan(kept: kept, keptIsIncomplete: keptIsIncomplete, tracks: tracks,
                                                  catalog: catalog, library: library,
                                                  volumeRoot: volume, firmware: firmware, journal: journal,
                                                  volumeUUID: uuid)
            let now = DevicePlaylistPlanner.operations(of: plan, passedM7: passedM7)
            let outcomes = now.operations.isEmpty ? [] : DevicePlaylistPlanner.apply(
                now.operations, of: plan,
                through: DeviceFileExecutor(volumeRoot: volume, expectedVolumeUUID: uuid, policy: policy, journal: journal),
                sessionID: session)
            return (plan, now.operations, now.heldBack, outcomes)
        }.value
        if let refusal = plan.refusal {
            result.lines = [refusal]
            result.failed = pressed
            return result
        }

        let written = outcomes.filter { $0 == .written }.count
        let removed = outcomes.filter { $0 == .deleted }.count
        let failed = outcomes.count - written - removed
            - outcomes.filter { $0 == .unchanged || $0 == .alreadyGone }.count
        AppLog.conversion.notice("Playlists for \(profile.name, privacy: .private): \(operations.count) change(s), wrote \(written), removed \(removed), failed \(failed)")
        for outcome in outcomes where ![.written, .deleted, .unchanged, .alreadyGone].contains(outcome) {
            AppLog.conversion.error("A playlist was not written: \(String(describing: outcome), privacy: .private)")
        }
        logSessionBackups(journal: journal, sessionID: session, what: "Playlists")

        result.isOwnersOnly = plan.isOwnersOnly
        result.changed = written + removed > 0
        result.failed = failed > 0
        result.lines = [DevicePlaylistText.summary(plan: plan, written: written, removed: removed, failed: failed)]
            .compactMap { $0 }
        if pressed {
            result.lines += DevicePlaylistText.notes(plan)
            if !passedM7, plan.isOwnersOnly {
                result.lines.append(DevicePlaylistPlanner.ownersOnlyFooter)
            } else if heldBack > 0 {
                result.lines.append(DevicePlaylistPlanner.oneFirstFooter)
            } else if !passedM7, written > 0 {
                result.lines.append(DevicePlaylistPlanner.checkItFooter)
            }
        }
        return result
    }

    /// Write Playlists Now, in Preferences ▸ Devices.
    func writePlaylistsNow(profileID: UUID) {
        guard let profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }),
              let device = mountedDevice(forProfileID: profileID) else {
            appAlert = .error(title: "No playlists were written", message: "Connect the iPod first.")
            return
        }
        guard !isDeviceBusy, syncingQueueProfileID == nil else { return showDeviceBusyAlert("Write playlists") }
        isWritingDeviceExtras = true
        Task { @MainActor in
            // Scanned first when it never was; a scan has a busy job of its own.
            let isReadable = await currentDeviceCatalog(for: device) != nil
            oledView = .devices
            let job = beginBusyJob(.transfer, on: .devices, labels: BusyLabels(source: "PLAYLISTS", target: "IPOD"))
            let result = isReadable
                ? await writeKeptPlaylists(device: device, profile: profile, pressed: true)
                : PlaylistWriteResult(lines: ["\(name(of: device)) could not be read. Check that it is still connected and try again."],
                                      failed: true)
            endBusyJob(job, result.failed && !result.changed ? .failed : .completed)
            devicePages.unproven.note(.playlists, result.isOwnersOnly, profileID: profileID, volumeUUID: device.volumeUUID)
            isWritingDeviceExtras = false
            // Shorter than what the pages notice of a job.
            lookAtWhatWasDone()
            NotificationCenter.default.post(name: Self.deviceFirmwareChangedNotification, object: nil)

            guard result.changed else {
                appAlert = result.failed
                    ? .error(title: "No playlists were written", message: result.lines.joined(separator: " "))
                    : .info(title: "Nothing to write",
                            message: (["The playlists on \(name(of: device)) need no change."] + result.lines).joined(separator: " "))
                return
            }
            let journal = await Self.sharedJournal(for: profileID)
            let lines = result.lines + PodBoxNextSteps.after(.playlists, firmware: firmware(for: device))
            appAlert = AppAlert.actionable(title: "Playlists on \(name(of: device))", message: lines.joined(separator: " "),
                                           actionTitle: "Eject", cancelTitle: "OK") { [weak self] in
                self?.ejectDevice(device)
            }
            .withSecondary(Self.showCopiesTitle, action: showCopiesAction(journal: journal, sessionID: result.session))
        }
    }

    /// Each kept list's tracks, in its order. A list that is gone, or whose
    /// file does not read, has no entry, which leaves its file on the device
    /// as it is; it must never read as an empty list. The entries are named as
    /// ticked, which may differ from the list in letter case.
    func tracks(of kept: [KeptPlaylist]) async -> [KeptPlaylist: [LoadedTrack]] {
        var tracks: [KeptPlaylist: [LoadedTrack]] = [:]
        for list in kept {
            switch list.kind {
            case .playlist:
                let name = list.match(among: playlists.map(\.name))
                tracks[list] = playlists.first { $0.name == name }.map(resolvedTracks)
            case .crate:
                let name = list.match(among: availableCrates) ?? list.name
                guard let paths = readableCrateMembership(name: name) else { continue }
                let found = loadCrateTracks(name: name)
                if !found.isEmpty || paths.isEmpty { tracks[list] = found }
            case .smartCrate:
                break
            }
        }
        // Asked again now: a play or an edit may have moved tracks since the
        // sidebar last counted them.
        let allNames = smartCrates.map(\.name)
        let ticked = kept.filter { $0.kind == .smartCrate }
            .compactMap { tick in tick.match(among: allNames).map { (tick: tick, name: $0) } }
        let names = Set(ticked.map(\.name))
        let crates = smartCrates.filter { names.contains($0.name) }
        guard !crates.isEmpty else { return tracks }
        let library = smartCratesModel.library
        let listening = currentListeningStore()
        // Rules on plays and ratings would pick the wrong tracks.
        guard !listening.isUnreadable else { return tracks }
        let stats = listening.allStats
        return await Task.detached(priority: .userInitiated) { [tracks] in
            var tracks = tracks
            let members = SmartCrateBatch.evaluate(crates, in: library, statsByPath: stats).memberships
            let byID = Dictionary(library.map { ($0.track.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (tick, name) in ticked {
                tracks[tick] = members[name]?.trackIDs.compactMap { byID[$0] }
            }
            return tracks
        }.value
    }

    /// Called by every rename of a playlist or crate: the lists kept on each
    /// device follow it, so the next session moves the file.
    func keptPlaylistRenamed(_ kind: KeptPlaylist.Kind, from: String, to: String) {
        let names = switch kind {
        case .playlist: playlists.map(\.name)
        case .crate: availableCrates
        case .smartCrate: smartCrates.map(\.name)
        }
        for profile in prefs.savedExternalDeviceProfiles {
            let kept = profile.podBoxPreferences.keptPlaylists
            guard KeptPlaylist.renaming(kept, kind, from: from, to: to, among: names) != kept else { continue }
            prefs.changeExternalDeviceProfile(profile.id) {
                $0.changePodBox { $0.keptPlaylists = KeptPlaylist.renaming($0.keptPlaylists, kind, from: from, to: to, among: names) }
            }
            DeviceKeepMemoryStore().follow(.list(KeptPlaylist(kind: kind, name: from)),
                                           renamedTo: .list(KeptPlaylist(kind: kind, name: to)), profileID: profile.id)
        }
    }

    // MARK: - The player's own

    /// The playlists on the mounted device that CrateDigger did not write.
    func playersOwnPlaylists(profileID: UUID) async -> [DevicePlaylistFile] {
        guard let device = mountedDevice(forProfileID: profileID), let firmware = firmware(for: device),
              capabilities(for: device).contains(.playlistCatalog) else { return [] }
        let journal = await Self.sharedJournal(for: profileID)
        let volume = device.volumeURL
        let uuid = device.volumeUUID
        return await quietDeviceRead {
            DevicePlaylistPlanner.playersOwn(volumeRoot: volume, firmware: firmware, journal: journal, volumeUUID: uuid)
        }
    }

    /// Import to Library: a new playlist of the library tracks behind the
    /// file's entries. Nothing on the device changes.
    func importPlayersPlaylist(_ file: DevicePlaylistFile, profileID: UUID) {
        guard let device = mountedDevice(forProfileID: profileID), let firmware = firmware(for: device) else {
            appAlert = .error(title: "Nothing imported", message: "Connect the iPod first.")
            return
        }
        guard !isDeviceBusy, syncingQueueProfileID == nil else { return showDeviceBusyAlert("Import the playlist") }
        isReadingDevice = true
        Task { @MainActor in
            defer { isReadingDevice = false }
            guard let catalog = await currentDeviceCatalog(for: device) else {
                appAlert = .error(title: "Nothing imported",
                                  message: "\(name(of: device)) could not be read. Check that it is still connected and try again.")
                return
            }
            oledView = .devices
            let job = beginBusyJob(.scan, on: .devices, labels: BusyLabels(source: "IPOD", target: "PLAYLIST"))
            refreshCrateCounts()
            let library = smartCratesModel.library
            let volume = device.volumeURL
            let uuid = device.volumeUUID
            let journal = await Self.sharedJournal(for: profileID)
            let found = await Task.detached(priority: .userInitiated) { () -> (tracks: [LoadedTrack], unmatched: [String])? in
                guard let lines = PodBoxPlaylistReader.read(file, volumeRoot: volume) else { return nil }
                let resolver = DevicePlayResolver(catalog: catalog, library: library, mountRoot: volume,
                                                  pathPrefix: firmware.playerPathPrefix,
                                                  hints: journal.libraryPathHints(volumeUUID: uuid))
                return PodBoxPlaylistReader.tracks(lines: lines, playlistDirectory: firmware.config.playlistDirectory ?? "",
                                                   resolver: resolver)
            }.value
            endBusyJob(job, found == nil ? .failed : .completed)
            guard let found else {
                appAlert = .error(title: "Nothing imported",
                                  message: "“\(file.name)” could not be read. Check that the iPod is still connected and try again.")
                return
            }
            let name = Playlist.newName(file.name, existing: playlistService.listPlaylists().map(\.name))
            if !found.tracks.isEmpty {
                do {
                    try playlistService.savePlaylist(Playlist(name: name, trackURLs: found.tracks.map(\.track.fileURL)))
                } catch {
                    appAlert = .error(title: "Couldn’t save the playlist", message: error.localizedDescription)
                    return
                }
                playlists = playlistService.listPlaylists()
            }
            let text = DevicePlaylistText.imported(name: found.tracks.isEmpty ? file.name : name,
                                                   found: found.tracks.count, unmatched: found.unmatched)
            appAlert = .info(title: text.title, message: text.message)
        }
    }
}
