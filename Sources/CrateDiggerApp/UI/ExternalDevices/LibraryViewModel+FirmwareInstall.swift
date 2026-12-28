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
    /// Those that nobody publishes a newer file of, as far as is known.
    var themesFromElsewhere: [String] = []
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
        guard !isBusyForFirmware else { return showDeviceBusyAlert("Change the firmware of \(name(of: device))") }
        firmwareSheet = FirmwareSheetModel(library: self, profileID: profileID, deviceName: name(of: device),
                                           state: state, action: action)
    }

    /// Whether the owner has seen this iPod come back without a firmware
    /// folder. Read from the device as it is saved.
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
            throw FirmwareInstallError.noFirmware(device: name(of: device))
        }
        let release: FirmwareRelease
        if let known { release = known } else {
            release = try await Self.firmwareFetcher.release(for: source, target: target)
        }
        if let there = FirmwareActions.parked(release, in: installs, copies: firmwareStates[profileID]?.copies ?? []) {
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
        if !preview.ownThemes.isEmpty {
            // nil when it cannot be read: the themes come along as they are.
            var collection: [FirmwareAsset]? = []
            if let repository = source.themeRepository {
                collection = try? await GitHubFirmwareDownloader().themes(repository: repository)
            }
            offer.themes = FirmwareUpdateNotes.inCollection(collection ?? [], of: preview.ownThemes)
            offer.themesFromElsewhere = FirmwareUpdateNotes.fromElsewhere(preview.ownThemes, collection: collection)
        }
        return offer
    }

    // MARK: - The run

    /// Starts `job` for `sheet`, or lets the sheet say why not.
    @MainActor
    func startFirmwareRun(_ job: FirmwareJob, for sheet: FirmwareSheetModel) {
        let device = mountedDevice(forProfileID: sheet.profileID)
        if let problem = firmwareStartProblem(on: device, isBusy: isBusyForFirmware, for: job, in: sheet) {
            return sheet.refuse(problem)
        }
        guard let device, let uuid = device.volumeUUID else { return }
        begin(job, on: device, uuid: uuid, for: sheet)
    }

    /// Why `job` cannot start on `device` now; nil when it can.
    @MainActor
    func firmwareStartProblem(on device: MountedDevice?, isBusy: Bool, for job: FirmwareJob,
                              in sheet: FirmwareSheetModel) -> String? {
        let profile = device.flatMap(deviceProfile(for:))
        let isKnown = device.flatMap { device in profile.map { isMatchedByUUID(device, $0) } } ?? false
        return FirmwareRunFlow.startProblem(
            job, lastRunHangs: givenUpFirmwareRun != nil || isIPodSilent, isBusy: isBusy, isConnected: device != nil,
            isKnown: DeviceSessionGate.allows(.installFirmware, trigger: .userAction, matchedByUUID: isKnown),
            hasLive: sheet.state.live?.hasImage == true, isInDiskMode: device.map(isInDiskMode) ?? false,
            deviceName: sheet.deviceName)
    }

    /// Takes the iPod for this run before anything else can.
    @MainActor
    func begin(_ job: FirmwareJob, on device: MountedDevice, uuid: String, for sheet: FirmwareSheetModel) {
        let run = FirmwareRun(device: device, sheet: sheet)
        firmwareRun = run
        iPodWaitedFor = nil
        isIPodSilent = false
        sheet.started(job)
        firmwareRunTicker = FirmwareSheetText.ticker(nil, nil)
        oledView = .devices
        run.busyJob = beginBusyJob(.transfer, on: .devices, labels: BusyLabels(source: "MAC", target: "IPOD"))
        run.activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Changing the firmware of an iPod")
        // Letting go of the iPod can hang on it too.
        run.token.enter(.preparing)
        let watch = Timer(timeInterval: 1, repeats: true) { [weak self, weak run] _ in
            MainActor.assumeIsolated {
                guard let self, let run else { return }
                run.sheet.answers(!run.token.isWithoutAnswer())
                let isSilent = run.sheet.flow.isWithoutAnswer
                if isSilent != self.isIPodSilent { self.isIPodSilent = isSilent }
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
        await iPodAnswer?.value
        await stopQuietDeviceReads()
        releasePlayback(from: run.device)
        try run.token.checkpoint()

        let supplies = job == .update ? try await downloadUpdate(for: run, uuid: uuid) : nil
        var other: AddedFirmware?
        if case .add(let sourceID) = job { other = try await otherFirmware(sourceID, for: run, uuid: uuid) }
        let added = other
        let folders = FirmwareFolders.current
        let volumeRoot = run.device.volumeURL, deviceName = name(of: run.device), token = run.token
        let installs = run.sheet.state.installs, keepsDefaults = run.sheet.keepsDefaults
        let usbSighting = usbSighting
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
            // RockWheel gives Apple's name too: then it counts as not running.
            func isFirmwareRunning() -> Bool { usbSighting(volumeRoot)?.isFirmware == true }
            func copy(_ name: String) throws -> FirmwareCopy {
                guard let copy = copies.first(where: { $0.info.folderName == name }) else { throw FirmwareCopyGone() }
                return copy
            }
            switch job {
            case .update:
                guard let supplies else { throw FirmwareFetchError.unreadable }
                var report = try installer.update(package: supplies.package, zip: supplies.zip, release: supplies.release,
                                                  themes: supplies.themes, keepsDefaults: keepsDefaults)
                report.notes += supplies.notes
                return .installed(report)
            case .switchTo(let folder, let acceptsUnproven):
                return .installed(try installer.switchTo(folderName: folder, acceptsUnproven: acceptsUnproven,
                                                         isFirmwareRunning: isFirmwareRunning()))
            case .putBack(let name, let acceptsDamagedLive):
                return .installed(try installer.putBack(try copy(name), acceptsDamagedLive: acceptsDamagedLive))
            case .putBackBeside(let name):
                return .added(try installer.putBackBeside(try copy(name)))
            case .remove(let folder, _, let acceptsNoCopy):
                return .removed(try installer.remove(folderName: folder, acceptsNoCopy: acceptsNoCopy))
            case .removeUnfinished:
                return .removed(try installer.removeUnfinished())
            case .add(let sourceID):
                guard let added else { throw FirmwareFetchError.unreadable }
                return .added(try installer.add(package: added.package, zip: added.zip, sourceID: sourceID,
                                                packageSHA256: added.sha256))
            case .prepareSwitch(let folder, let acceptsUnproven):
                return .prepared(try installer.prepareSwitch(folderName: folder, acceptsUnproven: acceptsUnproven,
                                                             isFirmwareRunning: isFirmwareRunning()))
            case .finishSwitch(let folder):
                return .switched(try installer.finishSwitch(folderName: folder))
            }
        }
    }

    /// An installer call blocks, for good when the iPod hangs. The threads
    /// async code runs on are few, so it gets one that can be left behind.
    nonisolated static func onAThreadOfItsOwn<Value: Sendable>(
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
            throw FirmwareInstallError.noFirmware(device: name(of: run.device))
        }
        run.token.enter(.downloading)
        show(.downloading, nil, of: run)
        let release = try await Self.firmwareFetcher.release(for: source, target: target)
        guard release.sha256 == offer.release.sha256 else { throw FirmwareReleaseChanged(release: release) }

        let folder = FirmwareFolders.current.packages.folder(volumeUUID: uuid)
        let downloader = GitHubFirmwareDownloader()
        let themes = run.sheet.chosenThemes
        let progress = FirmwareDownloadProgress(sizes: [release.size] + themes.map(\.asset.size))
        func showing(file index: Int) -> @Sendable (Int64, Int64) -> Void {
            { [weak self, weak run] received, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let run { self?.show(.downloading, progress.fraction(file: index, received: received), of: run) }
                    }
                }
            }
        }
        let got = try await downloader.package(for: source, target: target, release: release, into: folder,
                                               progress: showing(file: 0))
        guard got.release.sha256 == offer.release.sha256 else { throw FirmwareReleaseChanged(release: got.release) }
        var supplies = try await Task.detached(priority: .userInitiated) {
            let zip = try FirmwareZip(contentsOf: got.file)
            return FirmwareSupplies(release: got.release, zip: zip, package: try FirmwarePackage(zip: zip, target: target))
        }.value
        for (index, theme) in themes.enumerated() {
            do {
                let file = try await downloader.theme(theme.asset, into: folder, progress: showing(file: index + 1))
                supplies.themes.append(try await Task.detached(priority: .userInitiated) {
                    try FirmwareTheme(name: theme.name, zip: FirmwareZip(contentsOf: file))
                }.value)
            } catch let error where !(error is CancellationError) {
                supplies.notes.append(FirmwareSheetText.themeStays(theme.name, error))
            }
        }
        return supplies
    }

    /// A package for Try Another, checked.
    private struct AddedFirmware: Sendable {
        let zip: FirmwareZip
        let package: FirmwarePackage
        let sha256: String?
    }

    /// The release the owner chose from the list, or the zip they picked
    /// (`sourceID` nil), read once more. When the project has replaced that
    /// release meanwhile, the new one is asked about first.
    @MainActor
    private func otherFirmware(_ sourceID: String?, for run: FirmwareRun, uuid: String) async throws -> AddedFirmware {
        guard let target = run.sheet.state.live?.firmware.build?.target else {
            throw FirmwareInstallError.noFirmware(device: name(of: run.device))
        }
        guard let sourceID else {
            guard case .read(let picked) = run.sheet.zip else { throw FirmwareFetchError.unreadable }
            return try await Task.detached(priority: .userInitiated) {
                let zip = try picked.readAgain(target: target)
                return AddedFirmware(zip: zip.zip, package: zip.package, sha256: zip.sha256)
            }.value
        }
        guard let source = FirmwareCatalogue.source(id: sourceID),
              case .read(let release) = run.sheet.answers[sourceID] else { throw FirmwareFetchError.unreadable }
        run.token.enter(.downloading)
        show(.downloading, nil, of: run)
        let progress = FirmwareDownloadProgress(sizes: [release.size])
        let got = try await GitHubFirmwareDownloader().package(
            for: source, target: target, release: release,
            into: FirmwareFolders.current.packages.folder(volumeUUID: uuid)) { [weak self, weak run] received, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let run { self?.show(.downloading, progress.fraction(file: 0, received: received), of: run) }
                    }
                }
            }
        guard got.release.sha256 == release.sha256 else { throw FirmwareReleaseChanged(release: got.release) }
        return try await Task.detached(priority: .userInitiated) {
            let zip = try FirmwareZip(contentsOf: got.file)
            return AddedFirmware(zip: zip, package: try FirmwarePackage(zip: zip, target: target), sha256: release.sha256)
        }.value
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

    /// Cancel, Quit and sleep. Quit has nothing to stop while the owner restarts
    /// the iPod: nothing runs then, and nothing on it is unfinished.
    @MainActor
    func stopFirmwareRun(_ reason: FirmwareRunFlow.StopReason) {
        if reason == .sleep, let sheet = firmwareRestart?.sheet {
            sheet.stopping(reason)
            stopWaitingForDiskMode(of: sheet)
        }
        guard let run = firmwareRun else { return }
        run.sheet.stopping(reason)
        run.token.stop()
        // Only a download or a wait listens to this; the installer asks its token.
        run.task?.cancel()
    }

    /// Close on an iPod that stopped answering. The thread stays behind, and no
    /// other run starts until it has ended. It begins nothing new. Only a switch
    /// that it is in the middle of is finished, should the iPod answer again:
    /// between the two renames there is no firmware in place.
    @MainActor
    func giveUpFirmwareRun() {
        guard let run = firmwareRun else { return }
        run.token.stop()
        run.task?.cancel()
        letGo(of: run, outcome: .failed)
        // Not looked at again now: reading an iPod that hangs would hang the
        // app. Unplugging it does that, or the end of the thread.
        givenUpFirmwareRun = run
        iPodWaitedFor = run.device
        isIPodSilent = true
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
            // Its sheet is closed, so nobody has been told.
            if let news = FirmwareEnding.afterClose(result, deviceName: name(of: run.device), before: run.before) {
                appAlert = .info(title: news.title, message: news.lines.joined(separator: "\n\n"))
            }
        } else {
            let next = run.sheet.ended(result, before: run.before)
            let outcome: BusyOutcome
            switch result {
            case .success: outcome = .completed
            case .failure(let error): outcome = error is CancellationError ? .cancelled : .failed
            }
            letGo(of: run, outcome: outcome)
            // What follows at once, before anything else reads the iPod.
            if let next, let uuid = run.device.volumeUUID {
                return begin(next, on: run.device, uuid: uuid, for: run.sheet)
            }
            if case .diskMode = run.sheet.flow.stage, let uuid = run.device.volumeUUID {
                waitForDiskMode(run.device, uuid: uuid, for: run.sheet)
                run.onEnded?()
                return
            }
        }
        run.onEnded?()
        lookAgain(at: run.device)
    }

    // MARK: - After a run

    /// Whatever happened, look at what is on the iPod now. A run may have ended
    /// because the iPod hangs, and most of the app's looking is on the main
    /// thread, so first the iPod is asked something on a thread that can be left
    /// behind. Until it answers, or is unplugged, nothing else asks it anything.
    @MainActor
    func lookAgain(at device: MountedDevice) {
        iPodWaitedFor = device
        let volume = device.volumeURL
        let patience = Task { @MainActor in
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled, iPodWaitedFor == device { isIPodSilent = true }
        }
        iPodAnswer = Task { @MainActor in
            try? await Self.onAThreadOfItsOwn {
                _ = try FileManager.default.contentsOfDirectory(atPath: volume.path)
                _ = volume.volumeFreeBytes
            }
            patience.cancel()
            if iPodWaitedFor == device { stopWaitingForTheIPod() }
        }
    }

    @MainActor
    private func stopWaitingForTheIPod() {
        iPodWaitedFor = nil
        isIPodSilent = false
        refreshCDs()
        refreshDevices()
        refreshDeviceFirmware()
    }

    /// Called when a volume came or went. The iPod may be back at once, and
    /// then it is another connection, which nothing hangs on.
    @MainActor
    func stopWaitingForAnUnpluggedIPod() {
        guard let device = iPodWaitedFor, !MountedFirmwareVolume.isMounted(at: device.volumeURL) else { return }
        stopWaitingForTheIPod()
    }

    /// The iPod that nothing but the installer may read or write now.
    var iPodHeldByFirmware: MountedDevice? {
        if let firmwareRestart { return firmwareRestart.device }
        let isHeld = FirmwareRunFlow.holdsTheIPod(isRunning: firmwareRun != nil, isWaitedFor: iPodWaitedFor != nil) {
            iPodWaitedFor.map { MountedFirmwareVolume.isMounted(at: $0.volumeURL) } ?? false
        }
        return isHeld ? firmwareRun?.device ?? iPodWaitedFor : nil
    }

    /// Not just asked whether it is there after a run, which takes a moment.
    /// Whoever pressed a button in that moment waits for `iPodAnswer`.
    var isFirmwareKeepingTheIPod: Bool {
        iPodHeldByFirmware != nil
            && (firmwareRun != nil || firmwareRestart != nil || givenUpFirmwareRun != nil || isIPodSilent)
    }

    /// true, with an alert, when one of `tracks` is on an iPod that a firmware
    /// run holds. A file that is open there keeps it from unmounting, and one
    /// that is being rewritten would be cut off.
    @MainActor
    func refuseDuringFirmwareRun(_ tracks: [LoadedTrack], _ action: String) -> Bool {
        guard let device = iPodHeldByFirmware,
              tracks.contains(where: { MountedDevice.containing($0.track.fileURL, in: [device]) != nil })
        else { return false }
        showDeviceBusyAlert(action)
        return true
    }

    @MainActor
    private func letGo(of run: FirmwareRun, outcome: BusyOutcome) {
        run.watch?.invalidate()
        endBusyJob(run.busyJob, outcome)
        if let activity = run.activity { ProcessInfo.processInfo.endActivity(activity) }
        run.activity = nil
        firmwareRun = nil
    }

    @MainActor
    private var isBusyForFirmware: Bool { isFirmwareKeepingTheIPod || isBusyBesideFirmware }

    /// Whatever else may have a file on the iPod open. SYNC is not busy yet
    /// while it asks its questions, and tags and covers may be those of files there.
    @MainActor
    var isBusyBesideFirmware: Bool {
        isDeviceInUse || syncingQueueProfileID != nil || deviceScansRunning > 0 || tagWritesRunning > 0
            || artworkEmbedsRunning > 0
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
