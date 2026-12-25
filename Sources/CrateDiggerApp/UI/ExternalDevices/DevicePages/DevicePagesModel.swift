import CrateDiggerCore
import Foundation

/// Everything the pages of one device draw, gathered off the views
/// (`LibraryViewModel.refreshDevicePages`). No page reads the device.
struct DeviceOverviewValues: Equatable {
    let profile: ExternalDeviceProfile
    let isConnected: Bool
    /// Firmware work has the iPod, so nothing else may touch it.
    let isHeld: Bool
    /// Which pages the device has, whether they are built or not.
    let pages: [DevicePage]
    let overview: DeviceOverview

    init(profile: ExternalDeviceProfile, facts: DeviceOverviewFacts, pageFacts: DevicePageFacts) {
        self.init(profile: profile, facts: facts, pageFacts: pageFacts, overview: DeviceOverview(facts))
    }

    init(profile: ExternalDeviceProfile, facts: DeviceOverviewFacts, pageFacts: DevicePageFacts,
         overview: DeviceOverview) {
        self.profile = profile
        isConnected = facts.isConnected
        isHeld = facts.firmwareHoldLine != nil
        pages = DevicePages.pages(pageFacts)
        self.overview = overview
    }
}

/// Which page of which device is shown, apart from `LibraryViewModel` so that
/// playback does not draw the pages again. `LibraryViewModel+DevicePages` says
/// which device is chosen and what is known of it.
@MainActor
final class DevicePagesModel: ObservableObject {
    @Published private(set) var state = DevicePageState()
    /// Of the device chosen in SOURCES; nil when that is no saved device.
    @Published private(set) var overview: DeviceOverviewValues?

    #if DEBUG
    /// Shown in place of what is known of the device (`CRATEDIGGER_DEVICE_PAGE`).
    var sample: DeviceOverviewValues?
    /// All pages, for a look at the row with seven keys.
    var built = DevicePages.built
    #else
    private let built = DevicePages.built
    #endif

    private let lastSeenStore: DeviceLastSeenStore
    /// Read once for each device chosen.
    private var lastSeen: (profileID: UUID, volumeUUID: String?, seen: DeviceLastSeen)?

    init(lastSeenStore: DeviceLastSeenStore = DeviceLastSeenStore()) {
        self.lastSeenStore = lastSeenStore
    }

    /// The keys of the device on screen.
    var keys: [DevicePage] { (overview?.pages ?? []).filter(isBuilt) }

    func isBuilt(_ page: DevicePage) -> Bool { built.contains(page) }

    /// What the panel shows. `isCovered`: something else has the room, and the
    /// page is back once it is gone.
    func page(isCovered: Bool) -> DevicePage? {
        overview.map { state.shown(for: $0.profile.id, among: keys, rightColumnTaken: isCovered) }
    }

    func show(_ values: DeviceOverviewValues?) {
        if values != overview { overview = values }
    }

    /// About the device on screen; with none, nothing changes.
    func handle(_ event: DevicePageEvent) {
        guard let overview else { return }
        if case .chose(let page) = event, !keys.contains(page) { return }
        var next = state
        next.handle(event, profileID: overview.profile.id)
        if next != state { state = next }
    }

    func lastSeen(of profile: ExternalDeviceProfile) -> DeviceLastSeen {
        if let lastSeen, lastSeen.profileID == profile.id, lastSeen.volumeUUID == profile.volumeUUID {
            return lastSeen.seen
        }
        let seen = lastSeenStore.load(profileID: profile.id, volumeUUID: profile.volumeUUID)
        lastSeen = (profile.id, profile.volumeUUID, seen)
        return seen
    }

    func forget(profileID: UUID) {
        state.forget(profileID: profileID)
        lastSeenStore.remove(profileID: profileID)
        lastSeen = nil
        if overview?.profile.id == profileID { overview = nil }
    }
}

extension LibrarySource {
    /// The source after devices came or went. `device` is the saved device that
    /// was chosen, `connected` the one at each path now: the choice belongs to
    /// the device, not to the path it happens to have.
    func following(device: UUID?, connected: [String: UUID], saved: Set<UUID>) -> LibrarySource {
        switch self {
        case .device, .offlineDevice: break
        default: return self
        }
        guard let device, saved.contains(device) else { return .localAll }
        if case .device(let path) = self, connected[path] == device { return self }
        guard let path = connected.filter({ $0.value == device }).keys.min() else {
            return .offlineDevice(profileID: device)
        }
        return .device(volumePath: path)
    }
}
