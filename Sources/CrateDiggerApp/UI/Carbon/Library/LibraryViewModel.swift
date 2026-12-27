import AppKit
import Combine
import CryptoKit
import CrateDiggerCore
import Foundation
import SwiftUI

enum OLEDView: String, CaseIterable, Codable, Sendable {
    case nowPlaying
    case conversion
    case scan
    case remoteSync
    /// Getting audio off a source and into the library: an audio CD, an SACD
    /// ISO, a stream downloaded for offline listening. Raw value stays "cdRip"
    /// so a saved `savedOLEDView` from before the rename still resolves.
    case dub = "cdRip"
    case devices
    /// Summoned by ⌘F or by typing in the browser's search field, never chosen
    /// from the DISPLAY cycle or the View menu: a search screen with nothing
    /// typed is a screen that says READY at you.
    case search
    /// What you have been playing: most played record, artist and track for
    /// the month, the year, or all time. Persisted like the other chosen
    /// screens; only SEARCH is not.
    case stats

    var label: String {
        switch self {
        case .nowPlaying: return "Now"
        case .conversion: return "Cnvrt"
        case .scan:       return "Scan"
        case .remoteSync: return "Sync"
        case .dub:        return "Dub"
        case .devices:    return "Dev"
        case .search:     return "Search"
        case .stats:      return "Stats"
        }
    }
}

enum RepeatMode: String, Codable, Sendable {
    case off
    case all
    case one
}

/// Isolated playback time state. Views that show the moving playhead observe
/// this object directly; everything else observing `LibraryViewModel` stays
/// untouched by the 5Hz tick.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published fileprivate(set) var currentTime: Double = 0
    @Published fileprivate(set) var duration: Double = 0
}

struct ScanProgress: Equatable, Sendable {
    var folderName: String?
    var filesProbed: Int
    var totalCandidates: Int?
    var isRunning: Bool

    static let idle = ScanProgress(folderName: nil, filesProbed: 0, totalCandidates: nil, isRunning: false)
}

struct ConversionProgressSnapshot: Equatable, Sendable {
    var jobsCompleted: Int
    var jobsTotal: Int
    var currentFilename: String?
    var isRunning: Bool
    /// How far the current file is, 0 to 1, where that is known (videos,
    /// which can take an hour each).
    var partOfCurrent: Double = 0
    /// When the run began, so elapsed time and speed can be *measured* rather
    /// than displayed as a made-up constant. Nil for progress that never started.
    var startedAt: Date?

    static let idle = ConversionProgressSnapshot(jobsCompleted: 0, jobsTotal: 0, currentFilename: nil, isRunning: false)

    var elapsed: TimeInterval { startedAt.map { Date().timeIntervalSince($0) } ?? 0 }
}

/// A live SYNC-to-device run for the DEV OLED pane. Non-nil after a sync starts;
/// stays non-nil (isRunning=false) as the terminal readout until the next
/// source change or sync/stage action clears it.
struct DeviceSyncProgressSnapshot: Equatable, Sendable {
    var profileName: String
    var currentRelativePath: String?
    var completed: Int
    var total: Int
    var failed: Int
    var isRunning: Bool
    /// Taking files away rather than copying them.
    var isRemoving = false
    var wasCancelled = false
    /// Copies the queue and nothing else: nothing for the ticks, no removal.
    var isQueueOnly = true

    /// What a finished run did to the tracks it counts.
    var doneWord: String { isQueueOnly ? "Synced" : "Done" }
    /// Where a track that failed is now. One that is ticked is in no queue:
    /// the next SYNC works it out again.
    var failedNote: String { isQueueOnly ? "Kept in queue" : "At next SYNC" }
}

enum LibrarySource: Hashable, Sendable {
    case localAll
    case localCrate(name: String)
    /// A crate made of rules over the whole local library, never a list of
    /// its own: it can be browsed and played from, not added to.
    case smartCrate(name: String)
    case prepCrate
    case remote
    case playlist(name: String)
    case cd(volumePath: String)
    /// A mounted external device (USB drive, SD card, Rockbox iPod) browsed by
    /// its volume path.
    case device(volumePath: String)
    /// A saved device profile whose volume is NOT currently mounted — browses
    /// the cached catalog from its last mount plus any queued-for-sync tracks.
    case offlineDevice(profileID: UUID)
    /// Radio / Streams. `nil` category == "All Streams"; otherwise filtered to
    /// one source category ("YT Live" / "YT Records").
    case radio(category: RadioCategory?)

    /// The crates and the two views over them. These share one track store and
    /// one search: the sidebar counts each crate's matches while you type, so
    /// moving between them is navigating inside the results.
    var isLocalLibrary: Bool {
        switch self {
        case .localAll, .localCrate, .smartCrate, .prepCrate: return true
        default: return false
        }
    }

    /// Whether a live query survives the move. A disc, a playlist, a remote
    /// library or a phone is a different library, where a query typed about
    /// your crates means nothing.
    func keepsSearch(movingTo destination: LibrarySource) -> Bool {
        isLocalLibrary && destination.isLocalLibrary
    }

    /// Stable across launches, for anything remembered per source — the
    /// browser view, today. Radio has no browser and never stores one.
    var persistenceKey: String {
        switch self {
        case .localAll:                    return "all"
        case .localCrate(let name):        return "crate:\(name)"
        case .smartCrate(let name):        return "smart:\(name)"
        case .prepCrate:                   return "prep"
        case .remote:                      return "remote"
        case .playlist(let name):          return "playlist:\(name)"
        case .cd(let path):                return "cd:\(path)"
        case .device(let path):            return "device:\(path)"
        case .offlineDevice(let profileID): return "offline:\(profileID.uuidString)"
        case .radio:                       return "radio"
        }
    }
}

/// Which backend plays YouTube streams. Resolved from `PreferencesStore.streamEngine`
/// plus yt-dlp availability (see `LibraryViewModel.resolveActiveEngineKind`).
enum RadioEngineKind: String {
    case webview
    case native
}

@MainActor
final class LibraryViewModel: ObservableObject {

    // MARK: - Published state

    @Published private(set) var index: LibraryIndex = .empty {
        didSet {
            // The search's folded text describes the old index. Dropped, not
            // rebuilt: rebuilding costs a beat at library size and most index
            // changes are not followed by a search.
            searchHaystacks = nil
            artistLookupLibraryTask = nil
            recomputeSortedCollections()
            recomputePendingSyncMarks()
            scheduleArtistSummaries()
        }
    }

    /// Pre-folded search text, built on the first keystroke of a search and
    /// thrown away whenever the index changes. Without it a keystroke folds six
    /// fields on every track — about 150 ms at fourteen thousand, which types
    /// like treacle. See `LibraryIndex.searchHaystacks`.
    ///
    /// Covers the whole track store, not just the browsed source, because the
    /// sidebar counts every crate's matches from the same folded text.
    private var searchHaystacks: [UUID: String]?

    /// How many tracks in each crate match the live query, `nil` when nothing
    /// is typed. While a search is running the sidebar shows these instead of
    /// the crate sizes, so the list of crates becomes a map of where the
    /// results actually live.
    @Published private(set) var crateMatchCounts: [String: Int]?

    /// The same for All Records: matches across every crate, deduplicated.
    @Published private(set) var allRecordsMatchCount: Int?

    /// Every track the crates folder knows about, across all crates. The search
    /// haystacks are built from this so a crate that isn't the browsed source
    /// still counts its matches without folding its text again.
    private func allStoredTracks() -> [LoadedTrack] {
        currentTrackStore().allTracks
    }
    /// Selection, ordering and (from Phase 1) filtering, as one tested Core
    /// value type. The properties below forward onto it so the ~190 call sites
    /// that read `selectedTrackIDs` or `trackSortField` did not have to move.
    /// The anchors and the three mutually-exclusive multi-selection sets are defined in `BrowserState` in Core.
    @Published var browser = BrowserState() {
        didSet {
            // Sorts and the filter live here too, but their setters recompute
            // themselves; this is only for the shape and the selection.
            guard !isSettlingBrowser else { return }
            if oldValue.view != browser.view {
                settleBrowserColumns(from: 0)
            } else if let changed = Self.firstChangedColumn(oldValue.selection, browser.selection) {
                // A column's own content never depends on its own selection.
                settleBrowserColumns(from: changed + 1)
            }
            // After the settle, so the name is read from the columns as drawn,
            // and also for a focus that moved with nothing else changing. A row
            // the owner chose takes the inspector back from "Show Artist".
            var page = artistPage
            page.browserChanged(from: oldValue, to: browser, columns: browserColumns, gallery: showArtworkGallery)
            if page != artistPage { artistPage = page }
        }
    }

    /// What each column draws, cached — the cascade is a pass over the source
    /// per column, which the spinning-disc animation must not re-run per frame.
    @Published private(set) var browserColumns: [ColumnContent] = []

    /// The tracks under the leaf's anchor when the view ends on an album, a
    /// genre or the like rather than a Track column. Empty otherwise.
    @Published private(set) var leafTracks: [LoadedTrack] = []

    /// Where the browsed index files every track, plus the listening store's
    /// ratings. Rebuilt with `browsedIndex`.
    private(set) var facetContext = FacetContext(index: .empty)

    private var isSettlingBrowser = false

    /// The leftmost column whose selection differs, or nil for none.
    private static func firstChangedColumn(_ old: BrowserSelection, _ new: BrowserSelection) -> Int? {
        guard old != new else { return nil }
        var changed = Int.max
        for column in 0..<max(old.anchors.count, new.anchors.count) where old.anchor(column) != new.anchor(column) {
            changed = column
            break
        }
        if old.multiSelection != new.multiSelection {
            changed = min(changed, old.multiSelection?.column ?? .max, new.multiSelection?.column ?? .max)
        }
        return changed == .max ? 0 : changed
    }

    /// Recompute the columns from `column` on and put every missing anchor to
    /// the right on its first row.
    ///
    /// Clicks never prune the multi-selection (`pruningSet` false): ⌘A can
    /// select albums outside the anchored artist on purpose, and they have to
    /// survive the next arrow key. The index or the search changing under the
    /// selection does prune it — a row you cannot see must not stay picked.
    private func settleBrowserColumns(from column: Int, pruningSet: Bool = false) {
        let (settled, columns) = BrowserCascade.reanchored(
            browser.selection, view: browser.view, in: browsedIndex,
            sorts: browser.sorts, context: facetContext,
            from: column, reusing: browserColumns, pruningSet: pruningSet)
        browserColumns = columns
        if settled != browser.selection {
            isSettlingBrowser = true
            browser.selection = settled
            isSettlingBrowser = false
        }
        leafTracks = browser.column(of: .track) == nil
            ? BrowserCascade.selectedTracks(view: browser.view, in: browsedIndex,
                                            selection: browser.selection, context: facetContext)
            : []
        updateArtistPage()
    }

    /// Every anchor back on the first row of its column — after an index was
    /// rebuilt from scratch and the old anchors mean nothing.
    func resetBrowserSelection() {
        browser.selection = BrowserSelection(anchors: Array(repeating: nil, count: browser.view.facets.count))
    }

    /// The outside-in click — "Go to Current Song", the gallery, a version
    /// row's context menu: every column's anchor comes from the track.
    func revealTrack(_ loaded: LoadedTrack) {
        // Picking a record from outside the columns ends "Show Artist", even
        // when it is the record already selected.
        updateArtistPage(resolving: false) { $0.selectionChanged() }
        devicePages.handle(.reveal)
        browser.reveal(track: loaded, in: browsedIndex, context: facetContext)
        revealTick &+= 1
    }

    func revealAlbum(_ album: Album) {
        guard let first = album.tracks.first ?? album.versions?.first?.tracks.first else { return }
        revealTrack(first)
    }

    /// The header's 1 / 2 / 3 key. Grows by the view's own preference order,
    /// shrinks from the right.
    func setColumnCount(_ count: Int) {
        var view = browserView
        while view.columnCount < count, view.adding() != view { view = view.adding() }
        while view.columnCount > count, view.droppingLast() != view { view = view.droppingLast() }
        browserView = view
        devicePages.handle(.columnsOrGallery)
    }

    /// Swap what one column shows, keeping the others.
    func setFacet(_ facet: BrowserFacet, column: Int) {
        browserView = browserView.replacing(column: column, with: facet)
        devicePages.handle(.columnsOrGallery)
    }

    /// The tracks under one row of a value column — what it drags, what its
    /// menu queues, what a double-click plays. The anchors to its left narrow
    /// it, as they narrow the column itself.
    func tracks(under column: Int, id: String) -> [LoadedTrack] {
        var anchors = browser.selection.anchors
        guard anchors.indices.contains(column) else { return [] }
        anchors[column] = id
        for right in anchors.indices where right > column { anchors[right] = nil }
        return BrowserCascade.selectedTracks(view: browserView, in: browsedIndex,
                                             selection: BrowserSelection(anchors: anchors),
                                             context: facetContext)
    }

    /// Play whatever the browser is showing from the top — a double-click on
    /// a row that is not a track: a genre, a decade, an album at the leaf.
    func playBrowsingTracks() {
        guard let first = browsingTracks.first else { return }
        playTrack(id: first.track.id)
    }

    var selectedArtistID: String? {
        get { browser.selectedArtistID }
        set { browser.selectedArtistID = newValue }
    }
    var selectedAlbumID: String? {
        get { browser.selectedAlbumID }
        set { browser.selectedAlbumID = newValue }
    }
    var selectedTrackID: UUID? {
        get { browser.selectedTrackID }
        set { browser.selectedTrackID = newValue }
    }
    var selectedArtistIDs: Set<String> {
        get { browser.selectedArtistIDs }
        set { browser.selectedArtistIDs = newValue }
    }
    var selectedAlbumIDs: Set<String> {
        get { browser.selectedAlbumIDs }
        set { browser.selectedAlbumIDs = newValue }
    }
    var selectedTrackIDs: Set<UUID> {
        get { browser.selectedTrackIDs }
        set { browser.selectedTrackIDs = newValue }
    }

    /// Bumped whenever something asks the browser to re-centre its selection.
    /// The columns scroll on this as well as on the selected id: "Go to Current
    /// Song" pressed while the playing album is *already* selected changes no
    /// id, fires no `onChange`, and used to look like a dead button.
    @Published private(set) var revealTick = 0

    @Published var oledView: OLEDView = .nowPlaying {
        didSet {
            // A disc route belongs to the cockpit; walking away from it drops
            // the route rather than leaving RIP CD armed for a later visit.
            // SEARCH is only a detour and comes back to the cockpit.
            if oledView != .conversion, oledView != .search { pendingCDRip = nil }
            // Before the SEARCH return: leaving a job's screen for SEARCH is
            // still leaving it, as far as Busy Signals' "seen" rule goes.
            noteBusyScreenChanged()
            // SEARCH is never restored: it belongs to a query that died with
            // the session, so relaunching into it would open the app on an
            // empty screen asking about nothing.
            guard oledView != .search else { return }
            prefs.savedOLEDView = oledView.rawValue
        }
    }

    /// What the NOW screen's LED matrix plays. The titlebar status LED steps
    /// through the enabled kinds and View ▸ Display Animation picks one;
    /// `.off` takes the matrix off the glass, driver and all.
    @Published var matrixAnimation: MatrixAnimationKind = .vertical {
        didSet { prefs.oledMatrixAnimation = matrixAnimation.rawValue }
    }

    /// The animations ticked in Settings ▸ Interface. The lamp and the menu
    /// offer only these, plus Off. Read from the store, and re-read when
    /// Settings posts `CrateDiggerMatrixAnimationsChanged`.
    @Published private(set) var enabledMatrixAnimations = Set(MatrixAnimationKind.animations)

    /// The status LED's click: the next enabled kind in click order, else Off.
    func cycleMatrixAnimation() {
        matrixAnimation = matrixAnimation.next(enabled: enabledMatrixAnimations)
    }

    /// Re-read the enabled set, and move off an animation that was just
    /// unticked rather than keep playing something the user turned off.
    func reloadEnabledMatrixAnimations() {
        enabledMatrixAnimations = MatrixAnimationKind.enabled(persisted: prefs.enabledMatrixAnimations)
        let settled = matrixAnimation.settled(enabled: enabledMatrixAnimations)
        if settled != matrixAnimation { matrixAnimation = settled }
    }

    @Published var scanProgress: ScanProgress = .idle
    /// The OLED view to restore after an add-to-crate import status finishes.
    private var importStatusReturnOLED: OLEDView?
    @Published var conversionProgress: ConversionProgressSnapshot = .idle
    /// A device send is between its last write and its catalog patch
    /// (deletions, covers, the patch). `isConversionRunning` reads it, so no
    /// other job starts while the device is still being written.
    @Published var isDeviceTransferRunning = false
    /// Live SYNC-to-device run (DEV OLED readout). nil when no sync has run.
    @Published var deviceSyncProgress: DeviceSyncProgressSnapshot?
    /// What Cancel sets while a SYNC writes; nil when none does.
    @Published var deviceSyncCancellation: DeviceSyncCancellation?

    // MARK: Busy Signals (`+BusySignals`)

    /// What is running, what has finished, and whether anyone has seen it.
    /// Internal setter, not `private(set)`: every mutator lives in
    /// `LibraryViewModel+BusySignals.swift`, and `private(set)` would only let
    /// this file write it. Views only read it.
    @Published var busy = BusyLedger(at: Date())
    /// Sleeps until the ledger's next settle date; see `rescheduleBusySettle()`.
    var busySettleTask: Task<Void, Never>?
    /// The four progress-channel sinks `wireBusySignals()` installs.
    var busyChannelCancellables: Set<AnyCancellable> = []
    /// The record each safety-netted channel armed at its false → true edge.
    var busySafetyArmed: [BusyChannel: BusyJobID] = [:]
    /// The running stream download's job; extensions cannot hold storage.
    var streamDownloadBusyJob: BusyJobID?
    /// The running SACD import's job; extensions cannot hold storage.
    var sacdBusyJob: BusyJobID?

    /// Which queue the cockpit's go key runs: a device's sync queue, or nil for
    /// the crate queue. Both are listed in the QUEUE tab and either can be
    /// armed there; the device strip's SETTINGS key arms the queue it came
    /// from, so pressing it lands on that device rather than on your crate
    /// queue. Falls back to the crate queue on its own once the armed device
    /// has nothing waiting (see `patchBayDeviceQueue`).
    @Published var armedDeviceQueueID: UUID?

    /// Set while a "send to device (convert)" hand-off owns the CNVRT cockpit: the
    /// device folder is the destination and its tracks are the queue. Cleared when
    /// the run finishes or the user leaves convert mode.
    @Published var pendingDeviceConversion: PendingDeviceConversion? {
        didSet { if pendingDeviceConversion != nil { pendingCDRip = nil } }
    }

    /// Set while RIP in the disc bar has routed the CNVRT cockpit at a disc:
    /// its tracks are the queue, the rows above the key are the rip's
    /// settings, and the key reads RIP CD. The rip used to fire from the
    /// sidebar with settings nobody could see, then from a sheet that copied
    /// the cockpit's controls; this is the cockpit itself. Cleared by CANCEL,
    /// by the rip starting, by leaving the cockpit, and by the disc leaving
    /// the drive. Never set alongside `pendingDeviceConversion`.
    @Published var pendingCDRip: AudioCDInfo?

    /// The Patch Bay's SECURE row: rip CDs from raw, verified sector reads
    /// (`SecureRipEngine`) rather than from cddafs's `.aiff` files.
    var secureRipEnabled: Bool {
        get { prefs.secureRipEnabled }
        set {
            objectWillChange.send()
            prefs.secureRipEnabled = newValue
        }
    }

    /// Secure Mode's read phase while it runs, so DUB says what is really
    /// happening (reading and re-reading the disc) instead of "ripping".
    /// Nil outside that phase, including while its WAVs are being converted.
    @Published var secureRipProgress: SecureDiscRip.Progress?
    /// The read phase polls this between reads; `cancelConversion` sets it.
    var secureRipCancellation: SecureRipCancellation?

    /// A route (a disc or a device hand-off) owns the cockpit's queue, so the
    /// crate queue's own controls (arming, CLEAR) have nothing to act on.
    var cockpitIsRouted: Bool { pendingDeviceConversion != nil || pendingCDRip != nil }

    /// The conversion selection to restore after a device convert-transfer, which
    /// temporarily seeds the cockpit with the device's saved format + folder layout
    /// so files land in the device's folder pattern instead of dumped flat.
    var conversionSelectionBeforeDevice: ConversionOptionsSelection?

    /// Exit a device convert hand-off: keep whatever the user tuned *on the
    /// device* (the panel says those rows belong to it), drop the route, and
    /// restore their own conversion selection.
    func clearPendingDeviceConversion() {
        persistSelectionToDevice()
        pendingDeviceConversion = nil
        if let restore = conversionSelectionBeforeDevice {
            conversionSelectionBeforeDevice = nil
            conversionSelection = restore
        }
    }

    /// A finished send leaves the panel pointed at the same device, with the
    /// tracks it took (`paths`) out of the queue — filling a device album by
    /// album shouldn't mean re-choosing it every time. Tracks sent to the
    /// device while the run got ready stay queued. CANCEL is what unroutes.
    func removeFromPendingDeviceQueue(_ paths: Set<String>, profileID: UUID) {
        guard pendingDeviceConversion?.profileID == profileID else { return }
        pendingDeviceConversion?.tracks.removeAll { paths.contains($0.track.fileURL.path) }
    }

    @Published var conversionSelection: ConversionOptionsSelection = ConversionOptionsSelection(
        batchScope: .queue,
        outputFormat: .aac,
        bitrate: 192,
        sampleRate: 44_100,
        artworkMaxDimension: 1024,
        folderStructureMode: .flat,
        applyMode: .applyAll,
        templatePreset: .artistYearAlbum,
        tokenOrder: TemplatePreset.artistYearAlbum.defaultTokenOrder
    ) {
        didSet {
            // On a device route these rows are the *device's* settings, seeded
            // from its profile and written back to it — saving them here as
            // "your last selection" is what used to leave the iPod's format
            // sitting in the cockpit long after the transfer was over.
            guard pendingDeviceConversion == nil else { return }
            prefs.saveLastConversionSelection(conversionSelection)
        }
    }

    @Published var sourcesCollapsed: Bool = false
    @Published var browserCollapsed: Bool = false
    @Published var inspectorCollapsed: Bool = false
    @Published var showArtworkGallery: Bool = false {
        // The gallery has no artist column: the page shows only for "Show Artist" there.
        didSet {
            updateArtistPage()
            if oldValue != showArtworkGallery { devicePages.handle(.columnsOrGallery) }
        }
    }

    /// Which inspector tab is showing. Model state rather than view `@State` so
    /// it can be driven from outside the view tree (menus, the dev shot list).
    @Published var inspectorTab: InspectorTab = .info

    /// The theme editor panel. On the model for the same reason — it's opened
    /// from the Appearance menu, which has no view to hold `@State`.
    @Published var showingThemeEditor: Bool = false

    /// Pre-fills the theme editor's token filter when it opens. Only the dev
    /// snapshot hook sets it — the editor's sections are far taller than the
    /// panel, and this is the only way to bring one into view for a capture.
    var themeEditorInitialFilter: String?

    /// NEW (the theme picker's key): the editor starts a Simple theme from
    /// the theme on screen. The editor clears it once it has acted, so pressing
    /// NEW with the panel already open is a fresh request (and asks about
    /// unapplied changes first).
    @Published var themeEditorStartsNew = false

    /// A theme's edit key in the picker: the editor opens this theme in its own
    /// mode (Simple when the file has a `simple` block). Cleared once acted on.
    @Published var themeEditorOpensThemeID: String?

    #if DEBUG
    /// Where NEW starts from instead of the theme on screen. Only the dev hook
    /// (`CRATEDIGGER_THEME_EDITOR=simple-preview`) sets it, so a capture can show
    /// a Pocket palette without switching the owner's selected theme.
    var themeEditorNewSourceID: String?

    /// Opens Advanced with its PREVIEW side area showing. Dev hook only
    /// (`CRATEDIGGER_THEME_EDITOR=advanced-preview`); PREVIEW is a key otherwise.
    var themeEditorShowsPreview = false

    /// Presses APPLY on the NEW theme a few seconds after it opens, then closes
    /// the editor. Dev hook only (`CRATEDIGGER_THEME_EDITOR=simple-apply`), so
    /// the real app can be captured in a Simple theme without clicking.
    var themeEditorAppliesNew = false

    /// LIGHT, DARK or BOTH for the NEW theme the hook opens, instead of the one the
    /// original's layers imply (`CRATEDIGGER_THEME_EDITOR=simple-apply:<id>:light`), so
    /// a single-appearance theme can be captured on the other screen appearance.
    var themeEditorNewAppearance: SimpleAppearanceMode?
    #endif

    /// Swaps the inspector for the theme picker, the way `oledView ==
    /// .conversion` swaps it for the Patch Bay. Driven by the header THEME key.
    @Published var showingThemePicker: Bool = false

    /// Release notes, shown once per version and replayable from Help.
    @Published var showingWhatsNew: Bool = false {
        // A 302 pt compact window cannot host this sheet.
        didSet { if showingWhatsNew { expandToFull() } }
    }
    /// Columns the gallery grid is currently laying out. Published by the view
    /// (only it knows the pane width) and read by ↑/↓ arrow nav, which has to
    /// move by a whole row.
    @Published var galleryColumnsPerRow: Int = 1

    /// Tag-editor sheet target — one track (full editor) or many (batch editor).
    /// Presented from `LibraryPresentations`, so it works from any row's context menu.
    @Published var tagEditTarget: TagEditTarget?

    /// Album whose artwork to show in the floating viewer. A transient trigger:
    /// `LibraryPresentations` observes it, presents the viewer window, then clears it.
    @Published var artworkViewerAlbum: Album?
    /// One-shot trigger for the full-screen player (View ▸ Full Screen Player,
    /// ⇧⌘F). `LibraryPresentations` presents it, because that is where the theme lives.
    @Published var fullScreenPlayerRequested = false

    /// Full console or compact player (`+CompactPlayer`). The window
    /// controller follows it; `CarbonRootView` draws from it.
    @Published var playerLayout: PlayerLayout = PlayerLayout.launchLayout(
        saved: PreferencesStore.shared.playerLayout,
        libraryChosen: PreferencesStore.shared.cratesIndexFolderBookmark != nil
    ) {
        didSet {
            PreferencesStore.shared.playerLayout = playerLayout
            // The glass shows `.other` in compact; expanding shows
            // `oledView`'s screen again (`busyVisibleScreen`).
            noteBusyScreenChanged()
        }
    }

    /// Open the tag editor for a set of tracks (album/artist context menus pass
    /// all their tracks; the inspector passes the single selected track).
    func editTags(for tracks: [LoadedTrack]) {
        guard !tracks.isEmpty else { return }
        tagEditTarget = TagEditTarget(tracks: tracks)
    }

    /// Show an album's artwork (cover + booklet) in the floating viewer.
    func showArtwork(for album: Album) {
        artworkViewerAlbum = album
    }

    func toggleBrowserCollapsed() {
        if !browserCollapsed && inspectorCollapsed {
            inspectorCollapsed = false
        }
        // The short list opens into the columns it stands for, not into the
        // page the device was left on.
        if browserCollapsed { devicePages.handle(.chose(.browse)) }
        browserCollapsed.toggle()
    }

    func toggleInspectorCollapsed() {
        if !inspectorCollapsed && browserCollapsed {
            browserCollapsed = false
        }
        inspectorCollapsed.toggle()
    }

    @Published private(set) var playbackState: PlaybackState = .idle
    /// A new track wakes the background artist lookup, which takes the
    /// playing artist early.
    @Published private(set) var playbackCurrentIndex: Int? {
        didSet { if oldValue != playbackCurrentIndex { artistLookupWorker?.wake() } }
    }

    /// The 5Hz time tick lives on its own object so it only re-renders the few
    /// views that display time (POSITION dial, OLED clock, mini player) instead
    /// of invalidating every observer of this view model — at 14k tracks the
    /// flat track list alone made that a constant-CPU render storm.
    let playbackClock = PlaybackClock()
    private(set) var playbackCurrentTime: Double {
        get { playbackClock.currentTime }
        set {
            // Publish at display resolution: the OLED/mini player show M:SS and
            // the dial moves ~1px per second, so the 5Hz sub-second ticks were
            // re-rendering identical pixels. Zero always lands (stop/track change).
            if newValue == 0 || abs(playbackClock.currentTime - newValue) >= 0.5 {
                playbackClock.currentTime = newValue
            }
        }
    }
    private(set) var playbackDuration: Double {
        get { playbackClock.duration }
        set {
            if newValue == 0 || abs(playbackClock.duration - newValue) >= 0.5 {
                playbackClock.duration = newValue
            }
        }
    }

    /// Last elapsed/rate pushed to MPNowPlayingInfoCenter, with the wall time of
    /// the push. The system extrapolates elapsed from rate × wall clock on its
    /// own, so we only re-push when reality diverges (a seek/jump) instead of
    /// on every 0.2s tick — each push is IPC to mediaremoted, and 5/s for the
    /// whole of playback showed up as constant background churn.
    var nowPlayingElapsedAnchor: (elapsed: Double, wall: Date, rate: Double)?

    /// The stream thumbnail handed to the system's Now Playing, by URL, and
    /// the URL being fetched. One at a time: only the stream on the air needs it.
    var nowPlayingStreamArtwork: (url: URL, image: NSImage)?
    var nowPlayingStreamArtworkFetch: URL?

    /// The Now Playing widget's pictures and slides between feed writes. See
    /// `LibraryViewModel+Widget`.
    var widgetFeedState = WidgetFeedState()

    /// While the user drags (or scroll-seeks) the position dial, the in-progress
    /// fraction (0–1) so the OLED time can follow the scrub before the seek
    /// commits. Nil when not scrubbing.
    @Published var scrubbingFraction: Double?

    /// Elapsed time to display: the scrub target while scrubbing, else the live
    /// playback time.
    var displayedCurrentTime: Double {
        if let fraction = scrubbingFraction { return fraction * playbackDuration }
        return playbackCurrentTime
    }

    /// When on, scrolling over the POSITION dial seeks the playhead.
    @Published var scrubLockEnabled: Bool = false {
        didSet { prefs.savedScrubLockEnabled = scrubLockEnabled }
    }

    /// Mini player art treatment (CD / Vinyl / Album Cover). Persisted.
    @Published var miniPlayerArtMode: MiniPlayerArtMode = .disc {
        didSet { prefs.savedMiniPlayerArtMode = miniPlayerArtMode.rawValue }
    }

    /// First-run onboarding sheet — shown when setup hasn't completed.
    @Published var showingOnboarding: Bool = false {
        didSet { if showingOnboarding { expandToFull() } }
    }

    /// Visual welcome tour — shown before folder setup on the very first
    /// launch, and replayable from Help ▸ Welcome Tour or Preferences.
    @Published var showingWelcomeTour: Bool = false {
        didSet { if showingWelcomeTour { expandToFull() } }
    }

    private var scrubReleaseWorkItem: DispatchWorkItem?
    private var pendingSeekTargetSeconds: Double?

    /// Commit a scrub to `fraction` and hold the OLED preview on the target until
    /// playback actually reaches it — otherwise the readout blinks back to the
    /// old position between releasing and the seek landing. A fallback timer
    /// clears the preview if no time update arrives (e.g. while paused).
    func commitScrubSeek(toFraction fraction: Double) {
        guard playbackDuration > 0 else { seek(toFraction: fraction); return }
        let target = min(max(fraction, 0), 1)
        scrubbingFraction = target
        pendingSeekTargetSeconds = target * playbackDuration
        seek(toFraction: target)
        scrubReleaseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.scrubbingFraction = nil
            self?.pendingSeekTargetSeconds = nil
        }
        scrubReleaseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// One scroll-seek step (a fraction delta from the locked POSITION dial).
    func scrollSeek(byFraction delta: Double) {
        guard playbackDuration > 0 else { return }
        let base = scrubbingFraction ?? (playbackCurrentTime / playbackDuration)
        commitScrubSeek(toFraction: base + delta)
    }

    /// Clear the scrub preview once playback has reached the committed target,
    /// so the OLED hands back to the live time without a blink.
    private func clearScrubPreviewIfSeekLanded(_ current: Double) {
        guard let target = pendingSeekTargetSeconds else { return }
        if abs(current - target) < 0.75 {
            scrubbingFraction = nil
            pendingSeekTargetSeconds = nil
            scrubReleaseWorkItem?.cancel()
        }
    }
    @Published var appAlert: AppAlert?
    /// Transient confirmation shown on the OLED glass (tag saves etc.) instead
    /// of a modal alert; auto-clears after a couple of seconds.
    @Published var oledNotice: String?
    /// Whether the current notice pulses for attention (see `showOLEDNotice`).
    @Published var oledNoticeBlinks = false
    private var oledNoticeClearTask: Task<Void, Never>?
    // Not private(set): transient UI state — LibraryViewModel+BatchArtwork
    // marks/clears albums from a different file while a fetch is in flight.
    @Published var albumsFetchingArtwork: Set<String> = []
    /// A running artwork fetch, so the ART tab can show what it is up to and
    /// the user can walk away from it.
    @Published var artworkFetch: ArtworkFetchProgress?

