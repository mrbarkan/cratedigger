import CrateDiggerCore
import Foundation

/// Track context-menu actions: re-reading tags from disk and replacing a track
/// in place across the Prep Crate and every crate that references it. Also what
/// follows a file that moves and is not a crate.
@MainActor
extension LibraryViewModel {

    /// Replace a track (matched by file path) everywhere it lives — the in-memory
    /// Prep Crate and every crate file — then refresh the active view. Used by tag
    /// edits, marker saves, and Refresh; the path is the stable key. Returns
    /// false when the index could not be saved.
    @discardableResult
    func replaceTrackEverywhere(matchingPath path: String, with updated: LoadedTrack) -> Bool {
        if let i = prepCrateTracks.firstIndex(where: { $0.track.fileURL.path == path }) {
            prepCrateTracks[i] = updated
        }
        var saved = true
        for crateName in availableCrates {
            var tracks = loadCrateTracks(name: crateName)
            var modified = false
            for i in tracks.indices where tracks[i].track.fileURL.path == path {
                tracks[i] = updated
                modified = true
            }
            if modified, !saveCrateTracks(tracks, name: crateName, persistStore: false) { saved = false }
        }
        // A moved file's old key goes only now: each save clears the crate
        // cache, so later crates resolve the old path through the store. It
        // stays if a crate still names it.
        let oldKey = TrackStore.key(for: URL(fileURLWithPath: path))
        if saved, oldKey != TrackStore.key(for: updated.track.fileURL) {
            currentTrackStore().remove(path: oldKey)
        }
        // One store write for the whole pass (the store re-encodes everything
        // it holds on save).
        if !persistTrackStore() { saved = false }
        selectSource(currentSource)
        return saved
    }

    /// Points what names a file by its path, outside the crates, at where the
    /// song is now: the play queue, the convert queue, the stored resume point,
    /// the listening guards, the playlists, and what the app remembers of
    /// files it sent to devices. `moves` maps a `TrackStore.key`
    /// path to the new one; every funnel that changes a path calls this.
    ///
    /// Rereading the playlist on screen is the caller's `selectSource`. Returns
    /// false when a playlist could not be rewritten.
    @discardableResult
    func followMovedFiles(_ moves: [String: String]) -> Bool {
        guard !moves.isEmpty else { return true }
        guard !refuseWhileLibraryDisconnected() else { return false }

        func moved(_ loaded: LoadedTrack) -> LoadedTrack {
            guard let path = moves[TrackStore.key(for: loaded.track.fileURL)] else { return loaded }
            return LoadedTrack(track: loaded.track.withFileURL(URL(fileURLWithPath: path)),
                               metadata: loaded.metadata, recordMarkers: loaded.recordMarkers)
        }
        // The service holds its own copy of the queue, index for index.
        playbackQueue = playbackQueue.map(moved)
        playback.repointQueue(moves)
        convertQueue = convertQueue.map(moved)

        // Or a play or skip of the playing track lands on the path it has left.
        if let playing = listeningTrack, let path = moves[playing.key] {
            listeningTrack = (path, playing.duration)
        }
        if let counted = countedPlayKey, let path = moves[counted] { countedPlayKey = path }

        // Written directly: the live queue is not always the one stored (a
        // stream or a CD plays over it).
        if let data = prefs.playbackSnapshotData,
           var snapshot = try? JSONDecoder().decode(PlaybackSnapshot.self, from: data) {
            snapshot.repoint(moves)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            if let updated = try? encoder.encode(snapshot) {
                lastSavedPlaybackSnapshot = updated
                prefs.playbackSnapshotData = updated
            }
        }

        repointDeviceRecords(moves)

        let failed = playlistService.repointTracks(moves)
        playlists = playlistService.listPlaylists()
        guard failed.isEmpty else {
            let names = failed.map { "“\($0)”" }.joined(separator: ", ")
            appAlert = .error(
                title: "Playlists Not Updated",
                message: "Couldn't update \(names), so it still points at the old files. Check that the CrateDigger Playlists folder in Application Support can be written to and the disk has room, then add those songs to the playlist again.")
            return false
        }
        return true
    }

    /// Re-read a track's tags from disk (context-menu "Refresh Tags"), keeping its
    /// id and any Record Divider markers, and update it everywhere.
    func refreshTrackTags(_ track: LoadedTrack) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let url = track.track.fileURL
        let id = track.track.id
        let markers = track.recordMarkers
        Task { [weak self] in
            guard let self else { return }
            let fresh = await self.scanner.reloadTrack(at: url)
            await MainActor.run {
                guard let fresh else {
                    self.appAlert = .error(title: "Refresh Failed",
                                           message: "Couldn't re-read tags from \(url.lastPathComponent).")
                    return
                }
                let updated = LoadedTrack(track: fresh.track.withID(id),
                                          metadata: fresh.metadata,
                                          recordMarkers: markers)
                guard self.replaceTrackEverywhere(matchingPath: url.path, with: updated) else { return }
                self.appAlert = .info(title: "Tags Refreshed",
                                       message: "Re-read tags for “\(updated.track.title)”.")
            }
        }
    }
}
