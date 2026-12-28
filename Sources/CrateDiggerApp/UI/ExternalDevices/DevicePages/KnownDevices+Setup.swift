import CrateDiggerCore
import Foundation

extension KnownDevices {
    func setupPage(of profile: ExternalDeviceProfile, facts: DeviceOverviewFacts) -> SetupPageFacts {
        var page = SetupPageFacts(device: facts, profile: profile)
        page.leftAloneCount = leftAlone[profile.id] ?? 0
        page.looksDailyForFirmware = looksDailyForFirmware
        page.waiting = waitingSongs[profile.id]
        page.madeAnew = songsMadeAnew[profile.id].flatMap { $0.queue == queues[profile.id] ? $0.answer : nil }
        guard let device = mounted[profile.id] else { return page }
        page.collectsMacFiles = capabilities[device.id]?.contains(.appleDoubleSweep) == true
        page.isClearingChecked = foundNoMacFiles[profile.id] == device
            || doneNow(on: device, of: profile)?.hasClearedMacFiles == true
        return page
    }
}