    /// Global activity registry driving the header status LED. Anything
    /// long-running registers a label; the LED lights while any are active
    /// (or any legacy busy flag below is set).
    @Published private(set) var activities: [UUID: String] = [:]

    @discardableResult
    func beginActivity(_ label: String) -> UUID {
        let id = UUID()
        activities[id] = label
        return id
    }

    func endActivity(_ id: UUID) {
        activities.removeValue(forKey: id)
    }

    /// One switch for "is the app doing something" — new registrations OR the
    /// pre-existing per-feature busy flags, so already-instrumented features
    /// light the LED with no changes.
    var isWorking: Bool {
        !activities.isEmpty
            || scanProgress.isRunning
            || isConversionRunning
            || isRepairingMetadata
            || !albumsFetchingArtwork.isEmpty
    }

    var activityLabels: [String] {
        Array(activities.values).sorted()
    }

    @Published var playbackVolume: Double = 0.8 {
        didSet {
            applyVolumeToEngines()
            prefs.savedPlaybackVolume = playbackVolume
            // Every route (fader, menu, shortcut) lands here. The launch restore
            // assigns inside init, where observers don't fire, so it stays silent.
            guard oldValue != playbackVolume else { return }
            showOLEDNotice(
                VolumeCurve.readout(forPosition: playbackVolume,
                                    unit: prefs.volumeReadoutUnit,
                                    boostAvailable: volumeBoostAvailable),
                seconds: 1.2)
        }
    }

    /// Streams have no audio tap and native DSD is bit-perfect, so neither gets
    /// the makeup gain above unity. See `VolumeCurve.readout`.
    private var volumeBoostAvailable: Bool {
        !isStreamActive && !playback.isNativeDSDActive
    }

    /// Apply the dB-curved fader position to the engines: the ≤0 dB part rides
    /// `player.volume`, the >0 dB part (up to +5 dB) is real makeup gain in the
    /// audio tap. Radio has no tap, so it caps at unity. See `VolumeCurve`.
    func applyVolumeToEngines() {
        playback.setVolume(VolumeCurve.playerVolume(forPosition: playbackVolume))
        playback.setMasterGain(VolumeCurve.makeupGain(forPosition: playbackVolume))
        radioEngine?.setVolume(VolumeCurve.playerVolume(forPosition: playbackVolume))
    }

    @Published var shuffleEnabled: Bool = false {
        didSet { prefs.savedShuffleEnabled = shuffleEnabled }
    }
    @Published var repeatMode: RepeatMode = .off {
        didSet {
            prefs.savedRepeatMode = repeatMode.rawValue
            // Auto-advance lives in Core — without this forward the transport
            // button was purely cosmetic.
            playback.repeatMode = PlaybackRepeatMode(rawValue: repeatMode.rawValue) ?? .off
        }
    }
    @Published var cdAnimationSpeed: CDAnimationSpeed = .fast {
        didSet { prefs.cdAnimationSpeed = cdAnimationSpeed }
    }
    /// How DSD tracks reach the DAC: DoP bit-perfect when possible, or always
    /// decode to PCM. Persisted; forwarded into Core where routing happens.
    /// Defaults to .pcm — the DoP path is not yet hardware-verified (XD05
    /// showed DoP lock but no audio, 2026-07-23); Native stays opt-in until it
    /// proves out so a capable DAC never gets silent DSD playback by default.
    @Published var dsdOutputMode: DSDOutputMode = .pcm {
        didSet {
            prefs.savedDSDOutputMode = dsdOutputMode.rawValue
            playback.dsdOutputMode = dsdOutputMode
        }
    }

    /// Where the EQ currently sits: a built-in preset or a user slot. The
    /// editor's preset keys read this to show which curve is loaded.
    @Published var eqSlot: EQSlot = .preset(.flat)

    /// Working equalizer state: 12 per-band gains in dB + master enable. Drives
    /// real audio (via the playback tap) and the header EQ key's lamp.
    @Published var eqEnabled: Bool = false { didSet { eqDidChange() } }
    @Published var eqGains: [Double] = Array(repeating: 0, count: EqualizerProcessor.bandCount) {
        didSet { eqDidChange() }
    }
    /// The equalizer's Quick EQ switch. See `LibraryViewModel+QuickEQ`.
    @Published var quickEQEnabled: Bool = false {
        didSet { prefs.quickEQEnabled = quickEQEnabled }
    }
    /// The band Quick EQ's keys move, picked by the editor's hover or by
    /// ←/→ and A/D, and nil whenever no fader should take the keys.
    @Published var quickEQBand: Int?
    /// Albums the artwork audit flagged, newest scan wins. Display only — the
    /// repair pass re-measures, so this can go stale without doing harm.
    @Published var artworkAudit: [ArtworkAuditRow] = []
    @Published var isAuditingArtwork = false
    /// The albums behind `artworkAudit`, kept so "Fix All" doesn't have to look
    /// them up again (a version-group member isn't addressable by id).
    var artworkAuditAlbums: [Album] = []
    /// A batch cover run is under way; a second one would write the same files.
    @Published var isFetchingCovers = false

    /// Presents the graphic-EQ editor sheet, opened by the header EQ key.
    @Published var showingEQEditor = false

    /// Tag edits the library assistant proposed, waiting in the review sheet.
    /// See `LibraryViewModel+Assistant`.
    @Published var assistantTagProposal: AssistantTagProposal?

    /// A user slot with nothing saved in it has no curve to apply.
    func isEQSlotUsable(_ slot: EQSlot) -> Bool {
        guard case .user(let index) = slot else { return true }
        let slots = prefs.customEQPresets
        return index < slots.count && !slots[index].isEmpty
    }

    /// The curve a slot stands for, or nil for an empty user slot.
    func eqCurve(for slot: EQSlot) -> [Double]? {
        switch slot {
        case .preset(let preset): return preset.gainCurve()
        case .user(let index):
            let slots = prefs.customEQPresets
            guard index < slots.count, !slots[index].isEmpty else { return nil }
            return slots[index].gains
        }
    }

    /// Load a slot's curve and switch the EQ on so it's audible.
    func applyEQSlot(_ slot: EQSlot) {
        switch slot {
        case .preset(let preset):
            eqSlot = slot
            eqGains = preset.gainCurve()
        case .user(let index):
            let slots = prefs.customEQPresets
            guard index < slots.count, !slots[index].isEmpty else { return }
            eqSlot = slot
            eqGains = slots[index].gains
        }
        eqEnabled = true
    }

    private func eqDidChange() {
        prefs.savedEQEnabled = eqEnabled
        prefs.savedEQGains = eqGains
        playback.setEqualizer(enabled: eqEnabled, gains: eqGains)
    }

    private func setupEqualizerObserver() {
        observe("CrateDiggerEQChanged") { [weak self] _ in
            Task { @MainActor in self?.reloadEqualizerFromPrefs() }
        }
    }

    /// Reload EQ from prefs (e.g. after the Settings panel edits it) and apply.
    func reloadEqualizerFromPrefs() {
        let saved = prefs.savedEQGains
        eqGains = saved.count == EqualizerProcessor.bandCount
            ? saved
            : Array(repeating: 0, count: EqualizerProcessor.bandCount)
        eqEnabled = prefs.savedEQEnabled
        quickEQEnabled = prefs.quickEQEnabled
    }

    /// How the Track column orders the currently shown album.
    var trackSortField: TrackSortField {
        get { browser.trackSort.field }
        set {
            browser.trackSort.field = newValue
            prefs.savedTrackSortField = newValue.rawValue
            recomputeSortedCollections()
        }
    }
    var trackSortAscending: Bool {
        get { browser.trackSort.ascending }
        set {
            browser.trackSort.ascending = newValue
            prefs.savedTrackSortAscending = newValue
            recomputeSortedCollections()
        }
    }
    var artistSortField: ArtistSortField {
        get { browser.artistSort.field }
        set {
            browser.artistSort.field = newValue
            prefs.savedArtistSortField = newValue.rawValue
            recomputeSortedCollections()
        }
    }
    var valueSortField: ValueSortField {
        get { browser.valueSort.field }
        set {
            guard newValue != browser.valueSort.field else { return }
            browser.valueSort.field = newValue
            recomputeSortedCollections()
        }
    }
    var valueSortAscending: Bool {
        get { browser.valueSort.ascending }
        set {
            guard newValue != browser.valueSort.ascending else { return }
            browser.valueSort.ascending = newValue
            recomputeSortedCollections()
        }
    }
    var artistSortAscending: Bool {
        get { browser.artistSort.ascending }
        set {
            browser.artistSort.ascending = newValue
            prefs.savedArtistSortAscending = newValue
            recomputeSortedCollections()
        }
    }
    var albumSortField: AlbumSortField {
        get { browser.albumSort.field }
        set {
            browser.albumSort.field = newValue
            prefs.savedAlbumSortField = newValue.rawValue
            recomputeSortedCollections()
        }
    }
    var albumSortAscending: Bool {
        get { browser.albumSort.ascending }
        set {
            browser.albumSort.ascending = newValue
            prefs.savedAlbumSortAscending = newValue
            recomputeSortedCollections()
        }
    }
    /// Whether the per-column sort menus are shown in the browser headers.
    @Published var showSortControls: Bool = true {
        didSet { prefs.savedShowSortControls = showSortControls }
    }

    /// Whether the browser's search field is on screen. Hiding it clears the
    /// query with it — a filter you can't see the cause of is a browser that
    /// looks broken. See `toggleSearchField`.
    @Published var showSearchField: Bool = true {
        didSet { prefs.savedShowSearchField = showSearchField }
    }

    /// What the browser's columns show, per source. Setting it reshapes the
    /// selection and remembers the view for the source you are in.
    var browserView: BrowserView {
        get { browser.view }
        set {
            guard newValue != browser.view, newValue.isValid else { return }
            browser.view = newValue
            var saved = prefs.savedBrowserViews
            saved[currentSource.persistenceKey] = newValue
            prefs.savedBrowserViews = saved
        }
    }

    var isPlaylistSource: Bool {
        if case .playlist = currentSource { return true }
        return false
    }

    /// The view a source opens in: its own if it has one, else the legacy
    /// layout key converted, else the classic tree — a playlist, the table.
    /// The fallback is the whole migration: nobody's saved layout changes
    /// until they change a crate.
    private func rememberedView(for source: LibrarySource) -> BrowserView {
        if let saved = prefs.savedBrowserViews[source.persistenceKey], saved.isValid { return saved }
        if case .playlist = source {
            return prefs.savedPlaylistBrowserLayout.flatMap(BrowserLayout.init(rawValue:))
                .map(BrowserView.init(legacy:)) ?? .table
        }
        return prefs.savedBrowserLayout.flatMap(BrowserLayout.init(rawValue:))
            .map(BrowserView.init(legacy:)) ?? .classic
    }

    /// The playlist's tracks in the order the M3U lists them — the order *is* the
    /// content, and `buildIndex` groups by artist/album, which loses it.
    @Published private(set) var playlistTracks: [LoadedTrack] = [] {
        didSet { recomputeBrowsedPlaylistTracks() }
    }

    /// `playlistTracks` with the search applied. Equal to it while nothing is
    /// typed. See `recomputeBrowsedPlaylistTracks()`.
    @Published private(set) var browsedPlaylistTracks: [LoadedTrack] = []

    /// True once a column header has been used to sort a playlist. Sorting is a
    /// view of the playlist, not a change to it, so reordering is off until you
    /// click # to come back to the playlist's own order.
    @Published var playlistSorted = false

    /// What the flat Track table lists.
    var flatTracks: [LoadedTrack] {
        (isPlaylistSource && !playlistSorted) ? browsedPlaylistTracks : flatTracksSorted
    }

    /// The list the browser is actually showing: the playlist in its own order
    /// when it is being shown that way, else whatever the Track column holds,
    /// else the leaf selection's tracks. Playback starts from here, so what
    /// you press is what you get — and double-clicking an album in an
    /// `Artist · Album` view plays the album.
    var browsingTracks: [LoadedTrack] {
        if isPlaylistSource && browserView == .table { return flatTracks }
        return visibleTracks
    }

    /// Columns shown in the flat Track browser, in display order.
    @Published var trackColumns: [TrackColumn] = TrackColumn.selection(fromSaved: PreferencesStore.shared.savedTrackColumns) {
        didSet { prefs.savedTrackColumns = trackColumns.map(\.rawValue) }
    }

    /// Show or hide a column, keeping the canonical order rather than appending
    /// re-enabled columns to the end.
    func toggleTrackColumn(_ column: TrackColumn) {
        guard column != TrackColumn.required else { return }
        var next = Set(trackColumns)
        if next.contains(column) { next.remove(column) } else { next.insert(column) }
        trackColumns = TrackColumn.allCases.filter { next.contains($0) }
    }

    /// Which browser column the keyboard arrows act on: ↑/↓ move the selection in
    /// it, ←/→ switch columns. Set when a row is clicked; see `LibraryViewModel+ArrowNav`.
    /// Which column the arrow keys act on, as an index into `browserView`.
    /// Every write is a row clicked or an arrow between columns, so it also
    /// ends a "Show Artist" (`ArtistPageSelection`), even onto the same column.
    var focusedColumn: Int {
        get { browser.focusedColumn }
        set {
            // Resolved by `browser`'s didSet, once the focus has moved.
            updateArtistPage(resolving: false) { $0.focusMoved() }
            browser.focusedColumn = newValue
        }
    }

    // MARK: - New Sources & Playlists State
    @Published var currentSource: LibrarySource = .localAll
    /// The saved device `currentSource` shows, which stays the same one when
    /// it mounts under another path.
    private(set) var browsedDeviceID: UUID?
    @Published var availableCrates: [String] = []
    @Published var prepCrateTracks: [LoadedTrack] = []
    /// Tracks explicitly lined up for conversion ("Add to Convert Queue").
    /// Deliberately not persisted: a queue that survives a relaunch is a queue
    /// you forgot you built, which is the trap the old library-wide scope set.
    @Published var convertQueue: [LoadedTrack] = []
    /// The reserved, auto-created crate — can't be renamed or deleted.
    static let personalCrateName = "Personal Crate"

    @Published var targetCrateName: String = LibraryViewModel.personalCrateName
    /// Cached counts shown in the Sources sidebar. These are recomputed only
    /// when crates change (`refreshCrateCounts()`), never resolved from the
    /// `.cdcrate` files and `library.cdtracks` inside a SwiftUI body, which the
    /// 60fps disc animation renders constantly.
    @Published private(set) var allRecordsCount: Int = 0
    @Published private(set) var crateTrackCounts: [String: Int] = [:]

    /// Count each crate's matches for the sidebar. Cheap next to the folding it
    /// reuses: the crates' tracks are already resolved and cached, and every
    /// one of them has its folded text in `searchHaystacks` already.
    private func recomputeCrateMatchCounts() {
        let filter = browser.filter
        guard filter.isActive else {
            crateMatchCounts = nil
            allRecordsMatchCount = nil
            updateSmartCrateMatchCounts(matching: nil)
            return
        }
        var counts: [String: Int] = [:]
        // Deduplicated the way All Records itself is: one record in three
        // crates is one record, not three. Every local track is in some crate,
        // so this is the whole library's answer; the smart crates count from it
        // and match nothing again.
        var matchedIDs: Set<UUID> = []
        for name in availableCrates {
            var hits = 0
            for loaded in loadCrateTracks(name: name)
            where filter.matches(loaded, haystack: searchHaystacks?[loaded.track.id]) {
                hits += 1
                matchedIDs.insert(loaded.track.id)
            }
            counts[name] = hits
        }
        crateMatchCounts = counts
        allRecordsMatchCount = matchedIDs.count
        updateSmartCrateMatchCounts(matching: matchedIDs)
    }

    /// Cache each crate's track count and the deduplicated all-records total.
    /// Call this on crate mutations only.
    func refreshCrateCounts() {
        var counts: [String: Int] = [:]
        var all: [LoadedTrack] = []
        for name in availableCrates {
            let tracks = loadCrateTracks(name: name)
            counts[name] = tracks.count
            all.append(contentsOf: tracks)
        }
        crateTrackCounts = counts
        let library = LibraryViewModel.deduplicate(tracks: all)
        allRecordsCount = library.count
        // The same list All Records shows is what every smart crate's rules
        // are asked of; a change in it re-evaluates them.
        smartCrateLibraryRefreshed(library)
    }

    /// The browsed smart crate's members as an index. The one place a smart
    /// crate reaches `index`, for `selectSource` and for a re-evaluation that
    /// changed who is in it.
    func setSmartCrateIndex(_ tracks: [LoadedTrack]) {
        index = buildIndex(tracks)
    }
    @Published var playlists: [Playlist] = []
    @Published var mountedCDs: [AudioCDInfo] = [] {
        didSet {
            if let disc = pendingCDRip, !mountedCDs.contains(where: { $0.id == disc.id }) {
                pendingCDRip = nil
            }
        }
    }
    @Published var mountedDevices: [MountedDevice] = []
    /// What the read-only probe found on each mounted device's `.rockbox`
    /// folder (`LibraryViewModel+PodBox`). Probed at mount, never saved, and
    /// dropped when the device goes. A device with no `.rockbox` has no entry.
    @Published var deviceFirmware: [MountedDevice.ID: DeviceFirmware] = [:] {
        didSet {
            NotificationCenter.default.post(name: Self.deviceFirmwareChangedNotification, object: nil)
        }
    }
    /// The firmware folders and the last update check of each mounted saved
    /// device, by profile (`LibraryViewModel+Firmware`).
    @Published var firmwareStates: [UUID: FirmwareState] = [:] {
        didSet {
            NotificationCenter.default.post(name: Self.deviceFirmwareChangedNotification, object: nil)
        }
    }
    /// How the last look at each of them went, also where it found nothing.
    @Published var firmwareLooks: [UUID: FirmwareLookOutcome] = [:]
    /// The run of the firmware installer that is on (`+FirmwareInstall`). The
    /// iPod is its own until it ends: nothing else reads it or looks for it.
    @Published var firmwareRun: FirmwareRun?
    /// The owner closed the sheet of an iPod that stopped answering, and the
    /// run still hangs there. It begins nothing new, but finishes a switch it
    /// was in the middle of.
    @Published var givenUpFirmwareRun: FirmwareRun?
    /// The iPod of a run that is over or was given up, until it has answered or
    /// was unplugged. `iPodHeldByFirmware` keeps everybody's hands off it.
    @Published var iPodWaitedFor: MountedDevice?
    /// Asks it. Ends when it has answered.
    var iPodAnswer: Task<Void, Never>?
    /// It has not answered for so long that it has to be unplugged.
    @Published var isIPodSilent = false
    /// The owner restarts the iPod between the two halves of a switch to another
    /// firmware (`+FirmwareRestart`). Nobody else reads it when it comes back.
    @Published var firmwareRestart: FirmwareRestart?
    /// The connection on which the iPod was last seen in Apple's disk mode,
    /// where it cannot be trusted with a long read (`isInDiskMode`).
    var diskModeConnection: UInt64?
    /// The iPod as the USB bus shows it. `FirmwareScenario` has its own, for a
    /// disk image that hangs on no USB device.
    var usbSighting: @Sendable (URL) -> FirmwareUSBSighting? = { FirmwareUSB.sighting(volumeRoot: $0) }
    /// How the run is doing, for DEVICES.
    @Published var firmwareRunTicker = ""
    /// The firmware sheet, from its question to its end. `LibraryPresentations`
    /// presents each new one.
    @Published var firmwareSheet: FirmwareSheetModel?
    /// A Clean Up Mac Files run is planning or removing (`LibraryViewModel+PodBox`).
    @Published var isCleaningDeviceFiles = false
    @Published var deadTracks: [LoadedTrack] = []
    /// Tracks the last cleanup scan could not check: their drive is not connected.
    @Published var offlineTrackCount = 0
    /// Names of `/Volumes/<name>` drives the library references that aren't
    /// currently mounted. Drives the "offline" row badge. Recomputed only on
    /// volume mount/unmount + at startup (see recomputeOfflineVolumes), which is
    /// the only writer.
    @Published var offlineVolumes: Set<String> = []
    /// Where the crates index is: not chosen, here, or on a drive that is out.
    /// Decided in `refreshAvailableCrates()`, which every folder change already
    /// runs through, and again on every mount and unmount (see
    /// LibraryViewModel+LibraryLocation). `cratesDirectoryURL` reads this
    /// instead of resolving the bookmark on each of its many calls.
    @Published var libraryLocation: LibraryLocation = .notChosen
    /// When the copy on screen was taken, while the library is disconnected.
    @Published var libraryCopyDate: Date?
    /// The read-only copy of the index kept on this Mac.
    let libraryIndexCopy = LibraryIndexCopy()
    /// Standardized paths of library files that are gone from disk while their
    /// drive is still mounted (moved / renamed / deleted). Drives the "missing"
    /// row badge. Recomputed off the main thread by recomputeMissingFiles().
    @Published var missingTrackKeys: Set<String> = []
    @Published var duplicateGroups: [DuplicateGroup] = []
    @Published var isCleanupScanning = false
    /// A scan request arrived while one was in flight — run one more pass
    /// when it lands so mode flips mid-scan are never silently dropped.
    private var pendingCleanupRescan = false
    /// A backup or duplicate export is copying off the main actor; one at a time.
    var isCopyingLibraryFiles = false
    /// Relocate Library is reading the chosen folder
    /// (`LibraryViewModel+Relocate`): a second press is ignored until it is done.
    var isRelocatingLibrary = false
    @Published var duplicateScanMode: DuplicateScanMode =
        DuplicateScanMode(rawValue: PreferencesStore.shared.duplicateScanMode ?? "") ?? .strict {
        didSet {
            guard oldValue != duplicateScanMode else { return }
            PreferencesStore.shared.duplicateScanMode = duplicateScanMode.rawValue
            scanForCleanup()
        }
    }
    /// FIX TAGS (metadata repair) run state — see LibraryViewModel+MetadataRepair.
    @Published var isRepairingMetadata = false
    /// FIX ART sweep over a mounted device (see `fixDeviceAlbumArt`).
    @Published var isFixingDeviceArt = false
    /// Artist pictures or playlists are being written to or removed from a
    /// device outside a transfer (`+ArtistPictures`, `+DevicePlaylists`).
    @Published var isWritingDeviceExtras = false
    /// A device's play log or one of its playlists is being read for the
    /// owner (`+DevicePlays`, `+DevicePlaylists`).
    @Published var isReadingDevice = false
    /// Background cover embeds still rewriting files
    /// (`embedCoverIntoTracksInBackground`). Quit waits for them: one cut off
    /// mid-file leaves that track without its art.
    var artworkEmbedsRunning = 0
    /// Set by a quit that is waiting for `artworkEmbedsRunning` to reach 0.
    var onArtworkEmbedsFinished: (() -> Void)?
    /// The Artist Pictures sheet is finding pictures online; Cancel stops it.
    @Published var isFindingArtistPictures = false

    // MARK: Artist profiles (`LibraryViewModel+ArtistProfiles`)

    /// The artist profiles and the running lookups, in a model of their own
    /// that only the artist views observe (`ArtistProfilesModel`).
    let artistProfilesModel = ArtistProfilesModel()
    /// Every artist profile, by folded key (`PodBoxArtName.folded`), as the
    /// store last read off the main actor. Not published here: see
    /// `artistProfilesModel`.
    var artistProfiles: [String: ArtistProfile] { artistProfilesModel.profiles }
    /// What the browsed local source holds of each artist, by folded key.
    /// Rebuilt off the main actor when the index changes, never per click.
    @Published var artistSummaries: [String: ArtistLibrarySummary] = [:]
    /// The local source `artistSummaries` describes (All Records, a crate,
    /// the Prep Crate): the page's "In your library" names it.
    @Published var artistSummaryScope: LibrarySource = .localAll
    /// The tracks the summaries' top-five lists name, by id, so the page
    /// never walks the index to title them. Set with `artistSummaries`.
    var artistTopTracks: [UUID: LoadedTrack] = [:]
    /// "Show Artist", and when the browser's focus ends it. A newly
    /// inspected artist wakes the background lookup, which takes it first.
    @Published var artistPage = ArtistPageSelection() {
        didSet {
            if oldValue.artistName != artistPage.artistName { artistLookupWorker?.wake() }
        }
    }
    /// The artist whose Edit sheet to present. One-shot: `LibraryPresentations`
    /// presents it and clears it.
    @Published var artistEditRequest: String?
    /// Smart crates, their counts and their evaluation state: an object only
    /// the sidebar observes, so a count landing redraws nothing else. See
    /// `LibraryViewModel+SmartCrates`.
    let smartCratesModel = SmartCratesModel()
    /// The pages of the device chosen in SOURCES, which only their views
    /// observe. See `LibraryViewModel+DevicePages`.
    let devicePages = DevicePagesModel()
    /// The background fill of bit depths older scans never recorded. See
    /// `LibraryViewModel+BitDepthBackfill`.
    let bitDepthBackfill = BitDepthBackfillState()
    /// The smart crate editor to present. One-shot, like `artistEditRequest`.
    @Published var smartCrateEditRequest: SmartCrateEditRequest?
    /// The artist whose photo viewer to present. One-shot, like `artistEditRequest`.
    @Published var artistPhotoViewerRequest: String?
    /// Folded keys of the artists a lookup (the owner's or the worker's) is
    /// running on. Kept in `artistProfilesModel`, which the page observes.
    var artistLookupsRunning: Set<String> {
        get { artistProfilesModel.running }
        set { artistProfilesModel.setRunning(newValue) }
    }
    /// The one profile store for the crates folder (its `save` deletes photo
    /// files its own profiles do not name, so two must never share a folder).
    /// Made off the main actor, since it reads the file; see
    /// `currentArtistProfileStore()`.
    var artistProfileStoreTask: Task<ArtistProfileStore, Never>?
    /// The folder and library location the store was made for.
    var artistProfileStoreKey: String?
    /// Writers holding the profile store now (`withArtistProfileStore`). A
    /// new store is made only once they are done, so two stores never
    /// overlap on one folder.
    var artistProfileStoreUsers = 0
    var artistProfileStoreDrainWaiters: [CheckedContinuation<Void, Never>] = []
    /// Set while the index files are being moved (`moveIndexFiles`): no
    /// writer takes the store until the new folder is in effect.
    var artistProfileStoreFrozen = false
    var artistProfileStoreThawWaiters: [CheckedContinuation<Void, Never>] = []
    /// When the background lookups' results are written to the file.
    var artistLookupSaves = ArtistLookupSaveSchedule()
    /// The store holding background results not yet saved, if any
    /// (`flushArtistLookupSaves`).
    var artistUnsavedStore: ArtistProfileStore?
    /// The library as the artist lookups read it (`ArtistLookupLibrary`),
    /// built once per index change, off the main actor.
    var artistLookupLibraryTask: Task<ArtistLookupLibrary, Never>?
    /// A lookup the owner asked for while one was already running for that
    /// artist, by folded key: the name and whether to reset first, the
    /// latest ask winning. Run when the running one ends, never dropped.
    var artistLookupsQueued: [String: (name: String, resetFirst: Bool)] = [:]
    /// The background lookup (`ArtistLookupWorker`), started a minute after launch.
    var artistLookupWorker: ArtistLookupWorker?
    /// The old artist picture records of the crates folder are in its
    /// profiles, or there were none (`migrateArtistPicturesIfNeeded`). The
    /// worker starts, and looks anyone up, only while this holds.
    var artistMigrationSettled = false
    /// Launch asked for the worker; it starts once the migration settles.
    var artistLookupWorkerWanted = false
    /// One picture fetcher, so one URLSession, for every artist photo,
    /// thumbnail and picture lookup the app makes.
    let artistPictureFetcher = URLSessionPictureFetcher()
    var artistProfilesGeneration = 0
    var artistSummaryTask: Task<Void, Never>?
    /// One long-lived run for the owner's lookups, so its request spacing
    /// holds from one Look Up Again to the next.
    var artistForegroundLookup: ArtistLookupRun?
    /// Readiness notes per mounted PodBox device (`PodBoxAdvisor`), for
    /// Preferences ▸ Devices. Read-only work, redone after the probe and
    /// after each session.
    @Published var deviceNotes: [MountedDevice.ID: [PodBoxNote]] = [:] {
        didSet {
            NotificationCenter.default.post(name: Self.deviceFirmwareChangedNotification, object: nil)
        }
    }
    /// What the owner still has to do on an iPod, by profile: the DEVICES
    /// ticker shows it ("NEXT ON IPOD · UPDATE ART CACHE") until the player
    /// has done it.
    @Published var pendingIPodStep: [UUID: String] = [:]
    /// Plays waiting on each saved device, and the last import from it, by
    /// profile (`LibraryViewModel+DevicePlays`).
    @Published var devicePlays: [UUID: DevicePlaysState] = [:] {
        didSet {
            NotificationCenter.default.post(name: Self.deviceFirmwareChangedNotification, object: nil)
        }
    }
    /// The newest `refreshDevicePlays`; an older one's answer is dropped.
    var devicePlaysGeneration = 0
    /// An import left the counts and the list of imported plays disagreeing:
    /// neither importing nor undoing is safe until the app restarts.
    var devicePlayImportsBlocked = false
    /// The Import Plays preview to present. One-shot, like the Artist Pictures sheet.
    @Published var devicePlayImportRequest: DevicePlayImportRequest?
    /// What each mounted device's ticks would have SYNC do, by profile
    /// (`LibraryViewModel+DeviceKeep`); `syncWork(for:)` is the whole answer.
    @Published var deviceKeepWork: [UUID: DeviceSyncWork] = [:] {
        didSet {
            NotificationCenter.default.post(name: Self.deviceFirmwareChangedNotification, object: nil)
        }
    }
    /// The newest `refreshDeviceKeep`; an older one's answer is dropped.
    var deviceKeepGeneration = 0
    /// Each device's file list as last read, until something is written to it.
    var deviceKeepListings: [MountedDevice.ID: DeviceMusicListing] = [:]
    /// Stops one read of a device made for the app's own sake (`quietDeviceRead`).
    var quietDeviceReads: [UUID: @MainActor () async -> Void] = [:]
    /// By saved device: its space being measured (`deviceSpaceUse`).
    var deviceSpaceMeasures: [UUID: Task<DeviceSpaceUse?, Never>] = [:]
    /// How often `stopQuietDeviceReads` ran: a firmware check that started
    /// before the last one reads nothing more.
    var quietDeviceReadStops = 0
    /// `checkDueFirmware` is at work.
    var isCheckingDueFirmware = false
    var deviceKeepCancellables = Set<AnyCancellable>()
    /// The question before a SYNC removes anything. One-shot, and always
    /// answered: `LibraryPresentations` presents it and clears it.
    @Published var deviceRemovalRequest: DeviceRemovalRequest?
    /// The Artist Pictures sheet to present, for this profile. One-shot:
    /// `LibraryPresentations` presents it and clears it.
    @Published var artistPicturesRequest: UUID?
    /// The videos being chosen, converted or reported on (`+Videos`). It
    /// outlives its sheet, which can be hidden while a conversion runs.
    var videosSheet: VideosSheetModel?
    /// Present `videosSheet`. One-shot.
    @Published var videosSheetRequested = false
    /// The in-flight FIX TAGS run, so it can be cancelled — a whole-library
    /// selection is thousands of ffprobe reads and there was no way out.
    var metadataRepairTask: Task<Void, Never>?
    /// Set while the run in flight is a DEEP SCAN started from the match
    /// review: `matchRevision` as it was then.
    var sheetDeepScanRevision: Int?
    /// Stored-vs-file tag disagreements from the last repair pass; non-empty
    /// presents the review sheet. Emptying it (applied, cancelled or closed)
    /// lets what waited behind it through.
    @Published var metadataRepairConflicts: [MetadataRepairConflictGroup] = [] {
        didSet {
            if !oldValue.isEmpty, metadataRepairConflicts.isEmpty { presentFixTagsFollowUp() }
        }
    }
    /// Online release matches for the selection, best-first; non-empty presents
    /// the match review sheet. Nothing is written until the user says so there.
    @Published var metadataMatches: [ReleaseMatch] = []
    /// FIX TAGS multi-album queue: `metadataMatches` is the batch under
    /// review; these are the ones behind it.
    @Published var pendingMatchBatches: [AlbumMatchBatch] = []
    @Published var matchQueueProgress: MatchQueueProgress?
    @Published var currentMatchAlbumLabel: String?
    /// The tracks behind the batch under review, so DEEP SCAN has something to
    /// fingerprint when the user says the match looks wrong.
    var currentMatchTracks: [LoadedTrack] = []
    /// Bumped whenever `metadataMatches` is replaced in place — DEEP SCAN
    /// merging its findings into the open sheet. The sheet watches it to reset
    /// its candidate pager and checkboxes; the queue position can't do that job
    /// because a deep scan doesn't move the queue.
    @Published var matchRevision = 0
    /// The local pass's conflicts, held until the match review ends.
    var heldRepairConflicts: [MetadataRepairConflictGroup] = []
    /// Albums with nothing to review, reported once the review and the
    /// conflicts are done with.
    var heldFixTagsReport: FixTagsReport?
    /// Fields unticked before an APPLY ALL, left off the rest of the queue.
    var matchFieldChoices = MatchFieldChoices()
    /// Tag writes whose files or index update have not landed. Quit waits for
    /// them.
    var tagWritesRunning = 0
    /// Scans that read a whole device, also one the owner has browsed away from.
    var deviceScansRunning = 0
    /// Set by a quit that is waiting for `tagWritesRunning` to reach 0.
    var onTagWritesFinished: (() -> Void)?
    /// Set by a quit, so a batch ends after the file it is on.
    let tagWriteStop = TagWriteBatch.StopSignal()

