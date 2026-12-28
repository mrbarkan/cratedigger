import Foundation
import CrateDiggerCore

/// One track's stored-vs-file tag disagreements, held with the fresh probe so
/// the review sheet can adopt chosen file values without re-probing.
struct MetadataRepairConflictGroup: Identifiable {
    let trackID: UUID
    let trackTitle: String
    let fileURL: URL
    let probed: ConversionMetadata
    var conflicts: [MetadataFieldConflict]
    var id: UUID { trackID }
}

/// One album's worth of FIX TAGS online matches, queued for sequential review.
struct AlbumMatchBatch: Identifiable {
    let id = UUID()
    let albumLabel: String
    /// The album's tracks, kept so DEEP SCAN can fingerprint them later.
    let tracks: [LoadedTrack]
    let matches: [ReleaseMatch]
}

struct MatchQueueProgress: Equatable {
    var current: Int
    var total: Int
}

// MARK: - Metadata repair (FIX TAGS)

extension LibraryViewModel {

    /// FIX TAGS only makes sense where tracks are crate-backed local files.
    var canRepairMetadata: Bool {
        if case .prepCrate = currentSource { return true }
        return isLocalSource
    }

    /// One-press repair.
    ///
    /// **On what is picked** (a set in any browser column, else the row
    /// highlighted in the focused one: all of that album, everything by that
    /// artist, `tracksToRepair`): re-read every one of those tracks' files, fill blank tags from it, then look the release up
    /// online and offer the differences for review — the user picks which
    /// fields to overwrite. The local read runs first on purpose: filling
    /// blanks from the file's own tags gives the lookup better search terms
    /// than an empty crate row would.
    ///
    /// **With nothing picked, or `wholeSource`**: the whole source, but only tracks whose number
    /// is missing OR duplicated within its album (an album of all "11"s is as
    /// broken as one with blanks) — probing an entire library on every press is
    /// too slow, and looking every album up online would hammer the services.
    /// This path stays local-only and never writes to the audio files. There is
    /// nearly always a highlighted row, so the key's right-click menu offers it.
    func repairMissingMetadata(wholeSource: Bool = false) {
        guard canRepairMetadata, !isRepairingMetadata else { return }
        guard !refuseWhileLibraryDisconnected() else { return }
        heldRepairConflicts = []
        heldFixTagsReport = nil

        // Duplicated (disc, track#) within an album — cheap, in-memory, over the
        // whole index. Selected tracks live in this index, so their dup status
        // (used by the filename-inference below) is captured here regardless of
        // scope.
        var duplicatedIDs: Set<UUID> = []
        for artist in index.artists {
            for album in artist.albums {
                duplicatedIDs.formUnion(MetadataRepairPlanner.duplicatedNumberTrackIDs(in: album.tracks))
            }
        }

        let picked = wholeSource ? nil : tracksToRepair()
        let candidates = picked ?? index.allTracks.filter {
            MetadataRepairPlanner.needsRepair($0.metadata) || duplicatedIDs.contains($0.track.id)
        }
        guard !candidates.isEmpty else {
            appAlert = .info(title: "Tags Check Out",
                             message: "Every track in this source has a track number, with no duplicates inside an album.")
            return
        }

        isRepairingMetadata = true
        showOLEDNotice("CHECKING TAGS…")

        let scanner = self.scanner
        let probe = try? MetadataProbeService()
        let dupIDs = duplicatedIDs
        let total = candidates.count
        let scoped = picked != nil

        // Detached: the probes must not touch the main actor at all — the first
        // (sequential, main-inherited) version of this loop froze the app for
        // the whole run on a big crate. Strong self is fine: the view model is
        // app-lifetime and @MainActor (Sendable); it's only touched via
        // MainActor.run.
        metadataRepairTask = Task.detached(priority: .userInitiated) {
            typealias ProbeResult = (track: LoadedTrack, outcome: MetadataRepairOutcome, probed: ConversionMetadata)?
            var repaired: [(id: UUID, outcome: MetadataRepairOutcome)] = []
            var conflictGroups: [MetadataRepairConflictGroup] = []
            var unreadable = 0
            var completed = 0

            func collect(_ result: ProbeResult) async {
                completed += 1
                if completed % 10 == 0 || completed == total {
                    let done = completed
                    await MainActor.run { self.showOLEDNotice("CHECKING TAGS… \(done)/\(total)") }
                }
                guard let result else {
                    unreadable += 1
                    return
                }
                if result.outcome.didFill {
                    repaired.append((result.track.track.id, result.outcome))
                }
                if !result.outcome.conflicts.isEmpty {
                    conflictGroups.append(MetadataRepairConflictGroup(
                        trackID: result.track.track.id,
                        trackTitle: result.track.track.title,
                        fileURL: result.track.track.fileURL,
                        probed: result.probed,
                        conflicts: result.outcome.conflicts
                    ))
                }
            }

            await withTaskGroup(of: ProbeResult.self) { group in
                // ponytail: fixed width 6 — enough to hide ffprobe spawn latency
                // without contending with playback; tune if a huge crate crawls.
                var inFlight = 0
                for track in candidates {
                    // Cancelling stops handing out work; the ≤6 probes already in
                    // flight finish (each is a single ffprobe read) and the group
                    // drains below, so nothing is left dangling.
                    if Task.isCancelled { break }
                    if inFlight >= 6, let done = await group.next() {
                        inFlight -= 1
                        await collect(done)
                    }
                    group.addTask {
                        let url = track.track.fileURL
                        guard let tags = await Self.fileTags(at: url, probe: probe, scanner: scanner) else { return nil }
                        let result = MetadataRepairPlanner.repair(
                            stored: track.metadata,
                            fileTags: tags,
                            fileName: url.deletingPathExtension().lastPathComponent,
                            hasDuplicateNumber: dupIDs.contains(track.track.id)
                        )
                        return (track, result.outcome, result.probed)
                    }
                    inFlight += 1
                }
                for await done in group {
                    await collect(done)
                }
            }

            let cancelled = Task.isCancelled
            let finalRepaired = repaired
            let finalGroups = conflictGroups
            let finalUnreadable = unreadable
            let checked = completed

            // What the online step looks up: the tracks as the library holds
            // them once the blanks are filled. Nil ends the run here.
            let lookup: (tracks: [LoadedTrack], healed: Int)? = await MainActor.run {
                // The drive can go away while the files are being read.
                guard !self.refuseWhileLibraryDisconnected() else {
                    self.isRepairingMetadata = false
                    self.metadataRepairTask = nil
                    return nil
                }
                let filled = self.fillBlankTags(finalRepaired)
                // Cancelled mid-read: the tags healed so far are kept (they're
                // already correct — throwing them away would waste the wait).
                if cancelled {
                    self.finishMetadataRepairCancelled(healedCount: filled.saved ? filled.count : 0, checked: checked)
                    return nil
                }
                if filled.saved {
                    self.showOLEDNotice(filled.count == 0 ? "TAGS CHECKED" : "TAGS REPAIRED")
                }
                guard scoped else {
                    self.isRepairingMetadata = false
                    self.metadataRepairTask = nil
                    self.metadataRepairConflicts = finalGroups
                    // A failed save has already said so.
                    guard filled.saved else { return nil }
                    var lines = ["Checked \(total) track\(total == 1 ? "" : "s") with a missing or duplicated track number."]
                    lines.append(filled.count == 0
                        ? "No fixes found in the files' tags."
                        : "Filled tags on \(filled.count) track\(filled.count == 1 ? "" : "s") from the files.")
                    if finalUnreadable > 0 { lines.append("\(finalUnreadable) file\(finalUnreadable == 1 ? "" : "s") couldn't be read.") }
                    if !finalGroups.isEmpty { lines.append("\(finalGroups.count) track\(finalGroups.count == 1 ? "" : "s") have tags that differ from the files — review them next.") }
                    self.appAlert = .info(title: "Tag Check Complete", message: lines.joined(separator: " "))
                    return nil
                }
                return (self.currentRecords(of: candidates), filled.count)
            }

            guard let lookup else { return }
            await self.matchSelectionOnline(tracks: lookup.tracks, healedCount: lookup.healed,
                                            localConflicts: finalGroups, unreadable: finalUnreadable)
        }
    }

