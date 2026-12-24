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
                let old = firmwareStates[profileID]
                next[profileID] = FirmwareState(
                    installs: installs,
                    sizes: old?.installs == installs ? old?.sizes ?? [:] : [:],
                    record: PreferencesStore.shared.firmwareCheck(profileID: profileID),
                    isChecking: old?.isChecking ?? false)
            }
            if next != firmwareStates { firmwareStates = next }
            for profileID in next.keys { checkFirmware(profileID: profileID, byHand: false) }
        }
    }

    /// Asks the live firmware's maker for its newest release and compares.
    /// By itself it runs once a day, for a device matched by volume UUID and
    /// while nothing else is busy with a device; the button always checks.
    /// A failed check is stored with its date, so the daily one does not repeat.
    @MainActor
    func checkFirmware(profileID: UUID, byHand: Bool) {
        guard let state = firmwareStates[profileID], !state.isChecking,
              let live = state.live, let source = live.updateSource,
              let target = live.firmware.build?.target,
              let device = mountedDevice(forProfileID: profileID),
              let profile = deviceProfile(for: device) else { return }
        if byHand {
            guard !isDeviceBusy else { return showDeviceBusyAlert("Check for updates") }
        } else {
            guard PreferencesStore.shared.checksForFirmware, isMatchedByUUID(device, profile), !isDeviceBusy,
                  FirmwareUpdateCheck.isDue(last: state.currentRecord?.checkedAt, now: Date()) else { return }
        }

        firmwareStates[profileID]?.isChecking = true
        Task { @MainActor in
            defer { firmwareStates[profileID]?.isChecking = false }
            let answer: FirmwareUpdateAnswer
            var release: FirmwareRelease?
            do {
                let newest = try await Self.firmwareFetcher.release(for: source, target: target)
                let archive = try await Self.firmwareFetcher.archiveCRCs(of: newest)
                // Something may have started on the device during the requests.
                guard !isDeviceBusy else {
                    if byHand { showDeviceBusyAlert("Check for updates") }
                    return
                }
                release = newest
                answer = await readFirmwareAnswer(install: live, device: device, release: newest, archive: archive)
            } catch is CancellationError {
                return
            } catch {
                answer = .failed(error.localizedDescription)
            }
            // An iPod that went meanwhile gets no answer at all.
            guard Self.isStillThere(device) else { return }
            let record = FirmwareCheckRecord(checkedAt: Date(), installKey: live.installKey,
                                             answer: answer, release: release)
            PreferencesStore.shared.setFirmwareCheck(record, profileID: profileID)
            firmwareStates[profileID]?.record = record
        }
    }

    /// Reads the live firmware and its decoders, holding the device busy so
    /// that nothing ejects it half way.
    @MainActor
    private func readFirmwareAnswer(install: FirmwareInstall, device: MountedDevice, release: FirmwareRelease,
                                    archive: [String: UInt32]) async -> FirmwareUpdateAnswer {
        isReadingDevice = true
        defer { isReadingDevice = false }
        let folder = device.volumeURL.appendingPathComponent(install.folderName, isDirectory: true)
        return await Task.detached(priority: .utility) {
            guard let live = FirmwareUpdateCheck.liveCRCs(folder: folder) else {
                return .failed("CrateDigger could not read the firmware on the iPod. "
                               + "Reconnect it, then press Check for Updates.")
            }
            return FirmwareUpdateCheck.answer(install: install, release: release, live: live, archive: archive)
        }.value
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
            let sizes = await Task.detached(priority: .utility) {
                parked.map { ($0.folderName, FirmwareInstallFinder.size(of: $0, volumeRoot: volume).bytes) }
            }.value
            guard Self.isStillThere(device) else { return }
            for (name, bytes) in sizes { firmwareStates[profileID]?.sizes[name] = bytes }
        }
    }
}
