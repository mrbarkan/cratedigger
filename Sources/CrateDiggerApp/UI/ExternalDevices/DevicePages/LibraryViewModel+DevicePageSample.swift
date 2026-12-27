#if DEBUG
import CrateDiggerCore
import Foundation

/// `CRATEDIGGER_DEVICE_PAGE=<page>[:<state>]` shows a device page with made-up
/// values (`DeviceOverviewSample`; `fine` when none is named). `everything`,
/// and a page that is not built yet, show the keys of all pages. These have
/// states of their own, here with the one shown when none is named: Firmware (`update`,
/// `FirmwarePageSample`), Music (`fine`, `MusicPageSample`, with made-up
/// lists), Artwork (`smaller`, `ArtworkPageSample`), iPod Settings
/// (`changed`, `PlayerSettingsSample`) and Setup (`convert`, `SetupPageSample`).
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
        let music = page == .music ? MusicPageSample(rawValue: state ?? "fine") : nil
        let artwork = page == .artwork ? ArtworkPageSample(rawValue: state ?? "smaller") : nil
        let settings = page == .settings ? PlayerSettingsSample(rawValue: state ?? "changed") : nil
        let setup = page == .setup ? SetupPageSample(rawValue: state ?? "convert") : nil
        guard let page, let sample = Self.overview(page, state: state, firmware: firmware, music: music, artwork: artwork,
                                                   settings: settings, setup: setup) else {
            let pages = DevicePage.allCases.map(\.rawValue).joined(separator: ", ")
            let states = page == .firmware ? FirmwarePageSample.allCases.map(\.rawValue)
                : page == .music ? MusicPageSample.allCases.map(\.rawValue)
                : page == .artwork ? ArtworkPageSample.allCases.map(\.rawValue)
                : page == .settings ? PlayerSettingsSample.allCases.map(\.rawValue)
                : page == .setup ? SetupPageSample.allCases.map(\.rawValue) : DeviceOverviewSample.allCases.map(\.rawValue)
            return NSLog("[device-page] expected <page>[:<state>]; pages: %@; states: %@", pages, states.joined(separator: ", "))
        }
        guard !Self.debugWritesRealPreferences, ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            return NSLog("[device-page] refusing: run a renamed copy of the debug binary with CFFIXED_USER_HOME set")
        }

        let facts = music?.facts.device ?? artwork?.facts.device ?? settings?.facts.device ?? setup?.facts.device ?? sample.facts
        var profile = Self.sampleProfile(kind: facts.kind, name: facts.deviceName)
        profile.podBox = facts.preferences
        if let saved = setup?.facts.profile {
            profile.transferSettings = saved.transferSettings
            profile.rootDisplayPath = saved.rootDisplayPath
        }
        PreferencesStore.shared.removeExternalDeviceProfile(id: profile.id)
        PreferencesStore.shared.addExternalDeviceProfile(profile)
        if sample == .everything || !devicePages.isBuilt(page) { devicePages.built = DevicePage.allCases }
        var values = DeviceOverviewValues(
            profile: profile, facts: facts,
            pageFacts: DevicePageFacts(kind: profile.kind, hasRockboxFolder: firmware != nil, hasFirmwareCopy: false,
                                       hasUnfinishedFirmware: false),
            overview: music == nil && artwork == nil && settings == nil && setup == nil ? sample.overview : DeviceOverview(facts))
        values.music = music.map { MusicPageValues($0.facts) }
        values.artwork = artwork.map { ArtworkPageValues($0.facts) }
        values.settings = settings.map { PlayerSettingsValues($0.facts) }
        values.setup = setup.map { SetupPageValues($0.facts) }
        if music != nil { showSampleLists() }
        values.firmware = firmware.map { FirmwarePageValues($0.facts) }
        devicePages.sample = values
        selectSource(.offlineDevice(profileID: profile.id))
        turnDevicePage(to: page)
    }

    private static func overview(_ page: DevicePage, state: String?, firmware: FirmwarePageSample?,
                                 music: MusicPageSample?, artwork: ArtworkPageSample?,
                                 settings: PlayerSettingsSample?, setup: SetupPageSample?) -> DeviceOverviewSample? {
        switch page {
        case .firmware: return firmware?.overview
        case .music: return music == nil ? nil : .fine
        case .artwork: return artwork == nil ? nil : .fine
        case .settings: return settings == nil ? nil : .fine
        case .setup: return setup == nil ? nil : .fine
        default: return DeviceOverviewSample(rawValue: state ?? "fine")
        }
    }

    private func showSampleLists() {
        func counts(_ lists: [(name: String, songs: Int)]) -> [String: Int] {
            Dictionary(uniqueKeysWithValues: lists.map { ($0.name, $0.songs) })
        }
        let crates = MusicPageSample.crates, smart = MusicPageSample.smartCrates
        devicePages.musicLists.show(MusicLists(
            playlists: MusicPageSample.playlists.map { list in
                Playlist(name: list.name, trackURLs: (0..<list.songs).map { URL(fileURLWithPath: "/\($0)") })
            },
            crates: crates.map(\.name), crateCounts: counts(crates), smartCrates: smart.map(\.name), smartCounts: counts(smart)))
        devicePages.musicLists.show(artists: MusicPageSample.artists.map { .init(name: $0.name, songs: $0.songs) })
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
