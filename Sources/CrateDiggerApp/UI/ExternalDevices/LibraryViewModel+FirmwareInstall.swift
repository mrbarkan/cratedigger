import AppKit
import Combine
import CrateDiggerCore
import Foundation

/// One run of the firmware installer, as the app holds on to it. Everything in
/// it belongs to this run alone.
@MainActor
final class FirmwareRun {
    let device: MountedDevice
    let sheet: FirmwareSheetModel
    let token = FirmwareRunToken()
    /// Names what was live when it began.
    let before: String?
    /// Set by a quit that waits for this run: it ended, or it hangs.
    var onEnded: (() -> Void)?

    fileprivate var task: Task<Void, Never>?
    fileprivate var watch: Timer?
    fileprivate var busyJob: BusyJobID?
    /// Keeps the Mac from going to sleep by itself.
    fileprivate var activity: NSObjectProtocol?

    fileprivate init(device: MountedDevice, sheet: FirmwareSheetModel) {
        self.device = device
        self.sheet = sheet
        before = sheet.state.live.map(FirmwareText.name(of:))
    }
}

/// What the update sheet shows before it is asked.
struct FirmwareOffer {
    let source: FirmwareSource
    let release: FirmwareRelease
    /// The iPod has this very release in a parked folder.
    let parkedAs: String?
    let preview: FirmwareUpdatePreview?
    /// The owner's themes that the source's collection has.
    var themes: [(name: String, asset: FirmwareAsset)] = []
}