    // MARK: - Radio / Streams state
    @Published var streams: [StreamSource] = []
    /// nil == All Streams; otherwise the source category currently shown.
    @Published var radioCategoryFilter: RadioCategory?
    @Published var selectedStreamID: String?
    /// Drives the Add-Stream sheet (shared by the sidebar "+" and the radio list "ADD URL").
    @Published var showingAddStreamSheet: Bool = false
    /// Diagnosis of the last stream failure, driving the radio FIX panel.
    /// Nil once repaired or dismissed. See `StreamFailureAdvisor`.
    // MARK: - Audio CD identification (see LibraryViewModel+CDDetect)
    /// Where disc identification has got to for the mounted CD.
    @Published var cdDetectionState: CDDetectionState = .idle
    /// Pressings sharing this disc's TOC, when there's more than one to choose from.
    @Published var cdDiscMatches: [ReleaseCandidate] = []
    /// The release adopted for the disc in the drive; nil until identified.
    @Published var cdMatchedRelease: ReleaseCandidate?
    /// Cover fetched for the identified disc, embedded by the rip.
    @Published var cdCoverArtwork: ArtworkAsset?
    /// Tag edits made to the disc's tracks, keyed by file path on the disc,
    /// waiting for the rip to write them. Cleared with the match.
    @Published var cdStagedEdits: [String: ConversionMetadata] = [:]
    let discLookup: CDDiscLookup = MusicBrainzDiscClient()

    @Published var streamFailure: StreamFailureAdvisor.Diagnosis?
    /// Shows the curated station picker.
    @Published var showingStreamSuggestions: Bool = false
    /// Uptime ticker for a live stream (seconds); formatted HH:MM:SS in the OLED.
    @Published var radioUptimeSeconds: Int = 0
    /// Short label for the active stream engine, shown in the OLED ("AUTO"/"NATIVE"/"WEB").
    @Published var radioEngineLabel: String = "AUTO"
    /// Active engine for the current stream; drives whether the OLED shows real codec/buffer.
    @Published var radioEngineKind: RadioEngineKind = .webview

    // MARK: - Record Divider state
    /// The track open in the Record Divider review sheet (a vinyl-side rip).
    @Published var recordDividerTrack: LoadedTrack?
    @Published var showingRecordDividerSheet: Bool = false
    /// Editable working rows in the review sheet (skipped rows have `keep == false`).
    @Published var recordDividerRows: [RecordDividerDraftRow] = []
    /// Detection sensitivity slider, 0 (fewest splits) … 1 (most). Default is
    /// conservative so long songs aren't split internally.
    @Published var recordDividerSensitivity: Double = 0.4
    @Published var recordDividerIsScanning: Bool = false
    /// Hint shown when a scan finds 0–1 breaks (suggest raising sensitivity).
    @Published var recordDividerHint: String?
    /// A position to seek to once the target file is loaded and its duration
    /// is known. Two writers: Record Divider (clicking a sub-track before its
    /// file is playing) and resume at launch (a paused load of the last queue).
    /// Consumed by `applyPendingSeekIfNeeded()` in `+Resume`.
    var pendingSeekSeconds: Double?
    var pendingSeekTrackID: UUID?

    /// The last snapshot bytes written, so a pause/unpause of the same track
    /// does not touch UserDefaults twice. See `savePlaybackSnapshot()`.
    var lastSavedPlaybackSnapshot: Data?

    // MARK: - Stats screen (behaviour in LibraryViewModel+Stats)

    /// The period the STATS screen shows. Persisted; the setter marks the
    /// summary stale so the next look recomputes.
    @Published var statsWindow: ListeningWindow = .month {
        didSet {
            prefs.savedStatsWindow = statsWindow.rawValue
            markListeningSummaryStale()
        }
    }
    /// The cached summary the STATS pane draws. Written only by
    /// `refreshListeningSummaryIfNeeded()`; nil until the screen is first shown.
    @Published var listeningSummary: ListeningSummary?
    /// Set on every counted play, window change and store reset; cleared by
    /// the recompute. The pass never runs unless this is true and the STATS
    /// screen is the one on the glass.
    var listeningSummaryIsStale = true

    var isRadioMode: Bool {
        if case .radio = currentSource { return true }
        return false
    }

    /// True when a stream is actually playing/paused — independent of which source
    /// is being browsed. The now-playing OLED + transport follow this (not
    /// `isRadioMode`), so a stream keeps playing and stays controllable while you
    /// browse the library.
    var isStreamActive: Bool {
        radioEngine != nil && playbackState != .idle
    }

    var filteredStreams: [StreamSource] {
        guard let category = radioCategoryFilter else { return streams }
        return streams.filter { category.contains($0) }
    }
    var selectedStream: StreamSource? {
        guard let id = selectedStreamID else { return nil }
        return streams.first { $0.id == id }
    }
    /// Source categories that currently have at least one stream, in a stable
    /// order (sidebar grouping). Empty categories are hidden.
    var streamCategories: [RadioCategory] {
        RadioCategory.allCases.filter { cat in streams.contains { cat.contains($0) } }
    }
    /// Stream count for a category (sidebar trailing count).
    func streamCount(in category: RadioCategory) -> Int {
        streams.filter { category.contains($0) }.count
    }
    /// Chapters of the selected stream (a tracklist for long mixes); empty if none.
    var selectedStreamChapters: [StreamChapter] {
        selectedStream?.chapters ?? []
    }
    /// Index of the chapter currently playing, based on playback position.
    var currentChapterIndex: Int? {
        selectedStream?.chapterIndex(at: playbackCurrentTime)
    }
    var currentChapter: StreamChapter? {
        guard let i = currentChapterIndex, selectedStreamChapters.indices.contains(i) else { return nil }
        return selectedStreamChapters[i]
    }
    let streamStore = StreamStore()
    /// The running yt-dlp download, if any. One at a time.
    var streamDownloadHandle: StreamingCommandHandle?
    /// Set by `cancelStreamDownload()` right before `terminate()`, so the
    /// completion handler can tell "we killed it" from "yt-dlp exited with
    /// status 15 on its own" without hardcoding SIGTERM's number.
    var streamDownloadCancelled = false
    @Published var downloadingStreamID: String?
    /// What to do with a downloaded file when its scan reaches `handleImport`,
    /// keyed by standardized file path. See `LibraryViewModel+StreamDownload`.
    var pendingStreamImports: [String: PendingStreamImport] = [:]
    var radioUptimeTimer: Timer?
    /// Active playback engine while a stream is playing (WebView or native). nil when idle.
    var radioEngine: RadioPlaybackEngine?
    /// Meters for stream playback — see `currentPlaybackLevels()`. Runs only
    /// while a stream is playing; `stopRadio()` tears the CoreAudio tap down.
    let streamMeterTap = ProcessOutputLevelTap()

    // Cache indexes for fast switching
    private(set) var localIndex: LibraryIndex = .empty
    private var remoteIndex: LibraryIndex = .empty
    private var cdIndex: LibraryIndex = .empty
    /// Scanned device indexes, keyed by volume path — so re-selecting a device
    /// reuses the scan instead of re-walking the disk. Invalidated on unplug
    /// (`refreshDevices`) and on RESCAN (`refreshLibrary`).
    private var deviceIndexCache: [String: LibraryIndex] = [:]
    /// On-disk per-device catalogs so a device opens instantly across launches
    /// (rescan only on RESCAN). Every write goes through it, so a scan that
    /// ends after a transfer's patch can't put the older catalog back.
    /// Catalogs from an older format are dropped once, before any is read:
    /// the transfers that wrote them never patched them in.
    private let deviceCatalogs: DeviceCatalogWriter = {
        let writer = DeviceCatalogWriter()
        let dropped = writer.discardOlderFormats()
        if dropped > 0 {
            AppLog.library.notice("Dropped \(dropped) device catalog(s) from an older format; devices are walked again")
        }
        return writer
    }()
    /// Per-profile pre-transfer sync queues + their staging trees.
    let syncQueueStore = DeviceSyncQueueStore()
    /// Per-profile queued-track counts for sidebar badges. Refreshed on queue
    /// mutations — never read the store from view bodies.
    @Published private(set) var syncQueueCounts: [UUID: Int] = [:]
    /// Source paths queued for *any* device, so PENDING badges and the album
    /// dot read true wherever you are — a queue you can't see is a queue you
    /// forget. Keyed by path, not track ID: a re-dig mints fresh UUIDs for the
    /// same files and would silently drop every badge.
    @Published private(set) var pendingSyncPaths: Set<String> = []
    /// What each device's queue adds up to, for the strip. Sized here rather
    /// than in the view — see `refreshSyncQueueCounts`.
    @Published private(set) var syncQueueSummaries: [UUID: DeviceSyncQueueSummary] = [:]
    /// Album and artist IDs with something queued, derived from `pendingSyncPaths`
    /// whenever the index or a queue changes. Precomputed because the dot is asked
    /// for on every row of every render, and answering it per row means walking
    /// that row's whole track list — the artist column alone would re-scan the
    /// library each frame.
    @Published private(set) var pendingSyncAlbumIDs: Set<String> = []
    @Published private(set) var pendingSyncArtistIDs: Set<String> = []
    private var playlistIndex: LibraryIndex = .empty
    private var prepCrateIndex: LibraryIndex = .empty

    // MARK: - Services

    let playback: PlaybackServiceProtocol
    let scanner: LibraryScanService
    let artworkService: ArtworkService
    let remoteArtworkService: RemoteArtworkService
    /// Online release lookup behind FIX TAGS — see LibraryViewModel+MetadataRepair.
    let matchService: MetadataMatchService
    let prefs: PreferencesStore

    // New services
    let subsonicClient = SubsonicClient()
    let cdRipper = CDRipperService()
    let deviceDetector = DeviceDetectionService()
    #if DEBUG
    let playlistService = PlaylistService(
        directory: LibraryViewModel.debugCratesDirectory?.appendingPathComponent("Playlists", isDirectory: true)
    )
    #else
    let playlistService = PlaylistService()
    #endif
    let lastFM = LastFMScrobbler()
    var metadataEditor: MetadataEditorService?
    let albumGroupStore = AlbumGroupStore()

    // Last.fm tracking
    private var lastScrobbledTrackID: UUID?
    /// The track playback is currently settled on, as the listening store sees
    /// it: its store key plus its own duration.
    ///
    /// Held rather than recomputed from `nowPlayingTrack`, which is
    /// `playbackQueue[playbackCurrentIndex]` and is NOT stable across a queue
    /// replacement: `playTrack`/`startQueue` assign the new `playbackQueue`
    /// synchronously, while the index-change callback that updates
    /// `playbackCurrentIndex` runs a hop later, so in between `nowPlayingTrack`
    /// resolves to `newQueue[oldIndex]` — an unrelated track. Written in the
    /// index-change callback once the index has been updated. The duration
    /// travels with the key so the skip rule cannot be applied against the
    /// *incoming* track's length, which `playbackDuration` may already hold.
    /// Not `private`: `LibraryViewModel+Listening.swift` is the only reader.
    var listeningTrack: (key: String, duration: Double)?

    /// The track whose play has already been counted, so a long track cannot
    /// count twice. Kept separate from `lastScrobbledTrackID` because play
    /// counts must work with no Last.fm account. Keyed the same way as
    /// `listeningTrack` so the play guard and the skip guard compare the same
    /// identity.
    var countedPlayKey: String?
    private var playbackStartTimestamp: Int = 0
    /// The track Last.fm was last told is playing. Cleared on pause so a resume
    /// re-asserts it, and checked on both paths that can start a track so a
    /// gapless advance reports exactly once and a normal load does not report
    /// twice.
    private var lastNowPlayingTrackID: UUID?
    /// Actual listened time, accumulated from time-change deltas — the playhead
    /// position alone would scrobble instantly after a seek to 60%.
    /// Not `private`: `LibraryViewModel+Listening.swift` reads it to decide
    /// whether the outgoing track counts as a skip.
    var listenedSeconds: Double = 0
    private var lastScrobbleTickTime: Double?

    // MARK: - Private

    /// The `LoadedTrack` mirror of `playback.queue`, index-for-index. Every edit
    /// must move both together — see `LibraryViewModel+Queue`.
    @Published var playbackQueue: [LoadedTrack] = []

    /// The order the playing queue's tracks had before shuffle touched them
    /// (the album, the crate, the playlist), so switching shuffle off can put
    /// the loaded queue back. Written by every path that loads a queue; empty
    /// after a relaunch, when `applyShuffleToQueue` falls back to the
    /// library's own artist ▸ album ▸ track order.
    var playbackSourceOrder: [UUID] = []

    // MARK: - Sleep timer
    /// Armed sleep mode; `.off` when idle. See `LibraryViewModel+Sleep`.
    @Published var sleepMode: SleepMode = .off
    /// Countdown text for timed modes, or the boundary name for the
    /// event-driven ones. Nil when no timer is armed.
    @Published var sleepRemainingLabel: String?
    var sleepStartedAt: Date = .distantPast
    /// The track an `endOfTrack` timer was armed against, so it stops after
    /// *that* track rather than whichever one happens to be playing next.
    var sleepAnchorTrackID: UUID?
    var sleepTimer: Timer?
    private var scanTask: Task<Void, Never>?
    /// Bumped when a new scan starts so progress callbacks from a superseded
    /// scan can't clobber the OLED with stale numbers.
    private var scanGeneration = 0
    var conversionTask: Task<Void, Never>?
    weak var activeConversionService: ConversionService?

    // Keyboard Shortcuts Monitor
    private var localEventMonitor: Any?

    // MARK: - Init

    init(
        playback: PlaybackServiceProtocol = PlaybackService(),
        artworkService: ArtworkService = ArtworkService(store: ArtworkStore(directory: ArtworkStore.defaultDirectory)),
        remoteArtworkService: RemoteArtworkService = RemoteArtworkService(),
        matchService: MetadataMatchService = .live(),
        scanner: LibraryScanService? = nil,
        prefs: PreferencesStore = .shared
    ) {
        self.playback = playback
        self.playback.gaplessEnabled = prefs.gaplessPlaybackEnabled
        self.artworkService = artworkService
        self.remoteArtworkService = remoteArtworkService
        self.matchService = matchService
        self.prefs = prefs

        do {
            self.metadataEditor = try MetadataEditorService()
        } catch {
            AppLog.tools.warning("Could not initialize MetadataEditorService: \(error.localizedDescription)")
        }

        if let scanner {
            self.scanner = scanner
        } else {
            let toolLocator = ExternalToolLocator()
            if let resolved = toolLocator.resolveOptional(.ffprobe) {
                do {
                    let probe = try MetadataProbeService(ffprobeExecutableURL: resolved.url)
                    self.scanner = LibraryScanService(
                        artworkService: artworkService,
                        remoteArtworkService: remoteArtworkService,
                        metadataProbe: probe
                    )
                } catch {
                    AppLog.tools.warning("Found ffprobe but could not init MetadataProbeService: \(String(describing: error))")
                    self.scanner = LibraryScanService(
                        artworkService: artworkService,
                        remoteArtworkService: remoteArtworkService,
                        metadataProbe: nil
                    )
                }
            } else {
                self.scanner = LibraryScanService(
                    artworkService: artworkService,
                    remoteArtworkService: remoteArtworkService,
                    metadataProbe: nil
                )
            }
        }

        if let saved = prefs.savedOLEDView, let view = OLEDView(rawValue: saved) {
            oledView = view
        }
        matrixAnimation = MatrixAnimationKind(persisted: prefs.oledMatrixAnimation)
        reloadEnabledMatrixAnimations()
        if let saved = prefs.savedStatsWindow, let window = ListeningWindow(rawValue: saved) {
            statsWindow = window
        }
        shuffleEnabled = prefs.savedShuffleEnabled
        if let saved = prefs.savedRepeatMode, let mode = RepeatMode(rawValue: saved) {
            repeatMode = mode
        }
        if let saved = prefs.savedDSDOutputMode, let mode = DSDOutputMode(rawValue: saved) {
            dsdOutputMode = mode
        }
        if let savedVolume = prefs.savedPlaybackVolume {
            playbackVolume = min(max(savedVolume, 0), 1)
        }
        // Property observers don't fire during init — forward the restored
        // mode and volume to the playback service explicitly.
        playback.repeatMode = PlaybackRepeatMode(rawValue: repeatMode.rawValue) ?? .off
        playback.dsdOutputMode = dsdOutputMode
        applyVolumeToEngines()
        cdAnimationSpeed = prefs.cdAnimationSpeed
        // Direct to `browser`, not through the forwarding setters: those call
        // recomputeSortedCollections(), and during init there is no index to
        // recompute against. The stored properties this replaced had didSet
        // observers, which do not fire in init either, so this preserves the
        // existing behaviour exactly.
        if let savedField = prefs.savedTrackSortField, let field = TrackSortField(rawValue: savedField) {
            browser.trackSort.field = field
        }
        browser.trackSort.ascending = prefs.savedTrackSortAscending
        if let savedField = prefs.savedArtistSortField, let field = ArtistSortField(rawValue: savedField) {
            browser.artistSort.field = field
        }
        browser.artistSort.ascending = prefs.savedArtistSortAscending
        if let savedField = prefs.savedAlbumSortField, let field = AlbumSortField(rawValue: savedField) {
            browser.albumSort.field = field
        }
        browser.albumSort.ascending = prefs.savedAlbumSortAscending
        showSortControls = prefs.savedShowSortControls
        showSearchField = prefs.savedShowSearchField
        browser.view = rememberedView(for: currentSource)
        scrubLockEnabled = prefs.savedScrubLockEnabled
        if let raw = prefs.savedMiniPlayerArtMode, let mode = MiniPlayerArtMode(rawValue: raw) {
            miniPlayerArtMode = mode
        }
        refreshSyncQueueCounts()
        // Trash guard: staging/queues for profiles that no longer exist.
        let validProfileIDs = Set(prefs.savedExternalDeviceProfiles.map(\.id))
        Task.detached(priority: .utility) {
            DeviceSyncQueueStore().sweepOrphans(validProfileIDs: validProfileIDs)
        }
        // The tour takes priority; when it dismisses it chains into folder
        // setup (and starter-content install) as needed — see
        // welcomeTourDidDismiss(). "Not seen" covers fresh installs, upgrades,
        // and a tour re-armed from Preferences.
        if !prefs.hasSeenWelcomeTour {
            showingWelcomeTour = true
        } else if !prefs.hasCompletedFirstRunSetup {
            showingOnboarding = true
        } else {
            // Last in the chain: only an existing, already-set-up user sees
            // release notes, and only once per version.
            showWhatsNewIfNeeded()
        }

        if var restored = prefs.savedLastConversionSelection(as: ConversionOptionsSelection.self) {
            if restored.tokenOrder.isEmpty { restored.tokenOrder = restored.templatePreset.defaultTokenOrder }
            conversionSelection = restored
        }

        wirePlaybackBindings()
        // After `oledView` and `playerLayout` are restored: it seeds the
        // ledger's screen, which their `didSet`s do not do inside `init`.
        wireBusySignals()
        configureNowPlaying()
        applyVolumeToEngines()

        // Load playlists, CDs, and external devices
        self.playlists = playlistService.listPlaylists()
        self.mountedCDs = cdRipper.detectAudioCDs()
        self.mountedDevices = detectSavedDevices()
        // Devices already plugged in at launch are probed too (read-only).
        refreshDeviceFirmware()
        wireDeviceKeep()
        wireFirmwareChecks()
        wireFirmwareInstall()
        wireDevicePages()

        if let outputUID = prefs.selectedOutputDeviceUID {
            playback.setOutputDeviceUID(outputUID)
        }

        setupAudioDeviceObserver()
        setupGaplessObserver()
        setupCDSpeedObserver()
        setupMatrixAnimationsObserver()
        setupKeyboardShortcutsMonitor()
        setupLibraryOperationsObservers()
        setupVolumeObservers()
        setupEqualizerObserver()
        reloadEqualizerFromPrefs()

        refreshAvailableCrates()
        // A library on an external drive: refresh its copy on this Mac while the
        // drive is here to read.
        refreshLibraryIndexCopyInBackground()
        streams = streamStore.all()
        selectSource(.localAll)
        // Undo Last Import needs no device, so it is looked up without one.
        refreshDevicePlays()
        restorePlaybackSnapshot()
        // After selectSource: the widget's idle covers come from All Records.
        startWidgetFeed()
        // Remembers the library for the assistant; serves it only while its Settings switch is on.
        startAssistantIfEnabled()
        // Waits a minute before its first lookup, so launch is never slowed.
        startArtistLookupWorker()
        // Waits a minute and a half, then fills in bit depths older scans
        // never recorded, one file at a time.
        startBitDepthBackfill()
        recomputeOfflineVolumes()
        recomputeMissingFiles()
        fetchMissingMetadata()
        // A disc already in the drive at launch counts as inserted. Last, so
        // All Records is built for the widget and the resume snapshot first.
        selectInsertedCD()
    }

    /// Tokens for the block-based notification observers below. The observer
    /// NotificationCenter registers for those is the token the call returns,
    /// not `self`, so `removeObserver(self)` never removed them and every one
    /// stayed registered for the life of the process. Harmless while this is a
    /// single long-lived object, and a zombie the day it stops being one.
    private var notificationObservers: [NSObjectProtocol] = []

    /// Observe a cross-cutting app notification, keeping the token so `deinit`
    /// can actually drop it. Use this rather than `NotificationCenter` directly.
    private func observe(_ name: String, using block: @escaping @Sendable (Notification) -> Void) {
        notificationObservers.append(
            NotificationCenter.default.addObserver(
                forName: NSNotification.Name(name), object: nil, queue: .main, using: block
            )
        )
    }

