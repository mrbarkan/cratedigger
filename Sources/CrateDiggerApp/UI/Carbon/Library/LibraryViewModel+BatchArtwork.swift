import AppKit
import CryptoKit
import CrateDiggerCore
import Foundation

/// Batch cover fetch: pick the best iTunes match per album by metadata, write a
/// device-ready cover into the album folder, and rebuild the indexes **once**.
///
/// For people who want covers everywhere without curating each one. Detailed
/// per-album search stays available in the Inspector's ART tab afterwards.
@MainActor
extension LibraryViewModel {

    /// Long edge of the written cover. 600px baseline JPEG is what legacy players
    /// and Rockbox can read, so the art is device-ready as written — no second
    /// pass needed before a transfer.
    private static let batchCoverMaxDimension = 600
    /// The library-repair pass isn't writing for a player, it's writing for the
    /// album folder — so it keeps whatever it finds. Well above what iTunes or
    /// Deezer ever return, i.e. a cap that never actually shrinks anything.
    private static let libraryCoverMaxDimension = 3000
    /// Matches the per-file cap in `embedCoverIntoTracksInBackground`, and keeps
    /// us from hammering iTunes.
    private static let batchCoverConcurrency = 4

    /// One album to fetch for: its folder, and its tracks captured up front.
    ///
    /// Captured rather than re-looked-up by id: version-group members aren't
    /// addressable via `index.album(id:)`, and the index is rebuilt underneath us
    /// at the end anyway.
    private struct CoverTarget: Sendable {
        let albumID: String
        let artistName: String
        let albumTitle: String
        let folder: URL
        let trackURLs: [URL]
        let embeddedLongEdge: Int?
        /// The booklet's front picture, whose size still has to be read off disk.
        let coverFileURL: URL?
        /// Longest edge of the art embedded or in the booklet, measured before
        /// the fetch. The folder's own pictures are read again at the write.
        var albumLongEdge: Int?
    }

    /// Why a run left albums alone.
    private struct CoverSkips: Sendable {
        var streamed = 0
        var discOrDevice = 0
        var unreachable = 0
        var sharedFolder = 0
        var unnamed = 0
        var unreadable = 0

        var lines: [String] {
            [
                (sharedFolder, "In a folder with other albums, where one cover.jpg would show on all of them. Give each album its own folder"),
                (unnamed, "With no artist or album name. Run Fix Tags first"),
                (unreadable, "With a cover picture that can't be read. Replace or remove it, then try again"),
                (unreachable, "On a disconnected drive, or the folder has moved. Reconnect or relocate it"),
                (discOrDevice, "On a disc or a device, where covers can't be added here. For a device, use FIX ART"),
                (streamed, "Streamed from a server, with no folder to write to")
            ]
            .filter { $0.0 > 0 }
            .map { "\($0.1): \($0.0)." }
        }
    }

    /// Which albums a cover run is for.
    enum CoverFetchPolicy {
        /// Albums with no cover at all.
        case missingOnly
        /// Also albums whose best cover is a thumbnail.
        case missingOrLowResolution
    }

