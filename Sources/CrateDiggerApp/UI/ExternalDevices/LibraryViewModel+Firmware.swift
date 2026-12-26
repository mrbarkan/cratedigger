import Combine
import CrateDiggerCore
import Foundation

/// What is known about the firmware on one saved device while it is mounted.
struct FirmwareState: Equatable {
    /// The live one first (`FirmwareInstallFinder`).
    var installs: [FirmwareInstall]
    /// The parked folders the live one was built from (`FirmwareInstallFinder.previous`).
    var previous: [String] = []
    /// Those of this iPod on this Mac.
    var copies: [FirmwareCopy] = []
    /// What an installer run left; nil when the iPod could not be listed, which
    /// is not the same as one without a firmware.
    var situation: FirmwareSituation?
    /// Bytes by folder name, walked only while the Firmware section shows.
    var sizes: [String: Int64] = [:]
    /// The last update check made for this device.
    var record: FirmwareCheckRecord?
    var isChecking = false

    var live: FirmwareInstall? { installs.first(where: \.isLive) }

    /// The stored check, while it is about the firmware that is live now.
    var currentRecord: FirmwareCheckRecord? {
        record.flatMap { $0.installKey == live?.installKey ? $0 : nil }
    }

    func actions(passed: Set<String>, isMatchedByUUID: Bool, isIPod: Bool) -> FirmwareActions {
        FirmwareActions.available(
            installs: installs, record: currentRecord, previous: previous, copies: copies, situation: situation,
            passed: passed, isMatchedByUUID: isMatchedByUUID, isIPod: isIPod)
    }
}

/// A device was looked at, also when nothing was found, which leaves it
/// without a `FirmwareState`.
struct FirmwareLookOutcome: Equatable {
    /// nil when it could not be listed.
    var situation: FirmwareSituation?
}

/// Everything `refreshFirmware` reads of one device in one go.
private struct FirmwareLook: Sendable {
    var installs: [FirmwareInstall]
    var previous: [String]
    var copies: [FirmwareCopy]
    var record: FirmwareRunRecord?
    var found: FirmwareSituation.Found?

    var situation: FirmwareSituation? { found.map { .decide($0, record: record) } }

    /// Reads names and small notes, and the image of a parked install without
    /// a receipt. Writes nothing.
    static func at(_ device: MountedDevice) -> FirmwareLook {
        let volume = device.volumeURL
        let installs = FirmwareInstallFinder.installs(volumeRoot: volume)
        let previous = installs.first(where: \.isLive).map {
            FirmwareInstallFinder.previous(of: $0, among: installs, volumeRoot: volume).map(\.folderName)
        }
        let folders = FirmwareFolders.current
        return FirmwareLook(installs: installs, previous: previous ?? [],
                            copies: device.volumeUUID.map(folders.copies.copies(volumeUUID:)) ?? [],
                            record: device.volumeUUID.flatMap(folders.records.record(volumeUUID:)),
                            found: try? FirmwareSituation.look(volumeRoot: volume))
    }
}

/// Which firmware each iPod runs, whether a newer one exists, and whether an
/// installer run was cut off. Reads the device and writes nothing to it. The
/// decisions are Core's (`Services/Firmware`).
extension LibraryViewModel {
    static let firmwareFetcher = GitHubFirmwareFetcher()