    deinit {
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self)
    }

    private func setupAudioDeviceObserver() {
        observe("CrateDiggerAudioDeviceChanged") { [weak self] notification in
            let uid = notification.object as? String
            Task { @MainActor [weak self] in
                self?.playback.setOutputDeviceUID(uid)
            }
        }
    }

    private func setupGaplessObserver() {
        observe("CrateDiggerGaplessChanged") { [weak self] notification in
            let enabled = notification.object as? Bool ?? true
            Task { @MainActor [weak self] in
                self?.playback.gaplessEnabled = enabled
            }
        }
    }

    private func setupMatrixAnimationsObserver() {
        observe("CrateDiggerMatrixAnimationsChanged") { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadEnabledMatrixAnimations()
            }
        }
    }

    private func setupCDSpeedObserver() {
        observe("CrateDiggerCDSpeedChanged") { [weak self] notification in
            if let speed = notification.object as? CDAnimationSpeed {
                Task { @MainActor [weak self] in
                    self?.cdAnimationSpeed = speed
                }
            }
        }
    }

    private func setupLibraryOperationsObservers() {
        observe("CrateDiggerMoveLibrary") { [weak self] _ in
            Task { @MainActor in
                self?.moveLibrary()
            }
        }
        
        observe("CrateDiggerConsolidateLibrary") { [weak self] _ in
            Task { @MainActor in
                self?.consolidateLibrary()
            }
        }

        observe("CrateDiggerMoveIndexFiles") { [weak self] _ in
            Task { @MainActor in
                self?.moveIndexFiles()
            }
        }

        observe("CrateDiggerRelocateLibrary") { [weak self] _ in
            Task { @MainActor in
                self?.relocateLibrary()
            }
        }

        observe("CrateDiggerCratesFolderChanged") { [weak self] _ in
            Task { @MainActor in
                self?.refreshAvailableCrates()
                self?.refreshDevicePlays()
                self?.selectSource(self?.currentSource ?? .localAll)
            }
        }
    }

    private func setupKeyboardShortcutsMonitor() {
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }

            // Quick EQ goes first: while it holds a fader, the arrows belong
            // to it and not to volume or the browser, and W/A/S/D to it and
            // not to anything else.
            if self.handleQuickEQKey(event) { return nil }

            // The Simple theme editor steps its history with bare ←/→; they
            // must not also skip tracks while its panel is the key window.
            if ThemeEditorArrowKeys.claims(event) { return event }

            // Bare arrows navigate the browser (↑/↓ select, ←/→ switch columns)
            // when the main window is focused and no text field is editing. Takes
            // precedence over the transport/volume shortcuts below, which remain on
            // ⌘-arrows via the menu.
            if self.handleBrowserArrowNav(event) { return nil }

            // Do not intercept shortcuts if user is typing in a text field (first responder is NSTextField)
            if let _ = self.activeTextField() {
                return event
            }

            // Command, Control and Option combinations belong to the menus.
            if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                return event
            }

            let shortcuts = self.prefs.keyboardShortcuts
            let key = self.shortcutKeyForEvent(event)
            
            for (action, mappedKey) in shortcuts {
                let defaultVal = self.defaultShortcutKey(for: action)
                if (mappedKey.isEmpty && key == defaultVal) || (!mappedKey.isEmpty && key == mappedKey) {
                    self.executeShortcutAction(action)
                    return nil // Handled
                }
            }

            return event
        }
    }

    private func activeTextField() -> NSTextField? {
        guard let window = NSApp.keyWindow,
              let responder = window.firstResponder as? NSTextView,
              let delegate = responder.delegate as? NSTextField else {
            return nil
        }
        return delegate
    }

    private func shortcutKeyForEvent(_ event: NSEvent) -> String {
        if event.keyCode == 49 { return "Space" }
        if event.keyCode == 124 { return "Right Arrow" }
        if event.keyCode == 123 { return "Left Arrow" }
        if event.keyCode == 126 { return "Up Arrow" }
        if event.keyCode == 125 { return "Down Arrow" }
        return event.charactersIgnoringModifiers?.uppercased() ?? ""
    }

    private func defaultShortcutKey(for action: String) -> String {
        switch action {
        case "playPause": return "Space"
        case "next": return "Right Arrow"
        case "previous": return "Left Arrow"
        case "volumeUp": return "Up Arrow"
        case "volumeDown": return "Down Arrow"
        case "seekForward": return "F"
        case "seekBackward": return "B"
        default: return ""
        }
    }

    private func executeShortcutAction(_ action: String) {
        switch action {
        case "playPause": togglePlayPause()
        case "next": next()
        case "previous": previous()
        case "volumeUp": stepVolume(by: 0.05)
        case "volumeDown": stepVolume(by: -0.05)
        case "seekForward": forward8s()
        case "seekBackward": rewind8s()
        default: break
        }
    }

    // MARK: - Selection helpers

    // Both resolve against `browsedIndex`, so drill-down follows the search and
    // the `?? first` fallbacks land on a row that is actually on screen. In a
    // view with no Artist (or Album) column they derive from the anchors the
    // view does have, so the inspector and the condensed browser keep
    // describing what is selected whatever the columns are.
    var selectedArtist: Artist? {
        if let id = selectedArtistID, let artist = browsedIndex.artist(id: id) { return artist }
        if let id = derivedArtistID, let artist = browsedIndex.artist(id: id) { return artist }
        return browsedIndex.artists.first
    }

    private var derivedArtistID: String? {
        if let id = selectedAlbumID, let album = browsedIndex.albumOrVersion(id: id) { return album.artistID }
        if let id = selectedTrackID { return facetContext.artistID(of: id) }
        return leafTracks.first.flatMap { facetContext.artistID(of: $0.track.id) }
    }

    var selectedAlbum: Album? {
        if let id = selectedAlbumID, let found = browsedIndex.albumOrVersion(id: id) { return found }
        let trackID = selectedTrackID ?? leafTracks.first?.track.id
        if let trackID, let id = facetContext.albumID(of: trackID), let found = browsedIndex.album(id: id) { return found }
        return selectedArtist?.albums.first
    }

    /// Bumped by ⌘F. The search field watches it and takes focus — the same
    /// tick trick `revealTick` uses, because "focus the field" has to fire
    /// again even when nothing else about the field changed.
    @Published private(set) var searchFocusTick = 0


    /// Bumping it is `requestSearchFocus`'s job, in `+Search`.
    func bumpSearchFocusTick() { searchFocusTick &+= 1 }

    /// Set with every ⌘F. A field that already exists takes focus from the
    /// tick; one that is only about to be built (the browser coming back from
    /// the compact player) has no tick change to see, so it takes it from
    /// this on appear. Whichever reads it first clears it.
    var searchFocusPending = false

    func consumeSearchFocusRequest() -> Bool {
        defer { searchFocusPending = false }
        return searchFocusPending
    }

    /// Where the user was before widening the search to All Records, so
    /// narrowing puts them back. See `setSearchScope`.
    var sourceBeforeSearch: LibrarySource?

    /// The screen the display was on when the search took it over.
    var oledViewBeforeSearch: OLEDView?

    /// What the browser is showing: `index` with the search applied. Equal to
    /// `index` (by identity, no copy) while nothing is typed.
    ///
    /// The truth stays in `index`. Conversion, queueing, relinking, batch
    /// artwork and the sidebar counts all keep reading that, so a live search
    /// narrows what you can see and nothing else. Only the browser's own lists,
    /// its anchors and its select-alls read this.
    @Published private(set) var browsedIndex: LibraryIndex = .empty

    /// All artists, sorted by the artist-sort preference. Cached — recomputed
    /// only when the index or artist-sort preference changes, so the 60fps disc
    /// animation re-reads a stored array instead of re-sorting every frame.
    @Published private(set) var visibleArtists: [Artist] = []

    /// The Track column's content when the view has one, else the tracks
    /// under the leaf's anchor: an album's, a genre's, a decade's.
    var visibleTracks: [LoadedTrack] {
        if let column = browser.column(of: .track), case .tracks(let tracks)? = browserColumns[safe: column] {
            return tracks
        }
        return LibraryIndex.sortedTracks(leafTracks, by: trackSortField, ascending: trackSortAscending)
    }

    /// Every album across all artists, sorted by the album-sort preference.
    /// Drives the "Album · Track" browser layout. Cached — see
    /// recomputeSortedCollections().
    @Published private(set) var allAlbumsSorted: [Album] = []
    /// `allAlbumsSorted` cut under the gallery's dividers; rebuilt with it.
    @Published private(set) var gallerySections: [GallerySection] = []

    /// Every track in the source, sorted by the track-sort preference. Drives
    /// the flat "Track" browser layout. Cached — see recomputeSortedCollections().
    @Published private(set) var flatTracksSorted: [LoadedTrack] = []

    /// Recompute the cached whole-library sorted collections. Cheap and rare —
    /// runs only on index or sort-preference changes, never during a render
    /// pass. At 14k tracks the locale-aware sort is far too expensive to repeat
    /// per frame, which the spinning-disc animation would otherwise trigger.
    /// Also the search's recompute: a keystroke changes what survives, which
    /// is the same job as a sort change.
    func recomputeSortedCollections() {
        // Prune first, then sort: the sort is the expensive half and a search
        // usually leaves it a handful of rows to do.
        if browser.filter.isActive, searchHaystacks == nil {
            searchHaystacks = LibraryIndex.searchHaystacks(for: allStoredTracks() + index.allTracks)
        }
        browsedIndex = index.filtered(by: browser.filter, haystacks: searchHaystacks)
        facetContext = FacetContext(index: browsedIndex, ratingByPath: listeningStore?.ratingsByPath ?? [:])
        recomputeCrateMatchCounts()
        visibleArtists = LibraryIndex.sortedArtists(browsedIndex.artists, by: artistSortField, ascending: artistSortAscending)
        allAlbumsSorted = LibraryIndex.sortedAlbums(browsedIndex.allAlbums, by: albumSortField, ascending: albumSortAscending)
        gallerySections = GallerySection.sections(of: allAlbumsSorted, by: albumSortField)
        flatTracksSorted = LibraryIndex.sortedTracks(browsedIndex.allTracks, by: trackSortField, ascending: trackSortAscending)
        recomputeBrowsedPlaylistTracks()
        // Rows may have come or gone under the selection, so this pass prunes.
        settleBrowserColumns(from: 0, pruningSet: true)
    }

    /// A playlist listed in its own order bypasses the sorted collections
    /// entirely, so it needs the filter applied separately or a search would
    /// look broken until you clicked a sort header.
    private func recomputeBrowsedPlaylistTracks() {
        let filter = browser.filter
        browsedPlaylistTracks = filter.isActive ? playlistTracks.filter { filter.matches($0) } : playlistTracks
    }

    var selectedTrack: LoadedTrack? {
        guard let id = selectedTrackID else { return visibleTracks.first }
        return visibleTracks.first(where: { $0.track.id == id }) ?? visibleTracks.first
    }

    var nowPlayingTrack: LoadedTrack? {
        guard let i = playbackCurrentIndex, i >= 0, i < playbackQueue.count else { return nil }
        return playbackQueue[i]
    }

    /// The source the current queue was started from — not necessarily the one
    /// being browsed, since browsing never interrupts playback. Written by every
    /// path that loads a queue (`playTrack`, `startQueue`); read by the sidebar
    /// and by "Go to Current Song".
    @Published var playingSource: LibrarySource?

    /// The crate the current queue came from, while something is actually
    /// playing out of it. `nil` for All Records, a playlist, a stream, a CD.
    var playingCrateName: String? {
        guard nowPlayingTrack != nil, case let .localCrate(name) = playingSource else { return nil }
        return name
    }

    /// Select the playing track's album so the browser and inspector both jump to
    /// it. No-op when the playing track isn't in the current source's index — the
    /// queue can outlive a source switch, and silently swapping crates under the
    /// user is worse than doing nothing.
    func revealNowPlaying() {
        guard let playing = nowPlayingTrack else { return }
        clearMultiSelection()
        // A live search hides most of the library, and revealing into a row the
        // filter removed would land on nothing. The user asked to be taken to
        // the song, so the search is what gives way.
        clearSearch()
        // Collapsed, the browser has nowhere to show the reveal — the CNVRT
        // cockpit collapses it for you, so ⌘L there hit nothing at all.
        browserCollapsed = false
        // The queue outlives a source switch, so the playing track usually isn't
        // in the crate you've wandered off to. Go back to the one it came from:
        // pressing this *is* the user asking to be taken there, and the no-op
        // this replaces was guarding against swapping crates behind their back,
        // which an explicit button press is not.
        if browsableAlbum(containing: playing.track.id) == nil,
           let origin = playingSource, origin != currentSource {
            selectSource(origin)
        }
        revealAlbum(containingTrackID: playing.track.id)
    }

    /// The album a track is *browsed* under: the one actually present in
    /// `index.allAlbums`. For a grouped release that's the parent group album —
    /// member pressings live only inside its `.versions`, so a member's id
    /// matches no gallery tile and no list row. `album(containing:)` returns the
    /// member, which is right for the artwork callers and wrong for selection.
    private func browsableAlbum(containing trackID: UUID) -> Album? {
        for artist in index.artists {
            for album in artist.albums {
                if album.tracks.contains(where: { $0.track.id == trackID })
                    || (album.versions ?? []).contains(where: { $0.tracks.contains { $0.track.id == trackID } }) {
                    return album
                }
            }
        }
        return nil
    }

    /// The browsed album containing a track (linear scan over the current
    /// index). Shared by the spinning disc and the mini player so both resolve
    /// cover files (booklet/folder art) the same way.
    func album(containing trackID: UUID) -> Album? {
        for artist in index.artists {
            for album in artist.albums {
                if album.tracks.contains(where: { $0.track.id == trackID }) {
                    return album
                }
                for version in album.versions ?? [] where version.tracks.contains(where: { $0.track.id == trackID }) {
                    return version
                }
            }
        }
        return nil
    }

    // MARK: - Source Management

    var isLocalSource: Bool {
        switch currentSource {
        // A smart crate's tracks are crate-backed local files like any other.
        case .localAll, .localCrate, .smartCrate: return true
        default: return false
        }
    }

    /// Build a browsable index, folding in the user's album version groups. All
    /// index construction goes through here so grouping applies uniformly. Grouping
    /// only takes effect where ≥2 member pressings are present, so non-local indexes
    /// (CD/playlist/remote) are unaffected — their keys never match local groups.
    /// Reused across rebuilds so `LibraryIndex.build` doesn't re-stat every file
    /// and re-scan every album folder on each edit/source switch. Cleared after
    /// in-place artwork edits; move/import changes
    /// self-invalidate because the cache is keyed by file/folder path.
    /// Internal, not private: the ART inspector invalidates the folder it just
    /// wrote a manifest into.
    let indexDiskCache = LibraryIndexDiskCache()

    func buildIndex(_ tracks: [LoadedTrack]) -> LibraryIndex {
        LibraryIndex.build(from: tracks, groups: albumGroupStore.all(), diskCache: indexDiskCache)
    }

    func selectSource(_ source: LibrarySource) {
        // Browsing never stops the stream — only playing a local track does
        // (see playTrack). The stream keeps playing while you browse the library.
        //
        // A genuine source switch lands the browser at the top; re-selecting the
        // *same* source is an in-place refresh (after a tag edit, cleanup, delete,
        // artwork import, …) and must keep the user's place — the selectedArtist/
        // Album/Track computed vars already fall back to first if an anchor id no
        // longer resolves in the rebuilt index.
        // A smart crate that is gone (deleted, renamed away, another folder)
        // has nothing to show; All Records is where its tracks live.
        if case .smartCrate(let name) = source, smartCrate(named: name) == nil {
            selectSource(.localAll)
            return
        }
        let sourceChanged = source != currentSource
        let previousSource = currentSource
        currentSource = source
        switch source {
        case .device(let path):
            browsedDeviceID = mountedDevices.first { $0.volumeURL.path == path }.flatMap(deviceProfile(for:))?.id
        case .offlineDevice(let profileID):
            browsedDeviceID = profileID
        default:
            browsedDeviceID = nil
        }
        refreshDevicePages()
        switch source {
        case .localAll:
            var all: [LoadedTrack] = []
            for name in availableCrates {
                all.append(contentsOf: loadCrateTracks(name: name))
            }
            let merged = LibraryViewModel.deduplicate(tracks: all)
            localIndex = buildIndex(merged)
            index = localIndex
        case .localCrate(let name):
            let tracks = loadCrateTracks(name: name)
            localIndex = buildIndex(tracks)
            index = localIndex
        case .smartCrate(let name):
            showSmartCrate(named: name)
        case .prepCrate:
            prepCrateIndex = buildIndex(prepCrateTracks)
            index = prepCrateIndex
        case .remote:
            index = remoteIndex
            if remoteIndex.artists.isEmpty {
                connectSubsonic()
            }
        case .playlist(let name):
            selectPlaylist(name: name)
        case .cd(let path):
            selectCD(volumePath: path, entering: sourceChanged)
        case .device(let path):
            selectDevice(volumePath: path)
        case .offlineDevice(let profileID):
            selectOfflineDevice(profileID: profileID)
        case .radio(let category):
            // The browser renders RadioListView from `filteredStreams`, not `index`.
            radioCategoryFilter = category
            index = .empty
        }

        if case .radio = source {
            // Radio selection state is driven by selectedStreamID, not the library index.
            refreshCrateCounts()
            return
        }

        if sourceChanged {
            browser.view = rememberedView(for: source)
            playlistSorted = false
            // A move inside the local library is navigation within the
            // results — the sidebar counts every crate's matches, so clicking
            // one has to arrive with the query still applied. Leaving for a
            // disc, a playlist or a phone drops it: that is a different
            // library, where a query about your crates means nothing.
            if !previousSource.keepsSearch(movingTo: source) { clearSearchState() }
            // Anchors onto rows this source actually has, and drops the set:
            // artist ids are stable across crates, and a leftover selection
            // kept lighting up rows in the new source the user never clicked.
            settleBrowserColumns(from: 0, pruningSet: true)
        }

        // A smart crate counted (and read) the library before it drew itself.
        if case .smartCrate = source { return }
        refreshCrateCounts()
    }

    // MARK: - Folder loading

    func openFolderViaPanel() {
        _ = checkAndPromptForCratesFolder()

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.title = "Choose music folders to scan"
        panel.prompt = "Open"

        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        guard !urls.isEmpty else { return }
        loadFolders(urls)
    }

    func loadFolders(_ urls: [URL], isRestore: Bool = false) {
        scanTask?.cancel()
        scanGeneration += 1
        let generation = scanGeneration
        scanProgress = ScanProgress(folderName: urls.first?.lastPathComponent, filesProbed: 0, totalCandidates: nil, isRunning: true)
        // An explicit import jumps the OLED to Scan. Skip on launch restore so
        // we don't override the user's saved view every time the app opens.
        if !isRestore { oledView = .scan }
        // The launch restore is housekeeping the user did not start, so it
        // plays no Busy Signals scene. A dig that is cancelled (superseded)
        // returns below without ending; the next `begin` retires it.
        let busyJob = isRestore ? nil : beginBusyJob(.scan, on: .scan)
        // Playback is NOT touched: a dig merges into the Prep Crate, it doesn't
        // replace the library, and the queue holds tracks (not index positions),
        // so whatever is spinning keeps spinning while the scan runs.

        scanTask = Task { [weak self] in
            guard let self else { return }
            var collected: [LoadedTrack] = []
            for url in urls {
                if Task.isCancelled { break }
                let scanned = await self.scanner.scanFolder(
                    url,
                    onProgress: self.scanProgressReporter(
                        generation: generation,
                        folderName: url.lastPathComponent,
                        baseProbed: collected.count
                    )
                )
                collected.append(contentsOf: scanned)
            }
            if Task.isCancelled { return }

            let merged = LibraryViewModel.deduplicate(tracks: collected)

            await MainActor.run {
                if !isRestore {
                    self.persistFolderBookmarks(urls)
                }
                self.handleImport(merged)
                self.endBusyJob(busyJob, .scan(found: merged.count))
            }
        }
    }

    func restoreLastFoldersIfPossible() {
        let bookmarks = prefs.savedLibraryFolderBookmarks
        guard !bookmarks.isEmpty else { return }

        var refreshedBookmarks: [Data] = []
        var resolvedURLs: [URL] = []
        for data in bookmarks {
            guard let (refreshed, resolved) = PreferencesStore.refreshBookmarkIfStale(data) else {
                continue
            }
            refreshedBookmarks.append(refreshed)
            resolvedURLs.append(resolved.url)
        }

        if refreshedBookmarks != bookmarks {
            prefs.savedLibraryFolderBookmarks = refreshedBookmarks
        }
        guard !resolvedURLs.isEmpty else { return }
        loadFolders(resolvedURLs, isRestore: true)
    }

    private func persistFolderBookmarks(_ urls: [URL]) {
        // Merge with the already-saved dig folders (dedup by path) so a new dig
        // adds to the restored Prep Crate on next launch instead of replacing it.
        var byPath: [String: Data] = [:]
        var order: [String] = []
        for data in prefs.savedLibraryFolderBookmarks {
            guard let resolved = PreferencesStore.resolveBookmark(data) else { continue }
            let path = resolved.url.standardizedFileURL.path
            if byPath[path] == nil { order.append(path) }
            byPath[path] = data
        }
        for url in urls {
            do {
                let bookmark = try PreferencesStore.makeBookmark(for: url)
                let path = url.standardizedFileURL.path
                if byPath[path] == nil { order.append(path) }
                byPath[path] = bookmark
            } catch {
                AppLog.library.warning("Could not bookmark \(url.path): \(String(describing: error))")
            }
        }
        // ponytail: keep the 20 most recent folders so launch restore stays bounded.
        prefs.savedLibraryFolderBookmarks = order.suffix(20).compactMap { byPath[$0] }
    }

    /// Builds the `onProgress` closure a scan hands to `LibraryScanService`:
    /// throttled to ~1% steps, hopped to the main actor, and generation-guarded
    /// so a superseded scan can't overwrite a newer one's numbers.
    nonisolated private func scanProgressReporter(
        generation: Int,
        folderName: String,
        baseProbed: Int
    ) -> @Sendable (Int, Int) -> Void {
        { [weak self] probed, total in
            let step = max(1, total / 100)
            guard probed % step == 0 || probed == total else { return }
            Task { @MainActor [weak self] in
                guard let self, self.scanGeneration == generation else { return }
                self.scanProgress = ScanProgress(
                    folderName: folderName,
                    filesProbed: baseProbed + probed,
                    totalCandidates: baseProbed + total,
                    isRunning: true
                )
            }
        }
    }

    private static func deduplicate(tracks: [LoadedTrack]) -> [LoadedTrack] {
        var seen = Set<String>()
        var result: [LoadedTrack] = []
        result.reserveCapacity(tracks.count)
        for track in tracks {
            let key = track.track.fileURL.standardizedFileURL.path
            if seen.insert(key).inserted { result.append(track) }
        }
        return result
    }

    // MARK: - Subsonic / Navidrome integration

    func connectSubsonic() {
        guard let urlStr = prefs.subsonicURL, let user = prefs.subsonicUsername, let pass = prefs.subsonicPassword,
              !urlStr.isEmpty, !user.isEmpty, !pass.isEmpty else {
            return
        }

        let config = SubsonicConfig(url: urlStr, username: user, password: pass)
        oledView = .remoteSync
        scanProgress = ScanProgress(folderName: "Syncing Remote...", filesProbed: 0, totalCandidates: nil, isRunning: true)

        Task {
            do {
                // A refused login answers getArtists with an empty list, so ask
                // for the server's status first.
                guard try await subsonicClient.ping(config: config) else {
                    oledView = .nowPlaying
                    scanProgress = .idle
                    appAlert = .error(
                        title: "Remote Sync Failed",
                        message: "The server did not accept the connection. Check the address, username and password in Preferences.")
                    return
                }
                let artists = try await subsonicClient.getArtists(config: config)
                var allTracks: [LoadedTrack] = []
                var requestedCovers: Set<String> = []

                // Fetch top 30 artists to populate real tracks quickly
                let limit = min(artists.count, 30)
                for i in 0..<limit {
                    let art = artists[i]
                    let albums = try await subsonicClient.getArtist(id: art.id, config: config)
                    for alb in albums {
                        let subTracks = try await subsonicClient.getAlbum(id: alb.id, config: config)
                        for subTrack in subTracks {
                            guard let streamURL = subsonicClient.streamURL(forTrackID: subTrack.id, config: config) else {
                                continue
                            }

                            // Optional cover art mapping
                            var artwork: ArtworkAsset?
                            if let coverID = subTrack.coverArt,
                               let artURL = subsonicClient.coverArtURL(forCoverArtID: coverID, config: config) {
                                artwork = ArtworkAsset(source: .remote, hash: coverID, dimensions: ArtworkDimensions(width: 300, height: 300), data: Data())
                                // Pre-cache each cover once, unless it is already stored.
                                if requestedCovers.insert(coverID).inserted,
                                   await self.artworkService.thumbnailAsync(artworkHash: coverID, maxPixel: 64) == nil {
                                    self.artworkService.cacheRemoteArtworkURL(coverID, url: artURL)
                                }
                            }

                            let track = AudioTrack(
                                fileURL: streamURL,
                                title: subTrack.title,
                                artist: subTrack.artist,
                                album: subTrack.album,
                                durationSeconds: Double(subTrack.duration ?? 0),
                                formatName: subTrack.suffix?.uppercased(),
                                bitrateKbps: subTrack.bitRate,
                                sampleRateHz: subTrack.sampleRate,
                                year: alb.year,
                                trackNumber: subTrack.track,
                                artworkSource: artwork != nil ? .remote : .none,
                                artworkHash: artwork?.hash,
                                artworkDimensions: artwork?.dimensions
                            )
                            let metadata = ConversionMetadata(
                                title: subTrack.title,
                                artist: subTrack.artist,
                                album: subTrack.album,
                                trackNumber: subTrack.track,
                                year: alb.year,
                                artwork: artwork
                            )
                            allTracks.append(LoadedTrack(track: track, metadata: metadata))
                        }
                    }
                }

                let built = self.buildIndex(allTracks)
                await MainActor.run {
                    self.remoteIndex = built
                    if case .remote = self.currentSource {
                        self.index = built
                        self.resetBrowserSelection()
                    }
                    self.oledView = .nowPlaying
                    self.scanProgress = .idle
                    if artists.count > limit {
                        self.showOLEDNotice("SHOWING \(limit) OF \(artists.count) ARTISTS", blinking: true, seconds: 6)
                    }
                }
            } catch {
                await MainActor.run {
                    self.oledView = .nowPlaying
                    self.scanProgress = .idle
                    self.appAlert = .error(title: "Remote Sync Failed", message: error.localizedDescription)
                }
            }
        }
    }

    // MARK: - CD Rip integration

    /// Wired to the volume mount/unmount observers, plus sidebar appear.
    /// Held like `refreshDevices`: it lists the root of every volume.
    func refreshCDs() {
        guard iPodHeldByFirmware == nil else { return }
        let before = Set(mountedCDs.map(\.volumeURL.path))
        mountedCDs = cdRipper.detectAudioCDs()
        let after = Set(mountedCDs.map(\.volumeURL.path))
        guard after != before else { return }

        // The identification belongs to the disc that was in the drive. Kept
        // across a swap, the next disc skipped its lookup and was ripped under
        // the previous one's album tags.
        resetDiscMatch()
        if case .cd(let path) = currentSource, !after.contains(path) {
            selectSource(.localAll)
        }
        selectInsertedCD(excluding: before)
    }

    // MARK: - External devices

    /// Re-detect mounted removable devices. Wired to the volume mount/unmount
    /// observers (see `setupVolumeObservers`) plus init + sidebar appear.
    /// Held while the firmware installer runs, which unmounts the iPod and
    /// mounts it again: it is still the same one, and it is not to be read.
    /// Also after a run, until the iPod has answered: this reads it on the main
    /// thread.
    func refreshDevices() {
        guard iPodHeldByFirmware == nil else { return }
        let detected = detectSavedDevices()
        backfillVolumeUUIDs(for: detected)
        if detected != mountedDevices {
            // Two iPods take turns at one path: nothing found on the one that
            // left may be shown for the other.
            for gone in Set(mountedDevices).subtracting(detected) {
                deviceIndexCache[gone.volumeURL.path] = nil
                deviceFirmware[gone.id] = nil
                deviceNotes[gone.id] = nil
            }
            mountedDevices = detected
            // The one thing a mount does to a device: read it.
            refreshDeviceFirmware()
        }
        let connected = detected.compactMap { device in
            deviceProfile(for: device).map { (device.volumeURL.path, $0.id) }
        }
        let next = currentSource.following(
            device: browsedDeviceID, connected: Dictionary(connected, uniquingKeysWith: { first, _ in first }),
            saved: Set(prefs.savedExternalDeviceProfiles.map(\.id)))
        if next != currentSource { selectSource(next) }
    }

    /// Mounted removable volumes that match a device profile saved in Settings
    /// (by configured root path, else by name), minus audio CDs. Random drives
    /// and DMG mounts never reach Sources — only devices the user has added.
    private func detectSavedDevices() -> [MountedDevice] {
        let cdPaths = Set(mountedCDs.map { $0.volumeURL.path })
        return deviceDetector.detectDevices().filter { dev in
            !cdPaths.contains(dev.volumeURL.path) && deviceProfile(for: dev) != nil
        }
    }

    /// The saved Settings profile a mounted device belongs to (by volume UUID when
    /// known, else configured root path, else name), or nil for an unknown volume.
    func deviceProfile(for device: MountedDevice) -> ExternalDeviceProfile? {
        ExternalDeviceProfile.match(device, in: prefs.savedExternalDeviceProfiles)
    }

    /// The name its owner gave it, or its volume's when it is not saved.
    func name(of device: MountedDevice) -> String {
        deviceProfile(for: device)?.name ?? device.name
    }

    /// Saved profiles with no mounted volume right now — shown dimmed in Sources.
    var offlineDeviceProfiles: [ExternalDeviceProfile] {
        let mountedIDs = Set(mountedDevices.compactMap { deviceProfile(for: $0)?.id })
        return prefs.savedExternalDeviceProfiles.filter { !mountedIDs.contains($0.id) }
    }

    /// Same key a mounted scan saves the catalog under (see `MountedDevice.catalogKey`).
    func catalogKey(for profile: ExternalDeviceProfile) -> String {
        profile.volumeUUID ?? profile.name
    }

    /// Whether a catalog of this profile's device is saved: a file check,
    /// nothing read. For the folder layout picker's confirmation.
    func hasDeviceCatalog(forProfile profile: ExternalDeviceProfile) -> Bool {
        deviceCatalogs.exists(key: catalogKey(for: profile))
    }

    /// The saved catalog of a profile's device, mounted or not, read off
    /// the main actor. Never walks the device.
    func storedDeviceCatalog(forProfile profile: ExternalDeviceProfile) async -> [LoadedTrack]? {
        let catalogs = deviceCatalogs
        let key = catalogKey(for: profile)
        return await Task.detached(priority: .utility) { catalogs.load(key: key) }.value
    }

    /// Re-read every device queue: sidebar counts, the pending-path set the
    /// badges read, and the per-device summary the strip shows. Sizing stats the
    /// files, so it happens here on queue mutations — never in a view body,
    /// which is what the strip would otherwise do on every browser render.
    func refreshSyncQueueCounts() {
        var counts: [UUID: Int] = [:]
        var paths: Set<String> = []
        var summaries: [UUID: DeviceSyncQueueSummary] = [:]
        let fm = FileManager.default
        func size(_ url: URL) -> Int64? {
            ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
        }
        for profile in prefs.savedExternalDeviceProfiles {
            let entries = syncQueueStore.load(profileID: profile.id)
            guard !entries.isEmpty else { continue }
            counts[profile.id] = entries.count
            paths.formUnion(entries.map { $0.track.track.fileURL.path })
            summaries[profile.id] = DeviceSyncQueueSummary.make(
                entries: entries,
                unstagedWillConvert: profile.transferSettings.mode == .convertDuringTransfer,
                sizeOfStaged: { size(self.syncQueueStore.stagedFileURL(for: $0, profileID: profile.id)) },
                sizeOfSource: { size($0.track.track.fileURL) }
            )
        }
        syncQueueCounts = counts
        pendingSyncPaths = paths
        syncQueueSummaries = summaries
        recomputePendingSyncMarks()
    }

    /// Roll the queued file paths up to the album and artist rows that contain
    /// them. Bails immediately on the common case of nothing queued, so a user
    /// with no devices never pays for it.
    private func recomputePendingSyncMarks() {
        guard !pendingSyncPaths.isEmpty else {
            if !pendingSyncAlbumIDs.isEmpty { pendingSyncAlbumIDs = [] }
            if !pendingSyncArtistIDs.isEmpty { pendingSyncArtistIDs = [] }
            return
        }
        var albums: Set<String> = []
        var artists: Set<String> = []
        for artist in index.artists {
            var artistHit = false
            for album in artist.albums {
                // A version group holds its tracks in `versions`; mark the
                // matching version *and* the group row that hides it.
                let pool = album.isVersionGroup ? (album.versions ?? []) : [album]
                var groupHit = false
                for version in pool
                where version.tracks.contains(where: { pendingSyncPaths.contains($0.track.fileURL.path) }) {
                    albums.insert(version.id)
                    groupHit = true
                }
                if groupHit {
                    albums.insert(album.id)
                    artistHit = true
                }
            }
            if artistHit { artists.insert(artist.id) }
        }
        pendingSyncAlbumIDs = albums
        pendingSyncArtistIDs = artists
    }

    /// Dev-only (`CRATEDIGGER_SYNC_QUEUE`): pretend these tracks are queued for
    /// a device, in memory only. The browser strip and the album dots otherwise
    /// need an iPod plugged in to appear at all, and writing a real queue to
    /// snapshot one would clobber whatever the user actually has waiting.
    ///
    /// Debug-only, like the harness in AppDelegate that is its only caller.
    #if DEBUG
    func installPreviewSyncQueue(profileID: UUID, tracks: [LoadedTrack]) {
        pendingSyncPaths = Set(tracks.map { $0.track.fileURL.path })
        syncQueueCounts[profileID] = tracks.count
        syncQueueSummaries[profileID] = DeviceSyncQueueSummary(
            stagedCount: 0,
            copyCount: tracks.count,
            stagedBytes: 0,
            transferBytes: 331_000_000,
            missingSourceCount: 0,
            unstagedWillConvert: true
        )
        recomputePendingSyncMarks()
    }
    #endif

    /// Force the next browse of this device to re-walk the volume. For writes
    /// a patch can't describe (FIX ART); a transfer
    /// that knows what it wrote and removed calls `patchDeviceCatalog`.
    func invalidateDeviceCatalog(for device: MountedDevice) {
        deviceIndexCache[device.volumeURL.path] = nil
        deviceCatalogs.remove(key: device.catalogKey)
    }

    /// What is on a mounted device, for a transfer to compare against: the
    /// saved catalog, else the browser's scan of it still in memory, else a
    /// fresh walk of the whole volume. The walk is the one browsing makes
    /// (same scanner, root and catalog key, progress on SCAN, a busy job), so
    /// browsing the device afterwards opens on it with no second walk. nil
    /// when the walk was cancelled or the device was away before its end: the
    /// folder it was mounted on can stay behind, and that one is empty.
    @MainActor
    func currentDeviceCatalog(for device: MountedDevice) async -> [LoadedTrack]? {
        let key = device.catalogKey
        let volumePath = device.volumeURL.path
        let catalogs = deviceCatalogs
        let stored = await Task.detached(priority: .userInitiated, operation: {
            catalogs.load(key: key)
        }).value
        // A catalog saved while the device mounted elsewhere is no picture
        // of it here: walked again below, as if there were none.
        if let stored, DeviceCatalogStore.describes(stored, deviceAt: device.volumeURL) {
            return stored
        }
        if stored == nil, let cached = deviceIndexCache[volumePath] {
            // A browse scan whose save hasn't landed: save it now, so the
            // transfer's patch has a catalog to correct. The cache is kept
            // current by every patch, so it is the latest picture.
            let tracks = cached.allTracks
            let token = catalogs.scanToken(key: key)
            await Task.detached(priority: .userInitiated) { catalogs.saveScan(tracks, key: key, token: token) }.value
            return tracks
        }

        let token = catalogs.scanToken(key: key)
        scanGeneration += 1
        let generation = scanGeneration
        let wasThere = await isMounted(device)
        scanProgress = ScanProgress(folderName: device.name, filesProbed: 0, totalCandidates: nil, isRunning: true)
        oledView = .scan
        let busyJob = beginBusyJob(.scan, on: .scan)
        deviceScansRunning += 1
        let scanned = await scanner.scanFolder(
            device.volumeURL,
            onProgress: scanProgressReporter(generation: generation, folderName: device.name, baseProbed: 0)
        )
        deviceScansRunning -= 1
        if scanGeneration == generation { scanProgress = .idle }

        let isStillThere = await isMounted(device)
        guard !Task.isCancelled, wasThere, isStillThere else {
            endBusyJob(busyJob, Task.isCancelled ? .cancelled : .failed)
            AppLog.library.notice("Device scan before a transfer did not finish for \(device.name, privacy: .public)")
            return nil
        }
        let saved = await Task.detached(priority: .userInitiated) {
            catalogs.saveScan(scanned, key: key, token: token)
        }.value
        endBusyJob(busyJob, .completed)
        guard saved else {
            // Written or dropped while this walk ran: the walk may predate it.
            // Compare with the newer catalog when there is one; otherwise the
            // walk is still the best picture, and a later patch finds no
            // catalog and has the device walked again.
            let newer = catalogs.load(key: key).flatMap {
                DeviceCatalogStore.describes($0, deviceAt: device.volumeURL) ? $0 : nil
            }
            return newer ?? scanned
        }
        let built = buildIndex(scanned)
        keepDeviceIndex(built, of: device)
        if case .device(let current) = currentSource, current == volumePath {
            adoptDeviceIndex(built)
        }
        refreshDeviceKeep(readingDevices: true)
        return scanned
    }

    /// Whether `device` itself, and no other volume or empty folder, is at its
    /// path right now. Asks the disk, off the main actor.
    private func isMounted(_ device: MountedDevice) async -> Bool {
        guard mountedDevices.contains(device) else { return false }
        return await Task.detached(priority: .userInitiated) {
            DeviceFileExecutor.isVolume(device.volumeUUID, mountedAt: device.volumeURL)
        }.value
    }

    /// What is already known of a mounted device, without walking it: the
    /// browser's scan in memory, else the saved catalog when it describes
    /// the device as mounted now. nil when neither is there. For read-only
    /// advice (readiness notes), which must never make a mount walk a device.
    @MainActor
    func knownDeviceCatalog(for device: MountedDevice) async -> [LoadedTrack]? {
        if let cached = deviceIndexCache[device.volumeURL.path] { return cached.allTracks }
        let catalogs = deviceCatalogs
        let key = device.catalogKey
        let volume = device.volumeURL
        return await Task.detached(priority: .utility) {
            catalogs.load(key: key).flatMap { DeviceCatalogStore.describes($0, deviceAt: volume) ? $0 : nil }
        }.value
    }

    /// After a write to a mounted device: bring its saved catalog and the
    /// browser's index of it up to date with what was written and removed,
    /// rather than dropping them (a last-known catalog is what an offline
    /// queue compares against). Only files inside the device are recorded.
    /// Without a saved catalog there is nothing to correct, so the in-memory
    /// index is dropped and the next browse walks the device. The device on
    /// screen is redrawn either way.
    @MainActor
    func patchDeviceCatalog(for device: MountedDevice, adding: [LoadedTrack], removingPaths: Set<String>) async {
        let key = device.catalogKey
        let volumePath = device.volumeURL.path
        let onDevice = adding.filter { MountedDevice.containing($0.track.fileURL, in: [device]) != nil }
        if onDevice.count != adding.count {
            AppLog.library.warning(
                "Left \(adding.count - onDevice.count) file(s) outside \(volumePath, privacy: .public) out of its catalog"
            )
        }

        // The writer also refuses the save of any browse walk under way,
        // which may have read the device before these writes.
        let catalogs = deviceCatalogs
        let patched = await Task.detached(priority: .userInitiated) {
            catalogs.patch(key: key, adding: onDevice, removingPaths: removingPaths)
        }.value

        let browsing: Bool = {
            if case .device(let current) = currentSource { return current == volumePath }
            return false
        }()
        guard let patched else {
            deviceIndexCache[volumePath] = nil
            if browsing { selectDevice(volumePath: volumePath) }
            return
        }
        let built = buildIndex(patched)
        keepDeviceIndex(built, of: device)
        if browsing { adoptDeviceIndex(built) }
    }

    /// Self-heal for profiles saved before volume UUIDs were captured: stamp a
    /// mounted volume's UUID onto its matched profile the first time we see them
    /// together, so a *different* device that merely shares the mount path or name
    /// stops matching. ponytail: first device to connect wins the stamp — correct
    /// for the usual one-profile-one-device case; re-add the profile to re-point it.
    private func backfillVolumeUUIDs(for devices: [MountedDevice]) {
        for device in devices {
            guard let uuid = device.volumeUUID, let profile = deviceProfile(for: device) else { continue }
            prefs.changeExternalDeviceProfile(profile.id) {
                if $0.volumeUUID == nil { $0.volumeUUID = uuid }
            }
        }
    }

    /// Browse a mounted device. The first visit scans its audio files (async — a
    /// Rockbox iPod over USB can hold thousands of files; ponytail: full-volume
    /// recursive scan, scope to a music subfolder if it ever feels slow) and
    /// caches the result; later visits reuse the cache. RESCAN forces a fresh
    /// walk via `forceRescan`.
    private func selectDevice(volumePath: String, forceRescan: Bool = false) {
        guard let device = mountedDevices.first(where: { $0.volumeURL.path == volumePath }) else {
            index = .empty
            return
        }
        let key = device.catalogKey
        if !forceRescan, let cached = deviceIndexCache[volumePath] {
            oledView = .scan   // surface the path bar without re-walking the disk
            adoptDeviceIndex(cached)
            return
        }
        // Persisted catalog from a previous scan/launch → open instantly, no
        // walk, unless it was saved while the device mounted elsewhere.
        if !forceRescan, let saved = deviceCatalogs.load(key: key),
           DeviceCatalogStore.describes(saved, deviceAt: device.volumeURL) {
            let built = buildIndex(saved)
            keepDeviceIndex(built, of: device)
            oledView = .scan
            adoptDeviceIndex(built)
            return
        }
        index = .empty
        guard iPodHeldByFirmware == nil else { return showOLEDNotice("FIRMWARE COMES FIRST") }
        let token = deviceCatalogs.scanToken(key: key)
        scanGeneration += 1
        let generation = scanGeneration
        let deviceName = device.name
        scanProgress = ScanProgress(folderName: deviceName, filesProbed: 0, totalCandidates: nil, isRunning: true)
        oledView = .scan
        let busyJob = beginBusyJob(.scan, on: .scan)
        let root = device.volumeURL
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            guard let self else { return }
            self.deviceScansRunning += 1
            let wasThere = await self.isMounted(device)
            let scanned = await self.scanner.scanFolder(
                root,
                onProgress: self.scanProgressReporter(
                    generation: generation,
                    folderName: deviceName,
                    baseProbed: 0
                )
            )
            self.deviceScansRunning -= 1
            if Task.isCancelled { return }
            // What an empty folder left at its mount point holds is not what
            // is on the device.
            let isStillThere = await self.isMounted(device)
            guard wasThere, isStillThere else {
                if self.scanGeneration == generation { self.scanProgress = .idle }
                return self.endBusyJob(busyJob, .failed)
            }
            // Persist the catalog off-main so a big iPod doesn't hitch the UI,
            // unless a transfer patched it (or RESCAN or FIX ART dropped it)
            // since this walk began: the walk may predate those writes.
            let catalogs = self.deviceCatalogs
            let saved = await Task.detached(priority: .utility) {
                catalogs.saveScan(scanned, key: key, token: token)
            }.value
            let newer = saved ? nil : catalogs.load(key: key)
            let current = newer ?? scanned
            await MainActor.run {
                let built = self.buildIndex(current)
                // A refused walk with no newer catalog is shown but not
                // cached: `currentDeviceCatalog` would save a cached index as
                // the catalog, and this walk may predate the write that
                // refused it. The next browse or transfer walks again.
                self.keepDeviceIndex(saved || newer != nil ? built : nil, of: device)
                self.scanProgress = .idle
                self.endBusyJob(busyJob, .completed)
                self.refreshDeviceKeep(readingDevices: true)
                // Only adopt the result if the user is still on this device.
                guard case .device(let current) = self.currentSource, current == volumePath else { return }
                self.adoptDeviceIndex(built)
            }
        }
    }

    /// Browse an unplugged device: last-known catalog + queued tracks, so you
    /// can see (and stage) what the device WILL contain.
    private func selectOfflineDevice(profileID: UUID) {
        guard let profile = prefs.savedExternalDeviceProfiles.first(where: { $0.id == profileID }) else {
            index = .empty
            return
        }
        let cached = deviceCatalogs.load(key: catalogKey(for: profile)) ?? []
        let entries = syncQueueStore.load(profileID: profileID)
        let cachedPaths = Set(cached.map { $0.track.fileURL.path })
        let queued = entries.map(\.track).filter { !cachedPaths.contains($0.track.fileURL.path) }
        adoptDeviceIndex(buildIndex(cached + queued))
        oledView = .devices
    }

    /// What is on a device was read: the pages show it, and note it for when it
    /// is away. Not once another device may be at its path.
    private func keepDeviceIndex(_ built: LibraryIndex?, of device: MountedDevice) {
        guard mountedDevices.contains(device) else { return }
        deviceIndexCache[device.volumeURL.path] = built
        noteMusic(on: device)
    }

    /// How many songs are on a mounted device; nil until they were read.
    func deviceSongCount(_ device: MountedDevice) -> Int? {
        deviceIndexCache[device.volumeURL.path]?.allTracks.count
    }

    private func adoptDeviceIndex(_ built: LibraryIndex) {
        index = built
        resetBrowserSelection()
    }

    /// Present the device-transfer sheet (the same one as ⌘⇧T), so the Sources
    /// "Transfer here" button is a discoverable way into the existing flow.
    func requestExternalDeviceTransfer() {
        NotificationCenter.default.post(name: NSNotification.Name("CrateDiggerTransferToDevice"), object: nil)
    }

    /// `entering` is false for an in-place refresh (the cover arriving, an
    /// edit being staged), which must not pull the OLED off the Patch Bay and
    /// with it drop a rip route.
    private func selectCD(volumePath: String, entering: Bool) {
        guard let cd = mountedCDs.first(where: { $0.volumeURL.path == volumePath }) else { return }
        // Tags come from the identified release when the disc has been looked
        // up, and fall back to what macOS gave us when it hasn't — see
        // LibraryViewModel+CDDetect.
        cdIndex = buildIndex(cdTracks(for: cd))
        index = cdIndex
        // The CD screen was only ever reachable *during* a rip, so a disc
        // sitting in the drive showed nothing. Selecting one is exactly when
        // its readout is useful.
        if entering, !conversionProgress.isRunning { oledView = .dub }
        // Selecting a disc is the moment to identify it: everything downstream
        // (browser, inspector, and the rip's tags and filenames) reads better
        // once it is, and the lookup is one throttled request.
        detectAudioCD(cd)
    }

    /// RIP in the disc bar: route the cockpit at the disc, so its settings are
    /// on screen before anything is written. The cockpit's RIP CD key runs
    /// `ripCD`. A device hand-off gives way (restoring your own settings, since
    /// the rip is yours, not the device's).
    func requestCDRip(_ info: AudioCDInfo) {
        guard !isConversionRunning else { return showOLEDNotice("BUSY") }
        clearPendingDeviceConversion()
        // A disc in the drive is a CD whatever the cockpit last ripped.
        conversionSelection.setMedium(.cd)
        oledView = .conversion
        pendingCDRip = info
    }

    /// A lookup or a release pick is still open, so the rip's tags and
    /// folders aren't decided yet. Both RIP keys (disc bar and cockpit) wait.
    var cdIdentityPending: Bool {
        switch cdDetectionState {
        case .looking, .choosing: return true
        default:                  return false
        }
    }

    /// What the cockpit calls the routed disc: the identified release when
    /// there is one, else the volume's own name.
    var pendingCDRipTitle: String? {
        guard let disc = pendingCDRip else { return nil }
        return cdMatchedRelease?.title ?? disc.name
    }

    func ripCD(info: AudioCDInfo) {
        guard let dest = currentConversionDestinationURL else {
            self.appAlert = .error(title: "No Destination Set", message: "Choose where converted files go in Preferences.")
            return
        }

        pendingCDRip = nil
        oledView = .dub
        conversionProgress = ConversionProgressSnapshot(
            jobsCompleted: 0, jobsTotal: info.tracks.count,
            currentFilename: nil, isRunning: true, startedAt: Date()
        )

        // The rip is an ordinary conversion of the disc's tracks, so it takes
        // the Patch Bay's settings whole — including the OPTIONS tab's artwork
        // handling, which the rip's own hand-rolled preset used to ignore.
        // Same builder as CONVERT, so a lossless rip drops the lossy bitrate
        // the Patch Bay remembers. `channels` stays nil (source layout): a
        // quadraphonic or mono disc should rip as it was pressed.
        let preset = makeAdHocPreset(from: conversionSelection)

        // Decided once, at the press: flipping SECURE mid-rip must not change
        // what this rip promised.
        let secure = secureRipEnabled
        let cancellation = SecureRipCancellation()
        // Only a secure rip has a read phase to cancel; a normal one leaving
        // this set would keep a dead flag around until the next rip.
        secureRipCancellation = secure ? cancellation : nil
        // A secure rip starts as a secure read and is handed over to the rip
        // when its verified WAVs go on to be encoded (same job, same start).
        let busyJob = beginBusyJob(secure ? .secureRead : .rip, on: .dub)

        /// A Secure Mode failure, already worded for the alert. Kept apart from
        /// conversion errors so it is never reported as an ordinary rip error.
        struct SecureReadFailure: Error { let message: String }

        Task {
            // Secure Mode's verified WAVs live here until the conversion has
            // read them, and go however the rip ends.
            var workingFolder: URL?
            defer {
                if let workingFolder { try? FileManager.default.removeItem(at: workingFolder) }
            }
            @MainActor func finishSecurePhase() {
                self.secureRipCancellation = nil
                self.secureRipProgress = nil
            }

            do {
                let service = try ConversionService(presets: [preset])
                self.activeConversionService = service

                // cddafs `.aiff` path → its verified WAV.
                var verifiedSources: [String: URL] = [:]
                var secureResults: [SecureRipTrackResult] = []
                if secure {
                    do {
                        let folder = FileManager.default.temporaryDirectory
                            .appendingPathComponent("CrateDigger-SecureRip-\(UUID().uuidString)", isDirectory: true)
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        workingFolder = folder
                        let outputs = try await Self.readDiscSecurely(info, into: folder, cancellation: cancellation) { progress in
                            // Progress is posted from the reading thread; one
                            // that lands after the phase ended is dropped.
                            DispatchQueue.main.async {
                                guard self.secureRipCancellation === cancellation else { return }
                                self.secureRipProgress = progress
                            }
                        }
                        for output in outputs {
                            verifiedSources[output.plan.sourceURL.path] = output.wavURL
                            let r = output.result
                            AppLog.conversion.info("Secure rip track \(r.trackNumber, privacy: .public): verified=\(r.verified, privacy: .public) retried=\(r.retriedSectors, privacy: .public) rereads=\(r.rereads, privacy: .public) c2=\(r.c2Sectors, privacy: .public) suspicious=\(r.suspiciousSectors.count, privacy: .public) pass1=\(r.timing.pass1, privacy: .public)s pass2=\(r.timing.pass2, privacy: .public)s retry=\(r.timing.retry, privacy: .public)s")
                        }
                        secureResults = outputs.map(\.result)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        AppLog.conversion.error("Secure rip failed: \(error.localizedDescription, privacy: .public)")
                        throw SecureReadFailure(message: SecureDiscRip.failureMessage(for: error))
                    }
                    finishSecurePhase()
                    if cancellation.isCancelled { throw CancellationError() }
                    // The conversion's speed and elapsed time are its own, not
                    // the read's.
                    self.conversionProgress = ConversionProgressSnapshot(
                        jobsCompleted: 0, jobsTotal: info.tracks.count,
                        currentFilename: nil, isRunning: true, startedAt: Date()
                    )
                    // After the encode's first snapshot, so the hand-over
                    // feeds it to the rip and arms the conversion safety net.
                    self.handBusyJob(busyJob, to: .rip)
                }

                var jobs: [ConversionJob] = []

                // Tags and destinations come from the identified release when
                // the disc was looked up. This used to hardcode artist "Audio
                // CD", name every file "Track N", and drop the lot in a folder
                // named after the volume — which for an unidentified disc is
                // literally "Audio CD" — bypassing the output planner entirely.
                let loadedTracks = await MainActor.run { self.cdTracks(for: info) }
                let planner = OutputPathPlanner()
                let albumKeys = planner.albumFolderKeys(for: loadedTracks)
                let templateConfig = await MainActor.run { self.conversionSelection.templateConfig }
                let folderMode = await MainActor.run { self.conversionSelection.folderStructureMode }
                var reserved: Set<String> = []

                for loaded in loadedTracks {
                    let plan = planner.planDestination(
                        for: loaded,
                        preset: preset,
                        destinationRoot: dest,
                        // A CD has no source tree to mirror, so sourceRelative
                        // has nothing to be relative to.
                        sourceRoot: nil,
                        folderMode: folderMode,
                        templateConfig: templateConfig,
                        reservedDestinationPaths: reserved,
                        albumKey: albumKeys[loaded.track.id]
                    )
                    reserved.insert(plan.destinationURL.standardizedFileURL.resolvingSymlinksInPath().path)
                    // Tags and destination are planned from the disc's track
                    // either way; Secure Mode only swaps where the audio is
                    // read from. A track with no verified copy is refused, not
                    // quietly ripped from cddafs while SECURE is on.
                    var source = loaded.track.fileURL
                    if secure {
                        guard let wav = verifiedSources[loaded.track.fileURL.path] else {
                            throw SecureReadFailure(message: "Secure Mode has no verified copy of \(loaded.track.fileURL.lastPathComponent), so it won't rip that track unverified. Turn Secure Mode off to rip normally.")
                        }
                        source = wav
                    }
                    jobs.append(ConversionJob(
                        sourceURL: source,
                        destinationURL: plan.destinationURL,
                        metadata: loaded.metadata
                    ))
                }

                _ = service.enqueue(jobs, preset: preset)

                // The no-callback overload reports nothing until it returns, so
                // the OLED sat at 0 for the whole rip and jumped to complete at
                // the end. Feed each finished job back to the display.
                let total = jobs.count
                let names = jobs.map { $0.destinationURL.lastPathComponent }
                let results = await Task.detached {
                    service.runQueuedJobs(maxConcurrentWorkers: 1) { _, done, _ in
                        // Serial worker, so `done` indexes the job just finished.
                        let filename = names.indices.contains(done - 1) ? names[done - 1] : nil
                        Task { @MainActor in
                            self.conversionProgress = ConversionProgressSnapshot(
                                jobsCompleted: done,
                                jobsTotal: total,
                                currentFilename: filename,
                                isRunning: done < total,
                                startedAt: self.conversionProgress.startedAt
                            )
                        }
                    }
                }.value

                await MainActor.run {
                    let fails = results.filter { $0.status == .failed }
                    let wasCancelled = results.contains(where: \.wasCancelled)
                    // Before `loadFolders` below, so the rip has finished
                    // before the scan begins (the chained rip → scan case).
                    self.endBusyJob(busyJob, .rip(cancelled: wasCancelled, failedTracks: fails.count))
                    self.activeConversionService = nil
                    // No jump to NOW: DUB stays put so the finished frame can
                    // be seen (Busy Signals spec §5).
                    self.conversionProgress = .idle
                    if wasCancelled {
                        self.showOLEDNotice("RIP CANCELLED")
                    } else if fails.isEmpty {
                        var title = "CD Ripped!"
                        var message = "Successfully ripped \(info.tracks.count) tracks."
                        if secure {
                            message += "\n\n" + SecureRipReport.summary(secureResults)
                            if !secureResults.allSatisfy(\.verified) { title = "CD Ripped, Not Fully Verified" }
                        }
                        self.appAlert = .error(title: title, message: message)
                        // Import this rip, not the destination: scanning `dest`
                        // staged every album ever converted there, and saved it
                        // as a dig folder, so each launch re-staged it all.
                        let written = jobs.map(\.destinationURL)
                        self.loadFolders(CDRipTagPlanner.importFolders(forWritten: written))
                    } else {
                        self.appAlert = .error(title: "Rip Failed", message: "Failed to rip \(fails.count) tracks.")
                    }
                }
            } catch {
                await MainActor.run {
                    self.endBusyJob(busyJob, .thrown(error))
                    finishSecurePhase()
                    self.activeConversionService = nil
                    // No jump to NOW: DUB stays put (Busy Signals spec §5).
                    self.conversionProgress = .idle
                    switch error {
                    case is CancellationError:
                        self.showOLEDNotice("RIP CANCELLED")
                    case let failure as SecureReadFailure:
                        // Not "couldn't read": a full startup disk and a
                        // missing TOC land here too, and their messages say so.
                        self.appAlert = .error(title: "Secure Mode Couldn't Rip the Disc", message: failure.message)
                    default:
                        self.appAlert = .error(title: "Rip Error", message: error.localizedDescription)
                    }
                }
            }
        }
    }

    /// Secure Mode's read phase, off the main thread: every track of `info`
    /// read raw and verified into WAVs in `folder`.
    private nonisolated static func readDiscSecurely(
        _ info: AudioCDInfo,
        into folder: URL,
        cancellation: SecureRipCancellation,
        progress: @escaping @Sendable (SecureDiscRip.Progress) -> Void
    ) async throws -> [SecureDiscRip.Output] {
        try await Task.detached(priority: .userInitiated) {
            guard let toc = info.toc else { throw SecureRipTrackPlan.PlanError.noTableOfContents }
            let plans = try SecureRipTrackPlan.plans(for: info.tracks, toc: toc)
            let device = try RawCDDevice(volumeURL: info.volumeURL)
            return try SecureDiscRip.run(
                plans: plans,
                audioArea: toc.audioLBARange,
                engine: SecureRipEngine(reader: device),
                into: folder,
                isCancelled: { cancellation.isCancelled },
                progress: progress
            )
        }.value
    }

    // MARK: - Playlist Actions

    /// Returns false (and shows an alert) on an invalid or taken name. Saving an
    /// empty playlist over an existing one's file used to wipe it, so a
    /// duplicate is refused here, where every caller passes through.
    @discardableResult
    func createPlaylist(name: String) -> Bool {
        switch CrateNameValidator.validate(name, existing: playlists.map(\.name)) {
        case .invalid(let reason):
            appAlert = .error(title: "Can’t Create Playlist", message: reason)
            return false
        case .ok(let safeName):
            do {
                try playlistService.savePlaylist(Playlist(name: safeName, trackURLs: []))
            } catch {
                appAlert = .error(title: "Can’t Create Playlist", message: error.localizedDescription)
                return false
            }
            playlists = playlistService.listPlaylists()
            return true
        }
    }

    func deletePlaylist(name: String) {
        guard let playlist = playlists.first(where: { $0.name == name }),
              Self.confirmDelete(kind: "Playlist", name: name, trackCount: playlist.trackURLs.count) else { return }
        do {
            try playlistService.deletePlaylist(name: name, useTrash: true)
        } catch {
            appAlert = .error(title: "Can’t Delete Playlist", message: error.localizedDescription)
            return
        }
        playlists = playlistService.listPlaylists()
        // Only leave the playlist if it was the one on screen.
        if case .playlist(let current) = currentSource, current == name {
            selectSource(.localAll)
        }
    }

    /// Asks before a crate or playlist file goes to the Trash. Both are the
    /// user's own curation, so neither leaves without a word.
    static func confirmDelete(kind: String, name: String, trackCount: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete the \(kind.lowercased()) \u{201C}\(name)\u{201D}?"
        let tracks = trackCount == 1 ? "1 track" : "\(trackCount) tracks"
        alert.informativeText = "Its list of \(tracks) moves to the Trash, where you can put it back. The music files themselves are not touched."
        alert.addButton(withTitle: "Delete \(kind)")
        alert.buttons.first?.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Move the dragged tracks so they sit just before `destination`, and write
    /// the new order back to the M3U. Only meaningful while the playlist is in
    /// its own order — a sorted view is a lens on the playlist, not the playlist.
    func movePlaylistTracks(dragItems: [String], before destination: LoadedTrack?) {
        guard case .playlist(let name) = currentSource, !playlistSorted,
              var playlist = playlists.first(where: { $0.name == name })
        else { return }

        let moving = tracksForDragItems(dragItems).map(\.track.fileURL)
        guard !moving.isEmpty else { return }

        let reordered = Playlist.reordered(playlist.trackURLs,
                                           moving: moving,
                                           before: destination?.track.fileURL)
        guard reordered != playlist.trackURLs else { return }

        playlist.trackURLs = reordered
        do {
            try playlistService.savePlaylist(playlist)
        } catch {
            appAlert = .error(title: "Couldn't Reorder Playlist", message: error.localizedDescription)
            return
        }
        playlists = playlistService.listPlaylists()
        selectPlaylist(name: name)
    }

    private func selectPlaylist(name: String) {
        guard let pl = playlists.first(where: { $0.name == name }) else { return }
        let tracks = resolvedTracks(of: pl)
        playlistTracks = tracks
        playlistIndex = buildIndex(tracks)
        index = playlistIndex
    }

    /// A playlist's entries as the library's tracks, else the Prep Crate's,
    /// else a bare track named after its file.
    func resolvedTracks(of playlist: Playlist) -> [LoadedTrack] {
        let store = currentTrackStore()
        let staged = Dictionary(prepCrateTracks.map { (TrackStore.key(for: $0.track.fileURL), $0) },
                                uniquingKeysWith: { first, _ in first })
        return playlist.trackURLs.map { url -> LoadedTrack in
            let key = TrackStore.key(for: url)
            if let matched = store.track(path: key) ?? staged[key] {
                return matched
            }
            let audioTrack = AudioTrack(fileURL: url, title: url.deletingPathExtension().lastPathComponent)
            return LoadedTrack(track: audioTrack, metadata: ConversionMetadata(title: audioTrack.title))
        }
    }

    // MARK: - Metadata Editor Actions

    /// Flash a short confirmation on the OLED rail. Repeated calls (batch tag
    /// saves) just restart the clear timer.
    ///
    /// `blinking` is for the notices nobody is waiting for: background work
    /// that finished while the user was somewhere else in the app needs to
    /// catch the eye, where a tag save they just asked for does not.
    func showOLEDNotice(_ text: String, blinking: Bool = false, seconds: Double = 2.5) {
        oledNotice = text
        oledNoticeBlinks = blinking
        oledNoticeClearTask?.cancel()
        oledNoticeClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.oledNotice = nil
            self?.oledNoticeBlinks = false
        }
    }

    func updateTrackMetadata(_ track: LoadedTrack, newMetadata: ConversionMetadata) {
        guard !stagingCDEdits([(track, newMetadata)]).isEmpty else { return }
        guard !refuseWhileLibraryDisconnected(), !refuseDuringFirmwareRun([track], "Edit tags") else { return }
        guard let editor = metadataEditor else { return }

        // The file and the library need different forms of an emptied box: see
        // ConversionMetadata+HandEdit.
        let original = track.metadata
        let edited = newMetadata.keepingUnremovableNumbers(of: original)
        let numbersKept = edited != newMetadata
        let tagsToWrite = edited.markingClearedText(since: original)
        let fileChanges = tagsToWrite.changedFields(since: original)
        let stored = edited.withoutEmptyText

        let updatedTrack = AudioTrack(
            id: track.track.id,
            fileURL: track.track.fileURL,
            // Cleared text reads as a rescan would: the file name for a title,
            // nothing for an artist or album.
            title: tagsToWrite.title == ""
                ? track.track.fileURL.deletingPathExtension().lastPathComponent
                : stored.title ?? track.track.title,
            artist: tagsToWrite.artist ?? track.track.artist,
            album: tagsToWrite.album ?? track.track.album,
            durationSeconds: track.track.durationSeconds,
            formatName: track.track.formatName,
            bitrateKbps: track.track.bitrateKbps,
            sampleRateHz: track.track.sampleRateHz,
            bitDepth: track.track.bitDepth,
            year: stored.year ?? track.track.year,
            trackNumber: stored.trackNumber ?? track.track.trackNumber,
            // Surface track/disc totals too — the browser groups and sorts discs
            // off the AudioTrack's own fields, so omitting these silently reverted
            // an edited disc number to nil (disc 1) even though the tag was saved.
            trackTotal: stored.trackTotal ?? (original.trackTotal == nil ? track.track.trackTotal : nil),
            discNumber: stored.discNumber ?? track.track.discNumber,
            discTotal: stored.discTotal ?? (original.discTotal == nil ? track.track.discTotal : nil),
            artworkSource: track.track.artworkSource,
            artworkHash: track.track.artworkHash,
            artworkDimensions: track.track.artworkDimensions
        )
        let updatedTrackLoaded = LoadedTrack(track: updatedTrack, metadata: stored,
                                             recordMarkers: track.recordMarkers)
        let sourceURL = track.track.fileURL
        // Keep-organised decision made up front so the background hop below
        // doesn't need to touch main-actor state.
        let organiseFolder: URL? = {
            // By folder structure, a file already in the library is in its place:
            // organising it alone would drop it in the Music Folder's root.
            guard prefs.keepLibraryOrganised, prefs.organiseByAlbumArtist, let libURL = managedLibraryFolderURL,
                  FolderContainment.contains(sourceURL, in: libURL) else { return nil }
            return libURL
        }()
        let organiseByAlbumArtist = prefs.organiseByAlbumArtist

        showOLEDNotice("SAVING…")
        tagWritesRunning += 1
        // Writing tags = ffmpeg rewriting the whole file — quick, but not
        // instant on a big FLAC, so it must not block the main actor. Serial
        // queue so batch saves stream one ffmpeg at a time, not a burst.
        Self.tagWriteQueue.async { [weak self] in
            do {
                try editor.writeMetadata(to: sourceURL, metadata: fileChanges)
            } catch {
                DispatchQueue.main.async {
                    self?.appAlert = .error(title: "Save Failed", message: error.localizedDescription)
                    self?.finishTagWrite()
                }
                return
            }
            let unstorable = MetadataEditorService.unstorableFields(of: fileChanges, in: sourceURL)
            DispatchQueue.main.async {
                guard let self else { return }
                var notes: [String] = []
                if numbersKept {
                    notes.append("Year, track and disc numbers can be changed but not removed, so the emptied ones were left as they were. Enter a new number to replace one.")
                }
                if !unstorable.isEmpty {
                    notes.append(TagWriteBatch.unstorableNote(unstorable, files: 1))
                }
                if !notes.isEmpty {
                    self.appAlert = .info(title: "Tags Saved", message: notes.joined(separator: "\n\n"))
                }
                guard let libURL = organiseFolder else {
                    if self.updateTrackURLInIndex(oldURL: sourceURL, newTrack: updatedTrackLoaded) {
                        self.showOLEDNotice("TAGS SAVED")
                    }
                    self.finishTagWrite()
                    return
                }
                Task {
                    let result = await LibraryOrganizerService().organizeReportingFailures(
                        tracks: [updatedTrackLoaded],
                        destinationFolder: libURL,
                        copyOnly: false, // Move the file to keep organized
                        organiseByAlbumArtist: organiseByAlbumArtist
                    )
                    await MainActor.run {
                        // Repoint first: a file that moved must be followed
                        // whatever else went wrong.
                        let followed = self.updateTrackURLInIndex(oldURL: sourceURL,
                                                                  newTrack: result.tracks.first ?? updatedTrackLoaded)
                        if let failure = result.failures.first {
                            self.appAlert = .error(
                                title: "Save Alert",
                                message: "The tags were saved, but the file couldn't be moved to its folder. Check permissions and free space in the Music Folder.\n\(failure)")
                        } else if followed {
                            self.showOLEDNotice("SAVED · FILE RELOCATED")
                        }
                        self.finishTagWrite()
                    }
                }
            }
        }
    }

    /// Tag writes run here: off the main actor, one at a time.
    static let tagWriteQueue = DispatchQueue(label: "com.cratedigger.tag-write", qos: .userInitiated)

    // MARK: - Library Cleanup & Duplicates Actions

    /// Every track the crates hold, once each: what All Records shows, and what
    /// Library Cleanup works on whatever is on screen.
    func allCratesTracks() -> [LoadedTrack] {
        LibraryViewModel.deduplicate(tracks: availableCrates.flatMap { loadCrateTracks(name: $0) })
    }

    /// `allCratesTracks` as an index, with its version groups. Building one is
    /// not free on a large library, so All Records' own is reused.
    func allCratesIndex() -> LibraryIndex {
        currentSource == .localAll ? localIndex : buildIndex(allCratesTracks())
    }

    func scanForCleanup() {
        guard !isCleanupScanning else {
            pendingCleanupRescan = true
            return
        }
        isCleanupScanning = true
        let activity = beginActivity("Scanning library for cleanup…")
        // An import ends in a scan, so a large library's index is built off the
        // main actor. The disk cache belongs to the main actor and stays out.
        let ready = currentSource == .localAll ? localIndex : nil
        let tracks = ready == nil ? allCratesTracks() : []
        let groups = albumGroupStore.all()
        let mode = duplicateScanMode
        let ignored = Set(PreferencesStore.shared.duplicateIgnoreSignatures)

        Task.detached(priority: .userInitiated) {
            let snapshot = ready ?? LibraryIndex.build(from: tracks, groups: groups)
            let cleanup = LibraryCleanupService()
            // A file on a drive that is out is not gone: removing its entries
            // would wreck a library that is merely unplugged.
            let gone = cleanup.findDeadTracks(in: snapshot)
            let dead = gone.filter { loaded in
                guard let volume = LibraryLocation.volumeName(of: loaded.track.fileURL) else { return true }
                return FileManager.default.fileExists(atPath: "/Volumes/\(volume)")
            }
            let dups = cleanup.findDuplicates(in: snapshot, mode: mode, ignoring: ignored)
            await MainActor.run {
                self.deadTracks = dead
                self.offlineTrackCount = gone.count - dead.count
                // Re-check the ignore list at publish time — a group ignored
                // while this scan was in flight must not resurface.
                let ignoredNow = Set(PreferencesStore.shared.duplicateIgnoreSignatures)
                self.duplicateGroups = dups.filter {
                    !ignoredNow.contains(LibraryCleanupService.signature(for: $0))
                }
                self.recomputeMissingFiles()
                self.isCleanupScanning = false
                self.endActivity(activity)
                if self.pendingCleanupRescan {
                    self.pendingCleanupRescan = false
                    self.scanForCleanup()
                }
            }
        }
    }

    func ignoreDuplicateGroup(_ group: DuplicateGroup) {
        let sig = LibraryCleanupService.signature(for: group)
        var sigs = PreferencesStore.shared.duplicateIgnoreSignatures
        if !sigs.contains(sig) { sigs.append(sig) }
        PreferencesStore.shared.duplicateIgnoreSignatures = sigs
        duplicateGroups.removeAll { $0.id == group.id }
    }

    func deleteDeadTracks() {
        forgetMissingTracks(deadTracks)
    }

    /// Forgets tracks whose files are gone, after asking: crate membership, the
    /// track store and play history. Never touches the disk. A file that has
    /// come back, or whose drive is out, is not gone and stays.
    func forgetMissingTracks(_ tracks: [LoadedTrack]) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let reachable = tracks.filter { offlineVolumeName(for: $0.track.fileURL) == nil }
        let stillMissing = reachable.filter { !FileManager.default.fileExists(atPath: $0.track.fileURL.path) }
        let offline = tracks.count - reachable.count
        guard !stillMissing.isEmpty else {
            if offline > 0 {
                appAlert = .error(title: "Drive Not Connected",
                                  message: "Nothing was removed. Reconnect the drive, then press Re-Scan.")
            }
            scanForCleanup()
            return
        }
        let alert = NSAlert()
        let count = stillMissing.count == 1 ? "1 missing track" : "\(stillMissing.count) missing tracks"
        alert.messageText = "Remove \(count) from every crate?"
        alert.informativeText = "Their play counts and ratings go with them. No file is deleted. If they only moved, choose Locate… instead and they are re-linked with their history."
        if offline > 0 {
            alert.informativeText += "\n\nTracks on a disconnected drive stay (\(offline))."
        }
        alert.addButton(withTitle: "Remove")
        alert.buttons.first?.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let removed = purgeTracksFromLibraryState(paths: Set(stillMissing.map { $0.track.fileURL.standardizedFileURL.path }))
        scanForCleanup()
        guard removed else { return }
        showOLEDNotice(stillMissing.count == 1 ? "1 TRACK REMOVED" : "\(stillMissing.count) TRACKS REMOVED")
    }

    /// Trashes the ticked copies, judged against the disk and the library as
    /// they are now. Crates, history and playlists move to the copy kept in each
    /// group, so cleanup never silently shrinks a crate.
    func resolveDuplicates(ticked: Set<String>) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let store = currentTrackStore()
        let staged = Dictionary(prepCrateTracks.map { (TrackStore.key(for: $0.track.fileURL), $0) },
                                uniquingKeysWith: { a, _ in a })
        let cleanup = LibraryCleanupService()
        let plan = cleanup.planTrash(groups: duplicateGroups, ticked: ticked) {
            store.track(path: $0) ?? staged[$0]
        }
        guard confirmLosingEveryCopy(plan) else { return }

        let outcome = cleanup.trashTracks(plan.trash)
        let changes = plan.changes(afterTrashing: outcome.trashed + outcome.alreadyGone)
        // Before the purge, which strips whatever had no kept copy.
        var saved = repointCrateReferences(changes.repoint)
        // A crate that could not be saved still names the old paths. Their
        // records stay, so it shows those songs as missing instead of losing them.
        let purge = saved ? changes.purge : changes.purge.subtracting(changes.repoint.keys)
        // The copy being trashed may be the one with all the plays. A stream's
        // download link is left to lapse instead: pointed at the kept copy,
        // "remove offline copy" would trash the owner's own file.
        let moves = changes.repoint.mapValues { ListeningStore.key(for: $0.track.fileURL) }
        currentListeningStore().repoint(pairs: moves)
        if !followMovedFiles(moves) { saved = false }
        if !purge.isEmpty, !purgeTracksFromLibraryState(paths: purge) { saved = false }
        scanForCleanup()
        // A failed save has already said so; don't cover it.
        guard saved else { return }

        var done: [String] = []
        if !outcome.trashed.isEmpty {
            done.append("Files moved to the Trash: \(outcome.trashed.count).")
        }
        if !outcome.alreadyGone.isEmpty {
            done.append("Entries removed for files that were already gone: \(outcome.alreadyGone.count).")
        }
        if !changes.repoint.isEmpty {
            done.append("Crates, history and playlists now point at the kept copies.")
        }
        let problems = trashProblems(outcome) + plan.skipped.map {
            "“\(URL(fileURLWithPath: $0.path).lastPathComponent)”: \($0.reason.message)"
        }
        if !problems.isEmpty {
            appAlert = .error(title: "Some Files Were Not Moved",
                              message: (done + listing(problems)).joined(separator: "\n"))
        } else if !done.isEmpty {
            appAlert = .info(title: "Duplicates Cleared", message: done.joined(separator: " "))
        }
    }

    /// Only a song about to have no copy left is worth stopping for: the ticks
    /// are the review, and the files go to the Trash.
    private func confirmLosingEveryCopy(_ plan: DuplicateTrashPlan) -> Bool {
        let songs = plan.songsLosingEveryCopy
        guard songs > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = songs == 1
            ? "1 song will have no copy left."
            : "\(songs) songs will have no copy left."
        alert.informativeText = "Every copy is ticked, so rating and play history go too. Files to be moved to the Trash: \(plan.trash.count). To keep a copy, press Cancel and untick it."
        alert.addButton(withTitle: "Move to Trash")
        alert.buttons.first?.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// What a trash run could not move, one line per file.
    private func trashProblems(_ outcome: TrashOutcome) -> [String] {
        outcome.failed.map {
            "“\($0.track.track.fileURL.lastPathComponent)”: \($0.message) Unlock it or check the drive, then try again."
        } + outcome.offline.map {
            "“\($0.track.fileURL.lastPathComponent)”: its drive is not connected. Reconnect it and try again."
        }
    }

    /// The first few lines of a long list, so an alert stays on screen.
    private func listing(_ lines: [String]) -> [String] {
        lines.count <= 5 ? lines : lines.prefix(5) + ["…and \(lines.count - 5) more."]
    }

    /// Swap trashed paths for their keepers inside every crate + the prep
    /// crate, deduping by path (a crate holding both copies must end with one
    /// keeper entry, not two). Runs BEFORE purge, which then only strips
    /// references that had no surviving groupmate. Returns false when a crate
    /// could not be saved.
    private func repointCrateReferences(_ repoint: [String: LoadedTrack]) -> Bool {
        guard !repoint.isEmpty else { return true }
        var saved = true

        func rewrite(_ tracks: [LoadedTrack]) -> [LoadedTrack]? {
            var seen = Set<String>()
            var changed = false
            var result: [LoadedTrack] = []
            for entry in tracks {
                let path = entry.track.fileURL.standardizedFileURL.path
                let mapped = repoint[path] ?? entry
                if repoint[path] != nil { changed = true }
                let mappedPath = mapped.track.fileURL.standardizedFileURL.path
                guard seen.insert(mappedPath).inserted else { changed = true; continue }
                result.append(mapped)
            }
            return changed ? result : nil
        }

        for crateName in availableCrates {
            if let rewritten = rewrite(loadCrateTracks(name: crateName)) {
                if !saveCrateTracks(rewritten, name: crateName, persistStore: false) { saved = false }
            }
        }
        if let rewritten = rewrite(prepCrateTracks) {
            prepCrateTracks = rewritten
        }
        return saved
    }

    func refreshLibrary() {
        // RESCAN on a device re-walks that volume (the only time we re-scan it)
        // and refreshes its saved catalog.
        if case .device(let path) = currentSource {
            deviceIndexCache[path] = nil
            if let device = mountedDevices.first(where: { $0.volumeURL.path == path }) {
                deviceCatalogs.remove(key: device.catalogKey)
            }
            selectDevice(volumePath: path, forceRescan: true)
            return
        }
        let newIndex = buildIndex(localIndex.allTracks)
        localIndex = newIndex
        if case .smartCrate = currentSource {
            // Its index is its own members, not the last crate browsed.
            selectSource(currentSource)
        } else if isLocalSource {
            index = localIndex
        }
    }

    func exportDuplicates(best: Bool, to destination: URL) {
        guard !refuseWhileCopyingLibraryFiles() else { return }
        let tracksToCopy = best ? duplicateGroups.map(\.bestTrack) : duplicateGroups.flatMap(\.worstTracks)
        isCopyingLibraryFiles = true
        showOLEDNotice("EXPORTING…")
        Task {
            defer { isCopyingLibraryFiles = false }
            do {
                let outcome = try await BlockingWork.run {
                    try LibraryCleanupService().copyTracks(tracksToCopy, to: destination)
                }
                var message = "Files exported: \(outcome.copied)."
                if !outcome.missing.isEmpty {
                    message += " Not found and skipped: \(outcome.missing.count). Reconnect the drive or restore them, then export again."
                }
                appAlert = .info(title: "Exported", message: message)
            } catch {
                appAlert = .error(title: "Export Failed",
                                  message: "\(error.localizedDescription)\nCheck that the folder is writable and has room, then export again.")
            }
        }
    }

    // MARK: - Playback actions

    func playTrack(id: UUID) {
        // Library playback and stream playback are mutually exclusive.
        stopRadio()
        // Remember where the queue came from: the sidebar keeps that crate on
        // screen when Local Library is collapsed.
        playingSource = currentSource
        let source = sourceQueue(containing: id)
        let queue = shuffleEnabled ? source.shuffled() : source
        guard let startIndex = queue.firstIndex(where: { $0.track.id == id }) else { return }
        // Fail fast with an actionable prompt if the file is missing/offline,
        // rather than a dead-end playback error.
        if presentIfFileMissing(queue[startIndex]) {
            // Nothing loads, so no index change comes to clear a seek a caller
            // (Record Divider) staged for this track: drop it here, or it fires
            // the next time the same track plays.
            pendingSeekTrackID = nil
            pendingSeekSeconds = nil
            return
        }
        // Starting a track jumps the OLED to Now Playing.
        oledView = .nowPlaying
        playbackQueue = queue
        playbackSourceOrder = source.map(\.track.id)
        let queueItems = queue.map { loaded -> PlaybackQueueItem in
            PlaybackQueueItem(
                url: loaded.track.fileURL,
                title: loaded.track.title,
                artist: loaded.track.artist,
                album: loaded.track.album,
                durationSeconds: loaded.track.durationSeconds
            )
        }
        playback.load(queue: queueItems, startIndex: startIndex, autoPlay: true)
    }

    /// No library track is loaded, or the one that was could not be played.
    private var hasNothingLoaded: Bool {
        switch playbackState {
        case .idle, .ended, .failed: return true
        default: return false
        }
    }

    func togglePlayPause() {
        // A stream is the active playback (even if browsing the library): route
        // play/pause to the radio engine.
        if isStreamActive {
            if playbackState == .playing { radioEngine?.pause() } else { radioEngine?.resume() }
            return
        }
        // Browsing radio with nothing loaded: start the selected stream. A
        // library track that is playing or paused keeps the key.
        if isRadioMode, selectedStream != nil, hasNothingLoaded {
            playSelectedStream()
            return
        }
        // Start from the list on screen: pressing play in a playlist used to
        // start the first track of whichever album happened to be selected.
        if case .idle = playbackState, let track = browsingTracks.first {
            playTrack(id: track.track.id)
            return
        }
        playback.togglePlayPause()
    }

    func next() {
        // Step streams when one is playing or while browsing radio.
        if isStreamActive || isRadioMode { selectAdjacentStream(offset: 1); return }
        // Divided record: step between its tracks before leaving the file.
        if recordSeekToNextTrack() { return }
        playback.next()
    }
    func previous() {
        if isStreamActive || isRadioMode { selectAdjacentStream(offset: -1); return }
        if recordSeekToPreviousTrack() { return }
        playback.previous()
    }
    func rewind8s()  {
        if isStreamActive { radioEngine?.seek(toSeconds: max(0, playbackCurrentTime - 8)); return }
        playback.seek(toSeconds: max(0, playbackCurrentTime - 8))
    }
    func forward8s() {
        if isStreamActive { radioEngine?.seek(toSeconds: playbackCurrentTime + 8); return }
        playback.seek(toSeconds: min(playbackDuration, playbackCurrentTime + 8))
    }

    /// Seek to a 0...1 fraction of the current track (footer POSITION dial).
    func seek(toFraction fraction: Double) {
        if isStreamActive {
            // Live streams can't seek; VOD seeks against the known duration.
            guard let stream = selectedStream, !stream.isLive, playbackDuration > 0 else { return }
            radioEngine?.seek(toSeconds: min(max(fraction, 0), 1) * playbackDuration)
            return
        }
        guard playbackDuration > 0 else { return }
        playback.seek(toSeconds: min(max(fraction, 0), 1) * playbackDuration)
    }

    private func selectAdjacentStream(offset: Int) {
        let list = filteredStreams
        guard !list.isEmpty, let id = selectedStreamID,
              let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let next = (idx + offset + list.count) % list.count
        selectStream(id: list[next].id)
    }

    /// A Volume Up / Down step; stops on the 0 dB mark instead of walking over it.
    func stepVolume(by delta: Double) {
        playbackVolume = VolumeCurve.stepped(from: playbackVolume, by: delta)
    }

    /// Latest real 0...1 VU levels (L/R) and spectrum bands, for the NOW
    /// screen's matrix and playback diagnostics, from whichever tap can
    /// actually see the audio.
    ///
    /// Local files are tapped per player-item (`AudioLevelTap`). Streams can't
    /// be: every YouTube stream resolves to HLS, and an HLS asset exposes no
    /// `AVAssetTrack`, so `AVPlayerItem.audioMix` is silently dropped and the
    /// item tap never runs. `streamMeterTap` measures our process's output at
    /// the CoreAudio layer instead, which sees HLS and the WebView engine alike.
    func currentPlaybackLevels() -> (left: Double, right: Double) {
        isStreamActive ? streamMeterTap.currentLevels() : playback.currentLevels()
    }

    func currentPlaybackSpectrum() -> [Double] {
        isStreamActive ? streamMeterTap.currentBands() : playback.currentSpectrum()
    }

    // MARK: - Conversion entry

    func makeInitialConversionSelection() -> ConversionOptionsSelection {
        return conversionSelection
    }

    /// The key changes the queue that is playing, not only the next one built:
    /// on deals the rest of it behind the playing track, off puts it back in
    /// source order, and either way the playing track carries on.
    func toggleShuffle() {
        shuffleEnabled.toggle()
        applyShuffleToQueue()
    }

    private func applyShuffleToQueue() {
        guard playbackQueue.count > 1, playbackQueue.count == playback.queue.count else { return }
        let order: [Int]
        if shuffleEnabled {
            order = QueueShuffle.shuffledOrder(count: playbackQueue.count, current: playback.currentIndex)
        } else {
            let source = playbackSourceOrder.isEmpty
                ? index.artists.flatMap { $0.albums.flatMap(\.tracks) }.map(\.track.id)
                : playbackSourceOrder
            order = QueueShuffle.unshuffledOrder(ids: playbackQueue.map(\.track.id), sourceOrder: source)
        }
        guard order != Array(playbackQueue.indices) else { return }
        // The service re-points its index without announcing a track change,
        // so the mirror is moved here: same track, a different position.
        let landed = playback.reorderQueue(order)
        playbackQueue = order.map { playbackQueue[$0] }
        playbackCurrentIndex = landed
        savePlaybackSnapshot()
    }

    // MARK: - Conversion patch-bay queue stats

    var conversionQueueTracks: [LoadedTrack] {
        if let disc = pendingCDRip { return cdTracks(for: disc) }
        if let pending = pendingDeviceConversion { return pending.tracks }
        return tracksForBatchScope(conversionSelection.batchScope)
    }

    var conversionQueueDurationSeconds: Double {
        conversionQueueTracks.reduce(0) { $0 + $1.track.durationSeconds }
    }

    /// Per track, because a lossless output's size follows each source's own
    /// sample rate when the settings keep it.
    var conversionEstimatedOutputBytes: Int64 {
        let encoding = conversionSelection.encoding
        let bits = conversionQueueTracks.reduce(0.0) { total, loaded in
            let kbps = encoding.estimatedKbps(sourceSampleRateHz: loaded.track.sampleRateHz)
            return total + loaded.track.durationSeconds * kbps * 1000.0
        }
        return Int64(bits / 8.0)
    }

    var isLosslessSelectedFormat: Bool { conversionSelection.outputFormat.isLossless }

    var conversionDestinationDisplayPath: String {
        if let pending = pendingDeviceConversion {
            return "▶ \(pending.deviceName): " + conversionDestinationPathOnly
        }
        return conversionDestinationPathOnly
    }

    /// The destination path with no route prefix — for the OLED, which names the
    /// device on its own line. The glass used to print a hardcoded
    /// `~/Music/CrateDigger Library/` here, so it was wrong for anyone with their
    /// own output folder and wrong for every device transfer.
    var conversionDestinationPathOnly: String {
        guard let url = currentConversionDestinationURL else {
            return "~/Music/CrateDigger Library/"
        }
        return Self.tildeShortened(url.path) + "/"
    }

    var currentConversionDestinationURL: URL? {
        if let pending = pendingDeviceConversion { return pending.destinationRoot }
        guard let bookmark = prefs.savedOutputDestinationBookmark else { return nil }
        guard let (refreshed, resolved) = PreferencesStore.refreshBookmarkIfStale(bookmark) else {
            return nil
        }
        if refreshed != bookmark {
            prefs.savedOutputDestinationBookmark = refreshed
        }
        return resolved.url
    }

    func chooseConversionDestinationViaPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose where converted files go"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let data = try? PreferencesStore.makeBookmark(for: url) {
            prefs.savedOutputDestinationBookmark = data
            objectWillChange.send()
        }
    }

    /// Host for presenting sheets/panels. Prefers the key window but falls back to
    /// the main window — `keyWindow` can be nil right after a floating panel (e.g.
    /// the artwork viewer, a borderless window with no `contentViewController`)
    /// closes, which would otherwise silently no-op Convert / Transfer.
    var presentationHostViewController: NSViewController? {
        NSApp.keyWindow?.contentViewController ?? NSApp.mainWindow?.contentViewController
    }

    func triggerConversionFromPatchBay() {
        guard let host = presentationHostViewController else {
            AppLog.conversion.error("Convert pressed but no host window available")
            return
        }
        runConversion(selection: conversionSelection, presentingFrom: host)
    }

    private static func tildeShortened(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    // MARK: - Remote artwork fetch

    func isFetchingArtwork(for album: Album) -> Bool {
        albumsFetchingArtwork.contains(album.id)
    }

    func applyFetchedArtwork(_ asset: ArtworkAsset, toAlbumID albumID: String) {
        guard !refuseWhileLibraryDisconnected() else { return }
        artworkService.ingest(asset)

        guard let album = index.album(id: albumID) else { return }
        let affected = Set(album.tracks.map { $0.track.id })

        let updatedTracks: [LoadedTrack] = index.allTracks.map { loaded in
            guard affected.contains(loaded.track.id) else { return loaded }
            var newTrack = loaded.track
            newTrack.artworkSource = .remote
            newTrack.artworkHash = asset.hash
            newTrack.artworkDimensions = asset.dimensions
            var newMetadata = loaded.metadata
            newMetadata.artwork = asset
            return LoadedTrack(track: newTrack, metadata: newMetadata, recordMarkers: loaded.recordMarkers)
        }

        index = buildIndex(updatedTracks)
    }

    /// Fetch chosen artwork into this album's *staging* folder, in the
    /// background. Nothing in the library changes: the ART tab shows what's
    /// waiting, and SAVE there is what writes it.
    ///
    /// It used to be awaited behind a modal spinner, which for a 27-scan
    /// Cover Art Archive release meant a locked window for the best part of a
    /// minute. Nothing here needs the user present: the panel closes, the ART
    /// tab reports progress, the status lamp stays lit, and the OLED says when
    /// it is done. Roles are written after every image rather than once at the
    /// end, so quitting mid-fetch keeps the choices for what already landed.
    func stageArtworkInBackground(
        images: [(url: URL, role: ArtworkRole, suggestedFilename: String, discNumber: Int?)],
        for album: Album,
        releaseMBID: String? = nil
    ) {
        guard let representative = album.tracks.first?.track.fileURL, !images.isEmpty else { return }
        let albumFolder = representative.deletingLastPathComponent()

        var info = ArtworkStaging.info(forAlbumFolder: albumFolder)
        if let releaseMBID { info.releaseMBID = releaseMBID }

        // Names are claimed up front, on the main actor, so the downloads can
        // land in any order without two of them racing for "booklet_03.jpg".
        var claimed = Set(ArtworkStaging.stagedFiles(forAlbumFolder: albumFolder).map(\.lastPathComponent))
        let jobs: [(url: URL, name: String, role: ArtworkRole, disc: Int?)] = images.map { item in
            let name = ArtworkCommitPlanner.uniqueName(for: item.suggestedFilename, avoiding: claimed)
            claimed.insert(name)
            return (item.url, name, item.role, item.discNumber)
        }

        artworkFetch = ArtworkFetchProgress(albumID: album.id, albumTitle: album.title,
                                            done: 0, total: jobs.count)
        let activity = beginActivity("Fetching artwork…")

        Task { @MainActor [weak self] in
            defer { self?.endActivity(activity) }
            guard let stagingFolder = try? ArtworkStaging.makeFolder(forAlbumFolder: albumFolder) else {
                self?.artworkFetch = nil
                self?.appAlert = .error(
                    title: "Couldn't stage artwork",
                    message: "CrateDigger couldn't open its staging folder, so nothing was fetched."
                )
                return
            }

            // Chunked rather than a sliding window, matching the batch cover
            // search: one barrier per chunk costs a little throughput on a
            // network-bound job and buys a loop anyone can read at 3am. Every
            // main-actor mutation happens out here, between chunks.
            var landed = 0
            var start = 0
            while start < jobs.count {
                let chunk = Array(jobs[start..<min(start + Self.artworkFetchConcurrency, jobs.count)])
                start += Self.artworkFetchConcurrency

                let results = await withTaskGroup(of: (String, ArtworkRole, Int?, Bool).self) { group -> [(String, ArtworkRole, Int?, Bool)] in
                    for job in chunk {
                        group.addTask {
                            let written = await Self.fetchStagedImage(
                                from: job.url, to: stagingFolder.appendingPathComponent(job.name)
                            )
                            return (job.name, job.role, job.disc, written)
                        }
                    }
                    var collected: [(String, ArtworkRole, Int?, Bool)] = []
                    for await result in group { collected.append(result) }
                    return collected
                }

                for (name, role, disc, ok) in results where ok {
                    landed += 1
                    info.roles[name] = role
                    if role == .disc, let disc { info.discNumbers[name] = disc }
                }
                // Written per chunk, not once at the end: quitting mid-fetch
                // then keeps the roles for everything that already landed.
                ArtworkStaging.saveInfo(info, forAlbumFolder: albumFolder)
                // Guarded by album: starting a second album's fetch takes over
                // the progress slot, and this one must not keep counting into
                // someone else's total.
                if self?.artworkFetch?.albumID == album.id {
                    self?.artworkFetch?.done += results.count
                }
            }

            guard let self else { return }
            if self.artworkFetch?.albumID == album.id { self.artworkFetch = nil }
            // Anything showing this album's art re-reads the folder — the ART
            // grid and an open artwork viewer both listen for this.
            NotificationCenter.default.post(
                name: NSNotification.Name("CrateDiggerArtworkImported"), object: nil
            )

            if landed == 0 {
                self.appAlert = .error(
                    title: "No artwork fetched",
                    message: "None of the \(jobs.count) image\(jobs.count == 1 ? "" : "s") for “\(album.title)” could be downloaded. Check your connection and try again."
                )
            } else {
                // Short on purpose: the notice is centred over the transport
                // strip, and anything longer runs under the progress bar. Which
                // album it was is on the ART tab, which is where it wants you.
                self.showOLEDNotice("ARTWORK READY · \(landed)", blinking: true, seconds: 6)
            }
        }
    }

    /// How many images are fetched at once. Four is the same ceiling the batch
    /// cover search uses: enough to hide the latency, not enough to look like a
    /// scraper to the Cover Art Archive.
    private static let artworkFetchConcurrency = 4

    /// One image, off the main actor. A file the user picked is read straight
    /// off disk; URLSession is for the ones that came over the wire.
    private nonisolated static func fetchStagedImage(from source: URL, to destination: URL) async -> Bool {
        let data: Data?
        if source.isFileURL {
            data = try? Data(contentsOf: source)
        } else {
            data = try? await URLSession.shared.data(from: source).0
        }
        guard let data, !data.isEmpty else { return false }
        return (try? data.write(to: destination, options: .atomic)) != nil
    }

    /// Embed a small (≤600px, baseline/non-progressive JPEG) copy of the album's
    /// cover into every track, leaving the full-res cover.jpg in the folder intact.
    /// Runs detached and is NOT awaited, so the Save button returns instantly — the
    /// per-file rewrite (ffmpeg `-c copy`, dominated by the audio, not the image)
    /// happens quietly in the background.
    func embedCoverIntoTracksInBackground(for album: Album, deviceCompatible: Bool = true) {
        guard !refuseWhileLibraryDisconnected(), !refuseDuringFirmwareRun(album.tracks, "Change covers") else { return }
        guard let folder = album.tracks.first?.track.fileURL.deletingLastPathComponent() else { return }
        // Prefer the manifest's .cover-roled file, else cover.jpg. `roles` is a
        // dictionary, so `.first(where:)` picked a different file run to run when
        // an album had more than one .cover — sort for a stable choice.
        let manifest = ArtworkManifest.load(from: folder)
        let coverName = manifest?.roles
            .filter { $0.value == .cover }
            .map(\.key)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .first ?? "cover.jpg"
        let coverURL = folder.appendingPathComponent(coverName)
        guard FileManager.default.fileExists(atPath: coverURL.path) else { return }
        let tracks = album.tracks
        let albumTitle = album.title
        artworkEmbedsRunning += 1

        Task.detached(priority: .utility) { [weak self] in
            // Every way out ends the job, and says which tracks kept their old art.
            var failed: [String] = []
            defer {
                let names = failed
                Task { @MainActor [weak self] in self?.finishArtworkEmbed(albumTitle: albumTitle, failed: names) }
            }
            guard let data = try? Data(contentsOf: coverURL), let image = NSImage(data: data) else {
                failed = tracks.map { $0.track.fileURL.lastPathComponent }
                return
            }
            let hash = SHA256.hash(data: data).compactMap { String(format: "%02x", $0) }.joined()
            let asset = ArtworkAsset(
                source: .folderImage, hash: hash,
                dimensions: ArtworkService.pixelDimensions(of: data, image: image),
                data: data
            )
            // Device-compatible: downscale to a 600px baseline JPEG (no PNG/progressive)
            // so Rockbox and legacy players can read the embedded art. Off = embed the
            // full-resolution original as-is (best for modern/desktop players).
            var embedURL = coverURL
            var tempURL: URL? = nil
            if deviceCompatible,
               let small = try? ArtworkService().prepareCompatibleArtwork(asset: asset, profile: .generic, maxDimension: 600),
               !small.data.isEmpty {
                let tmp = folder.appendingPathComponent(".cd_embed_cover.jpg")
                if (try? small.data.write(to: tmp, options: .atomic)) != nil { embedURL = tmp; tempURL = tmp }
            }
            let finalURL = embedURL
            failed = await withTaskGroup(of: String?.self) { group in
                var inFlight = 0
                var failures: [String] = []
                for track in tracks {
                    if inFlight >= 4, let done = await group.next() {
                        inFlight -= 1
                        if let name = done { failures.append(name) }
                    }
                    let fileURL = track.track.fileURL
                    group.addTask {
                        do {
                            try MetadataEditorService().embedArtwork(to: fileURL, imageURL: finalURL)
                            return nil
                        } catch {
                            AppLog.library.error("Cover embed failed for \(fileURL.lastPathComponent, privacy: .private): \(error.localizedDescription, privacy: .private)")
                            return fileURL.lastPathComponent
                        }
                    }
                    inFlight += 1
                }
                for await done in group { if let name = done { failures.append(name) } }
                return failures.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            }
            if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
        }
    }

    /// The end of one background cover embed: a quit waiting on it may go
    /// now, and tracks that kept their old art are named, not hidden.
    func finishArtworkEmbed(albumTitle: String, failed: [String]) {
        artworkEmbedsRunning = max(0, artworkEmbedsRunning - 1)
        if !failed.isEmpty {
            let shown = failed.prefix(5).joined(separator: ", ")
            let more = failed.count > 5 ? " and \(failed.count - 5) more" : ""
            appAlert = .error(
                title: "Cover not embedded in \(failed.count) track\(failed.count == 1 ? "" : "s")",
                message: "\(albumTitle): \(shown)\(more) kept the art they had. The cover file is unchanged; save the cover again to retry."
            )
        }
        if artworkEmbedsRunning == 0, let resume = onArtworkEmbedsFinished {
            onArtworkEmbedsFinished = nil
            resume()
        }
    }

    /// Strip the embedded picture out of every track on an album.
    ///
    /// Runs in the background like the embed pass and for the same reason: it
    /// is a full rewrite per file. `-c copy` means no re-encode, so the audio
    /// is bit-identical — but the pictures themselves are gone afterwards,
    /// which is why the ART tab confirms before staging this.
    func stripEmbeddedArtworkInBackground(for album: Album) {
        guard !refuseWhileLibraryDisconnected(), !refuseDuringFirmwareRun(album.tracks, "Change covers") else { return }
        // Counted with the embeds: the files are rewritten just the same.
        artworkEmbedsRunning += 1
        let tracks = album.tracks
        let title = album.title
        let folderPath = album.tracks.first?.track.fileURL.deletingLastPathComponent().path
        let filePaths = album.tracks.map { $0.track.fileURL.path }
        Task.detached(priority: .utility) {
            var failed = 0
            await withTaskGroup(of: Bool.self) { group in
                var inFlight = 0
                for track in tracks {
                    if inFlight >= 4, let ok = await group.next() { inFlight -= 1; if !ok { failed += 1 } }
                    let fileURL = track.track.fileURL
                    group.addTask {
                        do { try MetadataEditorService().stripArtwork(from: fileURL); return true }
                        catch { return false }
                    }
                    inFlight += 1
                }
                for await ok in group where !ok { failed += 1 }
            }
            let unwritable = failed
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.finishArtworkEmbed(albumTitle: title, failed: [])
                if unwritable > 0 {
                    self.appAlert = .error(
                        title: "Some tracks kept their cover",
                        message: "\(unwritable) file\(unwritable == 1 ? "" : "s") on “\(title)” couldn't be rewritten. The rest had their embedded artwork removed."
                    )
                }
                // The files only changed just now, so the cache has to be
                // dropped *here* — the invalidation the commit did ran before
                // the rewrite, and the rebuild in between refilled it with the
                // pre-strip metadata. Without this the tracks keep reporting
                // embedded art that is no longer in them, and the ART tab goes
                // on showing an IN FILES tile for a picture that is gone.
                if let folderPath {
                    self.indexDiskCache.invalidate(albumFolderPath: folderPath, filePaths: filePaths)
                }
                self.refreshLibrary()
            }
        }
    }

    /// Records new folder covers in the library and every browsable index, in
    /// one pass. Keyed by `TrackStore.key`. Lives here (not in +BatchArtwork) so
    /// it can write the private(set) index/localIndex.
    func applyFolderCovers(_ assetByPath: [String: ArtworkAsset]) {
        guard !assetByPath.isEmpty else { return }
        func applyArtwork(_ loaded: LoadedTrack) -> LoadedTrack {
            guard let asset = assetByPath[TrackStore.key(for: loaded.track.fileURL)] else { return loaded }
            var newTrack = loaded.track
            var newMetadata = loaded.metadata
            newTrack.artworkSource = .folderImage
            newTrack.artworkHash = asset.hash
            newTrack.artworkDimensions = asset.dimensions
            newMetadata.artwork = asset
            return LoadedTrack(track: newTrack, metadata: newMetadata, recordMarkers: loaded.recordMarkers)
        }
        // Onto the store's records as they are now: the run is long, and an
        // older copy would undo a tag edit. Tracks the store does not hold
        // (Prep Crate, playlist) are not added to it.
        let store = currentTrackStore()
        for path in assetByPath.keys {
            if let stored = store.track(path: path) { store.upsert(applyArtwork(stored)) }
        }
        persistTrackStore()
        crateTracksCache.removeAll()
        localIndex = buildIndex(localIndex.allTracks.map(applyArtwork))
        prepCrateTracks = prepCrateTracks.map(applyArtwork)
        index = buildIndex(index.allTracks.map(applyArtwork))
        NotificationCenter.default.post(name: NSNotification.Name("CrateDiggerArtworkImported"), object: nil)
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    /// The queue a row activates into: the list that row actually belongs to,
    /// in its own order (`playTrack` shuffles it when shuffle is on).
    ///
    /// This used to be the album-scoped `visibleTracks` unconditionally, which
    /// is right for the three-pane browser and wrong everywhere else. A
    /// playlist lists the whole source flat, so every row outside the album
    /// that happened to be selected failed the lookup in `playTrack` and
    /// silently did nothing — playlists could not be played at all. Choosing by
    /// where the track *is* means a row can never activate into a queue that
    /// doesn't contain it.
    private func sourceQueue(containing id: UUID) -> [LoadedTrack] {
        let shown = browsingTracks
        let base = shown.contains { $0.track.id == id } ? shown : visibleTracks
        return base
    }

    // MARK: - Last.fm integration

    private func handlePlaybackStateChange(_ state: PlaybackState) {
        // The queue running dry is the boundary an "after this album/playlist"
        // sleep timer waits for.
        if state == .ended { noteSleepQueueEnded() }

        // Pause and end are the natural "I might quit now" moments; the
        // position saved here is insurance against a crash, and the exact one
        // is taken in applicationWillTerminate.
        if state == .paused || state == .ended {
            savePlaybackSnapshot()
            // Last.fm expires "now playing" on its own, so a resume has to say
            // it again rather than be de-duplicated away.
            lastNowPlayingTrackID = nil
        }

        // DSD decode (via ffmpeg) can take a beat before playback starts;
        // let the user know why the transport is sitting on "loading". The
        // native (DoP) path doesn't decode — it gets a bit-perfect badge.
        if state == .loading, let url = nowPlayingTrack?.track.fileURL,
           FFmpegDSDDecoder.decodableExtensions.contains(url.pathExtension.lowercased()) {
            showOLEDNotice(playback.isNativeDSDActive ? "DSD ► BIT-PERFECT" : "DECODING DSD…")
        }

        if state == .playing {
            // Track-start timestamp is set on index change; resetting it here
            // too would stamp scrobbles with the last *unpause* time instead.
            if playbackStartTimestamp == 0 {
                playbackStartTimestamp = Int(Date().timeIntervalSince1970)
            }
            sendNowPlayingIfNeeded()
        }
    }

    /// Tell Last.fm what is playing, at most once per track until it is paused
    /// or another track starts. Two paths reach it: the `.playing` transition
    /// of a track that had to load, and the index change of one that arrived
    /// gaplessly and so never left `.playing`.
    private func sendNowPlayingIfNeeded() {
        guard let nowPlaying = nowPlayingTrack else { return }
        guard lastNowPlayingTrackID != nowPlaying.track.id else { return }
        guard let sessionKey = prefs.lastFmSessionKey, !sessionKey.isEmpty else { return }
        lastNowPlayingTrackID = nowPlaying.track.id
        Task {
            _ = try? await lastFM.updateNowPlaying(
                artist: nowPlaying.track.artist,
                track: nowPlaying.track.title,
                album: nowPlaying.track.album,
                sessionKey: sessionKey
            )
        }
    }

    private func checkScrobbleProgress(current: Double, duration: Double) {
        // Streams are never scrobbled. A library track is, whatever list is on screen.
        guard !isStreamActive else { return }

        // Accumulate real listened time from tick deltas. A seek produces a
        // jump far larger than the ~0.2s tick interval and adds nothing.
        if let last = lastScrobbleTickTime {
            let delta = current - last
            if delta > 0, delta < 2.0 { listenedSeconds += delta }
        }
        lastScrobbleTickTime = current

        // Play counts are ours and do not depend on a Last.fm account, so this
        // runs before the session-key guard below returns.
        recordPlayIfThresholdMet(elapsed: listenedSeconds, duration: duration)

        guard let sessionKey = prefs.lastFmSessionKey, !sessionKey.isEmpty,
              let nowPlaying = nowPlayingTrack,
              lastScrobbledTrackID != nowPlaying.track.id else {
            return
        }

        // Same rule as the play counter — see PlayThreshold.
        if PlayThreshold.isPlayed(elapsed: listenedSeconds, duration: duration) {
            lastScrobbledTrackID = nowPlaying.track.id
            let artist = nowPlaying.track.artist
            let trackName = nowPlaying.track.title
            let album = nowPlaying.track.album
            let timestamp = playbackStartTimestamp
            
            Task {
                _ = try? await lastFM.scrobble(
                    artist: artist,
                    track: trackName,
                    album: album,
                    timestamp: timestamp,
                    sessionKey: sessionKey
                )
            }
        }
    }

    // MARK: - Bindings

    // MARK: - Radio engine state bridge
    //
    // The radio engines live in LibraryViewModel+Radio.swift and need to push
    // state onto these private(set) published properties. These helpers keep the
    // `private(set)` contract (only this type mutates playback state) while
    // letting the same-type extension drive it.

    func radioPublish(state: PlaybackState) {
        playbackState = state
        // Tell macOS (and, through it, the widget) what the stream is doing.
        // Without this the system only knew the library track the stream had
        // paused, so it read CrateDigger as paused and sent the media keys to
        // Music instead.
        refreshNowPlayingInfo()
    }

    func radioPublish(currentTime: Double, duration: Double) {
        let lengthArrived = duration != playbackDuration
        playbackCurrentTime = currentTime
        playbackDuration = duration
        guard isStreamActive else { return }
        // A video's length lands after it starts playing; the system's
        // scrubber needs the whole entry again to learn it. A live stream
        // publishes no length, so its moving window is no reason to.
        if lengthArrived, selectedStream?.isLive == false {
            refreshNowPlayingInfo()
        } else {
            updateNowPlayingElapsed()
        }
    }

    private func wirePlaybackBindings() {
        playback.onStateChange = { [weak self] state in
            Task { @MainActor in
                self?.playbackState = state
                self?.handlePlaybackStateChange(state)
                self?.refreshNowPlayingInfo()
            }
        }
        playback.onCurrentIndexChange = { [weak self] index in
            Task { @MainActor in
                guard let self else { return }
                // Before the index moves: the track we are leaving is skipped if
                // it never reached the play threshold.
                self.recordSkipForOutgoingTrack()
                self.playbackCurrentIndex = index
                // A deferred seek belongs to one track; moving on abandons it,
                // or a stranded one could fire the next time that track plays.
                if self.pendingSeekTrackID != self.nowPlayingTrack?.track.id {
                    self.pendingSeekTrackID = nil
                    self.pendingSeekSeconds = nil
                }
                // New track (or repeat-one replay): reset the scrobble state so
                // a re-played track scrobbles again and listened time restarts.
                self.lastScrobbledTrackID = nil
                self.listenedSeconds = 0
                self.lastScrobbleTickTime = nil
                self.countedPlayKey = nil
                // Only now, with the index updated, does `nowPlayingTrack` name
                // the incoming track — see `listeningTrack`.
                self.listeningTrack = self.nowPlayingTrack.map {
                    (ListeningStore.key(for: $0.track.fileURL), $0.track.durationSeconds)
                }
                self.playbackStartTimestamp = Int(Date().timeIntervalSince1970)
                // A track that arrived gaplessly never re-enters `.playing`, so
                // the state handler will not run for it. Anything that had to
                // load is still `.loading` here and reports from there instead.
                if self.playback.state == .playing { self.sendNowPlayingIfNeeded() }
                self.refreshNowPlayingInfo()
                // An end-of-track sleep timer resolves here — the track it was
                // armed against has been replaced.
                self.noteSleepTrackChanged()
                self.savePlaybackSnapshot()
            }
        }
        playback.onTimeChange = { [weak self] current, duration in
            Task { @MainActor in
                self?.playbackCurrentTime = current
                self?.playbackDuration = duration
                self?.clearScrubPreviewIfSeekLanded(current)
                self?.applyPendingSeekIfNeeded()
                self?.checkScrobbleProgress(current: current, duration: duration)
                self?.updateNowPlayingElapsed()
            }
        }
        playback.onError = { [weak self] message in
            Task { @MainActor in
                guard let self else { return }
                // If the failure is a missing/offline file (e.g. auto-advanced
                // into one), show the actionable locate/offline prompt instead
                // of the raw playback error.
                if let i = self.playbackCurrentIndex, i >= 0, i < self.playbackQueue.count,
                   self.presentIfFileMissing(self.playbackQueue[i]) {
                    return
                }
                self.appAlert = .error(
                    title: "Couldn't play this track",
                    message: message
                )
            }
        }
    }

    // MARK: - Managed Library Operations

    var managedLibraryFolderURL: URL? {
        guard let data = prefs.managedLibraryFolderBookmark else { return nil }
        return PreferencesStore.resolveBookmark(data)?.url
    }

    /// Finder drop anywhere on the window: scan the dropped files/folders and
    /// MERGE them into the Prep Crate. Unlike a dig (`handleImport`), a drop
    /// never replaces what's already staged.
    ///
    /// `stamped: false` keeps the scan off the Busy Signals ledger. The demo
    /// seed uses it, for the same reason `loadFolders(isRestore:)` is
    /// unstamped: setup the user never started must not leave a blinking mini.
    func importDroppedURLs(_ urls: [URL], stamped: Bool = true) {
        guard !urls.isEmpty else { return }
        scanGeneration += 1
        let generation = scanGeneration
        scanProgress = ScanProgress(
            folderName: "Scanning dropped items…",
            filesProbed: 0, totalCandidates: nil, isRunning: true
        )
        // A drop never leaves the screen it landed on, so this scan is the
        // one most likely to finish elsewhere and blink its mini.
        let busyJob = stamped ? beginBusyJob(.scan, on: .scan) : nil
        Task { [weak self] in
            guard let self else { return }
            var collected: [LoadedTrack] = []
            for url in urls {
                let scanned = await self.scanner.scanFolder(
                    url,
                    onProgress: self.scanProgressReporter(
                        generation: generation,
                        folderName: url.lastPathComponent,
                        baseProbed: collected.count
                    )
                )
                collected.append(contentsOf: scanned)
            }
            await MainActor.run {
                guard !collected.isEmpty else {
                    self.scanProgress = .idle
                    self.endBusyJob(busyJob, .scan(found: 0))
                    self.appAlert = .error(
                        title: "Nothing to Import",
                        message: "No supported audio files were found in the dropped items."
                    )
                    return
                }
                let staged = self.stageIntoPrepCrate(collected)
                self.selectSource(.prepCrate)
                self.scanProgress = ScanProgress(
                    folderName: nil,
                    filesProbed: staged,
                    totalCandidates: staged,
                    isRunning: false
                )
                // Staged nothing new (every file was already filed) still
                // found what was dropped, so it completed.
                self.endBusyJob(busyJob, .completed)
                self.scanForCleanup()
            }
        }
    }

    private func handleImport(_ tracks: [LoadedTrack]) {
        guard !tracks.isEmpty else {
            selectSource(.prepCrate)
            return
        }
        let tracks = applyingPendingStreamImports(to: tracks)

        let staged = stageIntoPrepCrate(tracks)
        selectSource(.prepCrate)

        // Show a brief success alert in OLED display
        scanProgress = ScanProgress(
            folderName: nil,
            filesProbed: staged,
            totalCandidates: staged,
            isRunning: false
        )
        scanForCleanup()
    }

    /// The one way scanned tracks enter the Prep Crate — a dig, a launch restore
    /// or a Finder drop. Merges (never replaces; "Clear Prep Crate" is the explicit
    /// empty) and skips anything already filed in a crate: staging holds the
    /// records you haven't put away yet, so re-digging a folder — which is exactly
    /// what launch restore does — must not hand back the albums you already filed.
    /// Returns how many tracks actually landed.
    ///
    /// ponytail: matched by file path. With copy-on-import the filed copy sits at
    /// a new path, so an original left behind can still re-stage; committing it
    /// again is harmless (the organiser skips identical content).
    @discardableResult
    private func stageIntoPrepCrate(_ tracks: [LoadedTrack]) -> Int {
        var filed = Set<String>()
        for crate in availableCrates { filed.formUnion(crateMembership(name: crate)) }
        let unfiled = tracks.filter { !filed.contains(TrackStore.key(for: $0.track.fileURL)) }
        ingestArtwork(from: unfiled)
        // First sighting of these files in this library: stamp dateAdded now,
        // because "added" means added here, not the file's creation date.
        let store = currentListeningStore()
        let now = Date()
        for track in unfiled {
            store.statsOrCreate(path: ListeningStore.key(for: track.track.fileURL), now: now)
        }
        persistListeningStore()
        let before = prepCrateTracks.count
        prepCrateTracks = LibraryViewModel.deduplicate(tracks: prepCrateTracks + unfiled)
        return prepCrateTracks.count - before
    }

    /// Empty the Prep Crate — including the saved dig-folder bookmarks, or
    /// launch restore would just rescan them straight back into the crate.
    func clearPrepCrate() {
        prepCrateTracks = []
        prefs.savedLibraryFolderBookmarks = []
        if currentSource == .prepCrate {
            selectSource(.prepCrate)
        }
    }

    // MARK: - Crates Directory URL

    #if DEBUG
    /// `CRATEDIGGER_CRATES_DIR`: a debug run keeps its crates, track store,
    /// listening history and playlists in a folder of its own, so the demo
    /// library the screenshot tour builds never mixes with the real one. See
    /// `installDemoTourIfRequested` in AppDelegate.
    nonisolated static let debugCratesDirectory: URL? = ProcessInfo.processInfo.environment["CRATEDIGGER_CRATES_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
    #endif

    var cratesDirectoryURL: URL {
        let fm = FileManager.default
        #if DEBUG
        if let dir = Self.debugCratesDirectory {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        #endif
        switch libraryLocation {
        case .available(let folder):
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        case .disconnected:
            // The read-only copy, never created here: with no copy yet this lists
            // no crates, where the Application Support fallback below used to
            // stand in an empty library and write a Personal Crate into it.
            return libraryIndexCopy.directory
        case .notChosen:
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let cratesDir = appSupport.appendingPathComponent("CrateDigger").appendingPathComponent("Crates")
            try? fm.createDirectory(at: cratesDir, withIntermediateDirectories: true)
            return cratesDir
        }
    }

    func checkAndPromptForCratesFolder() -> Bool {
        if prefs.cratesIndexFolderBookmark == nil {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.title = "Choose default folder to save Crate Index Files (.cdcrate)"
            panel.prompt = "Choose"
            panel.message = "Choose a default folder to store your Crate library index files. You can save/copy the actual music files to a separate location (like an external drive) later."
            
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let url = panel.url {
                do {
                    let data = try PreferencesStore.makeBookmark(for: url)
                    prefs.cratesIndexFolderBookmark = data
                    refreshAvailableCrates()
                    selectSource(currentSource)
                    return true
                } catch {
                    appAlert = .error(title: "Failed", message: "Could not set Crates folder: \(error.localizedDescription)")
                    return false
                }
            }
        }
        return true
    }

    /// Tracks in the store changed without a crate being saved (the bit depth
    /// backfill). Lands as a tag edit does: the per-crate caches are dropped
    /// so no index keeps the old tracks, and a local source is selected again
    /// in place, which rebuilds `localIndex` and keeps the browser's anchors.
    /// Any other source is left on screen; the local indexes are rebuilt from
    /// the store when one is next selected.
    func trackStoreChangedInPlace() {
        crateTracksCache.removeAll()
        if isLocalSource {
            selectSource(currentSource)
        } else {
            refreshCrateCounts()
        }
    }

    func refreshAvailableCrates() {
        // The set of crates (or the active folder) is changing — drop the caches
        // so stale/renamed/removed crates can't survive. Rare, non-hot path.
        crateTracksCache.removeAll()
        trackStore = nil   // rebuilt lazily for the (possibly new) folder
        artistLookupLibraryTask = nil
        resetListeningStoreCache()
        // Decide where the index is before anything reads it. A library on an
        // unplugged drive loads read-only from the local copy, and none of the
        // first-run writes below may run against it.
        let location = resolveLibraryLocation()
        if location != libraryLocation { libraryLocation = location }
        let disconnected = location.isDisconnected
        let copyDate = disconnected ? libraryIndexCopy.record()?.copiedAt : nil
        if copyDate != libraryCopyDate { libraryCopyDate = copyDate }
        if !disconnected { migrateLegacyCratesIfNeeded() }
        // Pending artwork is cached, not owned: drop sessions whose album has
        // gone away and ones nobody has come back to in a month.
        ArtworkStaging.sweep()
        // First run against a library older than the plays file: give every
        // known track a dateAdded. The track store's own paths are the source,
        // so this does not wait for the index to be built. No-op after the
        // first time, because the guard is "the plays file is empty".
        if !disconnected { backfillListeningStoreIfNeeded(knownPaths: currentTrackStore().allPaths) }
        // A new folder or location means a new profile store (made off the
        // main actor): the copy's while the drive is out, the live one back.
        // The iPod's old picture records are carried into it first, once.
        if !disconnected { migrateArtistPicturesIfNeeded() }
        reloadArtistProfiles()
        // The rule files sit beside the crates, in the copy too.
        refreshSmartCrates()
        let fm = FileManager.default
        let cratesDir = cratesDirectoryURL
        do {
            let contents = try fm.contentsOfDirectory(at: cratesDir, includingPropertiesForKeys: nil)
            let names = contents
                .filter { $0.pathExtension == "cdcrate" }
                .map { $0.deletingPathExtension().lastPathComponent }
            self.availableCrates = orderedCrates(names)

            // Auto-create Personal Crate if none exist. Never while disconnected:
            // that is how an unplugged drive used to become a second, empty library.
            if self.availableCrates.isEmpty, !disconnected {
                createCrate(name: Self.personalCrateName)
                return
            }

            if targetCrateName.isEmpty || !availableCrates.contains(targetCrateName) {
                if availableCrates.contains(Self.personalCrateName) {
                    targetCrateName = Self.personalCrateName
                } else if let first = availableCrates.first {
                    targetCrateName = first
                }
            }

            refreshCrateCounts()
        } catch {
            // Disconnected with no copy yet: no crates, rather than the list from
            // before the drive went.
            if disconnected { availableCrates = [] }
            AppLog.library.warning("Failed to list crates: \(error.localizedDescription)")
        }
    }

    /// Orders crate names by the user's saved manual order (`prefs.savedCrateOrder`);
    /// any crate not in that list (new, renamed, or first run) is appended
    /// alphabetically. Saved names that no longer exist are dropped.
    private func orderedCrates(_ names: [String]) -> [String] {
        let present = Set(names)
        let ordered = prefs.savedCrateOrder.filter { present.contains($0) }
        let extras = names.filter { !ordered.contains($0) }.sorted()
        return ordered + extras
    }

    /// Manual drag-reorder from the Sources sidebar: move `name` to just before
    /// `beforeName` (or to the end when nil), then persist the order.
    func moveCrate(_ name: String, before beforeName: String?) {
        guard name != beforeName else { return }
        var order = availableCrates
        guard let from = order.firstIndex(of: name) else { return }
        order.remove(at: from)
        if let beforeName, let to = order.firstIndex(of: beforeName) {
            order.insert(name, at: to)
        } else {
            order.append(name)
        }
        availableCrates = order
        prefs.savedCrateOrder = order
    }

    /// Returns false (and shows an alert) on an invalid or taken name. Saving an
    /// empty crate over an existing one's file used to wipe its membership, so
    /// a duplicate is refused here, where every caller passes through.
    @discardableResult
    func createCrate(name: String) -> Bool {
        guard !refuseWhileLibraryDisconnected() else { return false }
        switch CrateNameValidator.validate(name, existing: availableCrates) {
        case .invalid(let reason):
            appAlert = .error(title: "Can’t Create Crate", message: reason)
            return false
        case .ok(let safeName):
            if let reason = smartCrateNameClash(safeName) {
                appAlert = .error(title: "Can’t Create Crate", message: reason)
                return false
            }
            // Refreshing after a failed save finds no crate and comes back
            // here for Personal Crate, forever.
            guard saveCrateTracks([], name: safeName) else { return false }
            refreshAvailableCrates()
            return true
        }
    }

    func deleteCrate(name: String) {
        guard !refuseWhileLibraryDisconnected() else { return }
        guard Self.confirmDelete(kind: "Crate", name: name, trackCount: crateTrackCounts[name] ?? 0) else { return }
        let fileURL = cratesDirectoryURL.appendingPathComponent("\(name).cdcrate")
        do {
            try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
        } catch {
            appAlert = .error(title: "Can’t Delete Crate", message: error.localizedDescription)
            return
        }
        refreshAvailableCrates()
        if case .localCrate(let currentName) = currentSource, currentName == name {
            selectSource(.localAll)
        } else {
            // Re-render
            selectSource(currentSource)
        }
    }

    /// Per-crate resolved track lists, keyed by crate name. Avoids re-reading a
    /// crate's membership file and re-resolving it against the shared TrackStore
    /// on repeated source switches. Cleared whenever the store is mutated
    /// (saveCrateTracks) or the folder changes (refreshAvailableCrates), so a
    /// track shared by several crates can't go stale after an edit.
    private var crateTracksCache: [String: [LoadedTrack]] = [:]

    /// The shared, deduplicated track store backing every crate. It lives inside
    /// the crates folder as `library.cdtracks`, so it's rebuilt when that folder
    /// changes. Crates only store membership (paths), not track copies.
    private var trackStore: TrackStore?
    private var trackStoreFolder: URL?

    /// Listening history for the current crates folder. Separate from the track
    /// store on purpose — see ListeningStore.
    var listeningStore: ListeningStore?
    var listeningStoreFolder: URL?
    /// One alert per store, not one per write. `ListeningStore.save()` throws
    /// permanently once the file is unreadable, and this store is written on
    /// every counted play and every skip, so an unlatched alert means a modal
    /// per track while the user holds Next through a folder.
    var listeningSaveFailureAlerted = false

    /// Not private: the +Stats and +Resume extensions read it.
    func currentTrackStore() -> TrackStore {
        let folder = cratesDirectoryURL
        if let store = trackStore, trackStoreFolder?.path == folder.path {
            return store
        }
        let store = TrackStore(fileURL: folder.appendingPathComponent("library.cdtracks"))
        trackStore = store
        trackStoreFolder = folder
        return store
    }

    /// A crate is a membership list of standardized file paths into the store.
    private func crateMembership(name: String) -> [String] {
        readableCrateMembership(name: name) ?? []
    }

    /// nil when the crate's file is gone or does not read, which is not the
    /// same as a crate with nothing in it.
    func readableCrateMembership(name: String) -> [String]? {
        let url = cratesDirectoryURL.appendingPathComponent("\(name).cdcrate")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String].self, from: $0) }
    }

    func loadCrateTracks(name: String) -> [LoadedTrack] {
        if let cached = crateTracksCache[name] { return cached }
        let tracks = currentTrackStore().tracks(paths: crateMembership(name: name))
        crateTracksCache[name] = tracks
        return tracks
    }

    /// Move any artwork bytes embedded in a legacy `.cdlib` into the
    /// content-addressed `ArtworkStore`, so they survive the format change and
    /// cold-launch thumbnails resolve by hash. Write-once by hash. Used by the
    /// migration and by scan import.
    func ingestArtwork(from tracks: [LoadedTrack]) {
        for track in tracks {
            if let art = track.metadata.artwork, !art.data.isEmpty {
                artworkService.ingest(art)
            }
        }
    }

    /// Persist the shared track store, surfacing failures (full disk, unmounted
    /// volume) instead of silently dropping edits while the UI claims success.
    @discardableResult
    func persistTrackStore() -> Bool {
        guard !refuseWhileLibraryDisconnected() else { return false }
        do {
            try currentTrackStore().save()
            return true
        } catch {
            AppLog.library.error("Failed to save track store: \(error.localizedDescription)")
            appAlert = .error(title: "Library Save Failed",
                              message: "Could not write the library index: \(error.localizedDescription)")
            return false
        }
    }

    /// Save a crate's membership (and its tracks into the shared store).
    /// Pass `persistStore: false` inside multi-crate loops and call
    /// `persistTrackStore()` once after — the store write re-encodes every
    /// track it holds, so per-crate saves froze the UI for seconds at 14k tracks.
    @discardableResult
    func saveCrateTracks(_ tracks: [LoadedTrack], name: String, persistStore: Bool = true) -> Bool {
        guard !refuseWhileLibraryDisconnected() else { return false }
        let store = currentTrackStore()
        for track in tracks { store.upsert(track) }
        if persistStore, !persistTrackStore() { return false }
        let paths = tracks.map { TrackStore.key(for: $0.track.fileURL) }
        let url = cratesDirectoryURL.appendingPathComponent("\(name).cdcrate")
        do {
            let data = try JSONEncoder().encode(paths)
            try data.write(to: url, options: .atomic)
        } catch {
            AppLog.library.error("Failed to save crate “\(name)”: \(error.localizedDescription)")
            appAlert = .error(title: "Crate Save Failed",
                              message: "Could not save “\(name)”: \(error.localizedDescription)")
            crateTracksCache.removeAll()
            return false
        }
        // The shared store changed; drop all per-crate caches so crates sharing
        // an edited track re-resolve fresh. Re-resolution is cheap (in-memory).
        crateTracksCache.removeAll()
        return true
    }

    /// One-time migration of legacy per-crate `.cdlib` files (full `LoadedTrack`s
    /// with embedded artwork) into the shared `TrackStore` + `.cdcrate` membership
    /// lists, moving artwork into the `ArtworkStore`. Originals are renamed to
    /// `.cdlib.bak` (not deleted) for recovery — delete the backups once you've
    /// confirmed the migration. Runs synchronously; a large library freezes the
    /// UI briefly on first launch.
    /// ponytail: synchronous decode of the whole library; make it async with a
    /// progress sheet if the first-launch pause is too long.
    private func migrateLegacyCratesIfNeeded() {
        let fm = FileManager.default
        let folder = cratesDirectoryURL
        guard let contents = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let legacy = contents.filter { $0.pathExtension == "cdlib" }
        guard !legacy.isEmpty else { return }

        let store = currentTrackStore()
        for url in legacy {
            let name = url.deletingPathExtension().lastPathComponent
            guard let data = try? Data(contentsOf: url),
                  let tracks = try? JSONDecoder().decode([LoadedTrack].self, from: data) else { continue }
            ingestArtwork(from: tracks)
            for track in tracks { store.upsert(track) }
            let paths = tracks.map { TrackStore.key(for: $0.track.fileURL) }
            let crateURL = folder.appendingPathComponent("\(name).cdcrate")
            if let membership = try? JSONEncoder().encode(paths) {
                try? membership.write(to: crateURL, options: .atomic)
            }
            let backup = url.appendingPathExtension("bak")
            try? fm.removeItem(at: backup)
            try? fm.moveItem(at: url, to: backup)
        }
        try? store.save()
        AppLog.library.info("Migrated \(legacy.count) legacy crate(s) into the shared track store.")
    }

    // MARK: - Drag & Drop Handling

    /// The payload a row hands to the drag session.
    ///
    /// SwiftUI's `.draggable` is per-view and knows nothing about the browser's
    /// selection, so dragging with five tracks selected used to carry only the
    /// row under the pointer. When the dragged row *is* part of a multi-selection,
    /// the whole selection travels with it — Finder's behaviour, and what every
    /// other library app does.
    func dragPayload(forTrack loaded: LoadedTrack) -> String {
        guard selectedTrackIDs.count > 1, selectedTrackIDs.contains(loaded.track.id) else {
            return "track::" + loaded.track.id.uuidString
        }
        return "tracks::" + selectedTrackIDs.map(\.uuidString).joined(separator: ",")
    }

    func dragPayload(forAlbum album: Album) -> String {
        guard selectedAlbumIDs.count > 1, selectedAlbumIDs.contains(album.id) else {
            return "album::" + album.id
        }
        return "albums::" + selectedAlbumIDs.joined(separator: "\u{1}")   // ids can contain commas
    }

    func dragPayload(forArtist artist: Artist) -> String {
        guard selectedArtistIDs.count > 1, selectedArtistIDs.contains(artist.id) else {
            return "artist::" + artist.id
        }
        return "artists::" + selectedArtistIDs.joined(separator: "\u{1}")
    }

    /// Resolve drag payloads to tracks. Each item is "track::<uuid>",
    /// "album::<id>", "artist::<id>" or "facet::<column>::<id>" — or the
    /// plural form carrying a whole multi-selection. Album/artist drops expand to all their tracks (in index
    /// order).
    func tracksForDragItems(_ items: [String]) -> [LoadedTrack] {
        var tracks: [LoadedTrack] = []
        for item in items {
            // A value-column row: "facet::<column>::<id>", resolved through the
            // cascade so a dragged genre carries the tracks the column showed.
            if item.hasPrefix("facet::") {
                let body = item.dropFirst("facet::".count)
                if let sep = body.range(of: "::"), let column = Int(body[..<sep.lowerBound]) {
                    tracks.append(contentsOf: self.tracks(under: column, id: String(body[sep.upperBound...])))
                }
                continue
            }
            if item.hasPrefix("tracks::") {
                let ids = String(item.dropFirst("tracks::".count)).split(separator: ",")
                let wanted = Set(ids.compactMap { UUID(uuidString: String($0)) })
                // Index order, not selection order: a dropped batch should land
                // in the order it was shown, not the order it was clicked.
                tracks.append(contentsOf: index.allTracks.filter { wanted.contains($0.track.id) })
            } else if item.hasPrefix("albums::") {
                let ids = Set(String(item.dropFirst("albums::".count)).split(separator: "\u{1}").map(String.init))
                tracks.append(contentsOf: index.artists.flatMap(\.albums)
                    .filter { ids.contains($0.id) }.flatMap(\.tracks))
            } else if item.hasPrefix("artists::") {
                let ids = Set(String(item.dropFirst("artists::".count)).split(separator: "\u{1}").map(String.init))
                tracks.append(contentsOf: index.artists.filter { ids.contains($0.id) }
                    .flatMap { $0.albums.flatMap(\.tracks) })
            } else if item.hasPrefix("track::") {
                let uuidString = String(item.dropFirst("track::".count))
                if let uuid = UUID(uuidString: uuidString),
                   let track = index.allTracks.first(where: { $0.track.id == uuid }) {
                    tracks.append(track)
                }
            } else if item.hasPrefix("album::") {
                let albumID = String(item.dropFirst("album::".count))
                if let album = index.artists.flatMap({ $0.albums }).first(where: { $0.id == albumID }) {
                    tracks.append(contentsOf: album.tracks)
                }
            } else if item.hasPrefix("artist::") {
                let artistID = String(item.dropFirst("artist::".count))
                if let artist = index.artists.first(where: { $0.id == artistID }) {
                    tracks.append(contentsOf: artist.albums.flatMap { $0.tracks })
                }
            }
        }
        return tracks
    }

    func addItemsToCrate(_ items: [String], crateName: String) {
        let tracksToAdd = tracksForDragItems(items)
        guard !tracksToAdd.isEmpty else { return }
        // Copy-on-import only fires when files enter the library — i.e. committing
        // staged tracks OUT of the Prep Crate. Adding between existing crates (or
        // from All Records) is a reference-only move: the files are already indexed,
        // so a WAV you converted or an SFX you're auditioning isn't duplicated.
        let fromPrepCrate = { if case .prepCrate = currentSource { return true } else { return false } }()
        importTracksIntoCrate(tracksToAdd, crateName: crateName,
                              treatAsImport: fromPrepCrate, fromPrepCrate: fromPrepCrate)
    }

    /// Append dragged tracks/albums/artists to an M3U playlist.
    func addItemsToPlaylist(_ items: [String], playlistName: String) {
        addTracksToPlaylist(tracksForDragItems(items), playlistName: playlistName)
    }

    /// Append tracks to an M3U playlist, skipping paths already in it (see
    /// `Playlist.appending`). The one writer behind both the sidebar drop and
    /// the context menu's Add to Playlist.
    func addTracksToPlaylist(_ tracks: [LoadedTrack], playlistName: String) {
        guard var playlist = playlists.first(where: { $0.name == playlistName }) else { return }
        let updated = Playlist.appending(tracks.map(\.track.fileURL), to: playlist.trackURLs)
        let added = updated.count - playlist.trackURLs.count
        guard added > 0 else {
            if !tracks.isEmpty { showOLEDNotice("ALREADY IN \(playlistName.uppercased())") }
            return
        }

        playlist.trackURLs = updated
        do {
            try playlistService.savePlaylist(playlist)
        } catch {
            appAlert = .error(title: "Couldn’t Add to Playlist", message: error.localizedDescription)
            return
        }
        playlists = playlistService.listPlaylists()
        if case .playlist(let currentName) = currentSource, currentName == playlistName {
            selectPlaylist(name: playlistName)
        }
        showOLEDNotice("ADDED \(added) TO \(playlistName.uppercased())")
    }

    /// Context menu's "New Playlist…": ask for a name, create the playlist,
    /// then add `tracks` to it. `createPlaylist` alerts on a bad or taken name.
    func promptNewPlaylist(adding tracks: [LoadedTrack]) {
        let alert = NSAlert()
        alert.messageText = "New Playlist"
        let count = tracks.count == 1 ? "1 track" : "\(tracks.count) tracks"
        alert.informativeText = "The new playlist starts with the \(count) you chose."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Playlist Name"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let before = Set(playlists.map(\.name))
        guard createPlaylist(name: field.stringValue),
              let created = playlists.first(where: { !before.contains($0.name) })
        else { return }
        addTracksToPlaylist(tracks, playlistName: created.name)
    }

    // MARK: - Album removal

    /// Remove an album's tracks from a single crate (matched by file path).
    /// Files on disk are untouched.
    func removeAlbumFromCrate(_ album: Album, crateName: String) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let paths = Set(album.tracks.map { $0.track.fileURL.standardizedFileURL.path })
        var tracks = loadCrateTracks(name: crateName)
        let before = tracks.count
        tracks.removeAll { paths.contains($0.track.fileURL.standardizedFileURL.path) }
        guard tracks.count != before else { return }
        guard saveCrateTracks(tracks, name: crateName) else { return }
        refreshCrateCounts()
        selectSource(currentSource)
        appAlert = .info(title: "Removed from Crate", message: "“\(album.title)” removed from \(crateName).")
    }

    /// Remove all of an artist's tracks from a single crate (matched by file path).
    /// Files on disk are untouched.
    func removeArtistFromCrate(_ artist: Artist, crateName: String) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let paths = Set(artist.albums.flatMap { $0.tracks }.map { $0.track.fileURL.standardizedFileURL.path })
        var tracks = loadCrateTracks(name: crateName)
        let before = tracks.count
        tracks.removeAll { paths.contains($0.track.fileURL.standardizedFileURL.path) }
        guard tracks.count != before else { return }
        guard saveCrateTracks(tracks, name: crateName) else { return }
        refreshCrateCounts()
        selectSource(currentSource)
        appAlert = .info(title: "Removed from Crate", message: "“\(artist.name)” removed from \(crateName).")
    }

    // MARK: - Single-track removal (track context menu)

    /// Move tracks from the crate currently being viewed into `target`: add the
    /// references to `target`, then drop them from the source crate. Membership-only
    /// — never copies files on disk, even when copy-on-import is enabled, because the
    /// files already exist wherever they live; only the crate pointers change.
    func moveTracksToCrate(_ tracks: [LoadedTrack], toCrate target: String) {
        guard case .localCrate(let source) = currentSource, source != target else { return }
        guard !tracks.isEmpty else { return }
        guard !refuseWhileLibraryDisconnected() else { return }
        let paths = Set(tracks.map { $0.track.fileURL.standardizedFileURL.path })

        // Add references to the target crate (dedup keeps it idempotent).
        // Only remove from the source once the target save actually succeeded —
        // otherwise a full/unmounted volume silently drops the tracks from both.
        var dest = loadCrateTracks(name: target)
        dest.append(contentsOf: tracks)
        guard saveCrateTracks(LibraryViewModel.deduplicate(tracks: dest), name: target) else { return }

        // Remove the same references from the source crate.
        var src = loadCrateTracks(name: source)
        src.removeAll { paths.contains($0.track.fileURL.standardizedFileURL.path) }
        let removed = saveCrateTracks(src, name: source)

        refreshCrateCounts()
        selectSource(currentSource)
        guard removed else { return }
        appAlert = .info(title: "Moved to Crate",
                         message: "Moved \(tracks.count) \(tracks.count == 1 ? "track" : "tracks") from “\(source)” to “\(target).”")
    }

    func removeTrackFromCrate(_ track: LoadedTrack, crateName: String) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let path = track.track.fileURL.standardizedFileURL.path
        var tracks = loadCrateTracks(name: crateName)
        let before = tracks.count
        tracks.removeAll { $0.track.fileURL.standardizedFileURL.path == path }
        guard tracks.count != before else { return }
        guard saveCrateTracks(tracks, name: crateName) else { return }
        refreshCrateCounts()
        selectSource(currentSource)
        appAlert = .info(title: "Removed from Crate", message: "“\(track.track.title)” removed from \(crateName).")
    }

    /// Ask how to remove a single track from the whole library: unload (keep the
    /// file) or move it to the Trash.
    func promptRemoveTrackFromLibrary(_ track: LoadedTrack) {
        let alert = NSAlert()
        alert.messageText = "Remove “\(track.track.title)”?"
        alert.informativeText = """
        Unload removes it from the library and all crates but leaves the file on disk.
        Move to Trash deletes the underlying audio file.
        """
        alert.addButton(withTitle: "Unload")          // .alertFirstButtonReturn
        alert.addButton(withTitle: "Move to Trash")   // .alertSecondButtonReturn
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:  unloadTrackFromLibrary(track)
        case .alertSecondButtonReturn: trashTrackFile(track)
        default: break
        }
    }

    /// Drop a track from the in-memory library and every crate; keep the file.
    func unloadTrackFromLibrary(_ track: LoadedTrack) {
        guard !refuseWhileLibraryDisconnected() else { return }
        guard purgeTracksFromLibraryState(paths: [track.track.fileURL.standardizedFileURL.path]) else { return }
        appAlert = .info(
            title: "Removed",
            message: "“\(track.track.title)” removed from the library. The file was left on disk."
        )
    }

    /// Move a track's file to the Trash, then drop it from library + crates.
    func trashTrackFile(_ track: LoadedTrack) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let cleanup = LibraryCleanupService()
        do {
            try cleanup.deleteTracks([track], useTrash: true)
            guard purgeTracksFromLibraryState(paths: [track.track.fileURL.standardizedFileURL.path]) else { return }
            appAlert = .info(title: "Moved to Trash", message: "“\(track.track.title)” moved to the Trash.")
        } catch {
            appAlert = .error(title: "Trash Failed", message: error.localizedDescription)
        }
    }

    /// Ask how to remove an album from the whole library: unload (keep files),
    /// move the files elsewhere, or move them to the Trash.
    func promptRemoveAlbumFromLibrary(_ album: Album) {
        let alert = NSAlert()
        alert.messageText = "Remove “\(album.title)”?"
        alert.informativeText = """
        Unload removes it from the library and all crates but leaves the files on disk.
        Move… relocates the files to a folder you choose.
        Move to Trash deletes the underlying audio files.
        """
        alert.addButton(withTitle: "Unload")          // .alertFirstButtonReturn
        alert.addButton(withTitle: "Move…")           // .alertSecondButtonReturn
        alert.addButton(withTitle: "Move to Trash")   // .alertThirdButtonReturn
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:  unloadAlbumFromLibrary(album)
        case .alertSecondButtonReturn: moveAlbumFiles(album)
        case .alertThirdButtonReturn:  trashAlbumFiles(album)
        default: break
        }
    }

    /// Drop an album from the in-memory library and every crate; keep the files.
    func unloadAlbumFromLibrary(_ album: Album) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let paths = Set(album.tracks.map { $0.track.fileURL.standardizedFileURL.path })
        guard purgeTracksFromLibraryState(paths: paths) else { return }
        appAlert = .info(
            title: "Removed",
            message: "“\(album.title)” removed from the library. Files were left on disk."
        )
    }

    /// Move an album's files to the Trash, then drop from library + crates
    /// whatever really went.
    func trashAlbumFiles(_ album: Album) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let outcome = LibraryCleanupService().trashTracks(album.tracks)
        let gone = outcome.trashed + outcome.alreadyGone
        let paths = Set(gone.map { $0.track.fileURL.standardizedFileURL.path })
        if !paths.isEmpty, !purgeTracksFromLibraryState(paths: paths) { return }
        let problems = trashProblems(outcome)
        let count = "\(gone.count) of \(album.tracks.count) track\(album.tracks.count == 1 ? "" : "s")"
        if problems.isEmpty {
            appAlert = .info(title: "Moved to Trash", message: "“\(album.title)” (\(count)) moved to the Trash.")
        } else {
            appAlert = .error(title: "Some Files Were Not Moved",
                              message: (["“\(album.title)”: \(count) moved to the Trash."] + listing(problems))
                                .joined(separator: "\n"))
        }
    }

    /// Prompt for a destination folder and move the album's files there,
    /// rewriting the stored paths in the library and every crate.
    func moveAlbumFiles(_ album: Album) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Move “\(album.title)” to…"
        panel.prompt = "Move Here"
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let tracks = album.tracks
        let title = album.title
        scanProgress = ScanProgress(folderName: "Moving “\(title)”…", filesProbed: 0, totalCandidates: tracks.count, isRunning: true)

        Task { [weak self] in
            guard let self else { return }
            let result = await LibraryOrganizerService().organizeReportingFailures(
                tracks: tracks,
                destinationFolder: dest,
                copyOnly: false,
                organiseByAlbumArtist: self.prefs.organiseByAlbumArtist
            ) { count, total in
                Task { @MainActor in
                    self.scanProgress = ScanProgress(folderName: "Moving “\(title)”…", filesProbed: count, totalCandidates: total, isRunning: true)
                }
            }
            await MainActor.run {
                self.scanProgress = .idle
                // The result holds every input track in input order, moved or
                // not, so map each old path to where its track is now.
                var byOldPath: [String: LoadedTrack] = [:]
                for (old, new) in zip(tracks, result.tracks) {
                    byOldPath[old.track.fileURL.standardizedFileURL.path] = new
                }
                guard self.rewriteTrackPaths(byOldPath) else { return }
                if result.failures.isEmpty {
                    self.appAlert = .info(title: "Album Moved", message: "“\(title)” moved to \(dest.path).")
                } else {
                    self.appAlert = .error(
                        title: "Album Moved (with issues)",
                        message: "\(result.failures.count) file(s) stayed where they were. Check permissions and free space at the destination, then move the album again.\n"
                            + result.failures.prefix(5).joined(separator: "\n"))
                }
            }
        }
    }

    /// Remove tracks (matched by file path) from the local index, prep crate,
    /// and every saved crate. Does NOT touch files on disk. Returns false when
    /// the index could not be saved.
    @discardableResult
    func purgeTracksFromLibraryState(paths: Set<String>) -> Bool {
        let remaining = localIndex.allTracks.filter {
            !paths.contains($0.track.fileURL.standardizedFileURL.path)
        }
        localIndex = buildIndex(remaining)
        prepCrateTracks.removeAll { paths.contains($0.track.fileURL.standardizedFileURL.path) }
        // Purged tracks leave the shared store too, or it grows dead entries
        // forever. One store write for the whole purge, not one per crate.
        let store = currentTrackStore()
        let plays = currentListeningStore()
        for path in paths {
            store.remove(path: path)
            plays.remove(path: path)
        }
        var saved = true
        for crateName in availableCrates {
            var tracks = loadCrateTracks(name: crateName)
            let before = tracks.count
            tracks.removeAll { paths.contains($0.track.fileURL.standardizedFileURL.path) }
            if tracks.count != before, !saveCrateTracks(tracks, name: crateName, persistStore: false) {
                saved = false
            }
        }
        if !persistTrackStore() { saved = false }
        persistListeningStore()
        refreshCrateCounts()
        selectSource(currentSource)
        return saved
    }

    /// Rewrite stored file paths (old path → relocated track) across the local
    /// index, prep crate, and every crate after files are moved on disk. Returns
    /// false when the index could not be saved.
    @discardableResult
    private func rewriteTrackPaths(_ byOldPath: [String: LoadedTrack]) -> Bool {
        let newLocal = localIndex.allTracks.map {
            byOldPath[$0.track.fileURL.standardizedFileURL.path] ?? $0
        }
        localIndex = buildIndex(newLocal)
        prepCrateTracks = prepCrateTracks.map {
            byOldPath[$0.track.fileURL.standardizedFileURL.path] ?? $0
        }
        // One store write total — per-crate saves re-encode the whole store and
        // froze the UI for seconds on a library move.
        let store = currentTrackStore()
        for new in byOldPath.values { store.upsert(new) }
        // Carry listening history and any download link across the same
        // moves: this mover has no other choke point in common with
        // updateTrackURLsInIndex, so both live here instead.
        var movedKeys: [String: String] = [:]
        for (oldPath, new) in byOldPath {
            let newKey = TrackStore.key(for: new.track.fileURL)
            if oldPath != newKey { movedKeys[oldPath] = newKey }
        }
        currentListeningStore().repoint(pairs: movedKeys)
        persistListeningStore()
        // Skip the loop entirely when nothing downloaded is in play: each
        // iteration decodes the whole stream list before it can find out it
        // has no download to repoint.
        if streams.contains(where: { $0.downloadedPath != nil }) {
            for (old, new) in movedKeys { streams = streamStore.repointDownload(from: old, to: new) }
        }
        var saved = followMovedFiles(movedKeys)
        for crateName in availableCrates {
            var tracks = loadCrateTracks(name: crateName)
            var modified = false
            for i in tracks.indices {
                if let new = byOldPath[tracks[i].track.fileURL.standardizedFileURL.path] {
                    tracks[i] = new
                    modified = true
                }
            }
            if modified, !saveCrateTracks(tracks, name: crateName, persistStore: false) { saved = false }
        }
        // The dead old keys go last: each save clears the crate cache, so the
        // next crate resolves its old paths through the store. They stay if a
        // crate still names them.
        if saved {
            let newKeys = Set(byOldPath.values.map { TrackStore.key(for: $0.track.fileURL) })
            for oldPath in byOldPath.keys where !newKeys.contains(oldPath) { store.remove(path: oldPath) }
        }
        if !persistTrackStore() { saved = false }
        refreshCrateCounts()
        selectSource(currentSource)
        return saved
    }

    func addURLsToCrate(_ urls: [URL], crateName: String) {
        // Before the scan, not only in importTracksIntoCrate at its end: a
        // refusal after scanning a whole folder would waste the wait.
        guard !refuseWhileLibraryDisconnected() else { return }
        // Scan files dropped from Finder
        scanGeneration += 1
        let generation = scanGeneration
        scanProgress = ScanProgress(folderName: "Scanning dropped files...", filesProbed: 0, totalCandidates: nil, isRunning: true)
        let busyJob = beginBusyJob(.scan, on: .scan)

        Task { [weak self] in
            guard let self else { return }
            var collected: [LoadedTrack] = []
            for url in urls {
                let scanned = await self.scanner.scanFolder(
                    url,
                    onProgress: self.scanProgressReporter(
                        generation: generation,
                        folderName: "Scanning dropped files...",
                        baseProbed: collected.count
                    )
                )
                collected.append(contentsOf: scanned)
            }
            
            let deduplicated = LibraryViewModel.deduplicate(tracks: collected)
            
            await MainActor.run {
                self.scanProgress = .idle
                // The scan ends here; the copy into the library that may
                // follow is unstamped housekeeping on the same channel.
                self.endBusyJob(busyJob, .scan(found: deduplicated.count))
                // Files dropped from Finder are genuinely new to the app, so this is
                // a real import — honor copy-on-import.
                //
                // Through `applyingPendingStreamImports` first: this is the path
                // `addDownloadToCrate` files a downloaded stream through, and the
                // scanner cannot know its chapter markers or the tags yt-dlp left
                // blank. A plain Finder drop has no pending entries and passes
                // through untouched.
                let tracks = self.applyingPendingStreamImports(to: deduplicated)
                self.importTracksIntoCrate(tracks, crateName: crateName,
                                           treatAsImport: true, fromPrepCrate: false)
            }
        }
    }

    /// - Parameter treatAsImport: whether these tracks are *entering* the library
    ///   (Prep-Crate commit or a fresh Finder drop). Only then does copy-on-import
    ///   apply; reference-only crate moves pass `false` so nothing is duplicated.
    /// - Parameter fromPrepCrate: whether these tracks are being filed *out of*
    ///   staging — which decides both the staging cleanup and where we land after.
    ///   A Finder drop straight onto a crate is an import but not a prep commit.
    private func importTracksIntoCrate(_ tracks: [LoadedTrack], crateName: String,
                                       treatAsImport: Bool, fromPrepCrate: Bool) {
        guard !refuseWhileLibraryDisconnected() else { return }
        beginImportStatus(count: tracks.count, crateName: crateName)
        let copyEnabled = prefs.copyOnImport && treatAsImport
        let libraryFolderURL = managedLibraryFolderURL
        
        if copyEnabled, let destURL = libraryFolderURL {
            // Copy files to the library folder in background
            scanProgress = ScanProgress(folderName: "Copying to library...", filesProbed: 0, totalCandidates: tracks.count, isRunning: true)
            
            Task { [weak self] in
                guard let self else { return }
                let movesOriginals = self.prefs.deleteOriginalsAfterCopy
                let result = await LibraryOrganizerService().organizeReportingFailures(
                    tracks: tracks,
                    destinationFolder: destURL,
                    copyOnly: !movesOriginals,
                    organiseByAlbumArtist: self.prefs.organiseByAlbumArtist
                ) { [weak self] count, total in
                    Task { @MainActor in
                        self?.scanProgress = ScanProgress(
                            folderName: "Copying to library...",
                            filesProbed: count,
                            totalCandidates: total,
                            isRunning: true
                        )
                    }
                }

                await MainActor.run {
                    self.finishCopyOnImport(tracks, result: result, into: destURL,
                                            crateName: crateName, fromPrepCrate: fromPrepCrate,
                                            movedOriginals: movesOriginals)
                }
            }
        } else {
            // Index files in place
            let saved = appendTracksToCrateFile(tracks, crateName: crateName)
            if saved, fromPrepCrate {
                removeCommittedFromPrepCrate(tracks)
            }
            revealAfterCommit(tracks, crateName: crateName, fromPrepCrate: fromPrepCrate)
            finishImportStatus(count: saved ? tracks.count : 0, crateName: crateName)
        }
    }

    /// Repoint whatever the copy moved, file what landed, then report what
    /// didn't. A track that failed is not filed, and stays staged.
    private func finishCopyOnImport(_ tracks: [LoadedTrack], result: LibraryOrganizerService.OrganizeResult,
                                    into libraryFolder: URL, crateName: String,
                                    fromPrepCrate: Bool, movedOriginals: Bool) {
        let stranded: Set<UUID> = result.failures.isEmpty
            ? []
            : FolderContainment.leftOutside(tracks, after: result.tracks, into: libraryFolder)
        var filed = result.tracks.filter { !stranded.contains($0.track.id) }
        let committed = tracks.filter { !stranded.contains($0.track.id) }

        // Anything keyed by path (listening history, a Downloads link) has to
        // follow, the same as every other mover.
        if movedOriginals {
            // The originals are gone, so staged and filed references follow
            // too, even if filing into this crate fails below.
            var byOldPath: [String: LoadedTrack] = [:]
            for (old, new) in zip(tracks, result.tracks) where old.track.fileURL != new.track.fileURL {
                let oldKey = TrackStore.key(for: old.track.fileURL)
                // The library's own record keeps its id and markers.
                let record = currentTrackStore().track(path: oldKey) ?? old
                byOldPath[oldKey] = LoadedTrack(track: record.track.withFileURL(new.track.fileURL),
                                                metadata: record.metadata,
                                                recordMarkers: record.recordMarkers)
            }
            if !byOldPath.isEmpty { rewriteTrackPaths(byOldPath) }
            // File that same record, or the fresh scan would replace it.
            let records = Dictionary(byOldPath.values.map { (TrackStore.key(for: $0.track.fileURL), $0) },
                                     uniquingKeysWith: { first, _ in first })
            filed = filed.map { records[TrackStore.key(for: $0.track.fileURL)] ?? $0 }
        } else {
            repointDownloadRelatedState(from: tracks, to: result.tracks)
        }

        let saved = filed.isEmpty || appendTracksToCrateFile(filed, crateName: crateName)
        if saved, fromPrepCrate {
            // Both forms: a moved original has already been repointed in staging.
            removeCommittedFromPrepCrate(committed + filed)
        }
        revealAfterCommit(filed, crateName: crateName, fromPrepCrate: fromPrepCrate)
        finishImportStatus(count: saved ? filed.count : 0, crateName: crateName)

        // A failed crate save has its own alert, which must not be covered.
        guard saved, !result.failures.isEmpty else { return }
        var message = "\(result.failures.count) file(s) could not be organised into the Music Folder. Check that they are readable and the folder has room, then add them again."
        if !stranded.isEmpty {
            message += fromPrepCrate
                ? " Those left behind are still in the Prep Crate."
                : " Those left behind were not added to “\(crateName)”."
        }
        appAlert = .error(title: "Copy Failed",
                          message: message + "\n" + result.failures.prefix(5).joined(separator: "\n"))
    }

    /// Carry listening history and a Downloads link across a copy-on-import
    /// move. `old` and `updated` are paired by track id (stable across
    /// `withFileURL`, the same key `updateTrackURLsInIndex` matches on)
    /// rather than by array position, so a future change to the organizer
    /// that reorders or drops entries cannot cross-wire one track's history
    /// onto another's new path.
    private func repointDownloadRelatedState(from old: [LoadedTrack], to updated: [LoadedTrack]) {
        let byID = Dictionary(old.map { ($0.track.id, $0) }, uniquingKeysWith: { a, _ in a })
        var movedKeys: [String: String] = [:]
        for new in updated {
            guard let original = byID[new.track.id] else { continue }
            let oldKey = TrackStore.key(for: original.track.fileURL)
            let newKey = TrackStore.key(for: new.track.fileURL)
            if oldKey != newKey { movedKeys[oldKey] = newKey }
        }
        guard !movedKeys.isEmpty else { return }
        currentListeningStore().repoint(pairs: movedKeys)
        persistListeningStore()
        // Skip the loop entirely when nothing downloaded is in play: each
        // iteration decodes the whole stream list before it can find out it
        // has no download to repoint.
        if streams.contains(where: { $0.downloadedPath != nil }) {
            for (old, new) in movedKeys { streams = streamStore.repointDownload(from: old, to: new) }
        }
        followMovedFiles(movedKeys)
    }

    /// Committing staged tracks files them OUT of the Prep Crate — once an album
    /// lands in a crate it shouldn't sit in staging inviting a second (duplicate)
    /// commit. In-memory only, but it sticks across launches: `stageIntoPrepCrate`
    /// skips anything a crate already holds, so the restore rescan can't re-stage
    /// what you filed.
    private func removeCommittedFromPrepCrate(_ tracks: [LoadedTrack]) {
        let committed = Set(tracks.map { $0.track.fileURL.standardizedFileURL.path })
        prepCrateTracks.removeAll { committed.contains($0.track.fileURL.standardizedFileURL.path) }
    }

    /// Switch the OLED to SCAN and show an "adding" status while tracks are added
    /// to a crate. Remembers the prior view so `finishImportStatus` can restore it.
    private func beginImportStatus(count: Int, crateName: String) {
        if oledView != .scan { importStatusReturnOLED = oledView }
        oledView = .scan
        scanProgress = ScanProgress(folderName: "Adding → \(crateName)", filesProbed: 0,
                                    totalCandidates: count, isRunning: true)
    }

    /// Show a brief "added" confirmation on the SCAN OLED, then restore the prior
    /// view after a short delay.
    private func finishImportStatus(count: Int, crateName: String) {
        scanProgress = ScanProgress(folderName: "Added \(count) → \(crateName)", filesProbed: count,
                                    totalCandidates: count, isRunning: false)
        let revertTo = importStatusReturnOLED ?? .nowPlaying
        importStatusReturnOLED = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard let self else { return }
            if self.oledView == .scan { self.oledView = revertTo }
            if !self.scanProgress.isRunning { self.scanProgress = .idle }
        }
    }

    /// Returns whether the crate save actually landed — callers that clean up
    /// staging afterwards must not do so on a failed save.
    @discardableResult
    private func appendTracksToCrateFile(_ newTracks: [LoadedTrack], crateName: String) -> Bool {
        var existing = loadCrateTracks(name: crateName)
        existing.append(contentsOf: newTracks)
        let merged = LibraryViewModel.deduplicate(tracks: existing)
        return saveCrateTracks(merged, name: crateName)
    }

    /// Where to land after a commit. Filing a backlog out of the Prep Crate is a
    /// repeated action — jumping to the destination after every album means
    /// navigating back for the next one — so we stay put while anything is still
    /// staged, and only follow the records into the crate once staging is empty.
    /// Any other add still lands in the destination and reveals the album, so it
    /// isn't a silent off-screen mutation.
    private func revealAfterCommit(_ tracks: [LoadedTrack], crateName: String, fromPrepCrate: Bool) {
        if fromPrepCrate, !prepCrateTracks.isEmpty {
            selectSource(.prepCrate)
            return
        }
        // selectSource rebuilds `index` from the crate and resets selection to the
        // first album — so we set our reveal target *after* it.
        selectSource(.localCrate(name: crateName))
        revealAlbum(containingTrackID: tracks.last?.track.id)
    }

    /// Select and scroll-reveal the album containing `trackID` in the current
    /// `index`. No-op if the track isn't found.
    private func revealAlbum(containingTrackID trackID: UUID?) {
        guard let trackID, let loaded = browsedIndex.allTracks.first(where: { $0.track.id == trackID }) else { return }
        revealTrack(loaded)
    }

    /// Returns false when a crate, the index or a playlist could not be saved.
    @discardableResult
    func updateTrackURLInIndex(oldURL: URL, newTrack: LoadedTrack) -> Bool {
        // When a track's file path changes (tag edit + auto-organise), the
        // shared funnel updates the Prep Crate and every crate that references
        // it, then drops the stale store key.
        let oldKey = TrackStore.key(for: oldURL)
        let newKey = TrackStore.key(for: newTrack.track.fileURL)
        var followed = true
        if oldKey != newKey {
            // History is keyed by path, so a retag that moves the file has to
            // carry it or the user silently loses their play counts.
            currentListeningStore().repoint(from: oldKey, to: newKey)
            persistListeningStore()
            streams = streamStore.repointDownload(from: oldKey, to: newKey)
            followed = followMovedFiles([oldKey: newKey])
            // A track in a playlist and no crate is only remembered here.
            let store = currentTrackStore()
            if store.track(path: oldKey) != nil { store.upsert(newTrack) }
        }
        let saved = replaceTrackEverywhere(matchingPath: oldURL.path, with: newTrack)
        return saved && followed
    }

    /// Batch variant of `updateTrackURLInIndex`: repoint many tracks in one pass,
    /// loading + saving each crate at most once. Matches by stable track id (the
    /// relocated tracks keep their id via `withFileURL`), so a whole moved folder
    /// re-attaches without rewriting every crate per file. Returns false when a
    /// crate, the index or a playlist could not be saved.
    @discardableResult
    func updateTrackURLsInIndex(_ newTracks: [LoadedTrack]) -> Bool {
        guard !newTracks.isEmpty else { return true }
        let byID = Dictionary(newTracks.map { ($0.track.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Where each moved track was, as old path to new path.
        var movedKeys: [String: String] = [:]
        var seenIDs = Set<UUID>()
        func noteMove(from old: LoadedTrack) {
            guard let replacement = byID[old.track.id] else { return }
            seenIDs.insert(old.track.id)
            let oldKey = TrackStore.key(for: old.track.fileURL)
            let newKey = TrackStore.key(for: replacement.track.fileURL)
            if oldKey != newKey { movedKeys[oldKey] = newKey }
        }
        // The staging area holds tracks too — leaving it stale points staged
        // entries at pre-move paths (unplayable until rescan).
        for i in prepCrateTracks.indices {
            if let replacement = byID[prepCrateTracks[i].track.id] {
                noteMove(from: prepCrateTracks[i])
                prepCrateTracks[i] = replacement
            }
        }
        let store = currentTrackStore()
        var staleKeys = Set<String>()
        var saved = true
        for crateName in availableCrates {
            var tracks = loadCrateTracks(name: crateName)
            var modified = false
            for i in 0..<tracks.count {
                if let replacement = byID[tracks[i].track.id] {
                    let oldKey = TrackStore.key(for: tracks[i].track.fileURL)
                    if oldKey != TrackStore.key(for: replacement.track.fileURL) { staleKeys.insert(oldKey) }
                    noteMove(from: tracks[i])
                    tracks[i] = replacement
                    modified = true
                }
            }
            if modified, !saveCrateTracks(tracks, name: crateName, persistStore: false) { saved = false }
        }
        // A track that no crate and not the Prep Crate holds (a playlist or
        // the queue may) is only remembered by the store.
        for old in store.allTracks where !seenIDs.contains(old.track.id) {
            guard let replacement = byID[old.track.id],
                  TrackStore.key(for: old.track.fileURL) != TrackStore.key(for: replacement.track.fileURL)
            else { continue }
            let oldKey = TrackStore.key(for: old.track.fileURL)
            movedKeys[oldKey] = TrackStore.key(for: replacement.track.fileURL)
            staleKeys.insert(oldKey)
            store.upsert(replacement)
        }
        // Drop dead old-path keys, then persist the store once for the batch.
        // They stay if a crate still names them.
        if saved {
            let liveKeys = Set(newTracks.map { TrackStore.key(for: $0.track.fileURL) })
            for key in staleKeys.subtracting(liveKeys) { store.remove(path: key) }
        }
        if !persistTrackStore() { saved = false }

        // Carry listening history across the same moves, so a relocated folder
        // keeps its play counts. One save for the whole batch. Order-independent
        // repoint: liveKeys is deliberately not used as a filter here (unlike
        // the track-store cleanup above) because repoint is a merge, not a
        // delete, and filtering by liveKeys can cross-wire history on a swap
        // (one track's new path is another track's old path).
        currentListeningStore().repoint(pairs: movedKeys)
        persistListeningStore()
        // Skip the loop entirely when nothing downloaded is in play: each
        // iteration decodes the whole stream list before it can find out it
        // has no download to repoint.
        if streams.contains(where: { $0.downloadedPath != nil }) {
            for (old, new) in movedKeys { streams = streamStore.repointDownload(from: old, to: new) }
        }
        if !followMovedFiles(movedKeys) { saved = false }
        selectSource(currentSource)
        return saved
    }

    func moveLibrary() {
        guard !refuseWhileLibraryDisconnected() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose new location for Music Library"
        panel.prompt = "Choose"

        guard panel.runModal() == .OK, let newURL = panel.url else { return }

        guard let currentURL = managedLibraryFolderURL else {
            do {
                let data = try PreferencesStore.makeBookmark(for: newURL)
                prefs.managedLibraryFolderBookmark = data
                NotificationCenter.default.post(name: NSNotification.Name("CrateDiggerLibraryFolderChanged"), object: newURL)
                appAlert = .error(title: "Library Set", message: "Library folder set to: \(newURL.path)")
            } catch {
                appAlert = .error(title: "Failed", message: "Could not set library: \(error.localizedDescription)")
            }
            return
        }

        if currentURL.standardizedFileURL.path == newURL.standardizedFileURL.path {
            appAlert = .error(title: "Same Folder", message: "The chosen folder is the same as the current library folder.")
            return
        }

        scanProgress = ScanProgress(folderName: "Moving library files...", filesProbed: 0, totalCandidates: nil, isRunning: true)

        Task { [weak self] in
            guard let self else { return }
            // Find all tracks across all crates that are inside the current library folder
            var allTracksInLib: [LoadedTrack] = []
            for name in self.availableCrates {
                allTracksInLib.append(contentsOf: self.loadCrateTracks(name: name))
            }
            let uniqueTracksInLib = LibraryViewModel.deduplicate(tracks: allTracksInLib).filter {
                FolderContainment.contains($0.track.fileURL, in: currentURL)
            }

            let organizer = LibraryOrganizerService()
            // Failure-reporting variant: a file that fails mid-batch no
            // longer aborts the move and discards the repointed tracks —
            // everything that DID move still gets its crates rewritten.
            let result = await organizer.organizeReportingFailures(
                tracks: uniqueTracksInLib,
                destinationFolder: newURL,
                copyOnly: false, // Move!
                organiseByAlbumArtist: self.prefs.organiseByAlbumArtist
            ) { [weak self] count, total in
                Task { @MainActor in
                    self?.scanProgress = ScanProgress(
                        folderName: "Moving library files...",
                        filesProbed: count,
                        totalCandidates: total,
                        isRunning: true
                    )
                }
            }
            let updatedTracks = result.tracks

            await MainActor.run {
                // Repoint crates at the moved files FIRST — the files are
                // already at the new location, so a bookmark failure below
                // must not leave every crate referencing dead paths. The
                // batch helper loads/saves each crate once (the old
                // per-track × per-crate loop re-encoded the whole store
                // thousands of times on a large move).
                let followed = self.updateTrackURLsInIndex(updatedTracks)
                self.scanProgress = .idle
                do {
                    let data = try PreferencesStore.makeBookmark(for: newURL)
                    self.prefs.managedLibraryFolderBookmark = data
                    NotificationCenter.default.post(name: NSNotification.Name("CrateDiggerLibraryFolderChanged"), object: newURL)
                    if !followed {
                        self.appAlert = .error(
                            title: "Library Moved, Lists Not Updated",
                            message: "The files are at the new location, but a crate, playlist or the library index couldn't be written and still points at the old one. Check that the disk has room and those folders can be written to, then use Locate Folder… in CLEANUP on the tracks listed as missing.")
                    } else if result.failures.isEmpty {
                        self.appAlert = .error(title: "Library Moved", message: "Successfully moved library files to the new location.")
                    } else {
                        self.appAlert = .error(title: "Library Moved (with issues)",
                                               message: "Moved with \(result.failures.count) failure(s) — those files stayed at the old location:\n"
                                                   + result.failures.prefix(5).joined(separator: "\n"))
                    }
                } catch {
                    self.appAlert = .error(title: "Save Failed",
                                           message: "Files moved and crates updated, but the new folder couldn't be saved as the library location: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Relocate the crate index files (`LibraryIndexFiles`: membership lists,
    /// `library.cdtracks`, plays, artist profiles) and the artist profiles'
    /// `ArtistPhotos` folder to a user-chosen folder and re-point the
    /// crates-index bookmark — the audio files stay where they are. The
    /// counterpart to `moveLibrary()`, which moves the music and leaves the
    /// index (and so the artist photos) alone.
    func moveIndexFiles() {
        guard !refuseWhileLibraryDisconnected() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose new location for Crate Index Files"
        panel.prompt = "Choose"

        guard panel.runModal() == .OK, let newURL = panel.url else { return }
        let currentURL = cratesDirectoryURL

        if currentURL.standardizedFileURL.path == newURL.standardizedFileURL.path {
            appAlert = .error(title: "Same Folder", message: "The chosen folder is already the crates index folder.")
            return
        }

        let fm = FileManager.default
        let toMove: [URL]
        do {
            // `LibraryIndexFiles` is the whole function. Anything missing from it
            // is left behind AND cleared from the collision check below, and the
            // folder-changed notification this posts then rebuilds a fresh empty
            // store over the top of the loss. `cdplays` in particular has no
            // backup and nothing that can rebuild it. Add new index files to that
            // list, which the local copy of the index reads as well. The
            // artist photos folder moves too (`LibraryIndexFiles.movedFolders`),
            // with the profiles that name its files.
            toMove = try LibraryIndexFiles.itemsToMove(in: currentURL)
        } catch {
            appAlert = .error(title: "Move Failed", message: "Could not read the current index folder: \(error.localizedDescription)")
            return
        }

        let indexFileCount = toMove.filter(LibraryIndexFiles.isIndexFile).count

        // Refuse up front rather than silently overwrite a folder that already
        // holds someone's crates — that would be unrecoverable data loss.
        if toMove.contains(where: { fm.fileExists(atPath: newURL.appendingPathComponent($0.lastPathComponent).path) }) {
            appAlert = .error(title: "Folder Already Has an Index",
                              message: "The chosen folder already contains crate index files. Pick an empty folder, or use \"Choose…\" in Preferences to switch to it without moving anything.")
            return
        }

        scanProgress = ScanProgress(folderName: "Moving index files...", filesProbed: 0,
                                    totalCandidates: toMove.count, isRunning: true)

        // Detached: with embedded artwork a .cdcrate can be big, and a
        // cross-volume move is copy+delete — keep it off the main actor. First
        // the artist profile store is frozen: every write already under way
        // finishes and none starts (the background lookup's included) until
        // the new folder is in effect, so none lands in the old folder after
        // its files have gone.
        Task { [weak self] in
            await self?.freezeArtistProfileStore()
            Self.moveIndexItems(toMove, to: newURL, indexFileCount: indexFileCount, viewModel: self)
        }
    }

    /// The move itself, off the main actor; everything moved is put back on
    /// a failure, so the index never ends up split across two folders.
    private nonisolated static func moveIndexItems(_ toMove: [URL], to newURL: URL, indexFileCount: Int,
                                                   viewModel: LibraryViewModel?) {
        Task.detached { [weak viewModel] in
            let fm = FileManager.default
            var moved: [URL] = []
            var failure: Error?
            for file in toMove {
                do {
                    try fm.moveItem(at: file, to: newURL.appendingPathComponent(file.lastPathComponent))
                    moved.append(file)
                } catch {
                    failure = error
                    break
                }
            }
            if failure != nil {
                // Roll the already-moved files back so the index never ends up
                // split across two folders.
                for file in moved {
                    try? fm.moveItem(at: newURL.appendingPathComponent(file.lastPathComponent), to: file)
                }
            }

            let moveFailure = failure
            let movedCount = indexFileCount
            await MainActor.run { [weak viewModel] in
                guard let model = viewModel else { return }
                model.scanProgress = .idle
                // Thawed once the folder the store is made for is the one in
                // effect: the old one on a failure, the new one on success.
                defer { model.thawArtistProfileStore() }
                if let moveFailure {
                    model.appAlert = .error(title: "Move Failed",
                                           message: "Could not move the index: \(moveFailure.localizedDescription)\nEverything was left in the current folder.")
                    return
                }
                do {
                    model.prefs.cratesIndexFolderBookmark = try PreferencesStore.makeBookmark(for: newURL)
                    let location = model.resolveLibraryLocation()
                    if location != model.libraryLocation { model.libraryLocation = location }
                    NotificationCenter.default.post(name: NSNotification.Name("CrateDiggerCratesFolderChanged"), object: newURL)
                    model.appAlert = .info(title: "Index Moved",
                                          message: "Moved \(movedCount) index file\(movedCount == 1 ? "" : "s") to: \(newURL.path)")
                } catch {
                    model.appAlert = .error(title: "Save Failed",
                                           message: "Index files moved, but the new folder couldn't be saved as the crates index location: \(error.localizedDescription)")
                }
            }
        }
    }

    func consolidateLibrary() {
        guard !refuseWhileLibraryDisconnected() else { return }
        guard let libraryFolderURL = managedLibraryFolderURL else {
            appAlert = .error(title: "No Library Folder", message: "Please set a library folder in Preferences first.")
            return
        }

        // Find all tracks across all crates that are NOT in the library folder
        var allTracks: [LoadedTrack] = []
        for name in availableCrates {
            allTracks.append(contentsOf: loadCrateTracks(name: name))
        }
        let tracksOutside = LibraryViewModel.deduplicate(tracks: allTracks).filter {
            !FolderContainment.contains($0.track.fileURL, in: libraryFolderURL)
        }

        guard !tracksOutside.isEmpty else {
            appAlert = .error(title: "Consolidated", message: "All tracks are already inside your library folder.")
            return
        }

        scanProgress = ScanProgress(folderName: "Consolidating library...", filesProbed: 0, totalCandidates: tracksOutside.count, isRunning: true)

        Task { [weak self] in
            guard let self else { return }
            let organizer = LibraryOrganizerService()
            // Failure-reporting variant: tracks that DID copy still get their
            // crates repointed even if a later file fails.
            let result = await organizer.organizeReportingFailures(
                tracks: tracksOutside,
                destinationFolder: libraryFolderURL,
                copyOnly: true, // Copy, keeping originals
                organiseByAlbumArtist: self.prefs.organiseByAlbumArtist
            ) { [weak self] count, total in
                Task { @MainActor in
                    self?.scanProgress = ScanProgress(
                        folderName: "Consolidating library...",
                        filesProbed: count,
                        totalCandidates: total,
                        isRunning: true
                    )
                }
            }

            await MainActor.run {
                // Batch crate rewrite: loads/saves each crate once (the old
                // per-track × per-crate loop re-encoded the whole store per hit).
                let followed = self.updateTrackURLsInIndex(result.tracks)
                self.scanProgress = .idle
                if !followed {
                    self.appAlert = .error(
                        title: "Consolidation Incomplete",
                        message: "The files were copied into the library folder, but a crate, playlist or the library index couldn't be written and still points at the originals. Keep the originals, check that the disk has room and those folders can be written to, then consolidate again.")
                } else if result.failures.isEmpty {
                    self.appAlert = .error(title: "Consolidation Complete", message: "Successfully consolidated \(tracksOutside.count) external tracks into your library folder.")
                } else {
                    self.appAlert = .error(title: "Consolidated (with issues)",
                                           message: "\(result.failures.count) file(s) could not be copied:\n"
                                               + result.failures.prefix(5).joined(separator: "\n"))
                }
            }
        }
    }
}

extension Array {
    /// `nil` past the end, for caches that can briefly be shorter than the view.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
