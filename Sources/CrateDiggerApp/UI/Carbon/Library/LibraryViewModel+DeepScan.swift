import Foundation
import CrateDiggerCore

// MARK: - DEEP SCAN (identify by audio)

/// FIX TAGS searches with the tags a file already has, which is no help at all
/// when those tags are blank or belong to a different record. DEEP SCAN is the
/// way through: fingerprint the audio, ask AcoustID what it is, and offer the
/// answer through the same review sheet.
///
/// It is never automatic. Fingerprinting decodes every file, so it runs when
/// the user presses for it — from the match sheet when the proposed release
/// looks wrong, or from the alert that says nothing matched by name.
extension LibraryViewModel {

    /// fpcalc, or nil when it isn't installed.
    private var fingerprintTool: URL? {
        ExternalToolLocator().resolveOptional(.fpcalc)?.url
    }

    var canDeepScan: Bool { fingerprintTool != nil }

    /// DEEP SCAN in the review sheet: listen to the album under review and put
    /// what the audio says at the top of the same candidate list.
    func deepScanCurrentAlbum() {
        runDeepScan(groups: [currentMatchTracks], fromSheet: true)
    }

    /// DEEP SCAN from the alert after a run: listen to the albums no name
    /// matched.
    func deepScan(_ groups: [[LoadedTrack]]) {
        runDeepScan(groups: groups, fromSheet: false)
    }

    /// Ends a scan started from the review sheet when its album leaves the
    /// sheet. The run state is cleared here rather than when the task unwinds,
    /// so the next album's DEEP SCAN key is live at once; the abandoned task
    /// sees that the review has moved on and touches nothing.
    func abandonSheetDeepScan() {
        guard sheetDeepScanRevision != nil else { return }
        sheetDeepScanRevision = nil
        metadataRepairTask?.cancel()
        metadataRepairTask = nil
        isRepairingMetadata = false
    }

    private func runDeepScan(groups: [[LoadedTrack]], fromSheet: Bool) {
        guard !isRepairingMetadata else { return }
        guard !refuseWhileLibraryDisconnected() else { return }

        guard let fpcalc = fingerprintTool else {
            appAlert = .info(
                title: "Deep Scan Unavailable",
                message: "CrateDigger identifies audio with fpcalc and couldn't find it. "
                    + "Reinstalling CrateDigger restores the bundled copy, or install it "
                    + "yourself with \"brew install chromaprint\"."
            )
            return
        }

        guard AcoustIDClient.applicationKey != AcoustIDClient.placeholderKey else {
            appAlert = acoustIDKeyAlert
            return
        }

        // The files may have moved since the lookup that listed them.
        let current = libraryTracksByID()
        let albums = groups.filter { !$0.isEmpty }.map { $0.map { current[$0.track.id] ?? $0 } }
        guard !albums.isEmpty else { return }

        isRepairingMetadata = true
        showOLEDNotice("LISTENING…")
        let activity = beginActivity("Identifying audio…")
        let service = FingerprintMatchService(fpcalcURL: fpcalc)
        // The sheet's album is the one under review while this stays current.
        let revision: Int? = fromSheet ? matchRevision : nil
        sheetDeepScanRevision = revision

        // Not detached: everything expensive already leaves the cooperative pool
        // on its own (fpcalc through BlockingWork, the lookups through URLSession),
        // so a main-actor task costs nothing and keeps LoadedTrack off the
        // Sendable-crossing path. Strong self, as elsewhere in this file: the
        // view model is app-lifetime.
        metadataRepairTask = Task {
            var found: [AlbumMatchBatch] = []
            var report = FixTagsReport()
            var refusal: AcoustIDError?

            for (albumIndex, album) in albums.enumerated() {
                if Task.isCancelled { break }
                let label = Self.albumLabel(for: album)
                // Once AcoustID refuses, the next album would fare no better.
                if refusal != nil {
                    report.add(.notListened, album: label, tracks: album)
                    continue
                }
                let result = await service.match(for: album) { done, total in
                    let text = albums.count == 1
                        ? "LISTENING… \(done)/\(total)"
                        : "LISTENING… \(albumIndex + 1)/\(albums.count) · \(done)/\(total)"
                    Task { @MainActor in self.showOLEDNotice(text) }
                }
                if Task.isCancelled { break }
                refusal = result.serviceError
                if let miss = FixTagsReport.Miss(result) {
                    report.add(miss, album: label, tracks: album)
                } else {
                    found.append(AlbumMatchBatch(albumLabel: label, tracks: album, matches: result.matches))
                }
            }

            let wasCancelled = Task.isCancelled
            self.finishDeepScan(
                found,
                report: report,
                sheetRevision: revision,
                cancelled: wasCancelled,
                refusal: refusal,
                activity: activity
            )
        }
    }

