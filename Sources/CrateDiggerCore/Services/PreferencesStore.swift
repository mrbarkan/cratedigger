import Foundation

public final class PreferencesStore {

    public static let shared = PreferencesStore()

    private let defaults: UserDefaults
    private let secrets: SecretStoring
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// `secrets` defaults to the keychain in a release build and to
    /// `DevSecretStore` in a debug one — see that type for why.
    public init(defaults: UserDefaults = .standard, secrets: SecretStoring? = nil) {
        #if DEBUG
        let resolvedSecrets = secrets ?? DevSecretStore(defaults: defaults)
        #else
        let resolvedSecrets = secrets ?? KeychainStore()
        #endif
        self.defaults = defaults
        self.secrets = resolvedSecrets
    }

    private enum Key {
        static let windowFrame = "cratedigger.window.frame"
        static let compactWindowFrame = "cratedigger.window.compactFrame"
        static let playerLayout = "cratedigger.ui.playerLayout"
        static let libraryFolderBookmarks = "cratedigger.library.folderBookmarks"
        static let outputDestinationBookmark = "cratedigger.conversion.outputBookmark"
        static let videoFolderBookmark = "cratedigger.video.folderBookmark"
        static let externalDeviceProfiles = "cratedigger.externalDevices.profiles"
        static let lastConversionSelection = "cratedigger.conversion.lastSelection"
        static let customFFmpegPath = "cratedigger.tools.ffmpegPath"
        static let customFFprobePath = "cratedigger.tools.ffprobePath"
        static let oledView = "cratedigger.ui.oledView"
        static let oledMatrixAnimation = "cratedigger.ui.oledMatrixAnimation"
        static let enabledMatrixAnimations = "cratedigger.ui.enabledMatrixAnimations"
        static let statsWindow = "cratedigger.ui.statsWindow"
        static let collapsedSourceSections = "cratedigger.sidebar.collapsedSections"
        static let shuffleEnabled = "cratedigger.playback.shuffle"
        static let repeatMode = "cratedigger.playback.repeatMode"
        static let playbackSnapshot = "cratedigger.playback.snapshot"
        static let dsdOutputMode = "cratedigger.playback.dsdOutputMode"
        static let playbackVolume = "cratedigger.playback.volume"
        static let clickSoundsEnabled = "cratedigger.ui.clickSoundsEnabled"
        static let showHoverTips = "cratedigger.ui.showHoverTips"
        static let subsonicURL = "cratedigger.remote.subsonicURL"
        static let subsonicUsername = "cratedigger.remote.subsonicUsername"
        static let subsonicPassword = "cratedigger.remote.subsonicPassword"
        static let lastFmUsername = "cratedigger.lastfm.username"
        static let lastFmSessionKey = "cratedigger.lastfm.sessionKey"
        static let outputDeviceUID = "cratedigger.audio.outputDeviceUID"
        static let keyboardShortcuts = "cratedigger.ui.keyboardShortcuts"
        static let cdAnimationSpeed = "cratedigger.ui.cdAnimationSpeed"
        static let volumeReadoutUnit = "cratedigger.ui.volumeReadoutUnit"
        static let managedLibraryFolderBookmark = "cratedigger.library.managedFolderBookmark"
        static let copyOnImport = "cratedigger.library.copyOnImport"
        static let deleteOriginalsAfterCopy = "cratedigger.library.deleteOriginalsAfterCopy"
        static let duplicateScanMode = "cratedigger.cleanup.duplicateScanMode"
        static let duplicateIgnoreSignatures = "cratedigger.cleanup.duplicateIgnoreSignatures"
        static let organiseByAlbumArtist = "cratedigger.library.organiseByAlbumArtist"
        static let keepLibraryOrganised = "cratedigger.library.keepLibraryOrganised"
        static let cratesIndexFolderBookmark = "cratedigger.library.cratesIndexFolderBookmark"
        static let crateOrder = "cratedigger.library.crateOrder"
        static let trackSortField = "cratedigger.browser.trackSortField"
        static let trackSortAscending = "cratedigger.browser.trackSortAscending"
        static let artistSortField = "cratedigger.browser.artistSortField"
        static let artistSortAscending = "cratedigger.browser.artistSortAscending"
        static let albumSortField = "cratedigger.browser.albumSortField"
        static let albumSortAscending = "cratedigger.browser.albumSortAscending"
        static let showSortControls = "cratedigger.browser.showSortControls"
        static let showSearchField = "cratedigger.browser.showSearchField"
        static let browserViews = "cratedigger.browser.views"
        static let browserLayout = "cratedigger.browser.layout"
        static let trackColumns = "cratedigger.browser.trackColumns"
        static let playlistBrowserLayout = "cratedigger.browser.playlistLayout"
        static let scrubLock = "cratedigger.transport.scrubLock"
        static let gaplessPlayback = "cratedigger.transport.gapless"
        static let secureRip = "cratedigger.cd.secureRip"
        static let artistLookups = "cratedigger.artists.lookups"
        static let checksForFirmware = "cratedigger.firmware.checks"
        static let firmwareGuideReleases = "cratedigger.firmware.guide"
        static let widgetIdleMode = "cratedigger.widget.idleMode"
        static let widgetPlayingMode = "cratedigger.widget.playingMode"
        static let miniPlayerArtMode = "cratedigger.miniplayer.artMode"
        static let hasCompletedFirstRunSetup = "cratedigger.onboarding.completed"
        static let hasSeenWelcomeTour = "cratedigger.onboarding.tourSeen"
        static let lastWhatsNewVersion = "cratedigger.onboarding.whatsNewVersion"
        static let starterContentInstalled = "cratedigger.onboarding.starterInstalled"
        static let streamSources = "cratedigger.radio.streamSources"
        static let streamEngine = "cratedigger.radio.engine"
        static let customYtDlpPath = "cratedigger.tools.ytdlpPath"
        static let discogsToken = "cratedigger.artwork.discogsToken"
        static let betaUpdates = "cratedigger.updates.betaChannel"
        /// "labs" because it began as a Terminal-only switch; kept so it still reads.
        static let assistantEnabled = "cratedigger.labs.llm"
        static let albumGroups = "cratedigger.library.albumGroups"
        static let selectedThemeID = "cratedigger.ui.selectedThemeID"
        static let hasAcknowledgedStreamDownloadNotice = "cratedigger.radio.downloadNoticeAcknowledged"
        static let widgetExtensionBuild = "cratedigger.widget.extensionBuild"
    }

