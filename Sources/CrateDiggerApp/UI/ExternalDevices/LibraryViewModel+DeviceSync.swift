import AppKit
import CrateDiggerCore
import Foundation

/// Pre-Transfer to Device: queue tracks for a device that isn't plugged in,
/// then SYNC writes them at mount time. Both go through the device review
/// (`LibraryViewModel+DeviceReview`): queuing against the device's last-known
/// catalog, SYNC against the device itself. Queuing never converts; that is a
/// separate, explicit step (CONVERT NOW), which bakes into a local staging tree
/// laid out like the device, so SYNC can copy the bake. Anything left unbaked
/// is converted on the way over instead. Every staged byte dies the moment it
/// has served its purpose, and SYNC is restartable: failures stay queued.
extension LibraryViewModel {

    /// nonisolated: the sync loop calls this from a detached task — without it,
    /// the @MainActor class would pin this static to the main actor.
    nonisolated static func modificationDate(of url: URL) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)
            ?? .distantPast
    }

    // MARK: - Staging (device offline)

    /// Queue tracks for an unplugged device.
    ///
    /// Queuing is bookkeeping and nothing else: no ffmpeg, no staged bytes. It
    /// used to bake convert-mode profiles on the spot, which spent minutes and
    /// gigabytes committing to a format before you had a chance to look at the
    /// list or change your mind about it. The bake is now yours to order:
    /// CONVERT NOW on the strip, or automatically as part of SYNC.
    ///
    /// What is queued goes through the same review as a send to a mounted
    /// device, against the device's last-known catalog: tracks it already
    /// has are not queued, missing ones are filed into its album's folder, and
    /// albums that differ are asked about in the review sheet, their answers
    /// stored on the entries for SYNC. A device never scanned has no catalog,
    /// so everything queues as new and SYNC sorts it out against the device.
    @MainActor
    func stageForSync(profile: ExternalDeviceProfile, tracks rawTracks: [LoadedTrack]) {
        guard syncingQueueProfileID != profile.id else { return showDeviceBusyAlert("Queue tracks") }
        guard let host = presentationHostViewController else { return }
        let existing = syncQueueStore.load(profileID: profile.id)
        let queuedPaths = Set(existing.map { $0.track.track.fileURL.path })
        let tracks = rawTracks.filter { !queuedPaths.contains($0.track.fileURL.path) }
        guard !tracks.isEmpty else {
            appAlert = .info(
                title: "Already queued",
                message: "Every selected track is already waiting to sync to \(profile.name)."
            )
            return
        }

        // Planned against the staging tree, because that is where a bake
        // lands; the same relative path is what SYNC writes on the device.
        let stagingRoot = syncQueueStore.stagingDirectory(for: profile.id)
        let key = catalogKey(for: profile)
        let deviceRoot = profile.rootDisplayPath.map { URL(fileURLWithPath: $0, isDirectory: true) }

        Task { @MainActor in
            // The device is away, so its saved catalog stands in for it,
            // moved onto the staging tree the review plans against.
            let catalog = await Task.detached(priority: .userInitiated) { () -> [LoadedTrack] in
                guard let deviceRoot, let saved = DeviceCatalogStore().load(key: key) else { return [] }
                return DeviceSyncQueuePlanner.catalog(saved, rebasedFrom: deviceRoot, onto: stagingRoot)
            }.value
            guard let (plan, review, answers) = await reviewedDevicePlan(
                tracks: tracks,
                profile: profile,
                mountedRoot: stagingRoot,
                catalog: catalog,
                presentingFrom: host,
                // The catalog is the device here; the staging tree's bakes
                // are not, so a name one uses is never asked about now.
                fileManager: DeviceSyncQueuePlanner.catalogOnlyFileManager(stagingRoot: stagingRoot)
            ) else { return }

            // Re-read rather than add to the snapshot: more may have been
            // queued while the sheet was up.
            let current = syncQueueStore.load(profileID: profile.id)
            let newEntries = DeviceSyncQueuePlanner.entries(
                for: plan,
                stagingRoot: stagingRoot,
                decisions: answers,
                kinds: review.differenceKinds,
                queued: current
            )
            // All of them, also what the device already has and so never waits.
            rememberDeviceAnswers(answers, of: review, sentByHand: tracks, profileID: profile.id)
            if !newEntries.isEmpty {
                syncQueueStore.save(current + newEntries, profileID: profile.id)
                refreshSyncQueueCounts()
                // Queuing while browsing this offline device: rebuild the view
                // so the rows and badges reflect what is now waiting.
                if case .offlineDevice(let pid) = currentSource, pid == profile.id {
                    selectSource(currentSource)
                }
            }
            appAlert = queuedAlert(newEntries: newEntries.count, plan: plan, profile: profile)
        }
    }

    /// What queuing did: how many tracks wait, and what was not queued
    /// because the device already has it, its album was left alone, it is
    /// copy protected, or no place could be planned for it.
    private func queuedAlert(newEntries n: Int, plan: DeviceTransferFilePlan, profile: ExternalDeviceProfile) -> AppAlert {
        var notQueued: [String] = []
        if plan.skippedPresent > 0 { notQueued.append("\(plan.skippedPresent) already on \(profile.name)") }
        if plan.leftAlone > 0 { notQueued.append("\(plan.leftAlone) album\(plan.leftAlone == 1 ? "" : "s") left alone") }
        let unplaced = plan.unplanned.filter { plan.heldBack[$0.track.fileURL] == nil }.count
        if unplaced > 0 { notQueued.append("\(unplaced) with no place on the device") }
        let notQueuedLine = (notQueued.isEmpty ? "" : " Not queued: " + notQueued.joined(separator: " · ") + ".")
            + plan.queueRefusals.map { " " + $0 }.joined()

        guard n > 0 else {
            return .info(
                title: "Nothing to queue",
                message: (plan.unplanned.isEmpty
                    ? "\(profile.name) needs nothing from this selection."
                    : "Nothing was queued for \(profile.name).") + notQueuedLine
            )
        }
        let noun = "\(n) track\(n == 1 ? "" : "s")"
        return .info(
            title: "Queued for \(profile.name)",
            message: (profile.transferSettings.mode == .convertDuringTransfer
                ? "\(noun) queued. Nothing has been converted yet: press CONVERT NOW to bake them at the current settings (\(profile.transferSettings.summary)), or just press SYNC and it happens on the way over."
                : "\(noun) queued. They copy over as they are the next time you press SYNC.")
                + notQueuedLine
        )
    }

    /// A bake is frozen at the settings it was made with — changing the format on
    /// the device's Setup page doesn't touch files already converted. This throws
    /// those bakes away and leaves the entries queued, so the next CONVERT NOW
    /// (or SYNC) remakes them at the current settings. The queue keeps its order
    /// and nothing has to be re-planned.
    @MainActor
    func restageWithCurrentSettings(trackIDs: Set<UUID>) {
        guard case .offlineDevice(let profileID) = currentSource else { return }
        convertQueueAgain(profileID: profileID, only: trackIDs)
    }

    /// The same for the whole queue of a device, whichever source is shown.
    func convertQueueAgain(profileID: UUID, only trackIDs: Set<UUID>? = nil) {
        guard mayConvertQueueAgain(profileID) else { return }
        let queued = syncQueueStore.load(profileID: profileID)
        Task { @MainActor in
            // The disk with the songs may have to wake up first.
            let withOriginal = await Task.detached(priority: .userInitiated) {
                Set(queued.filter { FileManager.default.fileExists(atPath: $0.track.track.fileURL.path) }.map(\.id))
            }.value
            convertQueueAgain(profileID: profileID, only: trackIDs, withOriginal: withOriginal)
        }
    }

    private func mayConvertQueueAgain(_ profileID: UUID) -> Bool {
        // A conversion marks what it made once it is through.
        guard syncingQueueProfileID != profileID, !isConversionRunning, !isPreparingConversion,
              deviceSyncProgress?.isRunning != true else {
            showDeviceBusyAlert("Convert the songs again")
            return false
        }
        return true
    }

    /// `withOriginal`: the entries whose original was there a moment ago. One
    /// queued since keeps its converted file.
    private func convertQueueAgain(profileID: UUID, only trackIDs: Set<UUID>?, withOriginal: Set<UUID>) {
        guard mayConvertQueueAgain(profileID) else { return }
        let again = DeviceSyncQueuePlanner.madeAnew(syncQueueStore.load(profileID: profileID), only: trackIDs) {
            withOriginal.contains($0.id)
        }
        guard !again.thrownAway.isEmpty || again.kept > 0 else { return }
        if !again.thrownAway.isEmpty {
            // Before their files go: a queue that names one that is gone is worse than a file nobody needs.
            syncQueueStore.save(again.entries, profileID: profileID)
            again.thrownAway.forEach { syncQueueStore.removeStagedFile(for: $0, profileID: profileID) }
            refreshSyncQueueCounts()
            devicePages.songsMadeAnew[profileID] = (syncQueueSummaries[profileID],
                                                    DeviceSongsMadeAnew(count: again.thrownAway.count, kept: again.kept))
        }
        let converts = prefs.savedExternalDeviceProfiles.first { $0.id == profileID }?.transferSettings.mode != .copyOriginals
        showOLEDNotice(DeviceSyncQueuePlanner.madeAnewNotice(count: again.thrownAway.count, kept: again.kept, converts: converts),
                       seconds: 4)
    }

    /// True when any of these queued tracks carries staged (baked) bytes —
    /// i.e. dropping the bake would actually change something. Copy-mode queues
    /// stage nothing, so it isn't offered there.
    func canRestageSyncEntries(trackIDs: Set<UUID>) -> Bool {
        guard case .offlineDevice(let profileID) = currentSource else { return false }
        return syncQueueStore.load(profileID: profileID)
            .contains { trackIDs.contains($0.track.track.id) && $0.isStaged }
    }

    // MARK: - Convert on demand (device still offline)

    /// CONVERT NOW: bake every unbaked entry into the staging tree with the
    /// profile's *current* settings, so the eventual sync is a plain copy.
    ///
    /// Purely optional — the sync converts anything still raw on its way over.
    /// Its point is timing: you can spend the ffmpeg minutes now, while the
    /// device is in a drawer, instead of standing over the cable later.
    @MainActor
    func convertQueuedTransfers(profileID: UUID) {
        guard let host = presentationHostViewController else { return }
        guard syncingQueueProfileID != profileID else { return showDeviceBusyAlert("Convert the queue") }
        guard !isConversionRunning, !isPreparingConversion, deviceSyncProgress?.isRunning != true else { return }
        guard let profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }),
              // The profile's art mode decides what the baked files hold; a
              // folder cover is written onto the device by the sync itself.
              let preset = profile.transferSettings.conversionPreset
        else { return }

        let queued = syncQueueStore.load(profileID: profileID)
        // The format may have changed since these were queued.
        let entries = DeviceSyncQueuePlanner.retargeted(queued, toExtension: preset.outputExtension)
        if entries != queued { syncQueueStore.save(entries, profileID: profileID) }
        let unbaked = entries.enumerated().filter { !$0.element.isStaged }
        guard !unbaked.isEmpty else { return }

        let stagingRoot = syncQueueStore.stagingDirectory(for: profileID)
        try? FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        if let problem = probeFreeDiskSpace(
            stagingRoot,
            sourceTracks: unbaked.map(\.element.track),
            insufficientSpaceMessageFormat: "Converting these needs ~%.1f GB of staging space but this Mac only has %.1f GB free."
        ) {
            appAlert = problem
            return
        }

        let service: ConversionService
        do {
            service = try ConversionService(ffmpegExecutableURL: customFFmpegExecutableURL())
        } catch {
            appAlert = .error(
                title: "Couldn't convert",
                message: "ffmpeg wasn't found. Install it with Homebrew (brew install ffmpeg) or set a custom path in Preferences."
            )
            return
        }

        isPreparingConversion = true
        Task { @MainActor in
            defer { isPreparingConversion = false }
            // Artwork rides the queue as a hash, so the bytes have to come back
            // before ffmpeg can embed them.
            let hydrated = await tracksWithHydratedArtwork(unbaked.map(\.element.track))
            let metadataByPath = Dictionary(
                hydrated.map { ($0.track.fileURL.path, $0.metadata) },
                uniquingKeysWith: { first, _ in first }
            )
            let jobs = unbaked.map { _, entry in
                ConversionJob(
                    sourceURL: entry.track.track.fileURL,
                    destinationURL: stagingRoot.appendingPathComponent(entry.destinationRelativePath),
                    metadata: metadataByPath[entry.track.track.fileURL.path] ?? entry.track.metadata
                )
            }
            let outcome = await runConversionQueue(service: service, jobs: jobs, preset: preset)

            // Re-read rather than write back the pre-bake snapshot: a long bake
            // gives you plenty of time to queue more, and those additions must
            // survive it.
            var current = syncQueueStore.load(profileID: profileID)
            var bakedIDs: [UUID: Date] = [:]
            for (offset, (_, entry)) in unbaked.enumerated()
            where outcome.succeededDestinationPaths.contains(jobs[offset].destinationURL.path) {
                bakedIDs[entry.id] = Self.modificationDate(of: entry.track.track.fileURL)
            }
            for i in current.indices {
                guard let modified = bakedIDs[current[i].id] else { continue }
                current[i].isStaged = true
                current[i].sourceModifiedAt = modified
                current[i].madeWith = preset.recipe
            }
            let baked = bakedIDs.count
            syncQueueStore.save(current, profileID: profileID)
            refreshSyncQueueCounts()

            let failed = jobs.count - baked
            presentSummary(
                report: ConversionReport(
                    title: failed == 0 ? "Converted for \(profile.name)" : "Converted with errors",
                    statusLine: "\(baked) track\(baked == 1 ? "" : "s") ready to copy"
                        + " · \(profile.transferSettings.summary)"
                        + (failed > 0 ? " · \(failed) failed" : ""),
                    details: outcome.report.details,
                    tone: failed == 0 ? .success : .warning,
                    showsDetailsButton: outcome.report.showsDetailsButton
                ),
                presentingFrom: host
            )
        }
    }

    // MARK: - Sync (device mounted)

    /// Manual SYNC, in this order:
    ///
    /// 1. The plays, when the owner turned that on. Before anything else: a
    ///    play is matched by what the device holds now, and a smart crate
    ///    ticked for the device may be about plays.
    /// 2. What the ticks ask for (`lookAtDevice`).
    /// 3. The queue and what the ticks add, through the same review as a
    ///    send: answers stored when queuing are used while their album still
    ///    differs, and the sheet asks only about albums that differ and carry
    ///    no answer. Cancel it and nothing is written.
    /// 4. The removal window, whenever a file would go. Cancel writes nothing.
    /// 5. A note, on the Mac, of what is about to be copied for the ticks;
    ///    then the copies, then the deletions of a Replace whose copies all landed,
    ///    the covers and the catalog; then the removals. The removals go first
    ///    only when the copies would not fit otherwise.
    /// 6. The session's end (pictures, playlists), and the note of what the
    ///    ticks cover now.
    ///
    /// Each copy goes through a hidden partial renamed into place, and an
    /// entry leaves the queue, staged bytes and all, once its file lands or
    /// the review finds it needs none. What fails or was cancelled stays
    /// queued, or is worked out again from the ticks, so SYNC is restartable.
    @MainActor
    func syncDevice(profileID: UUID) {
        guard let host = presentationHostViewController else { return }
        guard !isDeviceBusy, syncingQueueProfileID == nil else { return showDeviceBusyAlert("Sync") }
        guard var profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }) else { return }
        let queued = syncQueueStore.load(profileID: profileID)
        guard !queued.isEmpty || !profile.podBoxPreferences.keepRules.isEmpty
                || profile.podBoxPreferences.importsPlaysOnSync else { return }
        guard mountedDevices.contains(where: { deviceProfile(for: $0)?.id == profileID }) else {
            appAlert = .info(
                title: "Device not connected",
                message: "\(profile.name) isn't mounted. Connect it, then press SYNC."
            )
            return
        }

        syncingQueueProfileID = profileID
        Task { @MainActor in
            defer { syncingQueueProfileID = nil }
            guard let mountedRoot = await resolveMountedRoot(for: &profile, presentingFrom: host) else { return }
            // The catalog reviewed and patched must be the volume written to.
            guard let device = mountedDevice(for: profile, at: mountedRoot) else { return }
            // Stays nil for a sync called off before it wrote: the one before
            // it is still the last.
            var ended: DeviceLastSeen.SyncEnd?
            defer { if let ended { noteSyncEnd(ended, of: device) } }
            func couldNotRead() -> AppAlert {
                .error(title: "Couldn't read \(profile.name)",
                       message: "CrateDigger could not see what is already on the device, so nothing was synced. Check that it is still connected and press SYNC again.")
            }
            guard var catalog = await currentDeviceCatalog(for: device) else {
                ended = .failed
                appAlert = couldNotRead()
                return
            }

            let plays = await bringPlaysBackOnSync(device: device, profile: profile, catalog: catalog)
            /// Ends a SYNC that wrote nothing to the device. The plays are in
            /// the library by now, so it says so.
            @MainActor func stop(_ title: String, _ message: String) {
                appAlert = .error(title: title, message: ([message] + [plays].compactMap { $0 }).joined(separator: " "))
            }

            // The library the ticks are read against is today's.
            let hasTicks = !profile.podBoxPreferences.keepRules.isEmpty
            if hasTicks { refreshCrateCounts() }
            var look = await lookAtDevice(device, profile: profile, catalog: catalog)
            if look.canBeReadAgain {
                // Its files changed behind the catalog's back. Copying what
                // the old one lacks would put a second copy beside some.
                invalidateDeviceCatalog(for: device)
                guard let fresh = await currentDeviceCatalog(for: device) else {
                    ended = .failed
                    appAlert = couldNotRead()
                    return
                }
                catalog = fresh
                look = await lookAtDevice(device, profile: profile, catalog: catalog)
            }
            let entries = queued + (look.plan.toAdd + look.plan.toCompare).map(Self.entry(forTicked:))

            var plan = DeviceTransferFilePlan(copies: [], deletionsByAlbum: [:], coverFolders: [:], skippedPresent: 0,
                                              leftAlone: 0, replacedAlbums: 0, keptBothAlbums: 0, gapAlbums: 0)
            var review = DeviceTransferReview(albums: [])
            var answers: [DeviceAlbumIdentity: DeviceAlbumDecision] = [:]
            if !entries.isEmpty {
                guard let reviewed = await reviewedDevicePlan(
                    tracks: entries.map(\.track),
                    profile: profile,
                    mountedRoot: mountedRoot,
                    catalog: catalog,
                    presentingFrom: host,
                    alreadyDecided: DeviceSyncQueuePlanner.storedDecisions(for: queued)
                ) else {
                    if plays != nil, appAlert == nil { stop("Sync cancelled", "Nothing was written to \(profile.name).") }
                    return
                }
                (plan, review, answers) = reviewed
            }

            // The plan covers the queue as it was when SYNC was pressed. If
            // an entry left it since (cleared, removed), writing it anyway
            // would be wrong, and dropping its copy alone could let a Replace
            // delete old files nothing replaced.
            @MainActor func queueHolds(_ entries: [DeviceSyncQueueEntry]) -> Bool {
                let live = Set(syncQueueStore.load(profileID: profileID).map(\.id))
                return entries.allSatisfy { live.contains($0.id) }
            }
            let queueChanged = "Tracks left the queue for \(profile.name) while SYNC was getting ready, so nothing was written. Press SYNC again."
            guard queueHolds(queued) else { return stop("The queue changed", queueChanged) }

            let entryBySource = Dictionary(
                entries.map { ($0.track.track.fileURL.path, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let written = Set(plan.copies.map(\.source.track.fileURL.path))
            let unplanned = Set(plan.unplanned.map(\.track.fileURL.path))
            // Already there, or left alone: these leave the queue unwritten.
            let settled = queued.filter {
                !written.contains($0.track.track.fileURL.path) && !unplanned.contains($0.track.track.fileURL.path)
            }
            let notes = DeviceKeepText.notes(look.plan, deviceName: profile.name)

            guard !plan.copies.isEmpty || !plan.deletions.isEmpty || !plan.unplanned.isEmpty
                    || !look.plan.toRemove.isEmpty else {
                // Nothing to write is a finished sync: its answers stand.
                ended = .nothingToDo
                rememberDeviceAnswers(answers, of: review, sentByHand: queued.map(\.track), profileID: profileID)
                dropSettledEntries(settled, profileID: profileID)
                let closing = await finishSessionWithNothingSent(device: device, profile: profile)
                let unnoted = await noteWhatTicksCover(device: device, profile: profile)
                let base = queued.isEmpty
                    ? "No songs had to be copied to \(profile.name) or removed from it."
                    : "\(profile.name) needs nothing from the queue: "
                        + DeviceTransferSummary.statusLine(for: plan, outcome: .init())
                        + ". Those tracks have left the queue."
                appAlert = .info(
                    title: "No songs to sync",
                    message: Self.nothingWrittenMessage(base, closing: [plays].compactMap { $0 } + notes + closing
                                                            + [unnoted].compactMap { $0 })
                )
                return
            }

            // Where each copy's bytes come from, decided once: it sizes the
            // free-space check and tells the loop what to do.
            let settings = profile.transferSettings
            let store = syncQueueStore
            let reviewedPlan = plan
            let sources = await Task.detached(priority: .userInitiated) {
                Self.syncSources(for: reviewedPlan, entryBySource: entryBySource, store: store,
                                 profileID: profileID, settings: settings)
            }.value
            plan = sources.plan

            // Found out without writing to the device.
            if let problem = deviceWritabilityProblem(mountedRoot, deviceName: profile.name) {
                ended = .failed
                appAlert = problem
                return
            }
            // What a Replace frees is not credited, so the check stays
            // conservative; what the removals free is, as they can go first.
            @MainActor func order(removing bytes: Int64) -> DeviceKeepSummary.Order {
                DeviceKeepSummary.order(bytesToAdd: sources.bytesNeeded, bytesToRemove: bytes,
                                        freeBytes: mountedRoot.volumeFreeBytes)
            }
            let noSpace = "Not enough space on \(profile.name)"
            var syncOrder = order(removing: look.summary.bytesToRemove)
            if case .doesNotFit(let short) = syncOrder {
                ended = .failed
                return stop(noSpace, DeviceKeepText.doesNotFit(short: short, deviceName: profile.name, canRemove: false,
                                                                hasTicks: hasTicks))
            }

            // Every time, with the whole list. No answer but this window's
            // own button removes a file.
            var confirmed: [DeviceKeepRemoval] = []
            var declined: String?
            if !look.plan.toRemove.isEmpty {
                switch await confirmRemovals(look.summary, heldBack: look.plan.heldBack, profile: profile) {
                case .cancel:
                    if plays != nil, appAlert == nil { stop("Sync cancelled", "Nothing was written to \(profile.name).") }
                    return
                case .syncWithoutRemoving:
                    declined = DeviceKeepText.leftThere(look.plan.toRemove.count, deviceName: profile.name)
                    syncOrder = order(removing: 0)
                    if case .doesNotFit(let short) = syncOrder {
                        ended = .failed
                        return stop(noSpace, DeviceKeepText.doesNotFit(short: short, deviceName: profile.name, canRemove: true,
                                                                        hasTicks: hasTicks))
                    }
                case .removeAndSync:
                    confirmed = look.plan.toRemove
                }
            }

            let musicFolder = ExternalDeviceTransferPlanner().destinationRoot(for: profile, mountedAt: mountedRoot)
            guard let door = await makeTransferDoor(for: profile, device: device, musicFolder: musicFolder) else {
                ended = .failed
                return
            }
            // The scan, the sheets and the door can take a while: the queue
            // may have changed and another job may have started. Checked after
            // the last await and set with no suspension between, so two
            // writers can never both pass it.
            guard queueHolds(queued) else { return stop("The queue changed", queueChanged) }
            guard !isDeviceBusy else {
                return stop("Another transfer is running",
                            "Nothing was synced to \(profile.name). Press SYNC again once it finishes.")
            }
            // Busy from here until the catalog is patched: the copies'
            // progress ends before the deletions, covers and patch do.
            isDeviceTransferRunning = true
            let cancellation = DeviceSyncCancellation()
            deviceSyncCancellation = cancellation
            defer {
                deviceSyncCancellation = nil
                isDeviceTransferRunning = false
            }
            rememberDeviceAnswers(answers, of: review, sentByHand: queued.map(\.track), profileID: profileID)

            // SYNC reads as running from here until the session is over,
            // deletions and covers included: that is what keeps its busy job
            // from reading as abandoned.
            let copyCount = plan.copies.count
            let total = copyCount + confirmed.count
            let removesFirst = syncOrder == .removalsFirst
            let profileName = profile.name
            let queuedPaths = Set(queued.map { ListeningStore.key(for: $0.track.track.fileURL) })
            // Not what the owner queued, nor what replaces a copy of theirs.
            let forTicks = plan.copies.filter {
                let path = ListeningStore.key(for: $0.source.track.fileURL)
                return !queuedPaths.contains(path) && !look.plan.sentByHand.contains(path)
            }
            /// Where on the device each of those lands, by its destination.
            let tickedKeys = await Task.detached(priority: .userInitiated) {
                Dictionary(forTicks.compactMap { copy in
                    door.relativePath(of: copy.destinationURL)
                        .map { (copy.destinationURL, DeviceWritePolicy.key(forRelativePath: $0)) }
                }, uniquingKeysWith: { first, _ in first })
            }.value
            let isQueueOnly = confirmed.isEmpty
                && (plan.copies.map(\.source) + plan.unplanned).allSatisfy {
                    queuedPaths.contains(ListeningStore.key(for: $0.track.fileURL))
                }
            oledView = .devices
            deviceSyncProgress = DeviceSyncProgressSnapshot(
                profileName: profileName,
                currentRelativePath: removesFirst ? confirmed.first?.relativePath
                    : plan.copies.first.map { Self.devicePath($0.destinationURL, under: mountedRoot) },
                completed: 0, total: total, failed: 0, isRunning: true,
                isRemoving: !confirmed.isEmpty && (removesFirst || copyCount == 0),
                isQueueOnly: isQueueOnly
            )
            let busyJob = beginBusyJob(.transfer, on: .devices)
            /// A late hop must not revive a finished sync.
            @MainActor func showProgress(_ change: (inout DeviceSyncProgressSnapshot) -> Void) {
                guard var progress = deviceSyncProgress, progress.isRunning else { return }
                change(&progress)
                deviceSyncProgress = progress
            }
            @MainActor func runRemovals(after done: Int) async -> DeviceRemovalResult {
                await removeUnticked(confirmed, device: device, profileID: profileID, door: door,
                                     cancellation: cancellation) { removed in
                    showProgress {
                        $0.isRemoving = true
                        $0.completed = done + removed
                        $0.currentRelativePath = confirmed.indices.contains(removed) ? confirmed[removed].relativePath : nil
                    }
                }
            }

            await noteWhatSyncCopies(
                Dictionary(forTicks.compactMap { copy in
                    tickedKeys[copy.destinationURL].map { ($0, ListeningStore.key(for: copy.source.track.fileURL)) }
                }, uniquingKeysWith: { first, _ in first }),
                arrived: look.plan.arrived, sentIn: door.sessionID, device: device, profile: profile)

            var removals = DeviceRemovalResult()
            if removesFirst { removals = await runRemovals(after: 0) }
            let removedBefore = removesFirst ? confirmed.count : 0

            // What gets converted needs its artwork bytes back first: the
            // queue and the library store art by hash.
            var metadataByPath: [String: ConversionMetadata] = [:]
            let converting = plan.copies.filter { sources.bySource[$0.source.track.fileURL.path] == .convert }
            if !converting.isEmpty {
                metadataByPath = Dictionary(
                    await tracksWithHydratedArtwork(converting.map(\.source))
                        .map { ($0.track.fileURL.path, $0.metadata) },
                    uniquingKeysWith: { first, _ in first }
                )
            }

            // An answer given in the sheet is kept on any entry whose copy
            // fails, so the next SYNC doesn't ask again.
            let kinds = review.differenceKinds
            var answeredBySource: [String: DeviceStoredDecision] = [:]
            for copy in plan.copies {
                if let answer = answers[copy.album] {
                    answeredBySource[copy.source.track.fileURL.path] = DeviceStoredDecision(answer, for: kinds[copy.album])
                }
            }

            let preset = settings.conversionPreset
            let job = QueuedSyncJob(
                plan: plan,
                entryBySource: entryBySource,
                sources: sources.bySource,
                settledIDs: Set(settled.map(\.id)),
                answeredBySource: answeredBySource,
                profileID: profileID,
                mountedRoot: mountedRoot,
                preset: preset,
                ffmpegURL: customFFmpegExecutableURL(),
                metadataByPath: metadataByPath,
                door: door,
                cancellation: cancellation
            )
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.runQueuedSync(job) { completed, failed in
                    let next = completed < copyCount
                        ? Self.devicePath(job.plan.copies[completed].destinationURL, under: mountedRoot) : nil
                    Task { @MainActor in
                        showProgress {
                            // Late: the removals have started.
                            guard !$0.isRemoving || removesFirst else { return }
                            $0.isRemoving = false
                            $0.completed = removedBefore + completed
                            $0.failed = failed
                            $0.currentRelativePath = next
                        }
                    }
                }
            }.value

            // A cover only where something actually landed, and never over
            // one a Gaps fill found there.
            let covers = await writeFolderCoverArt(
                profileID: profileID,
                folderTracks: plan.coverFolders(after: outcome.written, hasCover: { FolderCoverArtWriter.hasCover(in: $0) })
                    .map { (folder: $0.key, track: $0.value) },
                door: door
            )
            await patchDeviceCatalog(
                for: device,
                adding: outcome.written.map {
                    DeviceCatalogStore.writtenTrack(
                        source: $0.source,
                        destination: $0.destinationURL,
                        preset: DeviceCatalogStore.preset(of: $0.destinationURL, from: $0.source.track.fileURL, settings: settings),
                        writesFolderCoverArt: profile.usesFolderCoverArt
                    )
                },
                removingPaths: outcome.removedPaths
            )
            if !removesFirst { removals = await runRemovals(after: copyCount) }

            // Once, after the queue has drained.
            let nextSteps = await finishDeviceSession(
                device: device, profile: profile,
                written: outcome.written.map(\.destinationURL),
                deleted: outcome.deleted + removals.outcome.removed.map { mountedRoot.appendingPathComponent($0.relativePath) },
                changes: outcome.changes(coversWritten: covers).union(removals.outcome.changes)
            )
            let copied = Set(outcome.written.compactMap { tickedKeys[$0.destinationURL] })
            let unnoted = await noteWhatTicksCover(device: device, profile: profile, copied: copied)

            // The busy job spans the covers, the patch and the cleanup too.
            let wasCancelled = outcome.wasCancelled || removals.outcome.wasCancelled
            let failed = DeviceTransferSummary.failedCount(for: plan, outcome: outcome)
                - DeviceTransferSummary.notSentCount(outcome) + removals.outcome.failed.count
            endBusyJob(busyJob, .sync(wasCancelled: wasCancelled, failed: failed, total: total))
            let done = outcome.written.count + removals.outcome.removed.count
            ended = .init(wasCancelled: wasCancelled, failed: failed, added: outcome.written.count,
                          removed: removals.outcome.removed.count)
            // Confirmed, and kept after all by the last look.
            let notRemoved = confirmed.count - removals.outcome.removed.count
                - removals.outcome.alreadyGone.count - removals.outcome.failed.count
            deviceSyncProgress = DeviceSyncProgressSnapshot(
                profileName: profileName, currentRelativePath: nil,
                completed: wasCancelled ? done : total - notRemoved, total: total, failed: failed, isRunning: false,
                wasCancelled: wasCancelled, isQueueOnly: isQueueOnly
            )
            refreshSyncQueueCounts()

            let title: String
            let tone: StatusTone
            if wasCancelled {
                title = "Sync stopped"
                tone = .warning
            } else if failed == 0 {
                title = "Synced to \(profileName)"
                tone = .success
            } else if done == 0 {
                title = "Sync failed"
                tone = .error
            } else {
                title = "Sync finished with errors"
                tone = .warning
            }
            let hasCopies = !entries.isEmpty
            let lines = outcome.lines + DeviceKeepText.details(removals.outcome)
            let stopped = wasCancelled ? "Press SYNC again to do the rest." : nil
            presentSummary(
                report: deviceReport(ConversionReport(
                    title: title,
                    statusLine: DeviceKeepText.result(
                        copies: hasCopies ? DeviceTransferSummary.statusLine(for: plan, outcome: outcome) : nil,
                        removals: removals.outcome),
                    details: lines.joined(separator: "\n"),
                    tone: tone,
                    showsDetailsButton: !lines.isEmpty
                ), nextSteps: [stopped, plays, declined].compactMap { $0 } + notes
                    + removals.notes.filter { !notes.contains($0) } + [unnoted].compactMap { $0 } + nextSteps,
                                     device: device),
                presentingFrom: host
            )
        }
    }

    /// A ticked track as the sync loop takes it. It is never saved to the
    /// queue: a copy that fails is worked out again from the ticks. The path
    /// only has to be its own, as nothing is staged for it.
    nonisolated private static func entry(forTicked track: LoadedTrack) -> DeviceSyncQueueEntry {
        let id = UUID()
        return DeviceSyncQueueEntry(id: id, track: track, destinationRelativePath: "ticked/\(id.uuidString)",
                                    isStaged: false, sourceModifiedAt: .distantPast)
    }

    /// Entries the review settled without writing (already there, left
    /// alone): out of the queue, staged bytes with them.
    @MainActor
    private func dropSettledEntries(_ settled: [DeviceSyncQueueEntry], profileID: UUID) {
        guard !settled.isEmpty else { return }
        for entry in settled { syncQueueStore.removeStagedFile(for: entry, profileID: profileID) }
        let ids = Set(settled.map(\.id))
        let left = syncQueueStore.load(profileID: profileID).filter { !ids.contains($0.id) }
        if left.isEmpty {
            syncQueueStore.remove(profileID: profileID)
        } else {
            syncQueueStore.save(left, profileID: profileID)
        }
        refreshSyncQueueCounts()
    }

    /// `url` relative to the device root, for progress and detail lines.
    nonisolated private static func devicePath(_ url: URL, under root: URL) -> String {
        DeviceMusicListing.relativePath(of: url, under: root) ?? url.path
    }

    /// Each copy's source (`DeviceSyncQueuePlanner.source`), by source path,
    /// the plan with the names they land under (`landingAsConverted`), and the
    /// bytes they will write. Looks at files, so off the main actor.
    nonisolated private static func syncSources(
        for plan: DeviceTransferFilePlan,
        entryBySource: [String: DeviceSyncQueueEntry],
        store: DeviceSyncQueueStore,
        profileID: UUID,
        settings: ExternalDeviceTransferSettings
    ) -> (plan: DeviceTransferFilePlan, bySource: [String: DeviceSyncQueuePlanner.SyncSource], bytesNeeded: Int64) {
        let fm = FileManager.default
        func size(_ url: URL) -> Int64 {
            ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        var bySource: [String: DeviceSyncQueuePlanner.SyncSource] = [:]
        var bytes: Int64 = 0
        for copy in plan.copies {
            let path = copy.source.track.fileURL.path
            guard let entry = entryBySource[path] else { continue }
            let staged = store.stagedFileURL(for: entry, profileID: profileID)
            let source = DeviceSyncQueuePlanner.source(
                for: entry,
                stagedURL: staged,
                destination: copy.destinationURL,
                converts: settings.conversionPreset != nil,
                stagedFileExists: fm.fileExists(atPath: staged.path),
                sourceModifiedAt: fm.fileExists(atPath: path) ? modificationDate(of: entry.track.track.fileURL) : nil
            )
            bySource[path] = source
            switch source {
            case .staged, .convertedEarlier: bytes += size(staged)
            case .copy: bytes += size(entry.track.track.fileURL)
            case .convert:
                bytes += DeviceKeepSummary.estimatedBytes(entry.track, sourceBytes: size(entry.track.track.fileURL),
                                                          settings: settings)
            case .unavailable: break
            }
        }
        let landing = DeviceSyncQueuePlanner.landingAsConverted(
            plan, sources: bySource,
            bakedExtension: { entryBySource[$0.track.fileURL.path].map { store.stagedFileURL(for: $0, profileID: profileID).pathExtension } },
            fileExists: { fm.fileExists(atPath: $0.path) })
        return (landing.plan, landing.sources, bytes)
    }

    /// Everything the sync loop needs, gathered on the main actor.
    struct QueuedSyncJob: Sendable {
        let plan: DeviceTransferFilePlan
        let entryBySource: [String: DeviceSyncQueueEntry]
        let sources: [String: DeviceSyncQueuePlanner.SyncSource]
        /// Entries the review settled without a write; they leave the queue.
        let settledIDs: Set<UUID>
        /// Sheet answers to keep on entries that stay queued.
        let answeredBySource: [String: DeviceStoredDecision]
        let profileID: UUID
        let mountedRoot: URL
        let preset: ConversionPreset?
        let ffmpegURL: URL?
        let metadataByPath: [String: ConversionMetadata]
        /// Every write of this SYNC goes through it.
        let door: DeviceTransferDoor
        /// Read between copies.
        let cancellation: DeviceSyncCancellation
    }

    /// The sync loop: each copy put on the device through the write door
    /// (`DeviceTransferExecutor`: a temp renamed into place, data only, so no
    /// `._` twin), its entry out of the queue and its staged bytes deleted
    /// once it lands, then the deletions of the albums whose copies all
    /// landed. An entry converted on the way is converted into the queue's
    /// staging tree on the Mac first, never onto the device. The queue is
    /// rewritten at checkpoints, read fresh each time so entries queued
    /// during the sync survive it. `onProgress` gets (copies done, failures
    /// so far). Writes to the device, so callers run it off the main actor.
    nonisolated private static func runQueuedSync(
        _ job: QueuedSyncJob,
        onProgress: (Int, Int) -> Void
    ) -> DeviceTransferExecutor.Outcome {
        let store = DeviceSyncQueueStore()
        let fm = FileManager.default
        let executor = DeviceTransferExecutor(door: job.door)
        let profileID = job.profileID
        var outcome = DeviceTransferExecutor.Outcome()
        var service: ConversionService?

        // Checkpointing, rather than a full queue rewrite per entry (which
        // re-encoded the whole JSON n times for an n-track sync).
        var doneIDs = job.settledIDs
        let checkpointEvery = 25
        func persistQueue() {
            let left = store.load(profileID: profileID)
                .filter { !doneIDs.contains($0.id) }
                .map { entry -> DeviceSyncQueueEntry in
                    var kept = entry
                    if let answer = job.answeredBySource[entry.track.track.fileURL.path] {
                        kept.decision = answer.decision
                        kept.decisionKind = answer.kind
                    }
                    return kept
                }
            if left.isEmpty {
                store.remove(profileID: profileID)
            } else {
                store.save(left, profileID: profileID)
            }
        }
        for entry in job.entryBySource.values where job.settledIDs.contains(entry.id) {
            store.removeStagedFile(for: entry, profileID: profileID)
        }

        // Converting on the way lands in this run's own folder on the Mac,
        // under the destination's name and extension (never the queued
        // bake's: the device's format may have changed), and goes with it.
        let runRoot = fm.temporaryDirectory
            .appendingPathComponent("CrateDigger-Sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: runRoot) }

        /// One ffmpeg run, judged by its own result (`runSingle`, never
        /// enqueue + runQueuedJobs: the service lives for the whole loop, and
        /// its queue would re-run every earlier job each time). Refused up
        /// front when the Mac has no room for it.
        func convert(_ copy: DeviceTransferFilePlan.Copy, index: Int, source: URL,
                     metadata: ConversionMetadata) throws -> URL {
            guard let preset = job.preset else { throw syncError("This device copies files as they are") }
            let sourceBytes = ((try? fm.attributesOfItem(atPath: source.path))?[.size] as? NSNumber)?.int64Value ?? 0
            let need = DeviceTransferExecutor.estimatedConvertedBytes(sourceBytes: sourceBytes, format: preset.outputFormat)
            if let free = runRoot.volumeFreeBytesNearby, free - DeviceTransferExecutor.stagingSpaceMargin < need {
                throw syncError(DeviceTransferExecutor.stagingSpaceReason)
            }
            if service == nil { service = try? ConversionService(ffmpegExecutableURL: job.ffmpegURL) }
            guard let service else { throw syncError("ffmpeg wasn't found") }
            return try DeviceSyncQueuePlanner.convertOnTheWay(copy, index: index, source: source, metadata: metadata,
                                                              stagingRoot: runRoot, service: service, preset: preset)
        }

        DeviceTransferExecutor.listUnplanned(job.plan, in: &outcome)
        // Albums the policy refuses as a whole fail before anything of them is written.
        let refusedAlbums = executor.refusedAlbums(in: job.plan)
        for (index, copy) in job.plan.copies.enumerated() {
            let sourcePath = copy.source.track.fileURL.path
            let name = devicePath(copy.destinationURL, under: job.mountedRoot)
            if job.cancellation.isCancelled {
                outcome.wasCancelled = true
                outcome.failed.append(.init(copy: copy, reason: DeviceTransferExecutor.cancelledReason))
                outcome.lines.append("[cancelled] \(name)")
                continue
            }
            do {
                if let reason = refusedAlbums[copy.album] { throw syncError(reason) }
                guard let entry = job.entryBySource[sourcePath],
                      let source = job.sources[sourcePath]
                else { throw syncError("Not in the queue any more") }
                if case .unavailable(let reason) = source { throw syncError(reason) }
                // The executor's own write: the appeared-file check before
                // anything is spent, then the door (a temp renamed into
                // place, the folder made only now, nothing left behind when
                // it fails). A conversion on the way lands in this entry's
                // staging file on the Mac and is copied from there; a failed
                // one leaves no staged bytes behind.
                let staged = store.stagedFileURL(for: entry, profileID: profileID)
                var converted: URL?
                // A file converted for this entry goes once the entry ends,
                // landed or not.
                defer { if let converted { try? fm.removeItem(at: converted.deletingLastPathComponent()) } }
                try executor.write(copy) { _ in
                    switch source {
                    case .staged:
                        return staged
                    case .copy:
                        return entry.track.track.fileURL
                    case .convert:
                        let output = try convert(copy, index: index, source: entry.track.track.fileURL,
                                                 metadata: job.metadataByPath[sourcePath] ?? entry.track.metadata)
                        converted = output
                        return output
                    case .unavailable(let reason):
                        throw syncError(reason)   // thrown above already
                    case .convertedEarlier:
                        throw syncError("Its converted file has no name to go by")   // it got one, or a reason
                    }
                }
                outcome.written.append(copy)
                outcome.lines.append("[ok] \(name)")
                // Landed: its staged bytes are trash now.
                store.removeStagedFile(for: entry, profileID: profileID)
                doneIDs.insert(entry.id)
                if doneIDs.count % checkpointEvery == 0 { persistQueue() }
            } catch {
                outcome.failed.append(.init(copy: copy, reason: error.localizedDescription))
                outcome.lines.append("[FAILED] \(name)\n    \(error.localizedDescription)")
            }
            onProgress(index + 1, outcome.failed.count)
        }

        // Old files go only for albums whose every copy landed.
        executor.runDeletions(job.plan, after: &outcome, isCancelled: { job.cancellation.isCancelled })
        persistQueue()
        return outcome
    }

    nonisolated private static func syncError(_ reason: String) -> NSError {
        NSError(domain: "CrateDigger.DeviceSync", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
    }

    // MARK: - Queue management

    // Static because an extension cannot store; the app has one view model.
    private static var syncingQueue: UUID?

    /// The device whose queue a SYNC is working from, from the press until it
    /// ends. The run holds its own copy of the queue and writes from the
    /// staged files, so nothing may change that queue under it.
    var syncingQueueProfileID: UUID? {
        get { Self.syncingQueue }
        set {
            objectWillChange.send()
            Self.syncingQueue = newValue
            NotificationCenter.default.post(name: Self.syncingDeviceChangedNotification, object: nil)
        }
    }

    /// Posted when a SYNC starts or ends, for the device pages.
    static let syncingDeviceChangedNotification = Notification.Name("CrateDiggerSyncingDeviceChanged")

    /// PENDING badge test. Queue membership is a property of the file, not of
    /// where you happen to be browsing — a track waiting for the iPod reads as
    /// waiting in your library too.
    func isPendingSync(_ loaded: LoadedTrack) -> Bool {
        guard !pendingSyncPaths.isEmpty else { return false }
        return pendingSyncPaths.contains(loaded.track.fileURL.path)
    }

    /// Orange-dot tests. Both read precomputed sets — see `recomputePendingSyncMarks`.
    func hasPendingSync(_ album: Album) -> Bool { pendingSyncAlbumIDs.contains(album.id) }
    func hasPendingSync(_ artist: Artist) -> Bool { pendingSyncArtistIDs.contains(artist.id) }

    /// Drop queued tracks (and their staged bytes) from the offline device
    /// being browsed, then rebuild its view.
    @MainActor
    func removeFromSyncQueue(trackIDs: Set<UUID>) {
        guard case .offlineDevice(let profileID) = currentSource else { return }
        guard syncingQueueProfileID != profileID else { return showDeviceBusyAlert("Remove tracks from the queue") }
        var entries = syncQueueStore.load(profileID: profileID)
        let doomed = entries.filter { trackIDs.contains($0.track.track.id) }
        guard !doomed.isEmpty else { return }
        for entry in doomed {
            syncQueueStore.removeStagedFile(for: entry, profileID: profileID)
        }
        entries.removeAll { trackIDs.contains($0.track.track.id) }
        if entries.isEmpty {
            syncQueueStore.remove(profileID: profileID)   // wipes staging dir + JSON
        } else {
            syncQueueStore.save(entries, profileID: profileID)
        }
        refreshSyncQueueCounts()
        selectSource(.offlineDevice(profileID: profileID))   // rebuild index + badges
    }

    // MARK: - Queue visibility (the browser's device strip)

    /// The device whose contents you're looking at, mounted or not.
    var browsedDeviceProfile: ExternalDeviceProfile? {
        browsedDeviceID.flatMap { id in prefs.savedExternalDeviceProfiles.first { $0.id == id } }
    }

    /// Devices with something waiting, fullest queue first.
    var queuedDeviceProfiles: [ExternalDeviceProfile] {
        prefs.savedExternalDeviceProfiles
            .filter { (syncQueueCounts[$0.id] ?? 0) > 0 }
            .sorted { (syncQueueCounts[$0.id] ?? 0) > (syncQueueCounts[$1.id] ?? 0) }
    }

    /// The queued entries themselves, for the Patch Bay's device lists. Reads
    /// the store, so call it on appear — never from a view body.
    func syncQueueEntries(profileID: UUID) -> [DeviceSyncQueueEntry] {
        syncQueueStore.load(profileID: profileID)
    }

    /// What's waiting for a given device. `.empty` until something is queued.
    func syncQueueSummary(profileID: UUID) -> DeviceSyncQueueSummary {
        syncQueueSummaries[profileID] ?? .empty
    }

    /// True when the device is plugged in now, so SYNC can actually run.
    func isDeviceConnected(profileID: UUID) -> Bool {
        mountedDevices.contains { deviceProfile(for: $0)?.id == profileID }
    }

    /// Drop a device's whole queue, staged bytes included.
    func clearSyncQueue(profileID: UUID) {
        guard syncingQueueProfileID != profileID else { return showDeviceBusyAlert("Clear the queue") }
        syncQueueStore.remove(profileID: profileID)   // JSON + staging tree
        refreshSyncQueueCounts()
        // Only the offline view is built *from* the queue, so only it needs
        // rebuilding — re-selecting any other source would scroll you away.
        if case .offlineDevice(let browsing) = currentSource, browsing == profileID {
            selectSource(.offlineDevice(profileID: profileID))
        }
        showOLEDNotice("QUEUE CLEARED")
    }

}
