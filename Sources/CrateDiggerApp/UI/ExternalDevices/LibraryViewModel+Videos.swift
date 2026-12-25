import AppKit
import CrateDiggerCore
import Foundation
import UniformTypeIdentifiers

/// Videos for an iPod that runs PodBox, or for a folder on the Mac, wired.
/// What a video needs, where it goes and how it is converted is Core's
/// (`Services/Video`); this opens the one sheet all three ways in share
/// (File ▸ Convert Videos…, a device's Send Videos…, videos dropped on a
/// device), builds the door, and runs the list one video at a time. The run
/// uses the conversion channel (`conversionProgress`), so everything that
/// waits for a conversion, Eject included, waits for videos too.
@MainActor
extension LibraryViewModel {
    // MARK: - The ways in

    /// File ▸ Convert Videos…: picks files, or brings back a sheet that was
    /// hidden while it works.
    func convertVideos() {
        chooseVideos(for: nil)
    }

    /// A device's Send Videos….
    func sendVideos(to device: MountedDevice) {
        chooseVideos(for: device)
    }

    /// Files dropped on a device: videos open the sheet, the rest goes where
    /// a drop on the window goes.
    func dropFiles(_ urls: [URL], on device: MountedDevice) {
        let files = urls.filter(\.isFileURL)
        Task {
            let found = await Task.detached(priority: .userInitiated) { VideoFiles.split(files) }.value
            if !found.others.isEmpty { importDroppedURLs(found.others) }
            if !found.videos.isEmpty { showVideos(found.videos, for: device) }
        }
    }

    /// The sheet is working, or has a report nobody has seen.
    var hasVideosUnderWay: Bool { videosSheet.map { !$0.isChoosing } ?? false }

    private func chooseVideos(for device: MountedDevice?) {
        guard !hasVideosUnderWay else {
            videosSheetRequested = true
            return
        }
        guard videoConverter() != nil else { return showVideoToolsMissing() }
        guard let picked = pickVideoFiles() else { return }
        Task {
            let videos = await Task.detached(priority: .userInitiated) { VideoFiles.split(picked).videos }.value
            guard !videos.isEmpty else {
                appAlert = .info(title: "No Videos There",
                                 message: "What you chose holds no video files. Choose videos such as MP4, MKV or MOV, or a folder of them.")
                return
            }
            showVideos(videos, for: device)
        }
    }