    // MARK: - Window frame

    public var savedWindowFrame: CGRect? {
        get {
            guard let data = defaults.data(forKey: Key.windowFrame) else { return nil }
            return try? decoder.decode(CGRect.self, from: data)
        }
        set {
            if let value = newValue, let data = try? encoder.encode(value) {
                defaults.set(data, forKey: Key.windowFrame)
            } else {
                defaults.removeObject(forKey: Key.windowFrame)
            }
        }
    }

    /// The compact player's frame, kept apart from `savedWindowFrame` so each
    /// layout reopens where it was left.
    public var savedCompactWindowFrame: CGRect? {
        get {
            guard let data = defaults.data(forKey: Key.compactWindowFrame) else { return nil }
            return try? decoder.decode(CGRect.self, from: data)
        }
        set {
            if let value = newValue, let data = try? encoder.encode(value) {
                defaults.set(data, forKey: Key.compactWindowFrame)
            } else {
                defaults.removeObject(forKey: Key.compactWindowFrame)
            }
        }
    }

    // MARK: - Player layout

    /// Nil when never set or when the stored value is not a known layout.
    public var playerLayout: PlayerLayout? {
        get { defaults.string(forKey: Key.playerLayout).flatMap(PlayerLayout.init(rawValue:)) }
        set {
            if let value = newValue {
                defaults.set(value.rawValue, forKey: Key.playerLayout)
            } else {
                defaults.removeObject(forKey: Key.playerLayout)
            }
        }
    }

    // MARK: - Library folder bookmarks