    /// The tracks FIX TAGS looks up, nil when nothing is picked.
    ///
    /// An album or artist row stands for all of it, even while a search shows
    /// only part: half an album matches a release badly. Any other row or set
    /// is what the browser is showing.
    private func tracksToRepair() -> [LoadedTrack]? {
        // The gallery draws records whatever the columns behind it have focused.
        if showArtworkGallery, browser.selection.multiSelection?.ids.isEmpty ?? true {
            return selectedAlbum.flatMap { index.albumOrVersion(id: $0.id) ?? $0 }?.tracks
        }
        guard let picked = browser.selection.pickedRows(focusedColumn: effectiveColumn) else { return nil }
        let isSet = !(browser.selection.multiSelection?.ids.isEmpty ?? true)
        let standsForAll = !isSet && [.artist, .albumArtist, .album].contains(browserView.facets[safe: picked.column])
        var selection = browser.selection
        selection.multiSelection = picked
        let tracks = BrowserCascade.selectedTracks(view: browserView, in: standsForAll ? index : browsedIndex,
                                                   selection: selection, context: facetContext)
        return tracks.isEmpty ? nil : tracks
    }

    /// The tags the file itself carries, or nil when it is missing or can't be
    /// read. Without ffprobe the scanner is the only reader, and what it takes
    /// from the file name is left out.
    nonisolated private static func fileTags(
        at url: URL,
        probe: MetadataProbeService?,
        scanner: LibraryScanService
    ) async -> ConversionMetadata? {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        if let probe {
            return try? await BlockingWork.run { ConversionMetadata.fileTags(of: try probe.probe(url: url)) }
        }
        let scanned = await scanner.reloadTrack(at: url)
        return scanned?.metadata.withoutNameGuesses(fileName: url.deletingPathExtension().lastPathComponent)
    }