/// Runs `FirmwareInstaller` for the firmware sheet: gives it the iPod alone,
/// a thread of its own, and a way to be stopped. What the sheet shows and what
/// a stop does is Core's (`FirmwareRunFlow`).
extension LibraryViewModel {
    /// Called once from `init`.
    @MainActor
    func wireFirmwareInstall() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.stopFirmwareRun(.sleep) } }
            .store(in: &deviceKeepCancellables)
        // The iPod may have been mounted anew, or be gone.
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshDevices()
                    self?.refreshDeviceFirmware()
                }
            }
            .store(in: &deviceKeepCancellables)
    }

    // MARK: - The sheet

    /// Every firmware button and the line on DEVICES. Starts nothing. While a
    /// run is on, or its end has not been read yet, that sheet comes forward.
    @MainActor
    func openFirmwareSheet(_ action: FirmwareAction, profileID: UUID) {
        if let sheet = firmwareSheet, sheet.controller?.presentingViewController != nil {
            sheet.controller?.view.window?.makeKeyAndOrderFront(nil)
            return
        }
        guard let device = mountedDevice(forProfileID: profileID), let state = firmwareStates[profileID] else { return }
        guard !isDeviceBusy else { return showDeviceBusyAlert("Change the firmware of \(device.name)") }
        firmwareSheet = FirmwareSheetModel(library: self, profileID: profileID, deviceName: device.name,
                                           state: state, action: action)
    }

    /// Whether the owner has seen this iPod come back without a firmware
    /// folder. Read from the saved profile: a tick counts once it is saved.
    @MainActor
    func mayInstallFirmware(profileID: UUID) -> Bool {
        prefs.savedExternalDeviceProfiles.first { $0.id == profileID }?
            .podBoxPreferences.passedChecks.contains(FirmwareActions.m16aCheck) ?? false
    }

    /// Asks the live firmware's maker for its newest release (or takes `known`),
    /// and reads what an update would do to the owner's folder. Writes nothing.
    @MainActor
    func firmwareOffer(profileID: UUID, known: FirmwareRelease?) async throws -> FirmwareOffer {
        guard let device = mountedDevice(forProfileID: profileID) else { throw FirmwareVolumeError.gone }
        let volume = device.volumeURL
        let installs = await quietDeviceRead { FirmwareInstallFinder.installs(volumeRoot: volume) }
        guard let live = installs.first(where: \.isLive), let source = live.updateSource,
              let target = live.firmware.build?.target else {
            throw FirmwareInstallError.noFirmware(device: device.name)
        }
        let release: FirmwareRelease
        if let known { release = known } else {
            release = try await Self.firmwareFetcher.release(for: source, target: target)
        }
        if let there = FirmwareActions.parked(release, in: installs) {
            return FirmwareOffer(source: source, release: release, parkedAs: there.folderName, preview: nil)
        }
        let brings = try await Self.firmwareFetcher.archiveFiles(of: release)
        let folder = volume.appendingPathComponent(live.folderName, isDirectory: true)
        let preview = try await quietDeviceRead {
            Result {
                try FirmwareUpdatePreview.read(folder: folder, buildDay: live.firmware.build?.buildDay, receipt: live.receipt,
                                               source: source, brings: brings, isCancelled: { Task.isCancelled })
            }
        }.get()
        var offer = FirmwareOffer(source: source, release: release, parkedAs: nil, preview: preview)
        // Without the collection the themes come along as they are.
        if !preview.ownThemes.isEmpty, let repository = source.themeRepository,
           let assets = try? await GitHubFirmwareDownloader().themes(repository: repository) {
            offer.themes = FirmwareUpdateNotes.inCollection(assets, of: preview.ownThemes)
        }
        return offer
    }

    // MARK: - The run

    /// Starts `job` for `sheet`, or lets the sheet say why not.
    @MainActor
    func startFirmwareRun(_ job: FirmwareJob, for sheet: FirmwareSheetModel) {
        let device = mountedDevice(forProfileID: sheet.profileID)
        let profile = device.flatMap(deviceProfile(for:))
        let isKnown = device.flatMap { device in profile.map { isMatchedByUUID(device, $0) } } ?? false
        if let problem = FirmwareRunFlow.startProblem(
            lastRunHangs: givenUpFirmwareRun != nil, isDeviceBusy: isDeviceBusy || isScanningDevice,
            isConnected: device != nil,
            isKnown: DeviceSessionGate.allows(.installFirmware, trigger: .userAction, matchedByUUID: isKnown),
            deviceName: sheet.deviceName) {
            return sheet.refuse(problem)
        }
        guard let device, let uuid = device.volumeUUID else { return }
        begin(job, on: device, uuid: uuid, for: sheet)
    }

    /// Takes the iPod for this run before anything else can.
    @MainActor
    private func begin(_ job: FirmwareJob, on device: MountedDevice, uuid: String, for sheet: FirmwareSheetModel) {
        let run = FirmwareRun(device: device, sheet: sheet)
        firmwareRun = run
        sheet.started(job)
        firmwareRunTicker = FirmwareSheetText.ticker(nil, nil)
        oledView = .devices
        run.busyJob = beginBusyJob(.transfer, on: .devices, labels: BusyLabels(source: "MAC", target: "IPOD"))
        run.activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Changing the firmware of an iPod")
        // Letting go of the iPod can hang on it too.
        run.token.enter(.preparing)
        let watch = Timer(timeInterval: 1, repeats: true) { [weak run] _ in
            MainActor.assumeIsolated {
                guard let run else { return }
                run.sheet.answers(!run.token.isWithoutAnswer())
                if !run.sheet.flow.keepsTheAppOpen { run.onEnded?() }
            }
        }
        // Also while Quit waits, which it does in a run loop mode of its own.
        RunLoop.main.add(watch, forMode: .common)
        run.watch = watch
        run.task = Task { @MainActor in
            let result: Result<FirmwareRunFlow.Outcome, Error>
            do { result = .success(try await perform(job, in: run, uuid: uuid)) } catch { result = .failure(error) }
            end(run, with: result)
        }
    }

    @MainActor
    private func perform(_ job: FirmwareJob, in run: FirmwareRun, uuid: String) async throws -> FirmwareRunFlow.Outcome {
        await stopQuietDeviceReads()
        releasePlayback(from: run.device)
        try run.token.checkpoint()

        let supplies = job == .update ? try await downloadUpdate(for: run, uuid: uuid) : nil
        let folders = FirmwareFolders.current
        let volumeRoot = run.device.volumeURL, deviceName = run.device.name, token = run.token
        let installs = run.sheet.state.installs, keepsDefaults = run.sheet.keepsDefaults
        let show: @Sendable (FirmwarePhase, Double?) -> Void = { [weak self, weak run] phase, fraction in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let run { self?.show(phase, fraction, of: run) }
                }
            }
        }
        return try await Self.onAThreadOfItsOwn {
            let copies = folders.copies.copies(volumeUUID: uuid)
            let installer = FirmwareInstaller(
                volume: try MountedFirmwareVolume(volumeRoot: volumeRoot, uuid: uuid),
                copies: folders.copies, packages: folders.packages, records: folders.records,
                target: FirmwareInstallFinder.target(of: installs, copies: copies) ?? "", deviceName: deviceName,
                token: token, progress: show)
            switch job {
            case .update:
                guard let supplies else { throw FirmwareFetchError.unreadable }
                var report = try installer.update(package: supplies.package, zip: supplies.zip, release: supplies.release,
                                                  themes: supplies.themes, keepsDefaults: keepsDefaults)
                report.notes += supplies.notes
                return .installed(report)
            case .switchTo(let folder, let acceptsUnproven):
                return .installed(try installer.switchTo(folderName: folder, acceptsUnproven: acceptsUnproven))
            case .putBack(let name, let acceptsDamagedLive):
                guard let copy = copies.first(where: { $0.info.folderName == name }) else { throw FirmwareCopyGone() }
                return .installed(try installer.putBack(copy, acceptsDamagedLive: acceptsDamagedLive))
            case .remove(let folder, _, let acceptsNoCopy):
                return .removed(try installer.remove(folderName: folder, acceptsNoCopy: acceptsNoCopy))
            case .removeUnfinished:
                return .removed(try installer.removeUnfinished())
            }
        }
    }

    /// An installer call blocks, for good when the iPod hangs. The threads
    /// async code runs on are few, so it gets one that can be left behind.
    private nonisolated static func onAThreadOfItsOwn<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                let result = autoreleasepool { Result { try work() } }
                continuation.resume(with: result)
            }
            thread.name = "CrateDigger firmware"
            thread.qualityOfService = .userInitiated
            thread.stackSize = 4 << 20
            thread.start()
        }
    }

    /// What an update needs from the Mac, all of it checked.
    private struct FirmwareSupplies: Sendable {
        let release: FirmwareRelease
        let zip: FirmwareZip
        let package: FirmwarePackage
        var themes: [FirmwareTheme] = []
        /// Themes that stay as they were, and why.
        var notes: [String] = []
    }

    /// Reads the release again: PodBox replaces its own in place, and the
    /// stored check may be from before a rule about its files. Another one than
    /// the owner said yes to is asked about first.
    @MainActor
    private func downloadUpdate(for run: FirmwareRun, uuid: String) async throws -> FirmwareSupplies {
        guard let offer = run.sheet.offer else { throw FirmwareFetchError.unreadable }
        let volume = run.device.volumeURL
        let live = await quietDeviceRead { FirmwareInstallFinder.installs(volumeRoot: volume).first(where: \.isLive) }
        guard let live, let source = live.updateSource, let target = live.firmware.build?.target else {
            throw FirmwareInstallError.noFirmware(device: run.device.name)
        }
        run.token.enter(.downloading)
        show(.downloading, nil, of: run)
        let release = try await Self.firmwareFetcher.release(for: source, target: target)
        guard release.sha256 == offer.release.sha256 else { throw FirmwareReleaseChanged(release: release) }

        let folder = FirmwareFolders.current.packages.folder(volumeUUID: uuid)
        let downloader = GitHubFirmwareDownloader()
        let got = try await downloader.package(for: source, target: target, release: release, into: folder) {
            [weak self, weak run] done, total in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let run, total > 0 { self?.show(.downloading, Double(done) / Double(total), of: run) }
                }
            }
        }
        guard got.release.sha256 == offer.release.sha256 else { throw FirmwareReleaseChanged(release: got.release) }
        var supplies = try await Task.detached(priority: .userInitiated) {
            let zip = try FirmwareZip(contentsOf: got.file)
            return FirmwareSupplies(release: got.release, zip: zip, package: try FirmwarePackage(zip: zip, target: target))
        }.value
        for theme in run.sheet.chosenThemes {
            do {
                let file = try await downloader.theme(theme.asset, into: folder)
                supplies.themes.append(try await Task.detached(priority: .userInitiated) {
                    try FirmwareTheme(name: theme.name, zip: FirmwareZip(contentsOf: file))
                }.value)
            } catch let error where !(error is CancellationError) {
                supplies.notes.append(FirmwareSheetText.themeStays(theme.name, error))
            }
        }
        return supplies
    }

    @MainActor
    private func show(_ phase: FirmwarePhase, _ fraction: Double?, of run: FirmwareRun) {
        // The last reports of a run can arrive after its end.
        guard firmwareRun === run else { return }
        run.sheet.show(phase, fraction)
        let ticker = FirmwareSheetText.ticker(phase, fraction)
        if ticker != firmwareRunTicker { firmwareRunTicker = ticker }
        if let job = run.busyJob, let fraction { reportBusyProgress(job, completed: Int(fraction * 100), total: 100) }
    }

    /// Cancel, Quit and sleep.
    @MainActor
    func stopFirmwareRun(_ reason: FirmwareRunFlow.StopReason) {
        guard let run = firmwareRun else { return }
        run.sheet.stopping(reason)
        run.token.stop()
        // Only a download or a wait listens to this; the installer asks its token.
        run.task?.cancel()
    }

    /// Close on an iPod that stopped answering. The thread stays behind and
    /// changes nothing any more; no other run starts until it has ended.
    @MainActor
    func giveUpFirmwareRun() {
        guard let run = firmwareRun else { return }
        run.token.stop()
        run.task?.cancel()
        letGo(of: run, outcome: .failed)
        // Not looked at again now: reading an iPod that hangs would hang the
        // app. Unplugging it does that, or the end of the thread.
        givenUpFirmwareRun = run
    }

    /// Whether Quit has to wait, and what `ended` is called for.
    @MainActor
    var isFirmwareRunKeepingTheAppOpen: Bool { firmwareRun?.sheet.flow.keepsTheAppOpen ?? false }

    @MainActor
    func stopFirmwareRunToQuit(ended: @escaping () -> Void) {
        firmwareRun?.onEnded = ended
        stopFirmwareRun(.quit)
    }

    /// The one end of every run.
    @MainActor
    private func end(_ run: FirmwareRun, with result: Result<FirmwareRunFlow.Outcome, Error>) {
        if givenUpFirmwareRun === run {
            givenUpFirmwareRun = nil
        } else {
            let next = run.sheet.ended(result, before: run.before)
            let outcome: BusyOutcome
            switch result {
            case .success: outcome = .completed
            case .failure(let error): outcome = error is CancellationError ? .cancelled : .failed
            }
            letGo(of: run, outcome: outcome)
            // The next folder of a row, before anything else reads the iPod.
            if let next, let uuid = run.device.volumeUUID {
                return begin(next, on: run.device, uuid: uuid, for: run.sheet)
            }
        }
        // Whatever happened, look at what is there now.
        refreshDevices()
        refreshDeviceFirmware()
        run.onEnded?()
    }

    @MainActor
    private func letGo(of run: FirmwareRun, outcome: BusyOutcome) {
        run.watch?.invalidate()
        endBusyJob(run.busyJob, outcome)
        if let activity = run.activity { ProcessInfo.processInfo.endActivity(activity) }
        run.activity = nil
        firmwareRun = nil
    }

    /// A scan started from Sources reads the whole iPod.
    @MainActor
    private var isScanningDevice: Bool {
        if case .device = currentSource { return scanProgress.isRunning }
        return false
    }

    /// An open file keeps the iPod from unmounting: stops what plays from it,
    /// and takes what waits from it off the queue.
    @MainActor
    private func releasePlayback(from device: MountedDevice) {
        func isOnDevice(_ track: LoadedTrack) -> Bool {
            MountedDevice.containing(track.track.fileURL, in: [device]) != nil
        }
        if nowPlayingTrack.map(isOnDevice) == true {
            playbackQueue = []
            playback.load(queue: [], startIndex: 0, autoPlay: false)
            savePlaybackSnapshot()
        } else {
            removeFromQueue(trackIDs: Set(playbackQueue.filter(isOnDevice).map(\.track.id)))
        }
    }
}

/// The copy was there when the sheet listed it.
private struct FirmwareCopyGone: LocalizedError {
    var errorDescription: String? { "The copy is no longer on this Mac. Choose another one." }
}