    func searchAndAddCovers(for albums: [Album], policy: CoverFetchPolicy = .missingOnly) {
        guard !refuseWhileLibraryDisconnected() else { return }
        guard !isFetchingCovers else {
            showOLEDNotice("STILL FETCHING COVERS")
            return
        }
        // Flatten version groups to their member pressings — a group has no folder
        // of its own to write into; each pressing does.
        let pressings = albums.flatMap { $0.versions ?? [$0] }
        var skips = CoverSkips()
        let candidates: [CoverTarget] = pressings.compactMap { album in
            guard let first = album.tracks.first?.track.fileURL else { return nil }
            guard first.isFileURL else {
                skips.streamed += 1
                return nil
            }
            // A disc cannot be written, and a device only through its write door.
            guard !isOnDiscOrDevice(first) else {
                skips.discOrDevice += 1
                return nil
            }
            return CoverTarget(
                albumID: album.id,
                artistName: album.artistName,
                albumTitle: album.title,
                folder: first.deletingLastPathComponent(),
                trackURLs: album.tracks.map(\.track.fileURL),
                embeddedLongEdge: album.tracks.compactMap(\.track.artworkDimensions).map(\.longEdge).max(),
                coverFileURL: album.booklet?.frontCoverURL
            )
        }
        // Whether a folder is one album's own is judged against everything filed
        // there, not only the albums asked about.
        let library = allCratesTracks() + prepCrateTracks + pressings.flatMap(\.tracks)

        isFetchingCovers = true
        // Measuring means a header read per picture, too many for the main actor.
        let activity = beginActivity("Checking artwork…")
        Task.detached(priority: .userInitiated) { [skips] in
            let (targets, skips) = Self.coverTargets(candidates, policy: policy, library: library, skips: skips)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.endActivity(activity)
                self.run(targets: targets, policy: policy, skips: skips)
            }
        }
    }

    private func isOnDiscOrDevice(_ url: URL) -> Bool {
        MountedDevice.containing(url, in: mountedDevices) != nil
            || mountedCDs.contains { url.path.hasPrefix($0.volumeURL.path + "/") }
    }

    /// The candidates that need a cover and may be given one in their folder.
    private nonisolated static func coverTargets(
        _ candidates: [CoverTarget], policy: CoverFetchPolicy, library: [LoadedTrack], skips: CoverSkips
    ) -> ([CoverTarget], CoverSkips) {
        var skips = skips
        var targets: [CoverTarget] = []
        let shared = AlbumFolderCover.sharedFolders(in: library)
        for var target in candidates {
            if policy == .missingOnly, target.embeddedLongEdge != nil || target.coverFileURL != nil { continue }
            guard FileManager.default.fileExists(atPath: target.folder.path) else {
                skips.unreachable += 1
                continue
            }
            let booklet = target.coverFileURL.flatMap { ArtworkQuality.pixelSize(ofImageAt: $0)?.longEdge }
            target.albumLongEdge = [target.embeddedLongEdge, booklet].compactMap { $0 }.max()
            let inFolder = AlbumFolderCover.existing(in: target.folder)
            switch policy {
            case .missingOnly:
                if inFolder.longEdge != nil { continue }
            case .missingOrLowResolution:
                let edges = [target.albumLongEdge ?? 0, inFolder.longEdge ?? 0]
                guard ArtworkQuality.verdict(longEdges: edges).needsWork else { continue }
            }
            if inFolder.hasUnreadable {
                skips.unreadable += 1
            } else if AlbumFolderCover.isPlaceholder(artist: target.artistName, album: target.albumTitle) {
                skips.unnamed += 1
            } else if shared.contains(target.folder.standardizedFileURL.path) {
                skips.sharedFolder += 1
            } else {
                targets.append(target)
            }
        }
        return (targets, skips)
    }

    private enum CoverFetch: Sendable {
        case written(ArtworkAsset, replaced: Bool)
        /// No match, or nothing larger than what the album has.
        case noneBetter
        case failed
    }

    private func run(targets: [CoverTarget], policy: CoverFetchPolicy, skips: CoverSkips) {
        guard !targets.isEmpty else {
            isFetchingCovers = false
            let fine = policy == .missingOnly
                ? "Every album you selected already has a cover. If one doesn't show, rescan its folder."
                : "Every album already has artwork of at least \(ArtworkQuality.minimumLongEdge) px."
            appAlert = .info(title: "Nothing to do",
                             message: skips.lines.isEmpty ? fine : skips.lines.joined(separator: "\n"))
            return
        }

        for target in targets { albumsFetchingArtwork.insert(target.albumID) }

        let service = remoteArtworkService
        let concurrency = Self.batchCoverConcurrency
        // The library-repair pass keeps what it finds; a selection's covers are
        // written device-ready.
        let maxDimension = policy == .missingOnly ? Self.batchCoverMaxDimension : Self.libraryCoverMaxDimension

        // @MainActor on the Task: `found` and albumsFetchingArtwork are then
        // plain main-actor state, with no inout-across-await or sendability
        // puzzle to solve.
        Task { @MainActor [weak self] in
            var found: [(target: CoverTarget, asset: ArtworkAsset)] = []
            var replaced = 0
            var noneBetter = 0
            var failed = 0

            // Chunked rather than a sliding window: one barrier per chunk costs a
            // little throughput on a network-bound batch and buys a loop anyone
            // can read at 3am.
            var start = 0
            while start < targets.count {
                let chunk = Array(targets[start..<min(start + concurrency, targets.count)])
                start += concurrency

                let results = await withTaskGroup(
                    of: (CoverTarget, CoverFetch).self
                ) { group -> [(CoverTarget, CoverFetch)] in
                    for target in chunk {
                        group.addTask {
                            (target, await Self.fetchAndWriteCover(
                                target: target, service: service,
                                maxDimension: maxDimension, onlyWhereNone: policy == .missingOnly
                            ))
                        }
                    }
                    var collected: [(CoverTarget, CoverFetch)] = []
                    for await result in group { collected.append(result) }
                    return collected
                }

                for (target, result) in results {
                    self?.albumsFetchingArtwork.remove(target.albumID)
                    switch result {
                    case .written(let asset, let didReplace):
                        found.append((target, asset))
                        if didReplace { replaced += 1 }
                    case .noneBetter:
                        noneBetter += 1
                    case .failed:
                        failed += 1
                    }
                }
            }

            guard let self else { return }
            self.isFetchingCovers = false
            self.applyBatchCovers(found)

            var lines: [String] = []
            if replaced > 0 {
                lines.append("Older cover.jpg files replaced and moved to the Trash: \(replaced).")
            }
            if noneBetter > 0 {
                lines.append("No better cover found: \(noneBetter). Try Search Online in the ART tab.")
            }
            if failed > 0 {
                lines.append("Could not be fetched or saved: \(failed). Check your connection and that the folders can be written to, then try again.")
            }
            lines += skips.lines
            let matched = found.count
            self.appAlert = .info(
                title: matched == 0 ? "No covers added" : "Added \(matched) cover\(matched == 1 ? "" : "s")",
                message: lines.isEmpty ? "Every album matched." : lines.joined(separator: "\n")
            )
        }
    }

    /// Off the main actor: match, downscale, write `cover.jpg` + manifest.
    /// Failures are counted, not alerted one by one.
    private nonisolated static func fetchAndWriteCover(
        target: CoverTarget,
        service: RemoteArtworkService,
        maxDimension: Int,
        onlyWhereNone: Bool
    ) async -> CoverFetch {
        do {
            // Nobody sees the picture before it is written, so the hit has to be
            // the album asked for.
            let remote = try await service.fetchArtwork(
                artist: target.artistName, album: target.albumTitle, requireMatch: true)
            let sized = try ArtworkService().prepareCompatibleArtwork(
                asset: remote, profile: .generic, maxDimension: maxDimension
            )
            guard !sized.data.isEmpty else { return .noneBetter }

            let result = try AlbumFolderCover.write(
                sized.data, longEdge: sized.dimensions.longEdge, into: target.folder,
                albumLongEdge: target.albumLongEdge, onlyWhereNone: onlyWhereNone,
                moveToTrash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
            guard result != .kept else { return .noneBetter }

            var manifest = ArtworkManifest.load(from: target.folder) ?? ArtworkManifest()
            manifest.roles["cover.jpg"] = .cover
            try? manifest.save(to: target.folder)

            // Re-hash the bytes we actually wrote — prepareCompatibleArtwork
            // re-encodes, so the remote asset's hash no longer addresses them.
            let hash = SHA256.hash(data: sized.data).compactMap { String(format: "%02x", $0) }.joined()
            return .written(ArtworkAsset(
                source: .folderImage,
                hash: hash,
                dimensions: sized.dimensions,
                data: sized.data
            ), replaced: result == .replaced)
        } catch RemoteArtworkService.FetchError.noResults {
            return .noneBetter
        } catch {
            AppLog.library.warning(
                "Batch cover fetch failed for \(target.albumTitle): \(String(describing: error))"
            )
            return .failed
        }
    }

    /// Rebuild the indexes **once** for the whole batch.
    ///
    /// Rebuilding all three indexes per album would freeze the app for a hundred
    /// albums at 14k tracks.
    /// The actual index rewrite lives in `applyFolderCovers` back in
    /// LibraryViewModel.swift: `index`/`localIndex` are `private(set)`, writable
    /// only from the file that declares them.
    private func applyBatchCovers(_ found: [(target: CoverTarget, asset: ArtworkAsset)]) {
        guard !found.isEmpty else { return }

        var assetByPath: [String: ArtworkAsset] = [:]
        for (target, asset) in found {
            artworkService.ingest(asset)
            indexDiskCache.invalidate(albumFolderPath: target.folder.path,
                                      filePaths: target.trackURLs.map(\.path))
            for url in target.trackURLs { assetByPath[TrackStore.key(for: url)] = asset }
        }

        applyFolderCovers(assetByPath)

        // Fixed albums leave the audit list, so FIX ALL does not fetch them again.
        let fixed = Set(found.map(\.target.albumID))
        artworkAudit.removeAll { fixed.contains($0.id) }
        artworkAuditAlbums.removeAll { fixed.contains($0.id) }
    }
}