    /// Fills the blanks the files answered, on each track as the library holds
    /// it now, so an edit or a move made during the read stays. `saved` is
    /// false when a crate or the index couldn't be written.
    private func fillBlankTags(
        _ repaired: [(id: UUID, outcome: MetadataRepairOutcome)]
    ) -> (count: Int, saved: Bool) {
        guard !repaired.isEmpty else { return (0, true) }
        let current = libraryTracksByID()
        let filled: [LoadedTrack] = repaired.compactMap { entry in
            guard let record = current[entry.id] else { return nil }
            let merged = MetadataRepairPlanner.filling(entry.outcome.filledFields,
                                                       from: entry.outcome.metadata,
                                                       intoBlanksOf: record.metadata)
            return merged == record.metadata ? nil : record.retagged(with: merged)
        }
        return (filled.count, updateTrackURLsInIndex(filled))
    }

    /// `tracks` as the library holds them now; one it no longer holds is kept
    /// as it was.
    func currentRecords(of tracks: [LoadedTrack]) -> [LoadedTrack] {
        let current = libraryTracksByID()
        return tracks.map { current[$0.track.id] ?? $0 }
    }

    /// Stop an in-flight FIX TAGS run. Cooperative, like the conversion queue:
    /// the probe loop stops handing out files (the ≤6 reads already in flight
    /// finish) and the online loop stops between albums, so it ends within about
    /// one file or one lookup rather than instantly.
    func cancelMetadataRepair() {
        guard isRepairingMetadata else { return }
        metadataRepairTask?.cancel()
        showOLEDNotice("STOPPING…")
    }

    /// Common exit for a cancelled run: clear the run state and account for what
    /// it managed to do before stopping, so a cancel never looks like a crash.
    @MainActor
    func finishMetadataRepairCancelled(healedCount: Int, checked: Int) {
        isRepairingMetadata = false
        metadataRepairTask = nil
        showOLEDNotice("TAG CHECK STOPPED")
        var message = "Stopped after checking \(checked) track\(checked == 1 ? "" : "s")."
        if healedCount > 0 {
            message += " The \(healedCount) track\(healedCount == 1 ? "" : "s") already healed from the files were kept."
        }
        appAlert = .info(title: "Tag Check Stopped", message: message)
    }

