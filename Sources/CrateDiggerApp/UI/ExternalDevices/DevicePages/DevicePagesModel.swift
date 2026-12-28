import Combine
import CrateDiggerCore
import Foundation

/// Everything the pages of one device draw, gathered off the views
/// (`LibraryViewModel.refreshDevicePages`). No page reads the device.
struct DeviceOverviewValues: Equatable {
    let profile: ExternalDeviceProfile
    let isConnected: Bool
    /// Where it is mounted now.
    var device: MountedDevice?
    /// Firmware work has the iPod, so nothing else may touch it.
    let isHeld: Bool
    /// A job runs, on this device or another.
    let isBusy: Bool
    let isMusicRead: Bool
    /// Which pages the device has.
    let pages: [DevicePage]
    let overview: DeviceOverview
    let glance: DeviceGlance
    /// nil while there is no telling: away, or held.
    let nextSync: DeviceNextSync?
    /// Under every page.
    let bar: DeviceBar
    /// nil for a device without that page.
    var firmware: FirmwarePageValues?
    var music: MusicPageValues?
    var artwork: ArtworkPageValues?
    var settings: PlayerSettingsValues?
    var setup: SetupPageValues?

    /// Send Videos… and Eject.
    var canUseDevice: Bool { isConnected && !isHeld }

    /// The card has a key and it can be pressed.
    func isLive(_ card: DeviceCard) -> Bool {
        card.action != nil && !isHeld && (isConnected || !card.needsDevice)
    }

    /// Its space may have changed since `before`, or can be read only now:
    /// another device, one that came back, its music was read, a job ended.
    func isSpaceDue(after before: DeviceOverviewValues?) -> Bool {
        guard let device, !isHeld, !isBusy else { return false }
        guard let before, before.profile.id == profile.id, before.device == device, !before.isHeld, !before.isBusy
        else { return true }
        return isMusicRead && !before.isMusicRead
    }

    init(profile: ExternalDeviceProfile, facts: DeviceOverviewFacts, pageFacts: DevicePageFacts) {
        self.init(profile: profile, facts: facts, pageFacts: pageFacts, overview: DeviceOverview(facts))
    }

    init(profile: ExternalDeviceProfile, facts: DeviceOverviewFacts, pageFacts: DevicePageFacts,
         overview: DeviceOverview) {
        self.profile = profile
        isConnected = facts.isConnected
        isHeld = facts.firmwareHoldLine != nil
        isBusy = facts.job != nil
        isMusicRead = facts.songs != nil
        pages = DevicePages.pages(pageFacts)
        self.overview = overview
        glance = DeviceGlance(facts)
        nextSync = DeviceNextSync(facts)
        bar = DeviceBar(facts)
    }
}

/// What a key on a page or on the bar under it does.
enum DevicePagePress: Equatable {
    case card(DeviceCard.Action)
    case sendVideos, eject
    case sync, openConversion, queueSettings, clearQueue
    /// Look Again, for the firmware in use.
    case lookForFirmware
    /// Get to know came on screen: the newest of each firmware.
    case lookUpReleases
    /// The other firmwares are on screen, without their sizes.
    case countFirmwareSizes
    /// It Came Back and Check Again.
    case passFirmwareTry, takeBackFirmwareTry
    case showFirmwareCopies
    /// A key of the Music or the Artwork page.
    case page(DevicePageAction)
    case tick(DeviceKeepChoices.Row, Bool)
    case bringPlaysBackOnSync(Bool)
    case artwork(ArtworkPageChange)
    case setup(DeviceSetupChange)
    case looksDailyForFirmware(Bool)
    /// The ticks came on screen, or the library changed under them.
    case readArtists
    /// Only an address from Core's catalogue or its guide.
    case openAddress(URL)

    /// Sent by a page that came on screen, not by a key.
    var comesByItself: Bool {
        switch self {
        case .lookUpReleases, .countFirmwareSizes, .readArtists: return true
        default: return false
        }
    }
}