    /// The open panel, for the sheet's Add Videos… too. nil when cancelled.
    func pickVideoFiles() -> [URL]? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie] + VideoSourceInfo.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.title = "Choose videos"
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.urls : nil
    }

    private func showVideos(_ urls: [URL], for device: MountedDevice?) {
        if let videosSheet {
            if let device { videosSheet.moveOver(to: device) }
        } else {
            guard let converter = videoConverter() else { return showVideoToolsMissing() }
            videosSheet = VideosSheetModel(library: self, converter: converter, device: device)
        }
        videosSheet?.add(urls)
        videosSheetRequested = true
    }

    // MARK: - Tools

    private func videoConverter() -> VideoConverter? {
        let override = prefs.customFFprobePath.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        guard let ffmpeg = resolvedFfmpegURL(),
              let ffprobe = ExternalToolLocator().resolveOptional(.ffprobe, explicitOverride: override)?.url else { return nil }
        return VideoConverter(ffmpeg: ffmpeg, ffprobe: ffprobe)
    }

    private func showVideoToolsMissing() {
        appAlert = .error(title: "FFmpeg Not Found",
                          message: "Converting videos needs ffmpeg and ffprobe. Install both with Homebrew (brew install ffmpeg), then try again.")
    }

    // MARK: - Where they go

    /// The player as a place for videos. Opening the door writes nothing.
    /// nil when the device has gone or can't show video.
    func videoTarget(for device: MountedDevice) async -> VideoTarget? {
        guard mountedDevices.contains(device), capabilities(for: device).contains(.video),
              let profile = deviceProfile(for: device),
              // A send like any other: the owner started it, on a device they added.
              DeviceSessionGate.allows(.transferAudio, trigger: .userAction, matchedByUUID: isMatchedByUUID(device, profile))
        else { return nil }
        let firmware = firmware(for: device)
        let policy = DeviceWritePolicy(musicSubpath: musicSubpath(for: profile),
                                       playlistDirectory: firmware?.config.playlistDirectory ?? "Playlists",
                                       enabledRoles: DeviceFileRole.forVideos)
        let door = DeviceTransferDoor(volumeRoot: device.volumeURL, expectedVolumeUUID: device.volumeUUID,
                                      policy: policy, journal: await Self.sharedJournal(for: profile.id))
        return .device(door, playerPathPrefix: firmware?.playerPathPrefix)
    }

    /// The Mac folder videos last went to, while it is still there.
    var savedVideoFolder: URL? {
        guard let bookmark = prefs.savedVideoFolderBookmark,
              let (data, resolved) = PreferencesStore.refreshBookmarkIfStale(bookmark) else { return nil }
        if data != bookmark { prefs.savedVideoFolderBookmark = data }
        return FileManager.default.fileExists(atPath: resolved.url.path) ? resolved.url : nil
    }

    func pickVideoFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.title = "Choose where converted videos go"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        prefs.savedVideoFolderBookmark = try? PreferencesStore.makeBookmark(for: url)
        return url
    }

    // MARK: - The run

    /// Converts and delivers `jobs` in order, telling `sheet` how each is
    /// doing, and closes the device session. Returns why it could not start.
    /// Cancelling the task stops ffmpeg; a copy onto the iPod that has begun
    /// is finished first.
    func runVideos(_ jobs: [VideoJob], in sheet: VideosSheetModel, to device: MountedDevice?, folder: URL?) async -> String? {
        let target: VideoTarget
        if let device {
            if let problem = deviceWritabilityProblem(device.volumeURL, deviceName: name(of: device)) { return problem.message }
            guard let found = await videoTarget(for: device) else {
                return "\(name(of: device)) is not connected any more. Connect it again, or choose a folder on this Mac."
            }
            target = found
        } else if let folder {
            target = .folder(folder)
        } else {
            return "Choose where the videos go first."
        }
        // Checked after the last await and set with no suspension between,
        // so two jobs can never both pass it.
        guard !isPreparingConversion, device == nil ? !isConversionRunning : !isDeviceBusy else {
            return "CrateDigger is busy with another conversion or transfer. Start this once it has finished."
        }
        isDeviceTransferRunning = device != nil
        oledView = .conversion
        let startedAt = Date()
        conversionProgress = ConversionProgressSnapshot(
            jobsCompleted: 0, jobsTotal: jobs.count,
            currentFilename: jobs.first?.source.url.lastPathComponent, isRunning: true, startedAt: startedAt)
        let busyJob = beginBusyJob(.convert, on: .conversion,
                                   labels: BusyLabels(source: jobs.first?.source.url.pathExtension, target: "M4V"))
        AppLog.conversion.notice("Converting \(jobs.count) video(s) for \(device == nil ? "a folder" : "a device", privacy: .public)")

        let runner = VideoJobRunner(converter: sheet.converter, stagingRoot: sheet.stagingRoot)
        var entries: [VideoReport.Entry] = [], written: [URL] = []
        let root = device?.volumeURL ?? folder
        for (index, job) in jobs.enumerated() {
            let name = job.source.url.lastPathComponent
            var result = VideoReport.Result.stopped
            if !Task.isCancelled {
                conversionProgress = ConversionProgressSnapshot(jobsCompleted: index, jobsTotal: jobs.count,
                                                                currentFilename: name, isRunning: true,
                                                                startedAt: startedAt)
                do {
                    let outcome = try await runner.run(job, to: target) { [weak self, weak sheet] stage in
                        Task { @MainActor in
                            sheet?.show(stage, for: job.id)
                            self?.showVideoProgress(stage, file: index)
                        }
                    }
                    result = .finished(outcome)
                    if case .written(_, let withPoster) = outcome, let root,
                       let place = try? target.destination(for: job.choices.details) {
                        written.append(root.appendingPathComponent(place.videoPath))
                        if withPoster { written.append(root.appendingPathComponent(place.posterPath)) }
                    }
                } catch {
                    if !(error is CancellationError), !Task.isCancelled {
                        result = .failed(error.localizedDescription)
                        AppLog.conversion.error("Video failed: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
            if result == .stopped, let lost = sheet.lostDeviceName {
                result = .failed("\(lost) was disconnected before this video was done.")
            }
            entries.append(VideoReport.Entry(name: name, result: result))
            sheet.show(result, for: job.id)
        }
        sheet.removeStagingFolder()
        conversionProgress = ConversionProgressSnapshot(jobsCompleted: jobs.count, jobsTotal: jobs.count,
                                                        currentFilename: nil, isRunning: false)

        // Still busy: the cleanup, pictures and next steps belong to the send.
        var nextSteps: [String] = []
        if let device, !written.isEmpty, mountedDevices.contains(device), let profile = deviceProfile(for: device) {
            // Off this task, which a Cancel may have cancelled.
            nextSteps = await Task { await finishDeviceSession(device: device, profile: profile, written: written,
                                                               deleted: [], changes: .videos) }.value
        }
        isDeviceTransferRunning = false
        let report = VideoReport(entries: entries, placeName: device?.name)
        endBusyJob(busyJob, report.outcome)
        AppLog.conversion.notice("Videos finished: \(report.summary, privacy: .public)")
        sheet.finish(report, nextSteps: nextSteps, written: written.filter { $0.pathExtension == "m4v" })
        // Hidden during the run, it comes back with the report.
        videosSheetRequested = true
        return nil
    }

    /// The display's bar, moved once per percent. A late call for a file that
    /// is done changes nothing.
    private func showVideoProgress(_ stage: VideoJobStage, file index: Int) {
        guard case .converting(let part) = stage, conversionProgress.isRunning,
              conversionProgress.jobsCompleted == index,
              Int(part * 100) != Int(conversionProgress.partOfCurrent * 100) else { return }
        conversionProgress.partOfCurrent = part
    }

    /// At quit: stops ffmpeg, which would go on without the app for an hour
    /// with a long film, and calls `ended` when the run is over. A copy under
    /// way is finished first, so no part of a video stays on the iPod.
    func stopVideos(ended: @escaping () -> Void) {
        guard let sheet = videosSheet, sheet.isRunning else { return }
        sheet.onRunEnded = ended
        sheet.stop()
    }

    var isRunningVideos: Bool { videosSheet?.isRunning ?? false }
}
