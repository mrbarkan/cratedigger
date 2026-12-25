import CrateDiggerCore
import Foundation

/// The time between the two halves of a switch to another firmware, while the
/// owner restarts the iPod into Apple's disk mode. Nothing runs, and nothing on
/// the iPod is unfinished, so Close and Quit need no care.
@MainActor
final class FirmwareRestart {
    let uuid: String
    let sheet: FirmwareSheetModel
    /// Where it is mounted now, or was last: it may come back at another place.
    fileprivate(set) var device: MountedDevice
    fileprivate var connection: UInt64?
    /// Keeps the Mac from going to sleep by itself, which would end the wait.
    private var activity: NSObjectProtocol?

    fileprivate init(device: MountedDevice, uuid: String, sheet: FirmwareSheetModel) {
        self.device = device
        self.uuid = uuid
        self.sheet = sheet
        activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled,
                                                         reason: "Waiting for an iPod to be restarted")
    }

    /// Also after ten minutes: whoever takes longer has left the sheet open.
    fileprivate func letTheMacSleep() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}

/// Ejects the iPod and watches for it. What counts as restarted is Core's
/// (`FirmwareDiskModeWait`). The iPod itself is asked nothing here: where it is
/// mounted and what it calls itself come from the system's own tables.
extension LibraryViewModel {
    /// Called at the end of the first half, in place of a look at the iPod.
    /// Without its sheet nobody would know what to do with an ejected iPod.
    @MainActor
    func waitForDiskMode(_ device: MountedDevice, uuid: String, for sheet: FirmwareSheetModel) {
        guard sheet.controller != nil else { return lookAgain(at: device) }
        let restart = FirmwareRestart(device: device, uuid: uuid, sheet: sheet)
        firmwareRestart = restart
        ejectForDiskMode(restart)
        Task { @MainActor in
            let began = Date()
            while firmwareRestart === restart {
                await look(for: restart)
                // Gone with its window, without a Close.
                if sheet.controller == nil { stopWaitingForDiskMode(of: sheet) }
                if Date().timeIntervalSince(began) > 600 { restart.letTheMacSleep() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Eject Again.
    @MainActor
    func ejectAgainForDiskMode(_ sheet: FirmwareSheetModel) {
        guard let restart = firmwareRestart, restart.sheet === sheet else { return }
        ejectForDiskMode(restart)
    }

    /// The wait begins anew with each eject, from the connection there is now.
    @MainActor
    private func ejectForDiskMode(_ restart: FirmwareRestart) {
        let volume = restart.device.volumeURL, sighting = usbSighting
        restart.sheet.waits(FirmwareDiskModeWait(before: nil))
        Task { @MainActor in
            let before = await Task.detached { sighting(volume) }.value
            guard firmwareRestart === restart else { return }
            restart.sheet.waits(FirmwareDiskModeWait(before: before))
            await stopQuietDeviceReads()
            // An iPod that hangs may never answer this.
            let patience = Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled, firmwareRestart === restart {
                    restart.sheet.ejected(FirmwareVolumeError.noAnswer.localizedDescription)
                }
            }
            let problem = try? await Self.onAThreadOfItsOwn { Self.unmountAndEject(volume) }
            patience.cancel()
            guard firmwareRestart === restart else { return }
            restart.sheet.ejected(problem ?? nil)
        }
    }

    @MainActor
    private func look(for restart: FirmwareRestart) async {
        let uuid = restart.uuid, sighting = usbSighting
        let seen = await Task.detached { () -> (place: URL, sighting: FirmwareUSBSighting?)? in
            MountedFirmwareVolume.place(ofVolume: uuid).map { ($0, sighting($0)) }
        }.value
        guard firmwareRestart === restart else { return }
        if let place = seen?.place, place.path != restart.device.volumeURL.path {
            restart.device = MountedDevice(name: restart.device.name, volumeURL: place, volumeUUID: uuid)
        }
        restart.connection = seen?.sighting?.device
        restart.sheet.sees(seen?.sighting)
    }

    /// Continue: the second half, on the iPod as it is mounted now.
    @MainActor
    func goOnInDiskMode(_ sheet: FirmwareSheetModel) {
        guard let restart = firmwareRestart, restart.sheet === sheet else { return }
        Task { @MainActor in
            // It may have gone since the last look.
            await look(for: restart)
            guard firmwareRestart === restart, let wait = sheet.wait, let job = sheet.flow.goOn(after: wait) else { return }
            if let problem = firmwareStartProblem(on: restart.device, isBusy: isBusyBesideFirmware, for: job, in: sheet) {
                return sheet.refuse(problem)
            }
            diskModeConnection = restart.connection
            // Eject on the last page goes by this list.
            mountedDevices = mountedDevices.map { $0.volumeUUID == restart.uuid ? restart.device : $0 }
            begin(job, on: restart.device, uuid: restart.uuid, for: sheet)
            end(restart)
        }
    }

    /// Close, and a Mac that goes to sleep. The app looks at the iPod again, if
    /// it is there.
    @MainActor
    func stopWaitingForDiskMode(of sheet: FirmwareSheetModel) {
        guard let restart = firmwareRestart, restart.sheet === sheet else { return }
        if sheet.wait?.canContinue == true { diskModeConnection = restart.connection }
        end(restart)
        lookAgain(at: restart.device)
    }

    @MainActor
    private func end(_ restart: FirmwareRestart) {
        restart.letTheMacSleep()
        firmwareRestart = nil
    }

    /// Whether `device` is an iPod that was restarted into Apple's disk mode for
    /// a switch, and is still so. Only a wait proves that mode: some firmwares
    /// give Apple's name too.
    @MainActor
    func isInDiskMode(_ device: MountedDevice) -> Bool {
        diskModeConnection != nil && usbSighting(device.volumeURL)?.device == diskModeConnection
    }

    /// Whether what the app reads for its own sake has to leave `device` alone.
    /// An iPod in Apple's disk mode stopped answering after ten seconds of
    /// reading, and once the app was started again or the cable was out, only its
    /// name on USB hints at that mode. RockWheel gives the same name, and goes
    /// without those reads. What the owner presses for is not held back.
    @MainActor
    func isLeftAloneForDiskMode(_ device: MountedDevice) -> Bool {
        guard deviceProfile(for: device)?.kind == .rockboxIPod else { return false }
        return isInDiskMode(device) || usbSighting(device.volumeURL)?.isNamedByApple == true
    }
}