    public var savedLibraryFolderBookmarks: [Data] {
        get { defaults.array(forKey: Key.libraryFolderBookmarks) as? [Data] ?? [] }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: Key.libraryFolderBookmarks)
            } else {
                defaults.set(newValue, forKey: Key.libraryFolderBookmarks)
            }
        }
    }

    // MARK: - Managed Library Folder Settings

    public var managedLibraryFolderBookmark: Data? {
        get { defaults.data(forKey: Key.managedLibraryFolderBookmark) }
        set {
            if let data = newValue {
                defaults.set(data, forKey: Key.managedLibraryFolderBookmark)
            } else {
                defaults.removeObject(forKey: Key.managedLibraryFolderBookmark)
            }
        }
    }

    public var copyOnImport: Bool {
        get {
            if defaults.object(forKey: Key.copyOnImport) == nil { return true }
            return defaults.bool(forKey: Key.copyOnImport)
        }
        set { defaults.set(newValue, forKey: Key.copyOnImport) }
    }

    public var deleteOriginalsAfterCopy: Bool {
        get { defaults.bool(forKey: Key.deleteOriginalsAfterCopy) }
        set { defaults.set(newValue, forKey: Key.deleteOriginalsAfterCopy) }
    }

    /// Last-used duplicate scan mode ("strict" / "broad"); nil → strict.
    public var duplicateScanMode: String? {
        get { defaults.string(forKey: Key.duplicateScanMode) }
        set { defaults.set(newValue, forKey: Key.duplicateScanMode) }
    }

    /// Signatures of duplicate groups the user marked "not a duplicate".
    public var duplicateIgnoreSignatures: [String] {
        get { defaults.stringArray(forKey: Key.duplicateIgnoreSignatures) ?? [] }
        set { defaults.set(newValue, forKey: Key.duplicateIgnoreSignatures) }
    }

    public var organiseByAlbumArtist: Bool {
        get {
            if defaults.object(forKey: Key.organiseByAlbumArtist) == nil { return true }
            return defaults.bool(forKey: Key.organiseByAlbumArtist)
        }
        set { defaults.set(newValue, forKey: Key.organiseByAlbumArtist) }
    }

    public var keepLibraryOrganised: Bool {
        get {
            if defaults.object(forKey: Key.keepLibraryOrganised) == nil { return true }
            return defaults.bool(forKey: Key.keepLibraryOrganised)
        }
        set { defaults.set(newValue, forKey: Key.keepLibraryOrganised) }
    }

    public var cratesIndexFolderBookmark: Data? {
        get { defaults.data(forKey: Key.cratesIndexFolderBookmark) }
        set {
            if let data = newValue {
                defaults.set(data, forKey: Key.cratesIndexFolderBookmark)
            } else {
                defaults.removeObject(forKey: Key.cratesIndexFolderBookmark)
            }
        }
    }

    /// The Mac folder videos were last converted into.
    public var savedVideoFolderBookmark: Data? {
        get { defaults.data(forKey: Key.videoFolderBookmark) }
        set { defaults.set(newValue, forKey: Key.videoFolderBookmark) }
    }

    // MARK: - Output destination bookmark

    public var savedOutputDestinationBookmark: Data? {
        get { defaults.data(forKey: Key.outputDestinationBookmark) }
        set {
            if let data = newValue {
                defaults.set(data, forKey: Key.outputDestinationBookmark)
            } else {
                defaults.removeObject(forKey: Key.outputDestinationBookmark)
            }
        }
    }

    // MARK: - External device profiles

    /// Read anywhere, written only here: a caller that could save the list
    /// would save old copies with it. See `changeExternalDeviceProfile`.
    public internal(set) var savedExternalDeviceProfiles: [ExternalDeviceProfile] {
        get {
            guard let data = defaults.data(forKey: Key.externalDeviceProfiles) else {
                return []
            }
            return readExternalDeviceProfiles(from: data).profiles
        }
        set {
            // Elements this build cannot decode (a profile a newer build wrote,
            // with a device kind this one does not know) are kept as raw JSON
            // and written back after the profiles, so an older build never
            // destroys a newer build's devices.
            let preserved: [Data]
            if let stored = defaults.data(forKey: Key.externalDeviceProfiles) {
                preserved = readExternalDeviceProfiles(from: stored).undecodable
            } else {
                preserved = []
            }
            if newValue.isEmpty && preserved.isEmpty {
                defaults.removeObject(forKey: Key.externalDeviceProfiles)
                return
            }
            do {
                // Each profile is encoded alone with the store's own encoder, so
                // all-valid data is byte-identical to encoding the array.
                let pieces = try newValue.map { try encoder.encode($0) } + preserved
                var out = Data("[".utf8)
                for (index, piece) in pieces.enumerated() {
                    if index > 0 { out.append(UInt8(ascii: ",")) }
                    out.append(piece)
                }
                out.append(UInt8(ascii: "]"))
                defaults.set(out, forKey: Key.externalDeviceProfiles)
            } catch {
                AppLog.prefs.error("Could not encode device profiles; stored list left as it was")
            }
        }
    }

    /// Reads the stored array element by element. `undecodable` holds the raw
    /// JSON of each element that is not an `ExternalDeviceProfile` here. Data
    /// that is not a JSON array at all reads as empty, with nothing to keep.
    private func readExternalDeviceProfiles(from data: Data) -> (profiles: [ExternalDeviceProfile], undecodable: [Data]) {
        guard let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            AppLog.prefs.error("Stored device profiles are not a JSON array; reading none")
            return ([], [])
        }
        var profiles: [ExternalDeviceProfile] = []
        var undecodable: [Data] = []
        for element in elements {
            guard JSONSerialization.isValidJSONObject([element]),
                  let raw = try? JSONSerialization.data(withJSONObject: element, options: [.fragmentsAllowed])
            else { continue }
            if let profile = try? decoder.decode(ExternalDeviceProfile.self, from: raw) {
                profiles.append(profile)
            } else {
                undecodable.append(raw)
            }
        }
        if !undecodable.isEmpty {
            AppLog.prefs.debug("Skipped \(undecodable.count, privacy: .public) device profile(s) this build cannot read; kept for newer builds")
        }
        return (profiles, undecodable)
    }

    /// Adds a device that is not saved yet; one with this id is left as it is.
    public func addExternalDeviceProfile(_ profile: ExternalDeviceProfile) {
        let profiles = savedExternalDeviceProfiles
        guard !profiles.contains(where: { $0.id == profile.id }) else { return }
        saveExternalDeviceProfiles(profiles + [profile])
    }

    /// Changes the device as it is saved now, never an older copy of it.
    /// nil when it is no longer saved: a late change does not bring it back.
    /// Saves, dates and announces it only when something changed.
    @MainActor @discardableResult
    public func changeExternalDeviceProfile(_ id: UUID,
                                            _ change: (inout ExternalDeviceProfile) -> Void) -> ExternalDeviceProfile? {
        var profiles = savedExternalDeviceProfiles
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return nil }
        var profile = profiles[index]
        change(&profile)
        guard profile != profiles[index] else { return profile }
        profile.updatedAt = Date()
        profiles[index] = profile
        saveExternalDeviceProfiles(profiles)
        return profile
    }

    /// Sorted by name, and announced.
    private func saveExternalDeviceProfiles(_ profiles: [ExternalDeviceProfile]) {
        savedExternalDeviceProfiles = profiles.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        NotificationCenter.default.post(name: Self.deviceProfilesDidChange, object: nil)
    }

    public func removeExternalDeviceProfile(id: UUID) {
        savedExternalDeviceProfiles = savedExternalDeviceProfiles.filter { $0.id != id }
        setPodBoxArtCacheMark(nil, profileID: id)
        NotificationCenter.default.post(name: Self.deviceProfilesDidChange, object: nil)
    }

    /// What CrateDigger noted when it last changed covers or artist pictures
    /// on a PodBox iPod (key `podBoxArtCacheMark.<profileID>`), so the
    /// reminder to rebuild its art cache holds until the player has done it.
    /// A date saved by an earlier build under `podBoxLastArtWrite.<profileID>`
    /// reads as a mark with no recorded stamp.
    public func podBoxArtCacheMark(profileID: UUID) -> PodBoxNextSteps.ArtCacheMark? {
        if let data = defaults.data(forKey: Self.podBoxArtCacheMarkKey(profileID)),
           let mark = try? JSONDecoder().decode(PodBoxNextSteps.ArtCacheMark.self, from: data) {
            return mark
        }
        guard let date = defaults.object(forKey: Self.podBoxLastArtWriteKey(profileID)) as? Date else { return nil }
        return PodBoxNextSteps.ArtCacheMark(wroteAt: date, stampAtWrite: nil, recordedStamp: false)
    }

    /// nil clears the reminder.
    public func setPodBoxArtCacheMark(_ mark: PodBoxNextSteps.ArtCacheMark?, profileID: UUID) {
        defaults.removeObject(forKey: Self.podBoxLastArtWriteKey(profileID))
        if let mark, let data = try? JSONEncoder().encode(mark) {
            defaults.set(data, forKey: Self.podBoxArtCacheMarkKey(profileID))
        } else {
            defaults.removeObject(forKey: Self.podBoxArtCacheMarkKey(profileID))
        }
    }

    static func podBoxArtCacheMarkKey(_ profileID: UUID) -> String {
        "podBoxArtCacheMark.\(profileID.uuidString)"
    }

    /// The earlier build's key: a plain date, read once and dropped on the next save.
    static func podBoxLastArtWriteKey(_ profileID: UUID) -> String {
        "podBoxLastArtWrite.\(profileID.uuidString)"
    }

    /// Posted whenever a device profile is added, edited, or removed, so the
    /// Sources sidebar (which only lists volumes matching a saved profile) can
    /// re-filter without waiting for a mount event.
    public static let deviceProfilesDidChange = Notification.Name("CrateDiggerDeviceProfilesChanged")

    // MARK: - Firmware

    /// Look for new firmware once a day while an iPod is connected.
    public var checksForFirmware: Bool {
        get { defaults.object(forKey: Key.checksForFirmware) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.checksForFirmware) }
    }

    /// The last check for this iPod. nil too for one a newer build wrote that
    /// this one cannot read, so it is simply checked again.
    public func firmwareCheck(profileID: UUID) -> FirmwareCheckRecord? {
        defaults.data(forKey: Self.firmwareCheckKey(profileID))
            .flatMap { try? decoder.decode(FirmwareCheckRecord.self, from: $0) }
    }

    public func setFirmwareCheck(_ record: FirmwareCheckRecord?, profileID: UUID) {
        if let record, let data = try? encoder.encode(record) {
            defaults.set(data, forKey: Self.firmwareCheckKey(profileID))
        } else {
            defaults.removeObject(forKey: Self.firmwareCheckKey(profileID))
        }
    }

    /// The newest releases the firmware guide knows. Empty for what another
    /// build wrote and this one cannot read, so they are asked for again.
    public var firmwareGuideReleases: FirmwareGuideReleases {
        get {
            defaults.data(forKey: Key.firmwareGuideReleases)
                .flatMap { try? decoder.decode(FirmwareGuideReleases.self, from: $0) } ?? FirmwareGuideReleases()
        }
        set {
            if let data = try? encoder.encode(newValue) { defaults.set(data, forKey: Key.firmwareGuideReleases) }
        }
    }

    private static func firmwareCheckKey(_ profileID: UUID) -> String {
        "cratedigger.firmware.check.\(profileID.uuidString)"
    }

    // MARK: - Theming

    /// The active 3rd-party/installed theme's stable id, or `nil` to follow
    /// the built-in light/dark/system pairing (today's exact behavior — see
    /// `CarbonThemed`). Picking a specific theme is picking its declared
    /// appearance too, same as choosing a Winamp skin.
    public var selectedThemeID: String? {
        get { defaults.string(forKey: Key.selectedThemeID) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.selectedThemeID)
            } else {
                defaults.removeObject(forKey: Key.selectedThemeID)
            }
            NotificationCenter.default.post(name: Self.themesDidChange, object: nil)
        }
    }

    /// Posted when the selected theme changes, or a manual re-scan of the
    /// themes folder completes, so `CarbonThemed` and the theme picker
    /// refresh without polling.
    public static let themesDidChange = Notification.Name("CrateDiggerThemesChanged")

    // MARK: - Last-used conversion selection

    public func savedLastConversionSelection<T: Decodable>(as type: T.Type) -> T? {
        guard let data = defaults.data(forKey: Key.lastConversionSelection) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    public func saveLastConversionSelection<T: Encodable>(_ value: T) {
        if let data = try? encoder.encode(value) {
            defaults.set(data, forKey: Key.lastConversionSelection)
        }
    }

    // MARK: - Custom tool paths

    public var customFFmpegPath: String? {
        get { defaults.string(forKey: Key.customFFmpegPath) }
        set {
            if let value = newValue, !value.isEmpty {
                defaults.set(value, forKey: Key.customFFmpegPath)
            } else {
                defaults.removeObject(forKey: Key.customFFmpegPath)
            }
        }
    }

    public var customFFprobePath: String? {
        get { defaults.string(forKey: Key.customFFprobePath) }
        set {
            if let value = newValue, !value.isEmpty {
                defaults.set(value, forKey: Key.customFFprobePath)
            } else {
                defaults.removeObject(forKey: Key.customFFprobePath)
            }
        }
    }

    // MARK: - UI state

    public var savedOLEDView: String? {
        get { defaults.string(forKey: Key.oledView) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.oledView)
            } else {
                defaults.removeObject(forKey: Key.oledView)
            }
        }
    }

    /// The `MatrixAnimationKind` raw values ticked in Settings ▸ Interface,
    /// which the status LED and View ▸ Display Animation offer. nil (never
    /// set) means all of them; read through `MatrixAnimationKind.enabled(persisted:)`.
    public var enabledMatrixAnimations: [String]? {
        get { defaults.stringArray(forKey: Key.enabledMatrixAnimations) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.enabledMatrixAnimations)
            } else {
                defaults.removeObject(forKey: Key.enabledMatrixAnimations)
            }
        }
    }

    /// `MatrixAnimationKind.rawValue` the NOW screen's matrix was last playing.
    /// Kept as a string, not the enum, so a value this build no longer knows
    /// reaches `MatrixAnimationKind(persisted:)` and falls back there.
    public var oledMatrixAnimation: String? {
        get { defaults.string(forKey: Key.oledMatrixAnimation) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.oledMatrixAnimation)
            } else {
                defaults.removeObject(forKey: Key.oledMatrixAnimation)
            }
        }
    }

    /// `ListeningWindow.rawValue` the STATS screen was last showing.
    public var savedStatsWindow: String? {
        get { defaults.string(forKey: Key.statsWindow) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.statsWindow)
            } else {
                defaults.removeObject(forKey: Key.statsWindow)
            }
        }
    }

    public var savedShuffleEnabled: Bool {
        get { defaults.bool(forKey: Key.shuffleEnabled) }
        set { defaults.set(newValue, forKey: Key.shuffleEnabled) }
    }

    /// Sources-sidebar section titles the user has collapsed (chevron toggles).
    public var collapsedSourceSections: [String] {
        get { defaults.stringArray(forKey: Key.collapsedSourceSections) ?? [] }
        set { defaults.set(newValue, forKey: Key.collapsedSourceSections) }
    }

    public var savedRepeatMode: String? {
        get { defaults.string(forKey: Key.repeatMode) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.repeatMode)
            } else {
                defaults.removeObject(forKey: Key.repeatMode)
            }
        }
    }

    /// Raw JSON of a `PlaybackSnapshot`: the transport at last quit.
    /// `LibraryViewModel+Resume` owns (de)serialization. Bounded by
    /// `PlaybackSnapshot.maxUpNext`, so this stays in the tens of KB.
    public var playbackSnapshotData: Data? {
        get { defaults.data(forKey: Key.playbackSnapshot) }
        set {
            if let data = newValue {
                defaults.set(data, forKey: Key.playbackSnapshot)
            } else {
                defaults.removeObject(forKey: Key.playbackSnapshot)
            }
        }
    }

    public var savedDSDOutputMode: String? {
        get { defaults.string(forKey: Key.dsdOutputMode) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.dsdOutputMode)
            } else {
                defaults.removeObject(forKey: Key.dsdOutputMode)
            }
        }
    }

    /// Last fader position (0…1). Optional so "never set" is distinguishable
    /// from a deliberate 0 (muted).
    public var savedPlaybackVolume: Double? {
        get { defaults.object(forKey: Key.playbackVolume) as? Double }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.playbackVolume)
            } else {
                defaults.removeObject(forKey: Key.playbackVolume)
            }
        }
    }

    public var savedTrackSortField: String? {
        get { defaults.string(forKey: Key.trackSortField) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.trackSortField)
            } else {
                defaults.removeObject(forKey: Key.trackSortField)
            }
        }
    }

    /// User's manual crate ordering for the Sources sidebar. Empty until the user
    /// drags a crate; crates absent from this list fall back to alphabetical.
    public var savedCrateOrder: [String] {
        get { defaults.array(forKey: Key.crateOrder) as? [String] ?? [] }
        set { defaults.set(newValue, forKey: Key.crateOrder) }
    }

    /// Columns shown in the flat Track browser, in display order. Empty until the
    /// user picks; `TrackColumn.selection(fromSaved:)` supplies the default.
    public var savedTrackColumns: [String] {
        get { defaults.array(forKey: Key.trackColumns) as? [String] ?? [] }
        set { defaults.set(newValue, forKey: Key.trackColumns) }
    }

    /// Browser layout remembered for playlist sources, separately from the
    /// library's. A playlist is an ordered list, so Artist · Album · Track is the
    /// wrong shape for it — but if you override that, the override sticks.
    public var savedPlaylistBrowserLayout: String? {
        get { defaults.string(forKey: Key.playlistBrowserLayout) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Key.playlistBrowserLayout)
            } else {
                defaults.removeObject(forKey: Key.playlistBrowserLayout)
            }
        }
    }

    /// Each source's browser view, keyed by `LibrarySource.persistenceKey`.
    /// A key with no entry falls back to the legacy layout keys below, which
    /// is the whole migration: a user who had `Album · Track` keeps it
    /// everywhere until they change one crate.
    ///
    /// Read and written an entry at a time (`BrowserViewArchive`), so a view
    /// this build cannot read costs only itself and survives a write.
    public var savedBrowserViews: [String: BrowserView] {
        get { BrowserViewArchive.views(in: defaults.data(forKey: Key.browserViews)) }
        set {
            defaults.set(BrowserViewArchive.data(for: newValue,
                                                 keepingUnreadableIn: defaults.data(forKey: Key.browserViews)),
                         forKey: Key.browserViews)
        }
    }

    public var savedBrowserLayout: String? {
        get { defaults.string(forKey: Key.browserLayout) }
        set {
            if let value = newValue {
                defaults.set(value, forKey: Key.browserLayout)
            } else {
                defaults.removeObject(forKey: Key.browserLayout)
            }
        }
    }

    public var savedScrubLockEnabled: Bool {
        get { defaults.bool(forKey: Key.scrubLock) }
        set { defaults.set(newValue, forKey: Key.scrubLock) }
    }

    /// Real-EQ master enable + the 12 per-band gains (dB).
    public var savedEQEnabled: Bool {
        get { defaults.bool(forKey: "cratedigger.eq.enabled") }
        set { defaults.set(newValue, forKey: "cratedigger.eq.enabled") }
    }

    public var savedEQGains: [Double] {
        get { (defaults.array(forKey: "cratedigger.eq.gains") as? [Double]) ?? [] }
        set { defaults.set(newValue, forKey: "cratedigger.eq.gains") }
    }

    /// The user EQ slots. Always returns `CustomEQPreset.slotCount` entries,
    /// padding a list saved when there were fewer slots, so the editor can
    /// index them without bounds checks.
    public var customEQPresets: [CustomEQPreset] {
        get {
            guard let data = defaults.data(forKey: "cratedigger.eq.custom"),
                  let stored = try? JSONDecoder().decode([CustomEQPreset].self, from: data)
            else { return CustomEQPreset.emptySlots }
            let defaults = CustomEQPreset.emptySlots
            return (0..<CustomEQPreset.slotCount).map { i in
                i < stored.count ? stored[i] : defaults[i]
            }
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "cratedigger.eq.custom") }
    }

    /// Quick EQ: the fader under the pointer follows ↑/↓ and W/S, and ←/→
    /// and A/D select its neighbour. Off by default, since it takes the
    /// arrows from volume and the browser while the EQ is open.
    public var quickEQEnabled: Bool {
        get { defaults.bool(forKey: "cratedigger.eq.quick") }
        set { defaults.set(newValue, forKey: "cratedigger.eq.quick") }
    }

    public var savedMiniPlayerArtMode: String? {
        get { defaults.string(forKey: Key.miniPlayerArtMode) }
        set {
            if let value = newValue { defaults.set(value, forKey: Key.miniPlayerArtMode) }
            else { defaults.removeObject(forKey: Key.miniPlayerArtMode) }
        }
    }

    public var hasCompletedFirstRunSetup: Bool {
        get { defaults.bool(forKey: Key.hasCompletedFirstRunSetup) }
        set { defaults.set(newValue, forKey: Key.hasCompletedFirstRunSetup) }
    }

    /// Whether the visual welcome tour has been shown. Cleared from Preferences
    /// ("Show welcome tour at next launch") to replay it on the next start.
    public var hasSeenWelcomeTour: Bool {
        get { defaults.bool(forKey: Key.hasSeenWelcomeTour) }
        set { defaults.set(newValue, forKey: Key.hasSeenWelcomeTour) }
    }

    /// The personal-use notice shown before the first stream download. Set only
    /// when the user goes ahead; Cancel shows it again next time.
    public var hasAcknowledgedStreamDownloadNotice: Bool {
        get { defaults.bool(forKey: Key.hasAcknowledgedStreamDownloadNotice) }
        set { defaults.set(newValue, forKey: Key.hasAcknowledgedStreamDownloadNotice) }
    }

    /// The app build that last made sure the Now Playing widget's extension is
    /// its own, so an update ends the old build's extension exactly once.
    public var widgetExtensionBuild: String? {
        get { defaults.string(forKey: Key.widgetExtensionBuild) }
        set { defaults.set(newValue, forKey: Key.widgetExtensionBuild) }
    }

    /// The app version whose release notes have already been shown, so they
    /// appear once per update rather than every launch. `nil` on a fresh
    /// install — see `shouldShowWhatsNew(for:)` for why that isn't a reason to
    /// show them.
    public var lastWhatsNewVersion: String? {
        get { defaults.string(forKey: Key.lastWhatsNewVersion) }
        set { defaults.set(newValue, forKey: Key.lastWhatsNewVersion) }
    }

    /// True only for someone who has used a previous version. A first-time user
    /// gets the welcome tour; following it with "what's new since a release you
    /// never ran" would be noise.
    ///
    /// Compared by major.minor: a patch release (2.2.0 → 2.2.1) carries the
    /// same list, and showing it again the day after reads as a bug.
    public func shouldShowWhatsNew(for version: String) -> Bool {
        guard hasSeenWelcomeTour else { return false }
        let feature = { (v: String) in v.split(separator: ".").prefix(2).joined(separator: ".") }
        return lastWhatsNewVersion.map(feature) != feature(version)
    }

    /// Whether the bundled starter album has been copied into the library, so
    /// it's installed at most once per preferences domain.
    public var starterContentInstalled: Bool {
        get { defaults.bool(forKey: Key.starterContentInstalled) }
        set { defaults.set(newValue, forKey: Key.starterContentInstalled) }
    }

    public var savedTrackSortAscending: Bool {
        get {
            // Default ascending when never set.
            if defaults.object(forKey: Key.trackSortAscending) == nil { return true }
            return defaults.bool(forKey: Key.trackSortAscending)
        }
        set { defaults.set(newValue, forKey: Key.trackSortAscending) }
    }

    public var savedArtistSortField: String? {
        get { defaults.string(forKey: Key.artistSortField) }
        set {
            if let value = newValue { defaults.set(value, forKey: Key.artistSortField) }
            else { defaults.removeObject(forKey: Key.artistSortField) }
        }
    }

    public var savedArtistSortAscending: Bool {
        get {
            if defaults.object(forKey: Key.artistSortAscending) == nil { return true }
            return defaults.bool(forKey: Key.artistSortAscending)
        }
        set { defaults.set(newValue, forKey: Key.artistSortAscending) }
    }

    public var savedAlbumSortField: String? {
        get { defaults.string(forKey: Key.albumSortField) }
        set {
            if let value = newValue { defaults.set(value, forKey: Key.albumSortField) }
            else { defaults.removeObject(forKey: Key.albumSortField) }
        }
    }

    public var savedAlbumSortAscending: Bool {
        get {
            if defaults.object(forKey: Key.albumSortAscending) == nil { return true }
            return defaults.bool(forKey: Key.albumSortAscending)
        }
        set { defaults.set(newValue, forKey: Key.albumSortAscending) }
    }

    /// Whether the browser's search field is on screen. Visible by default: a
    /// search field you cannot see is one you forget the app has.
    public var savedShowSearchField: Bool {
        get {
            if defaults.object(forKey: Key.showSearchField) == nil { return true }
            return defaults.bool(forKey: Key.showSearchField)
        }
        set { defaults.set(newValue, forKey: Key.showSearchField) }
    }

    /// Buffer the next track while the current one plays, so an album that was
    /// recorded continuously plays without a seam. On unless a listener turns
    /// it off: the look-ahead keeps a second decoder open, and a stubborn
    /// output device is easier to diagnose with it out of the way.
    public var gaplessPlaybackEnabled: Bool {
        get {
            if defaults.object(forKey: Key.gaplessPlayback) == nil { return true }
            return defaults.bool(forKey: Key.gaplessPlayback)
        }
        set { defaults.set(newValue, forKey: Key.gaplessPlayback) }
    }

    /// Settings ▸ Integrations ▸ "Look up artist info and photos": the
    /// background worker that fills in artist pages from MusicBrainz,
    /// Wikidata, Wikipedia and Deezer. On unless turned off; off stops the
    /// worker, and Look Up Again on an artist page still works.
    public var artistLookupsEnabled: Bool {
        get {
            if defaults.object(forKey: Key.artistLookups) == nil { return true }
            return defaults.bool(forKey: Key.artistLookups)
        }
        set { defaults.set(newValue, forKey: Key.artistLookups) }
    }

    /// Rip audio CDs in Secure Mode: every sector read twice, compared, and
    /// re-read until it agrees (see `SecureRipEngine`). Off unless chosen: it
    /// takes at least twice as long, and most discs read cleanly the first time.
    public var secureRipEnabled: Bool {
        get { defaults.bool(forKey: Key.secureRip) }
        set { defaults.set(newValue, forKey: Key.secureRip) }
    }

    /// The Now Playing widget's modes, as raw values. The types live in the
    /// NowPlayingFeed target, which Core does not link; the app's
    /// `widgetIdleMode` / `widgetPlayingMode` wrap these. Nil means the default.
    public var widgetIdleModeRaw: String? {
        get { defaults.string(forKey: Key.widgetIdleMode) }
        set { defaults.set(newValue, forKey: Key.widgetIdleMode) }
    }

    public var widgetPlayingModeRaw: String? {
        get { defaults.string(forKey: Key.widgetPlayingMode) }
        set { defaults.set(newValue, forKey: Key.widgetPlayingMode) }
    }

    public var savedShowSortControls: Bool {
        get {
            // Default visible when never set.
            if defaults.object(forKey: Key.showSortControls) == nil { return true }
            return defaults.bool(forKey: Key.showSortControls)
        }
        set { defaults.set(newValue, forKey: Key.showSortControls) }
    }

    public var clickSoundsEnabled: Bool {
        get {
            // Default true so the skeuomorphic feel is on out of the box.
            // Use object(forKey:) so we can distinguish "never set" from "set to false".
            if defaults.object(forKey: Key.clickSoundsEnabled) == nil { return true }
            return defaults.bool(forKey: Key.clickSoundsEnabled)
        }
        set { defaults.set(newValue, forKey: Key.clickSoundsEnabled) }
    }

    /// Whether to show hover tooltips explaining what controls do. Default on;
    /// the `@AppStorage` key in `CarbonTip` mirrors this so toggling updates
    /// every tip live.
    public var showHoverTips: Bool {
        get {
            if defaults.object(forKey: Key.showHoverTips) == nil { return true }
            return defaults.bool(forKey: Key.showHoverTips)
        }
        set { defaults.set(newValue, forKey: Key.showHoverTips) }
    }

    // MARK: - Subsonic Remote Library

    public var subsonicURL: String? {
        get { defaults.string(forKey: Key.subsonicURL) }
        set { defaults.set(newValue, forKey: Key.subsonicURL) }
    }

    public var subsonicUsername: String? {
        get { defaults.string(forKey: Key.subsonicUsername) }
        set { defaults.set(newValue, forKey: Key.subsonicUsername) }
    }

    /// Stored in the keychain, not UserDefaults (plaintext credentials on disk).
    public var subsonicPassword: String? {
        get { secretValue(forKey: Key.subsonicPassword) }
        set { setSecretValue(newValue, forKey: Key.subsonicPassword) }
    }

    // MARK: - Last.fm

    public var lastFmUsername: String? {
        get { defaults.string(forKey: Key.lastFmUsername) }
        set { defaults.set(newValue, forKey: Key.lastFmUsername) }
    }

    /// Stored in the keychain, not UserDefaults (long-lived bearer token).
    public var lastFmSessionKey: String? {
        get { secretValue(forKey: Key.lastFmSessionKey) }
        set { setSecretValue(newValue, forKey: Key.lastFmSessionKey) }
    }

    // MARK: - Secrets (keychain-backed)

    /// In-memory copy of keychain values. Every `secrets.get` is an XPC
    /// round-trip to securityd, and the scrobble check reads the session key
    /// on every playback tick — uncached that's 5 keychain calls per second.
    private var secretCache: [String: String?] = [:]

    private func secretValue(forKey key: String) -> String? {
        if let cached = secretCache[key] { return cached }
        migrateLegacySecretIfNeeded(forKey: key)
        let value = secrets.get(key)
        secretCache[key] = value
        return value
    }

    private func setSecretValue(_ value: String?, forKey key: String) {
        // Drop any legacy plaintext copy so it stops existing on disk.
        defaults.removeObject(forKey: key)
        secrets.set(key, value)
        secretCache[key] = value
    }

    /// One-time migration: credentials used to live in plaintext UserDefaults.
    /// Move any leftover value into the keychain and delete it from defaults.
    private func migrateLegacySecretIfNeeded(forKey key: String) {
        guard let legacy = defaults.string(forKey: key) else { return }
        if secrets.get(key) == nil {
            secrets.set(key, legacy)
        }
        defaults.removeObject(forKey: key)
    }

    // MARK: - Audio Device Selection

    public var selectedOutputDeviceUID: String? {
        get { defaults.string(forKey: Key.outputDeviceUID) }
        set { defaults.set(newValue, forKey: Key.outputDeviceUID) }
    }

    // MARK: - Custom Keyboard Shortcuts

    public var keyboardShortcuts: [String: String] {
        get { defaults.dictionary(forKey: Key.keyboardShortcuts) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Key.keyboardShortcuts) }
    }

    // MARK: - Radio / Streams

    /// Raw JSON of `[StreamSource]`. `StreamStore` owns (de)serialization.
    public var streamSourcesData: Data? {
        get { defaults.data(forKey: Key.streamSources) }
        set {
            if let data = newValue {
                defaults.set(data, forKey: Key.streamSources)
            } else {
                defaults.removeObject(forKey: Key.streamSources)
            }
        }
    }

    /// Raw JSON of `[AlbumGroup]`. `AlbumGroupStore` owns (de)serialization.
    public var albumGroupsData: Data? {
        get { defaults.data(forKey: Key.albumGroups) }
        set {
            if let data = newValue {
                defaults.set(data, forKey: Key.albumGroups)
            } else {
                defaults.removeObject(forKey: Key.albumGroups)
            }
        }
    }

    /// "auto" | "native" | "webview". Defaults to "auto" (native if yt-dlp is present, else webview).
    public var streamEngine: String {
        get { defaults.string(forKey: Key.streamEngine) ?? "auto" }
        set { defaults.set(newValue, forKey: Key.streamEngine) }
    }

    /// Optional Discogs personal access token for artwork lookups. Blank is a
    /// supported state — the public API serves release images without one, at a
    /// lower rate limit (25 req/min against 60). A token also keeps the feature
    /// working if Discogs goes back to gating image URLs behind auth, which it
    /// has done before.
    /// Opt in to prerelease updates. Off unless the person deliberately turns
    /// it on, which is the whole point: a beta is never pushed to someone who
    /// did not ask for it.
    ///
    /// It selects a *feed*, not a flag on the stable one. `SoftwareUpdater`
    /// hands Sparkle the beta appcast when this is on, so the file every
    /// stable copy reads is never the file a beta is published into, and a
    /// mistake in a beta release cannot reach someone who left this off.
    public var betaUpdatesEnabled: Bool {
        get { defaults.bool(forKey: Key.betaUpdates) }
        set { defaults.set(newValue, forKey: Key.betaUpdates) }
    }

    /// The library assistant (MCP). Off by default; switched in Settings ▸
    /// Advanced since 2.4, and before that only from Terminal with
    /// `defaults write com.cratedigger.app cratedigger.labs.llm -bool YES`.
    /// The key is kept so a tester who used the Terminal switch stays on.
    /// Off, the app opens no socket and shows no Edit-menu item.
    public var assistantEnabled: Bool {
        get { defaults.bool(forKey: Key.assistantEnabled) }
        set { defaults.set(newValue, forKey: Key.assistantEnabled) }
    }

    public var discogsToken: String? {
        get { defaults.string(forKey: Key.discogsToken) }
        set {
            if let value = newValue, !value.isEmpty {
                defaults.set(value, forKey: Key.discogsToken)
            } else {
                defaults.removeObject(forKey: Key.discogsToken)
            }
        }
    }

    /// User-chosen path to a yt-dlp binary (bring-your-own). nil/empty clears it.
    public var customYtDlpPath: String? {
        get { defaults.string(forKey: Key.customYtDlpPath) }
        set {
            if let value = newValue, !value.isEmpty {
                defaults.set(value, forKey: Key.customYtDlpPath)
            } else {
                defaults.removeObject(forKey: Key.customYtDlpPath)
            }
        }
    }

    // MARK: - Reset

    public func resetAll() {
        let domain = Bundle.main.bundleIdentifier
            ?? defaults.persistentDomain(forName: "")?.keys.first.map { _ in "" }
            ?? ""
        if !domain.isEmpty {
            defaults.removePersistentDomain(forName: domain)
        }
    }

    // MARK: - Bookmark helpers

    public struct ResolvedBookmark {
        public let url: URL
        public let isStale: Bool
    }

    public static func makeBookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    public static func resolveBookmark(_ data: Data) -> ResolvedBookmark? {
        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            return ResolvedBookmark(url: url, isStale: isStale)
        } catch {
            AppLog.prefs.warning("Failed to resolve bookmark: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    public static func refreshBookmarkIfStale(_ data: Data) -> (Data, ResolvedBookmark)? {
        guard let resolved = resolveBookmark(data) else { return nil }
        guard resolved.isStale else { return (data, resolved) }
        guard let refreshed = try? makeBookmark(for: resolved.url) else { return (data, resolved) }
        return (refreshed, ResolvedBookmark(url: resolved.url, isStale: false))
    }
}