    /// The online half of FIX TAGS: partition the selection into albums (the
    /// old code collapsed everything into ONE release query — a multi-album
    /// selection got shoehorned into the majority album), look each album up,
    /// and queue the results for sequential review. The local pass's conflicts
    /// wait for that review to end.
    @MainActor
    private func matchSelectionOnline(
        tracks: [LoadedTrack],
        healedCount: Int,
        localConflicts: [MetadataRepairConflictGroup],
        unreadable: Int
    ) async {
        let groups = MetadataMatchService.partitionByAlbum(tracks)
        // ponytail: uncapped — 30 loose singles = 30 sequential lookups
        // (~1s each behind the MusicBrainz throttle); the OLED counter keeps
        // the wait visible rather than mysterious.
        var batches: [AlbumMatchBatch] = []
        var report = FixTagsReport()
        report.unreadableFiles = unreadable
        let activity = beginActivity("Matching tags online…")
        defer { endActivity(activity) }

        for (i, group) in groups.enumerated() {
            // One lookup per album behind a ~1s throttle — a long selection is a
            // long wait, so honour a cancel between albums too.
            if Task.isCancelled {
                finishMetadataRepairCancelled(healedCount: healedCount, checked: tracks.count)
                return
            }
            showOLEDNotice(groups.count == 1
                           ? "MATCHING TAGS…"
                           : "MATCHING TAGS… \(i + 1)/\(groups.count)")
            let label = Self.albumLabel(for: group)
            let result = await matchService.lookUp(for: group)
            // A STOP cuts the requests off, so what came back is no answer.
            if Task.isCancelled {
                finishMetadataRepairCancelled(healedCount: healedCount, checked: tracks.count)
                return
            }
            if let miss = FixTagsReport.Miss(result) {
                report.add(miss, album: label, tracks: group)
            } else {
                batches.append(AlbumMatchBatch(albumLabel: label, tracks: group, matches: result.matches))
            }
        }
        isRepairingMetadata = false
        metadataRepairTask = nil
        heldRepairConflicts = localConflicts
        heldFixTagsReport = report

        guard let first = batches.first else {
            presentFixTagsFollowUp()
            return
        }
        matchFieldChoices = MatchFieldChoices()
        matchQueueProgress = groups.count > 1
            ? MatchQueueProgress(current: 1, total: batches.count)
            : nil
        pendingMatchBatches = Array(batches.dropFirst())
        currentMatchAlbumLabel = first.albumLabel
        currentMatchTracks = first.tracks
        metadataMatches = first.matches
        matchRevision += 1
        showOLEDNotice("MATCH FOUND")
    }

    static func albumLabel(for group: [LoadedTrack]) -> String {
        let album = group.first?.metadata.album ?? group.first?.track.album
        let trimmed = album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        // A file looked up on its own is named, or several would read alike.
        if group.count == 1, let only = group.first { return only.track.fileURL.lastPathComponent }
        return "Unknown Album"
    }

    /// What waited for the match review to end: the tag conflicts first, then,
    /// once that sheet is closed, the albums with nothing to review. Never both
    /// at once.
    func presentFixTagsFollowUp() {
        guard metadataMatches.isEmpty else { return }
        if !heldRepairConflicts.isEmpty {
            let groups = heldRepairConflicts
            heldRepairConflicts = []
            metadataRepairConflicts = groups
            return
        }
        // A write still running has its own outcome to add; `finishTagWrite`
        // comes back here.
        guard metadataRepairConflicts.isEmpty, tagWritesRunning == 0, let report = heldFixTagsReport else { return }
        heldFixTagsReport = nil
        presentFixTagsReport(report)
    }

    func presentFixTagsReport(_ report: FixTagsReport) {
        guard !report.isEmpty else { return }
        let groups = report.deepScanGroups
        guard !groups.isEmpty else {
            appAlert = .info(title: report.title, message: report.message)
            return
        }
        appAlert = .actionable(title: report.title, message: report.message, actionTitle: "Deep Scan") { [weak self] in
            self?.deepScan(groups)
        }
    }

