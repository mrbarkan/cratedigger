import Combine
import CrateDiggerCore
import Foundation

/// What is known about the firmware on one saved device while it is mounted.
struct FirmwareState: Equatable {
    /// The live one first (`FirmwareInstallFinder`).
    var installs: [FirmwareInstall]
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
}

/// Which firmware each iPod runs, and whether a newer one exists. Reads the
/// device and writes nothing to it. The decisions are Core's
/// (`Services/Firmware`).
extension LibraryViewModel {
    private static let firmwareFetcher = GitHubFirmwareFetcher()

    /// Called once from `init`: an iPod can stay connected for days, so the
    /// daily check is looked at every hour, not only after a probe.
    @MainActor
    func wireFirmwareChecks() {
        Timer.publish(every: 60 * 60, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.checkDueFirmware() } }
            .store(in: &deviceKeepCancellables)
    }

    /// Lists each saved device's firmware folders off the main actor, then
    /// runs the daily check where one is due. Called after each probe.
    @MainActor
    func refreshFirmware() {
        let targets = mountedDevices.compactMap { device in
            deviceProfile(for: device).map { (device: device, profileID: $0.id) }
        }
        Task { @MainActor in
            let found = await Task.detached(priority: .utility) {
                targets.map { ($0.device.id, $0.profileID,
                               FirmwareInstallFinder.installs(volumeRoot: $0.device.volumeURL)) }
            }.value
            let stillMounted = Set(mountedDevices.map(\.id))
            var next: [UUID: FirmwareState] = [:]
            for (deviceID, profileID, installs) in found where stillMounted.contains(deviceID) && !installs.isEmpty {
                next[profileID] = firmwareState(profileID: profileID, installs: installs)
            }
            if next != firmwareStates { firmwareStates = next }
            checkDueFirmware()
        }
    }

    /// `installs` as just read, with what is known already.
    @MainActor
    private func firmwareState(profileID: UUID, installs: [FirmwareInstall]) -> FirmwareState {
        let old = firmwareStates[profileID]
        return FirmwareState(installs: installs,
                             sizes: old?.installs == installs ? old?.sizes ?? [:] : [:],
                             record: PreferencesStore.shared.firmwareCheck(profileID: profileID),
                             isChecking: old?.isChecking ?? false)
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
              isMatchedByUUID(device, profile) else { return false }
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
        defer { firmwareStates[profileID]?.isChecking = false }
        let stops = quietDeviceReadStops
        func canGoOn() -> Bool { stops == quietDeviceReadStops && Self.isStillThere(device) }

        // Another firmware may have been copied over since the last probe.
        let volume = device.volumeURL
        let installs = await quietDeviceRead { FirmwareInstallFinder.installs(volumeRoot: volume) }
        guard canGoOn() else { return }
        firmwareStates[profileID] = installs.isEmpty ? nil : firmwareState(profileID: profileID, installs: installs)
        guard let live = installs.first(where: \.isLive) else { return }
        if deviceFirmware[device.id] != live.firmware { deviceFirmware[device.id] = live.firmware }
        guard let source = live.updateSource, let target = live.firmware.build?.target else { return }

        let record: FirmwareCheckRecord?
        do {
            let release = try await Self.firmwareFetcher.release(for: source, target: target)
            let archive = try await Self.firmwareFetcher.archiveCRCs(of: release)
            // Something may have started on the device during the requests.
            while isDeviceBusy {
                if byHand { return showDeviceBusyAlert("Check for updates") }
                try await Task.sleep(for: .seconds(2))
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
        PreferencesStore.shared.setFirmwareCheck(record, profileID: profileID)
        firmwareStates[profileID]?.record = record
    }

    /// The same volume is still at the device's path.
    private static func isStillThere(_ device: MountedDevice) -> Bool {
        // A new URL, so that nothing comes from its cache of resource values.
        let url = URL(fileURLWithPath: device.volumeURL.path, isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]) else { return false }
        return values.volumeUUIDString == device.volumeUUID
    }

    /// How much each parked install holds, for the section that lists them.
    @MainActor
    func loadFirmwareSizes(profileID: UUID) {
        guard let state = firmwareStates[profileID], let device = mountedDevice(forProfileID: profileID) else { return }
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