// MARK: - CD Animation Speed Settings

public enum CDAnimationSpeed: String, CaseIterable, Codable, Sendable {
    case fast = "fast"
    case medium = "medium"
    case slow = "slow"
    case none = "none"
    
    public var label: String {
        switch self {
        case .fast: return "Fast/Realistic"
        case .medium: return "Medium"
        case .slow: return "Slow (Vinyl-like)"
        case .none: return "No Motion"
        }
    }
    
    public var angleIncrement: Double {
        switch self {
        case .fast: return 50.0
        case .medium: return 15.0
        case .slow: return 3.3
        case .none: return 0.0
        }
    }
}

public extension PreferencesStore {
    var cdAnimationSpeed: CDAnimationSpeed {
        get {
            guard let raw = defaults.string(forKey: Key.cdAnimationSpeed),
                  let speed = CDAnimationSpeed(rawValue: raw) else {
                return .fast
            }
            return speed
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.cdAnimationSpeed)
        }
    }
}

public extension PreferencesStore {
    /// dB or percent for the OLED's transient volume readout.
    var volumeReadoutUnit: VolumeReadoutUnit {
        get { defaults.string(forKey: Key.volumeReadoutUnit).flatMap(VolumeReadoutUnit.init(rawValue:)) ?? .decibels }
        set { defaults.set(newValue.rawValue, forKey: Key.volumeReadoutUnit) }
    }
}