    /// Pop the next album's matches into the sheet, or wrap up the queue.
    func advanceMatchQueue() {
        abandonSheetDeepScan()
        if let next = pendingMatchBatches.first {
            pendingMatchBatches.removeFirst()
            currentMatchAlbumLabel = next.albumLabel
            currentMatchTracks = next.tracks
            metadataMatches = next.matches
            matchRevision += 1
            if var progress = matchQueueProgress {
                progress.current += 1
                matchQueueProgress = progress
            }
        } else {
            finishMatchQueue()
        }
    }

    /// Closing the sheet abandons the remaining queue — the predictable
    /// escape hatch; SKIP is the per-album pass. The local pass's conflicts go
    /// with it.
    func cancelMatchQueue() {
        pendingMatchBatches = []
        heldRepairConflicts = []
        finishMatchQueue()
    }

    private func finishMatchQueue() {
        abandonSheetDeepScan()
        metadataMatches = []
        currentMatchAlbumLabel = nil
        currentMatchTracks = []
        matchQueueProgress = nil
        matchFieldChoices = MatchFieldChoices()
        matchRevision += 1
        presentFixTagsFollowUp()
    }

    /// Apply a reviewed match: for every track, write just the fields the user
    /// checked. All of the album's files go through ONE batch write — the old
    /// per-track `updateTrackMetadata` loop re-encoded the whole track store and
    /// rebuilt the index once per file, freezing the UI for seconds per APPLY.
    func applyReleaseMatch(_ match: ReleaseMatch, fields: Set<MetadataRepairField>) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let planned = matchUpdates(for: match, fields: fields, in: libraryTracksByID())
        writeReviewedTags(planned.updates, gone: planned.gone)
        advanceMatchQueue()
        guard !planned.updates.isEmpty else { return }
        AppLog.library.notice(
            "Applied \(match.candidate.source.rawValue, privacy: .public) match to \(planned.updates.count) track(s)"
        )
    }

    /// APPLY ALL: this album as reviewed, then every remaining queued album
    /// whose best match is confident enough to write unseen
    /// (`ReleaseMatch.canApplyUnattended`) — one batch write and one index
    /// update instead of a sheet round-trip per album. The ticks here carry over
    /// to every later album (`MatchFieldChoices`).
    ///
    /// Albums under the bar are **kept in the queue** and reviewed as normal —
    /// skipping them silently would leave the user believing the whole run was
    /// applied.
    func applyAllReleaseMatches(startingWith match: ReleaseMatch, fields: Set<MetadataRepairField>) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let current = libraryTracksByID()
        var choices = matchFieldChoices
        choices.review(match, checked: fields)
        var (updates, gone) = matchUpdates(for: match, fields: fields, in: current)

        var deferred: [AlbumMatchBatch] = []
        var appliedAlbums = updates.isEmpty ? 0 : 1
        for batch in pendingMatchBatches {
            guard let best = batch.matches.first else { continue }
            guard best.canApplyUnattended else {
                deferred.append(batch)
                continue
            }
            let planned = matchUpdates(for: best, fields: choices.fields(for: best), in: current)
            gone += planned.gone
            guard !planned.updates.isEmpty else { continue }
            updates += planned.updates
            appliedAlbums += 1
        }

        writeReviewedTags(updates, gone: gone)
        pendingMatchBatches = deferred
        if deferred.isEmpty {
            finishMatchQueue()
        } else {
            // Carry on reviewing the ones that need a human.
            advanceMatchQueue()
            matchFieldChoices = choices
            appAlert = .info(
                title: "Applied \(appliedAlbums) Album\(appliedAlbums == 1 ? "" : "s")",
                message: "\(deferred.count) album\(deferred.count == 1 ? "" : "s") "
                    + "matched too loosely to apply unseen — review \(deferred.count == 1 ? "it" : "them") here."
            )
        }

        guard !updates.isEmpty else { return }
        AppLog.library.notice(
            "Applied queued matches to \(updates.count) track(s) across \(appliedAlbums) album(s), \(deferred.count) held for review"
        )
    }

    /// Writes reviewed changes, and drops what they settle from the conflicts
    /// still waiting. Tracks that had left the library are reported when the
    /// review ends.
    private func writeReviewedTags(
        _ updates: [(track: LoadedTrack, metadata: ConversionMetadata, fields: Set<MetadataRepairField>)],
        gone: Int
    ) {
        if gone > 0 {
            var report = heldFixTagsReport ?? FixTagsReport()
            report.goneTracks += gone
            heldFixTagsReport = report
        }
        guard !updates.isEmpty else { return }
        let written = Dictionary(updates.map { ($0.track.track.id, $0.fields) },
                                 uniquingKeysWith: { $0.union($1) })
        heldRepairConflicts = heldRepairConflicts.compactMap { group in
            var left = group
            left.conflicts = group.conflicts.dropping(written[group.trackID] ?? [])
            return left.conflicts.isEmpty ? nil : left
        }
        updateTracksMetadata(updates)
    }

    /// What a match would write. Each track is read from the library as it
    /// stands, not from the snapshot the proposal captured (it may have been
    /// healed since) or from the source on screen. `gone` counts the tracks the
    /// library no longer holds.
    private func matchUpdates(
        for match: ReleaseMatch,
        fields: Set<MetadataRepairField>,
        in byID: [UUID: LoadedTrack]
    ) -> (updates: [(track: LoadedTrack, metadata: ConversionMetadata, fields: Set<MetadataRepairField>)], gone: Int) {
        var gone = 0
        let updates: [(track: LoadedTrack, metadata: ConversionMetadata, fields: Set<MetadataRepairField>)] =
            match.trackProposals.compactMap { proposal in
                let chosen = proposal.changedFields.filter { fields.contains($0) }
                guard !chosen.isEmpty else { return nil }
                guard let track = byID[proposal.trackID] else {
                    gone += 1
                    return nil
                }
                let merged = MetadataRepairPlanner.adopt(chosen, from: proposal.proposed, into: track.metadata)
                guard merged != track.metadata else { return nil }
                return (track, merged, Set(chosen))
            }
        return (updates, gone)
    }

    /// Batch tag write: every ffmpeg rewrite runs on the serial tag-write queue
    /// with OLED progress, then crates/store/index update ONCE at the end via
    /// `updateTrackURLsInIndex` — the per-track path pays a full store re-encode
    /// plus index rebuild per file, which locks the UI at library size.
    ///
    /// Each file is handed only the `fields` named for it (`TagFieldWrite`).
    func updateTracksMetadata(
        _ updates: [(track: LoadedTrack, metadata: ConversionMetadata, fields: Set<MetadataRepairField>)]
    ) {
        let files = stagingCDEdits(updates.map { ($0.track, $0.metadata) })
        guard !files.isEmpty else { return }
        guard !refuseWhileLibraryDisconnected(), !refuseDuringFirmwareRun(files.map(\.track), "Edit tags") else { return }
        guard let editor = metadataEditor else { return }

        let fieldsByID = Dictionary(updates.map { ($0.track.track.id, $0.fields) },
                                    uniquingKeysWith: { $0.union($1) })
        let items = files.map {
            TagWriteBatch.Item(track: $0.track, reviewed: $0.metadata, fields: fieldsByID[$0.track.track.id] ?? [])
        }
        // Keep-organised decision up front so the queue hop below doesn't touch
        // main-actor state — same rule as the single-track path.
        // As in updateTrackMetadata: only the album-artist layout follows the tags.
        let organiseFolder: URL? = prefs.keepLibraryOrganised && prefs.organiseByAlbumArtist ? managedLibraryFolderURL : nil
        let organiseByAlbumArtist = prefs.organiseByAlbumArtist
        let probe = try? MetadataProbeService()
        let stop = tagWriteStop
        let total = items.count

        showOLEDNotice(total == 1 ? "SAVING…" : "SAVING… 0/\(total)")
        tagWritesRunning += 1
        LibraryViewModel.tagWriteQueue.async { [weak self] in
            let outcome = TagWriteBatch.run(
                items,
                readTags: { url in
                    guard let probe else { throw MetadataProbeError.executableMissing(URL(fileURLWithPath: "ffprobe")) }
                    return ConversionMetadata.fileTags(of: try probe.probe(url: url))
                },
                write: { try editor.writeMetadata(to: $0, metadata: $1) },
                shouldStop: { stop.isStopped },
                progress: { done in
                    guard total > 1 else { return }
                    DispatchQueue.main.async { self?.showOLEDNotice("SAVING… \(done)/\(total)") }
                }
            )
            DispatchQueue.main.async {
                self?.finishBatchTagWrite(outcome,
                                          organiseFolder: organiseFolder,
                                          organiseByAlbumArtist: organiseByAlbumArtist)
            }
        }
    }

    private func finishBatchTagWrite(
        _ outcome: TagWriteBatch.Outcome,
        organiseFolder: URL?,
        organiseByAlbumArtist: Bool
    ) {
        let current = libraryTracksByID()
        let written = outcome.written.map { $0.applied(to: current[$0.track.track.id] ?? $0.track) }

        func wrapUp(_ tracks: [LoadedTrack], _ failures: [String]) {
            defer { finishTagWrite() }
            // A failed save has already said so; nothing here may cover it.
            guard updateTrackURLsInIndex(tracks) else {
                if metadataMatches.isEmpty { heldFixTagsReport = nil }
                return
            }
            showOLEDNotice(failures.isEmpty ? "TAGS SAVED" : "SAVED WITH ERRORS")
            guard let report = outcome.report(failures: failures) else { return }
            // One alert would replace the other, so they go out together.
            if heldFixTagsReport != nil {
                heldFixTagsReport?.writeNotes.append(report.message)
                return
            }
            appAlert = failures.isEmpty
                ? .info(title: report.title, message: report.message)
                : .error(title: report.title, message: report.message)
        }

        // Only files already inside the managed library get re-organised —
        // mirrors updateTrackMetadata's per-track decision.
        guard let libURL = organiseFolder else { return wrapUp(written, outcome.failures) }
        let inside = written.filter { FolderContainment.contains($0.track.fileURL, in: libURL) }
        guard !inside.isEmpty else { return wrapUp(written, outcome.failures) }
        let outside = written.filter { !FolderContainment.contains($0.track.fileURL, in: libURL) }

        Task {
            let result = await LibraryOrganizerService().organizeReportingFailures(
                tracks: inside,
                destinationFolder: libURL,
                copyOnly: false,
                organiseByAlbumArtist: organiseByAlbumArtist
            )
            await MainActor.run { wrapUp(outside + result.tracks, outcome.failures + result.failures) }
        }
    }

    /// One tag write has landed in the files and the index. A quit that was
    /// waiting for the last one may go.
    func finishTagWrite() {
        tagWritesRunning = max(0, tagWritesRunning - 1)
        guard tagWritesRunning == 0 else { return }
        if let resume = onTagWritesFinished {
            onTagWritesFinished = nil
            resume()
        } else {
            presentFixTagsFollowUp()
        }
    }

    /// Apply the review sheet's decisions: for each group, adopt the chosen
    /// conflict fields from the file's tags into the stored metadata. Closing
    /// the sheet (`metadataRepairConflicts` emptied) is what lets the run's
    /// report through, so the save comes first.
    func resolveMetadataRepairConflicts(_ chosen: [UUID: [MetadataRepairField]]) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let current = libraryTracksByID()
        var updated: [LoadedTrack] = []
        var gone = 0

        for group in metadataRepairConflicts {
            guard let fields = chosen[group.trackID], !fields.isEmpty else { continue }
            guard let track = current[group.trackID] else {
                gone += 1
                continue
            }
            let merged = MetadataRepairPlanner.adopt(fields, from: group.probed, into: track.metadata)
            updated.append(track.retagged(with: merged))
        }

        if gone > 0 {
            var report = heldFixTagsReport ?? FixTagsReport()
            report.goneTracks += gone
            heldFixTagsReport = report
        }
        if !updated.isEmpty {
            if updateTrackURLsInIndex(updated) {
                showOLEDNotice("TAGS UPDATED")
            } else {
                // The failed save has said so; the report would cover it.
                heldFixTagsReport = nil
            }
        }
        metadataRepairConflicts = []
    }
}