/// One flagged album in the artwork audit.
struct ArtworkAuditRow: Identifiable, Sendable, Equatable {
    let id: String
    let artist: String
    let title: String
    /// Longest edge of the best cover the album has, nil when it has none.
    let longEdge: Int?
    let verdict: ArtworkQuality.Verdict

    var sizeLabel: String {
        guard let longEdge else { return "none" }
        return "\(longEdge) px"
    }
}

// MARK: - Library-wide artwork audit

@MainActor
extension LibraryViewModel {

    /// Sweep every crate for albums with no cover, or a cover too small to look
    /// at. Reads image headers only, off the main actor.
    func auditLibraryArtwork() {
        guard !isAuditingArtwork else { return }
        isAuditingArtwork = true

        let albums = allCratesIndex().artists.flatMap(\.albums).flatMap { $0.versions ?? [$0] }
        // Only what the probe needs, so nothing non-Sendable crosses over.
        let probes: [(id: String, folder: URL?, coverURL: URL?, embedded: Int?)] = albums.map { album in
            (album.id,
             album.tracks.first?.track.fileURL.deletingLastPathComponent(),
             album.booklet?.frontCoverURL,
             album.tracks.compactMap(\.track.artworkDimensions).map(\.longEdge).max())
        }

        Task.detached(priority: .utility) {
            let best: [String: Int] = probes.reduce(into: [:]) { result, probe in
                // Nothing to look at, or to fix: its drive is out, or it moved.
                guard let folder = probe.folder,
                      FileManager.default.fileExists(atPath: folder.path) else { return }
                let booklet = probe.coverURL.flatMap { ArtworkQuality.pixelSize(ofImageAt: $0)?.longEdge }
                result[probe.id] = [probe.embedded, booklet, AlbumFolderCover.existing(in: folder).longEdge]
                    .compactMap { $0 }.max() ?? 0
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                var rows: [ArtworkAuditRow] = []
                var flagged: [Album] = []
                for album in albums {
                    guard let edge = best[album.id] else { continue }
                    let verdict = ArtworkQuality.verdict(longEdges: [edge])
                    guard verdict.needsWork else { continue }
                    rows.append(ArtworkAuditRow(id: album.id,
                                                artist: album.artistName,
                                                title: album.title,
                                                longEdge: edge > 0 ? edge : nil,
                                                verdict: verdict))
                    flagged.append(album)
                }
                // Worst first: the albums with nothing at all are the ones you
                // actually notice in the browser.
                let order: [ArtworkQuality.Verdict: Int] = [.missing: 0, .lowResolution: 1, .adequate: 2]
                self.artworkAudit = rows.sorted {
                    if $0.verdict != $1.verdict {
                        return (order[$0.verdict] ?? 2) < (order[$1.verdict] ?? 2)
                    }
                    return ($0.longEdge ?? 0) < ($1.longEdge ?? 0)
                }
                self.artworkAuditAlbums = flagged
                self.isAuditingArtwork = false
            }
        }
    }

    /// Fetch a better cover for every album the audit flagged.
    func fixAuditedArtwork() {
        searchAndAddCovers(for: artworkAuditAlbums, policy: .missingOrLowResolution)
    }
}
