import AppKit
import CrateDiggerCore

/// Missing / offline file handling. Instead of letting playback fail with a
/// dead-end "operation could not be completed", we detect the missing file up
/// front and offer the user something actionable — relocate it, or (only when
/// the volume is actually present) remove it. A disconnected drive is treated
/// as temporary: we never offer to remove those, so an unplugged library can't
/// be purged by accident.
extension LibraryViewModel {

    /// Returns `true` (and presents a prompt) when the track's file is missing,
    /// or on an iPod whose firmware is being changed, so callers can bail out
    /// before attempting playback.
    func presentIfFileMissing(_ track: LoadedTrack) -> Bool {
        let url = track.track.fileURL
        if refuseDuringFirmwareRun([track], "Play music from it") { return true }
        guard url.isFileURL, !FileManager.default.fileExists(atPath: url.path) else { return false }
        presentMissingFile(track)
        return true
    }

    func presentMissingFile(_ track: LoadedTrack) {
        let url = track.track.fileURL
        let name = track.track.title.isEmpty ? url.lastPathComponent : track.track.title
        NSApp.activate(ignoringOtherApps: true)

        // Whole drive offline: the files aren't gone, the drive is unplugged.
        // Offer only "OK" — never "Remove" — so we can't nuke an offline library.
        if let volume = offlineVolumeName(for: url) {
            let alert = NSAlert()
            alert.messageText = "“\(name)” is on a disconnected drive."
            alert.informativeText = "The drive “\(volume)” isn’t connected. Reconnect it and try again.\n\nLast known location:\n\(url.path)"
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }

        // Volume present but the file isn't where we left it: moved or deleted.
        let alert = NSAlert()
        alert.messageText = "Could not locate “\(describe(track)).”"
        alert.informativeText = "The file for this track could not be found. Last known location was \(url.path). Would you like to locate it?"
        alert.addButton(withTitle: "Locate…")            // .alertFirstButtonReturn
        alert.addButton(withTitle: "Remove From Library") // .alertSecondButtonReturn
        alert.addButton(withTitle: "Cancel")              // .alertThirdButtonReturn

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            locateMissingFile(track)
        case .alertSecondButtonReturn:
            removeTrackFromLibrary(track)
        default:
            break
        }
    }

    private func describe(_ track: LoadedTrack) -> String {
        let t = track.track
        let name = t.title.isEmpty ? t.fileURL.lastPathComponent : t.title
        var parts = name
        if !t.artist.isEmpty { parts += " by \(t.artist)" }
        if !t.album.isEmpty { parts += " from \(t.album)" }
        return parts
    }

    /// The name of the `/Volumes/<name>` drive holding `url` when that drive is
    /// not currently mounted; `nil` if the volume is present (or the file lives
    /// on the boot volume, which is always mounted).
    func offlineVolumeName(for url: URL) -> String? {
        guard let volume = volumeName(of: url) else { return nil }
        return FileManager.default.fileExists(atPath: "/Volumes/\(volume)") ? nil : volume
    }

    private func locateMissingFile(_ track: LoadedTrack) {
        guard !refuseWhileLibraryDisconnected() else { return }
        guard let newURL = promptForReplacementFile(track) else { return }
        reattach(track, to: newURL)
        playTrack(id: track.track.withFileURL(newURL).id)
    }

    /// Re-attach one missing track to a file the user located, without playing it.
    /// Used by the Missing Tracks maintenance panel.
    func relinkMissingTrack(_ track: LoadedTrack) {
        guard !refuseWhileLibraryDisconnected() else { return }
        guard let newURL = promptForReplacementFile(track) else { return }
        reattach(track, to: newURL)
        recomputeMissingFiles()
        scanForCleanup()
    }

    private func promptForReplacementFile(_ track: LoadedTrack) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Locate “\(track.track.title.isEmpty ? track.track.fileURL.lastPathComponent : track.track.title)”"
        panel.prompt = "Locate"
        panel.directoryURL = track.track.fileURL.deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    /// Repoint one track's file URL through the staging area, every crate, and the
    /// active index.
    private func reattach(_ track: LoadedTrack, to newURL: URL) {
        let oldURL = track.track.fileURL
        let relocated = LoadedTrack(
            track: track.track.withFileURL(newURL),
            metadata: track.metadata,
            recordMarkers: track.recordMarkers
        )
        dropStagedDuplicates(of: [relocated])
        if let i = prepCrateTracks.firstIndex(where: { $0.track.fileURL.path == oldURL.path }) {
            prepCrateTracks[i] = relocated
        }
        updateTrackURLInIndex(oldURL: oldURL, newTrack: relocated)
        readAudioProperties(of: relocated)
    }

    /// The located file may be another encoding than the one that went missing.
    /// Read in the background, since Locate plays the track at once.
    private func readAudioProperties(of relocated: LoadedTrack) {
        let url = relocated.track.fileURL
        Task { [weak self] in
            guard let self, let fresh = await self.scanner.reloadTrack(at: url) else { return }
            guard !self.libraryLocation.isDisconnected else { return }
            // The record as it is now: a tag edit may have landed meanwhile.
            let path = TrackStore.key(for: url)
            guard let current = self.currentTrackStore().track(path: path)
                ?? self.prepCrateTracks.first(where: { TrackStore.key(for: $0.track.fileURL) == path })
            else { return }
            self.replaceTrackEverywhere(matchingPath: url.path, with: current.takingAudioProperties(of: fresh))
        }
    }

    /// The launch restore stages a moved folder's files where they are now. A
    /// track re-linked to one of them takes the staged entry's place.
    private func dropStagedDuplicates(of relinked: [LoadedTrack]) {
        let duplicates = RelinkMatcher.stagedDuplicates(in: prepCrateTracks, of: relinked)
        guard !duplicates.isEmpty else { return }
        prepCrateTracks.removeAll { duplicates.contains($0.track.id) }
    }

    private func removeTrackFromLibrary(_ track: LoadedTrack) {
        guard !refuseWhileLibraryDisconnected() else { return }
        purgeTracksFromLibraryState(paths: [track.track.fileURL.standardizedFileURL.path])
    }

    /// Drop one missing track's reference from the library (Missing Tracks panel).
    func removeMissingTrack(_ track: LoadedTrack) {
        forgetMissingTracks([track])
    }

    // MARK: - Batch re-attach (locate a moved folder)

    /// Prompt for a folder, then re-attach every missing track whose filename is
    /// found under it (recursively). One pick re-links a whole moved library.
    func relinkMissingTracksFromFolder(_ tracks: [LoadedTrack]) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let missing = tracks.filter {
            $0.track.fileURL.isFileURL
                && !FileManager.default.fileExists(atPath: $0.track.fileURL.path)
        }
        guard !missing.isEmpty else { return }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Locate the folder these files moved to"
        panel.prompt = "Search Here"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let root = panel.url else { return }

        let missingURLs = missing.map { $0.track.fileURL }
        let byOldURL = Dictionary(missing.map { ($0.track.fileURL, $0) }, uniquingKeysWith: { a, _ in a })

        let filed = allCratesTracks().map(\.track.fileURL)
        let library = filed + prepCrateTracks.map(\.track.fileURL)

        Task.detached { [weak self] in
            let candidates = Self.audioFiles(under: root)
            // A file a crate holds for another track is not this one. A path only
            // the Prep Crate holds may be (see `dropStagedDuplicates`).
            let held = filed.filter { FileManager.default.fileExists(atPath: $0.path) }
            let mapping = RelinkMatcher.match(
                missing: missingURLs, candidates: candidates, library: library, held: held)
            var newTracks: [LoadedTrack] = []
            for (old, new) in mapping {
                guard let loaded = byOldURL[old] else { continue }
                newTracks.append(LoadedTrack(
                    track: loaded.track.withFileURL(new),
                    metadata: loaded.metadata,
                    recordMarkers: loaded.recordMarkers
                ))
            }
            // Explicit capture list: `self` (weak) and `newTracks` are mutable
            // vars in this scope; Swift 6 requires immutable captures in
            // concurrently-executing closures.
            await MainActor.run { [weak self, newTracks] in
                guard let self, !self.refuseWhileLibraryDisconnected() else { return }
                let matched = mapping.count
                if matched > 0 {
                    self.dropStagedDuplicates(of: newTracks)
                    for track in newTracks {
                        if let i = self.prepCrateTracks.firstIndex(where: {
                            $0.track.id == track.track.id
                        }) { self.prepCrateTracks[i] = track }
                    }
                    let saved = self.updateTrackURLsInIndex(newTracks)
                    self.scanForCleanup()
                    // A failed save has already said so.
                    guard saved else { return }
                }
                var message = "Re-linked \(matched) of \(missing.count) missing "
                    + "\(missing.count == 1 ? "file" : "files") found under “\(root.lastPathComponent).”"
                if matched < missing.count {
                    message += " For the rest, use Locate… on each track: a file name shared by several tracks is not guessed."
                }
                self.appAlert = .error(title: "Re-Attached", message: message)
            }
        }
    }

    /// Recursively collect audio files under a folder for filename matching.
    private nonisolated static func audioFiles(under root: URL) -> [URL] {
        let exts = LibraryScanService.knownAudioExtensions
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator where exts.contains(url.pathExtension.lowercased()) {
            result.append(url)
        }
        return result
    }

    // MARK: - Missing-file detection (browser badge)

    /// Recompute which library files are gone from disk while their drive is still
    /// mounted. Stats every track in the crates and the Prep Crate off the main thread, then publishes the
    /// path set that drives `isMissing(_:)`. Cheap set lookups keep the browser
    /// stat-free at scroll time.
    func recomputeMissingFiles() {
        let tracks = allCratesTracks() + prepCrateTracks
        let offline = offlineVolumes
        Task.detached { [weak self] in
            var missing = Set<String>()
            for loaded in tracks {
                let url = loaded.track.fileURL
                guard url.isFileURL else { continue }
                // A file on an unplugged drive is "offline", not "missing".
                let components = url.standardizedFileURL.pathComponents
                if components.count >= 3, components[1] == "Volumes", offline.contains(components[2]) {
                    continue
                }
                if !FileManager.default.fileExists(atPath: url.path) {
                    missing.insert(url.standardizedFileURL.path)
                }
            }
            await MainActor.run { [weak self, missing] in self?.missingTrackKeys = missing }
        }
    }

    /// Whether a track's file is missing from disk (drive present, file gone).
    func isMissing(_ track: LoadedTrack) -> Bool {
        guard !missingTrackKeys.isEmpty else { return false }   // fast path
        return missingTrackKeys.contains(track.track.fileURL.standardizedFileURL.path)
    }

    // MARK: - Offline volume tracking

    /// Subscribe to drive mount/unmount so the offline badge, the Sources
    /// "Devices" list and a library kept on an external drive update live.
    func setupVolumeObservers() {
        let center = NSWorkspace.shared.notificationCenter
        // Before an eject, while the library drive can still be read. Handled in
        // the observer itself: a hop to the main actor could run after the drive
        // is gone.
        let copy = libraryIndexCopy
        center.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { [weak self] note in
            // Background artist lookups not yet written, while the drive is there.
            MainActor.assumeIsolated { self?.flushArtistLookupSavesNow() }
            LibraryViewModel.copyLibraryIndexBeforeUnmount(
                volumeURL: note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL, copy: copy)
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    // First: whether the live index or the copy is loaded decides
                    // which tracks the offline badges below are computed from.
                    self?.libraryVolumesChanged()
                    self?.recomputeOfflineVolumes()
                    self?.recomputeMissingFiles()
                    self?.stopWaitingForAnUnpluggedIPod()
                    self?.refreshCDs()
                    self?.refreshDevices()
                    // Files on a drive that just mounted can be asked now.
                    self?.wakeBitDepthBackfill()
                }
            }
        }
        // A change of a device's settings reaches a send that waits in CNVRT.
        // Adding or removing one changes which mounted volumes qualify as
        // devices: re-filter immediately.
        NotificationCenter.default.addObserver(
            forName: PreferencesStore.deviceProfilesDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.followDeviceOfWaitingSend()
                self?.refreshDevices()
            }
        }
    }

    /// Recompute which `/Volumes/<name>` drives referenced by the local library
    /// are not currently mounted. Reads the crates and the Prep Crate, so it's
    /// independent of the visible source; runs only on mount/unmount + at startup.
    func recomputeOfflineVolumes() {
        var referenced = Set<String>()
        for track in allCratesTracks() + prepCrateTracks {
            if let volume = volumeName(of: track.track.fileURL) {
                referenced.insert(volume)
            }
        }
        offlineVolumes = referenced.filter { !FileManager.default.fileExists(atPath: "/Volumes/\($0)") }
    }

    /// Whether a track's file lives on a drive that isn't currently mounted.
    func isOffline(_ track: LoadedTrack) -> Bool {
        guard !offlineVolumes.isEmpty else { return false }   // fast path: nothing offline
        guard let volume = volumeName(of: track.track.fileURL) else { return false }
        return offlineVolumes.contains(volume)
    }

    /// The `/Volumes/<name>` drive a file lives on, or `nil` for the boot volume.
    private func volumeName(of url: URL) -> String? {
        let components = url.standardizedFileURL.pathComponents
        guard components.count >= 3, components[1] == "Volumes" else { return nil }
        return components[2]
    }
}
