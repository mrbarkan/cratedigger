#if DEBUG
import CrateDiggerCore
import Foundation

/// `CRATEDIGGER_DEVICE_PAGE=<page>[:<state>]` shows a device page with made-up
/// values (`DeviceOverviewSample`; `fine` when none is named). `everything`,
/// and a page that is not built yet, show the keys of all pages. The Firmware
/// page has states of its own (`FirmwarePageSample`; `update` when none is named).
///
/// No device is needed, and none is read: the made-up one is saved with a disk
/// that does not exist, so nothing connected is taken for it. As it is saved,
/// the run needs preferences of its own: a renamed copy of the debug binary
/// and `CFFIXED_USER_HOME`.
@MainActor
extension LibraryViewModel {
    func debugShowDevicePage(_ request: String) {
        let parts = request.split(separator: ":", maxSplits: 1).map(String.init)
        let page = parts.first.flatMap(DevicePage.init(rawValue:)), state = parts.count > 1 ? parts[1] : nil
        let firmware = page == .firmware ? FirmwarePageSample(rawValue: state ?? "update") : nil
        guard let page, let sample = page == .firmware ? firmware.map(\.overview) : DeviceOverviewSample(rawValue: state ?? "fine") else {
            let pages = DevicePage.allCases.map(\.rawValue).joined(separator: ", ")
            let states = page == .firmware ? FirmwarePageSample.allCases.map(\.rawValue) : DeviceOverviewSample.allCases.map(\.rawValue)
            return NSLog("[device-page] expected <page>[:<state>]; pages: %@; states: %@", pages, states.joined(separator: ", "))
        }
        guard !Self.debugWritesRealPreferences, ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            return NSLog("[device-page] refusing: run a renamed copy of the debug binary with CFFIXED_USER_HOME set")
        }

        let facts = sample.facts
        let profile = Self.sampleProfile(kind: facts.kind, name: facts.deviceName)
        PreferencesStore.shared.removeExternalDeviceProfile(id: profile.id)
        PreferencesStore.shared.addExternalDeviceProfile(profile)
        if sample == .everything || !devicePages.isBuilt(page) { devicePages.built = DevicePage.allCases }
        var values = DeviceOverviewValues(
            profile: profile, facts: facts,
            pageFacts: DevicePageFacts(kind: profile.kind, hasRockboxFolder: firmware != nil, hasFirmwareCopy: false,
                                       hasUnfinishedFirmware: false),
            overview: sample.overview)
        values.firmware = firmware.map { FirmwarePageValues($0.facts) }
        devicePages.sample = values
        selectSource(.offlineDevice(profileID: profile.id))
        turnDevicePage(to: page)
    }

    private static func sampleProfile(kind: ExternalDeviceKind, name: String) -> ExternalDeviceProfile {
        ExternalDeviceProfile(id: UUID(uuidString: "00000000-0000-4000-8000-0000000DE401")!, name: name, kind: kind,
                              volumeUUID: "00000000-0000-4000-8000-0000000DE402")
    }
}

private extension FirmwarePageSample {
    /// The device it is shown with.
    var overview: DeviceOverviewSample {
        switch self {
        case .unplugged: return .unplugged
        case .neverSeen: return .neverSeen
        case .held: return .held
        case .notAnIPod: return .notAnIPod
        default: return .fine
        }
    }
}
#endif