/// A row of the iPod Settings page of a saved device.
struct DeviceSettingPlace: Equatable {
    let profileID: UUID
    /// `PlayerSettingsValues.Row.id`.
    let id: String
}

/// A part of a page of a saved device that something leads to.
struct DevicePageSpot: Equatable {
    enum Part: Hashable {
        /// Where it is, on Setup.
        case place
        /// Its card, on Music or Artwork.
        case firstTry(DeviceFirstTry)
    }

    let profileID: UUID
    let part: Part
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
    #endif

    /// Does what a key asks for, for the device on screen. The pages do not see
    /// `LibraryViewModel`.
    var press: (DevicePagePress) -> Void = { _ in }

    /// By saved device. Kept here, and shown once the pages are refreshed.
    var space: [UUID: DeviceSpaceNow] = [:]
    /// Devices whose space is being looked at, and whether to look again after.
    var spaceLooks: [UUID: Bool] = [:]

    /// The device whose Firmware page is bound for its try, until that has
    /// scrolled there.
    @Published private(set) var boundForFirmwareTry: UUID?
    /// The row the iPod Settings page is bound for, until that has scrolled there.
    @Published private(set) var boundForSetting: DeviceSettingPlace?
    /// What a page is bound for, until it has scrolled there.
    @Published private(set) var boundForSpot: DevicePageSpot?
    /// How far the first try of the firmware is on each iPod.
    var openedTries = FirmwareTryOpened()
    /// By saved device: when the owner last asked for a look at new firmware.
    var askedLooks: [UUID: Date] = [:]
    /// The firmware copies on this Mac of devices that are not connected.
    var copiesOfThoseAway: [UUID: [FirmwareCopy]] = [:]
    /// As kept in the preferences.
    var releases = FirmwareGuideReleases()
    var isLookingUpReleases = false

    /// By saved device: what was done on it, for the first tries.
    var done: [UUID: DeviceDoneNow] = [:]
    /// Only the last look counts.
    var doneLook = 0
    /// The tries that found only what the owner put there.
    var unproven = DeviceTriesUnproven()
    /// By saved device: whose picture goes first, once that was worked out.
    var pictureArtists: [UUID: DevicePictureArtist] = [:]
    let musicLists = MusicListsModel()
    /// By saved device: the albums the owner said to leave alone, once read.
    var leftAlone: [UUID: Int] = [:]
    /// By saved device: the disk Clear Now… found nothing on.
    var foundNoMacFiles: [UUID: MountedDevice] = [:]
    /// By saved device: the converted songs that wait, as last looked at, and
    /// what was looked at then or is being looked at now.
    var waitingSongs: [UUID: DeviceWaitingSongs] = [:]
    var waitingLooks: [UUID: WaitingSongsLook] = [:]
    /// By saved device: what Convert Again did, and the queue after it.
    var songsMadeAnew: [UUID: (queue: DeviceSyncQueueSummary?, answer: DeviceSongsMadeAnew)] = [:]
    /// The name and the music folder on Setup while they are being typed. Not
    /// the page's own, so that a text is saved when the page or the app goes.
    let textFields: DeviceTextFields

    /// Something was noted, so what is shown may have changed.
    let noted = PassthroughSubject<Void, Never>()
    private var noting: Task<Void, Never>?
    private var forgotten: Set<UUID> = []

    private let lastSeenStore: DeviceLastSeenStore
    /// Read once for each device chosen.
    private var lastSeen: (profileID: UUID, volumeUUID: String?, seen: DeviceLastSeen)?

    init(lastSeenStore: DeviceLastSeenStore = DeviceLastSeenStore(), prefs: PreferencesStore = .shared) {
        self.lastSeenStore = lastSeenStore
        textFields = DeviceTextFields(prefs: prefs)
    }

    /// The keys of the device on screen.
    var keys: [DevicePage] { overview?.pages ?? [] }

    /// What the panel shows. `isCovered`: something else has the room, and the
    /// page is back once it is gone.
    func page(isCovered: Bool) -> DevicePage? {
        overview.map { state.shown(for: $0.profile.id, among: keys, rightColumnTaken: isCovered) }
    }