    /// Called once from `init`: an iPod can stay connected for days, so the
    /// daily check is looked at every hour, not only after a probe.
    @MainActor
    func wireFirmwareChecks() {
        Timer.publish(every: 60 * 60, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.checkDueFirmware() } }
            .store(in: &deviceKeepCancellables)
    }

    /// Lists each saved device's firmware folders off the main actor, looks for
    /// what an installer run left, then runs the daily check where one is due.
    /// Called after each probe. A run of the installer has the iPod to itself.
    @MainActor
    func refreshFirmware() {
        guard iPodHeldByFirmware == nil else { return }
        let targets = mountedDevices.compactMap { device in
            deviceProfile(for: device).map { (device: device, profileID: $0.id) }
        }
        Task { @MainActor in
            let stops = quietDeviceReadStops
            let looks = await quietDeviceRead { targets.map { FirmwareLook.at($0.device) } }
            guard iPodHeldByFirmware == nil, stops == quietDeviceReadStops else { return }
            let stillMounted = Set(mountedDevices.map(\.id))
            var next: [UUID: FirmwareState] = [:]
            var outcomes: [UUID: FirmwareLookOutcome] = [:]
            for (target, look) in zip(targets, looks) where stillMounted.contains(target.device.id) {
                next[target.profileID] = firmwareState(profileID: target.profileID, look: look)
                outcomes[target.profileID] = FirmwareLookOutcome(situation: look.situation)
                noticeFirmwareTry(look.situation, on: target.device, profileID: target.profileID)
            }
            if next != firmwareStates { firmwareStates = next }
            if outcomes != firmwareLooks { firmwareLooks = outcomes }
            for profileID in outcomes.keys { noteConnection(profileID: profileID) }
            for (target, look) in zip(targets, looks) where next[target.profileID] != nil {
                closeFirmwareRecord(device: target.device, profileID: target.profileID, look: look)
            }
            if let sheet = firmwareSheet { sheet.looked(next[sheet.profileID]) }
            checkDueFirmware()
        }
    }

    /// `look` as just taken, with what is known already. nil for a device with
    /// nothing to say about a firmware.
    @MainActor
    private func firmwareState(profileID: UUID, look: FirmwareLook) -> FirmwareState? {
        let old = firmwareStates[profileID]
        let situation = look.situation
        // It could not be listed, so what was known of it stays.
        let installs = look.found == nil && look.installs.isEmpty ? old?.installs ?? [] : look.installs
        guard !installs.isEmpty || !look.copies.isEmpty || look.record != nil || situation?.isUnfinished == true
        else { return nil }
        return FirmwareState(installs: installs, previous: look.previous, copies: look.copies, situation: situation,
                             sizes: old?.installs == installs ? old?.sizes ?? [:] : [:],
                             record: PreferencesStore.shared.firmwareCheck(profileID: profileID),
                             isChecking: old?.isChecking ?? false)
    }

    /// A run the iPod did not confirm turns out to have worked: said once, in
    /// the sheet that told of the failure when it is still open. Then the Mac's
    /// note of the run has done its work. Never while a run that was given up
    /// may still be using it.
    @MainActor
    private func closeFirmwareRecord(device: MountedDevice, profileID: UUID, look: FirmwareLook) {
        guard givenUpFirmwareRun == nil, let uuid = device.volumeUUID, let situation = firmwareStates[profileID]?.situation,
              situation.closesRecord else { return }
        if situation.hasSwitched, let live = look.installs.first(where: \.isLive) {
            let line = FirmwareText.hasSwitchedLine(live)
            let isTold = firmwareSheet.map { $0.profileID == profileID && $0.wasSwitched(line) } ?? false
            if !isTold { appAlert = .info(title: "The firmware on \(name(of: device)) is in place", message: line) }
        }
        FirmwareFolders.current.records.close(volumeUUID: uuid)
    }

    /// The daily check of every iPod it is due for, one after another, once no
    /// job runs on a device. Called after each probe, every hour, and when the
    /// switch is turned on.
    @MainActor
    func checkDueFirmware() {
        guard !isCheckingDueFirmware else { return }
        isCheckingDueFirmware = true
        Task { @MainActor in
            defer { isCheckingDueFirmware = false }
            var tried: Set<UUID> = []
            while let profileID = firmwareStates.keys.first(where: {
                !tried.contains($0) && isFirmwareCheckDue(profileID: $0)
            }) {
                if isDeviceBusy {
                    try? await Task.sleep(for: .seconds(2))
                } else {
                    tried.insert(profileID)
                    await runFirmwareCheck(profileID: profileID, byHand: false)
                }
            }
        }
    }

    /// Once a day, for a device matched by volume UUID whose maker is known.
    @MainActor
    private func isFirmwareCheckDue(profileID: UUID) -> Bool {
        guard PreferencesStore.shared.checksForFirmware,
              let state = firmwareStates[profileID], !state.isChecking, state.live?.updateSource != nil,
              let device = mountedDevice(forProfileID: profileID), let profile = deviceProfile(for: device),
              isMatchedByUUID(device, profile), !isLeftAloneForDiskMode(device) else { return false }
        return FirmwareUpdateCheck.isDue(last: state.currentRecord?.checkedAt, now: Date())
    }

    /// The Check for Updates button: checks whether or not one is due.
    @MainActor
    func checkFirmware(profileID: UUID) {
        guard !isDeviceBusy else { return showDeviceBusyAlert("Check for updates") }
        Task { @MainActor in await runFirmwareCheck(profileID: profileID, byHand: true) }
    }

    /// Asks the live firmware's maker for its newest release and compares it
    /// with what is on the iPod now. Eject stops it, and an iPod that went
    /// meanwhile gets no answer at all.
    @MainActor
    private func runFirmwareCheck(profileID: UUID, byHand: Bool) async {
        guard firmwareStates[profileID]?.isChecking == false,
              let device = mountedDevice(forProfileID: profileID) else { return }
        firmwareStates[profileID]?.isChecking = true
        // Another check may have begun while this one waited.
        var isMine = true
        defer { if isMine { firmwareStates[profileID]?.isChecking = false } }
        let stops = quietDeviceReadStops
        func canGoOn() -> Bool { stops == quietDeviceReadStops && Self.isStillThere(device) }

        // Another firmware may have been copied over since the last probe.
        let volume = device.volumeURL
        let look = await quietDeviceRead { FirmwareLook.at(device) }
        guard canGoOn() else { return }
        noticeFirmwareTry(look.situation, on: device, profileID: profileID)
        firmwareStates[profileID] = firmwareState(profileID: profileID, look: look)
        firmwareLooks[profileID] = FirmwareLookOutcome(situation: look.situation)
        let live = look.installs.first(where: \.isLive)
        if let live, deviceFirmware[device.id] != live.firmware { deviceFirmware[device.id] = live.firmware }
        noteConnection(profileID: profileID)
        guard let live else { return }
        guard let source = live.updateSource, let target = live.firmware.build?.target else { return }

        let record: FirmwareCheckRecord?
        do {
            let release = try await Self.firmwareFetcher.release(for: source, target: target)
            let archive = try await Self.firmwareFetcher.archiveCRCs(of: release)
            // Something may have started on the device during the requests.
            if isDeviceBusy {
                if byHand { return showDeviceBusyAlert("Check for updates") }
                // That can take an hour, and nothing is looked at meanwhile.
                isMine = false
                firmwareStates[profileID]?.isChecking = false
                while isDeviceBusy { try await Task.sleep(for: .seconds(2)) }
                guard firmwareStates[profileID]?.isChecking == false else { return }
                isMine = true
                firmwareStates[profileID]?.isChecking = true
            }
            guard canGoOn() else { return }
            let folder = volume.appendingPathComponent(live.folderName, isDirectory: true)
            let crcs = await quietDeviceRead {
                FirmwareUpdateCheck.liveCRCs(folder: folder, isCancelled: { Task.isCancelled })
            }
            guard canGoOn() else { return }
            guard let crcs else { throw FirmwareUnreadableError() }
            let answer = FirmwareUpdateCheck.answer(install: live, release: release, live: crcs, archive: archive)
            record = FirmwareCheckRecord(checkedAt: Date(), installKey: live.installKey, answer: answer, release: release)
        } catch is CancellationError {
            return
        } catch {
            record = FirmwareUpdateCheck.record(ofFailure: error, byHand: byHand,
                                                previous: firmwareStates[profileID]?.record,
                                                installKey: live.installKey, now: Date())
        }
        guard let record, canGoOn() else { return }
        if byHand { devicePages.askedLooks[profileID] = record.checkedAt }
        PreferencesStore.shared.setFirmwareCheck(record, profileID: profileID)
        firmwareStates[profileID]?.record = record
    }

    /// The same volume is still at the device's path.
    static func isStillThere(_ device: MountedDevice) -> Bool {
        // A new URL, so that nothing comes from its cache of resource values.
        let url = URL(fileURLWithPath: device.volumeURL.path, isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]) else { return false }
        return values.volumeUUIDString == device.volumeUUID
    }

    /// How much each parked install holds, for the section that lists them.
    @MainActor
    func loadFirmwareSizes(profileID: UUID) {
        guard iPodHeldByFirmware == nil, let state = firmwareStates[profileID],
              let device = mountedDevice(forProfileID: profileID), !isLeftAloneForDiskMode(device) else { return }
        let parked = state.installs.filter { !$0.isLive && state.sizes[$0.folderName] == nil }
        guard !parked.isEmpty else { return }
        let volume = device.volumeURL
        Task { @MainActor in
            // Quiet, so that Eject can stop it: an open folder keeps the iPod from unmounting.
            let sizes = await quietDeviceRead {
                parked.map { install in
                    (name: install.folderName,
                     bytes: FirmwareInstallFinder.size(of: install, volumeRoot: volume,
                                                       isCancelled: { Task.isCancelled })?.bytes)
                }
            }
            guard Self.isStillThere(device) else { return }
            for case let (name, bytes?) in sizes { firmwareStates[profileID]?.sizes[name] = bytes }
        }
    }
}