    /// One message for both ways the key can be wrong: never set, or set to
    /// something AcoustID won't accept. Names the actual fix, because "invalid
    /// API key" is not something a user can act on.
    private var acoustIDKeyAlert: AppAlert {
        .info(
            title: "Deep Scan Not Configured",
            message: "This build has no valid AcoustID application key, so audio lookups are refused "
                + "before they start. Nothing was changed. Register an application at "
                + "acoustid.org/new-application and put its key in AcoustIDClient.applicationKey. "
                + "The account key on acoustid.org/api-key is a different string and will not work here."
        )
    }

    @MainActor
    private func finishDeepScan(
        _ found: [AlbumMatchBatch],
        report: FixTagsReport,
        sheetRevision: Int?,
        cancelled: Bool,
        refusal: AcoustIDError?,
        activity: UUID
    ) {
        endActivity(activity)
        // Its album has left the sheet: nothing here is wanted any more, and
        // the run state may already belong to another run.
        if let sheetRevision, sheetRevision != matchRevision { return }
        isRepairingMetadata = false
        metadataRepairTask = nil
        sheetDeepScanRevision = nil

        guard !cancelled else {
            showOLEDNotice("DEEP SCAN STOPPED")
            return
        }

        // Never let a refusal read as "your record isn't in the database". It
        // isn't about the record at all.
        if let refusal, refusal.isInvalidKey {
            showOLEDNotice("DEEP SCAN REFUSED")
            appAlert = acoustIDKeyAlert
            return
        }

        guard let first = found.first else {
            if let refusal {
                showOLEDNotice("DEEP SCAN REFUSED")
                appAlert = .info(
                    title: "Deep Scan Unavailable",
                    message: "\(refusal.localizedDescription). Nothing was changed. \(report.message)"
                )
                return
            }
            showOLEDNotice("NO AUDIO MATCH")
            if sheetRevision != nil, let miss = report.albums.first?.miss, case .alreadyCorrect(let release) = miss {
                appAlert = .info(
                    title: "Audio Confirms Your Tags",
                    message: "The audio confirms the current tags: they already match \(release). "
                        + "The matches found by name are still in the review."
                )
            } else {
                presentFixTagsReport(report)
            }
            return
        }

        if sheetRevision != nil {
            // The audio's answer leads; the text matches stay behind it in the
            // pager, because a fingerprint can still land on the wrong pressing
            // of the right record and the user may prefer one of the others.
            let audioIDs = Set(first.matches.map(\.id))
            metadataMatches = first.matches + metadataMatches.filter { !audioIDs.contains($0.id) }
            currentMatchTracks = first.tracks
        } else {
            heldFixTagsReport = report
            matchFieldChoices = MatchFieldChoices()
            pendingMatchBatches = Array(found.dropFirst())
            matchQueueProgress = found.count > 1 ? MatchQueueProgress(current: 1, total: found.count) : nil
            currentMatchAlbumLabel = first.albumLabel
            currentMatchTracks = first.tracks
            metadataMatches = first.matches
        }

        matchRevision += 1
        showOLEDNotice("AUDIO MATCH")
        if let refusal {
            appAlert = .info(
                title: "Deep Scan Stopped Early",
                message: "\(refusal.localizedDescription). What it had already identified is in the review, and nothing is written until you apply. "
                    + "Try the rest again later."
            )
        }
        AppLog.library.notice("DEEP SCAN identified \(found.count, privacy: .public) album(s) by audio")
    }
}