    func show(_ values: DeviceOverviewValues?) {
        // The try goes with the plug: it is not to scroll by itself later.
        if let values, !values.isConnected, values.profile.id == boundForFirmwareTry { boundForFirmwareTry = nil }
        if values != overview { overview = values }
        textFields.show(values?.profile)
    }

    /// Nothing for a device that is away: its try is not on the page.
    func bringUpFirmwareTry(isConnected: Bool, profileID: UUID) {
        if isConnected { boundForFirmwareTry = profileID }
    }

    func firmwareTryIsUp(profileID: UUID) {
        if boundForFirmwareTry == profileID { boundForFirmwareTry = nil }
    }

    func bringUpSetting(_ id: String, profileID: UUID) {
        boundForSetting = DeviceSettingPlace(profileID: profileID, id: id)
    }

    func settingIsUp(profileID: UUID) {
        if boundForSetting?.profileID == profileID { boundForSetting = nil }
    }

    func bringUp(_ part: DevicePageSpot.Part, profileID: UUID) {
        boundForSpot = DevicePageSpot(profileID: profileID, part: part)
    }

    func spotIsUp(profileID: UUID) {
        if boundForSpot?.profileID == profileID { boundForSpot = nil }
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

    /// Keeps something on the Mac for when the device is away. Off the main
    /// actor, one note after another.
    func note(_ profile: ExternalDeviceProfile, _ change: @escaping KnownDevices.Note) {
        let store = lastSeenStore, earlier = noting
        noting = Task {
            await earlier?.value
            guard !forgotten.contains(profile.id) else { return }
            let seen = await Task.detached(priority: .utility) {
                store.update(profileID: profile.id, volumeUUID: profile.volumeUUID, change)
            }.value
            guard !forgotten.contains(profile.id) else { return store.remove(profileID: profile.id) }
            if let lastSeen, lastSeen.profileID == profile.id, lastSeen.volumeUUID == profile.volumeUUID {
                self.lastSeen = (profile.id, profile.volumeUUID, seen)
            }
            noted.send()
        }
    }

    /// Once everything noted so far is kept.
    func notesWritten() async { await noting?.value }

    func forget(profileID: UUID) {
        forgotten.insert(profileID)
        state.forget(profileID: profileID)
        lastSeenStore.remove(profileID: profileID)
        lastSeen = nil
        openedTries.startOver(profileID: profileID)
        firmwareTryIsUp(profileID: profileID)
        settingIsUp(profileID: profileID)
        spotIsUp(profileID: profileID)
        space[profileID] = nil
        askedLooks[profileID] = nil
        copiesOfThoseAway[profileID] = nil
        done[profileID] = nil
        pictureArtists[profileID] = nil
        leftAlone[profileID] = nil
        foundNoMacFiles[profileID] = nil
        waitingSongs[profileID] = nil
        waitingLooks[profileID] = nil
        songsMadeAnew[profileID] = nil
        if overview?.profile.id == profileID { show(nil) }
    }
}

/// What the converted songs that wait for a device depend on.
struct WaitingSongsLook: Equatable {
    let queue: DeviceSyncQueueSummary
    let settings: ExternalDeviceTransferSettings
    let isLibraryConnected: Bool
}

/// What has to change before a page of a device can be on screen, from
/// wherever the owner is.
struct DevicePageWay: Equatable {
    /// The compact player has no room for a page.
    let unfolds: Bool
    /// nil when the device is chosen already.
    let source: LibrarySource?

    /// `chosen` is the saved device chosen now, `mountedAt` where the one to
    /// show is connected.
    init(to profileID: UUID, layout: PlayerLayout, chosen: UUID?, mountedAt: String?) {
        unfolds = layout == .compact
        source = chosen == profileID ? nil
            : mountedAt.map { .device(volumePath: $0) } ?? .offlineDevice(profileID: profileID)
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
