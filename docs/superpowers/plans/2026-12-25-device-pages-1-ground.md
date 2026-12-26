# Device pages, step 1: the ground, Overview and the bottom bar

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Choosing an iPod in SOURCES shows its Overview in the main window, and every change to a saved device counts at once without undoing another.

**Architecture:** Core decides (which pages, which page after which event, which cards, what is noted for later) and is tested. A small `DevicePagesModel` holds page state and feeds plain values to the page views. All savers of a device go through one "change this field on what is saved now" function.

**Tech Stack:** Swift 5.9, SwiftUI in AppKit, SwiftPM, XCTest through `scripts/test.sh`.

**Spec:** `docs/superpowers/specs/2026-12-25-device-pages-design.md` ("the spec"). Steps 2 to 5 of its Order of work each get a plan of their own when the step before is done.

## Global Constraints

- Never write to a device outside the write door; mounting only reads. Never touch `/Volumes/IPOD` or any real device.
- Real Hardware style stays pixel identical everywhere outside the device pages.
- `ObservableObject`, never `@Observable`. Carbon parts, `CarbonTheme` tokens, `CarbonMotion`; no system materials or stock controls.
- Text on pages at 4.5:1 or better in light and dark; VoiceOver names; keyboard focus; Reduce Motion.
- Pages fit a 1200 × 820 window without scrolling sideways.
- Any path that writes the index starts with `guard !refuseWhileLibraryDisconnected()`.
- Words for the owner: plain, short, "device" where the kind is not an iPod. An error says what went wrong and what to do.
- Until step 5 the old tab stays and works. A page not built yet is not a key in the row, and anything that would open it opens the old tab at that device.
- Builds and tests run under `lockf -k /private/tmp/claude-501/s/485597185830/scratchpad/swift.lock`, tests through `scripts/test.sh --filter …`.
- Commit messages end with `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`.

## Review Focus

1. A field still being typed in when its device is removed: the device must not come back (Task 1).
2. Two edits of one device from two places, one with an old copy: both stay (Tasks 1, 2).
3. The iPod is unplugged and mounts as `/Volumes/IPOD 1`: the page stays, and the source is that iPod, not All Records (Tasks 3, 6).
4. A last-seen file that is damaged or from a newer build: read as "nothing noted", never a crash, never a guess (Task 4).
5. Two iPods connected, or one that hangs: no page shows one's facts under the other's name, and no body reads a volume (Tasks 6, 7).

## Files

| File | Is for |
|---|---|
| Core `Services/PreferencesStore.swift`, `Models/DeviceProfileEdits.swift` | the one-field change; the edits with rules |
| Core `Models/DevicePages.swift` | pages, which a device has, page after an event |
| Core `Models/CompactCommandPolicy.swift` | the page as a second reason |
| Core `Services/DevicePages/DeviceLastSeen.swift` | the record and its store |
| Core `Services/DevicePages/DeviceOverview.swift` | cards, their order, the line on top, where notes go |
| App `UI/ExternalDevices/DevicePages/DevicePagesModel.swift` | page state, gathers values for the pages |
| App `…/DevicePagesShell.swift`, `DevicePageParts.swift`, `OverviewPage.swift`, `DeviceBottomBar.swift` | views |

---

### Task 1: One field at a time

**Files:** Create Core `Models/DeviceProfileEdits.swift`; modify `PreferencesStore.swift`, and every caller of `upsertExternalDeviceProfile` (`grep` finds eleven). Test: `DeviceProfileEditsTests.swift`.

**Interfaces, produces:**

```swift
extension PreferencesStore {
    /// Adds a device that is not saved yet; one with this id is left as it is.
    public func addExternalDeviceProfile(_ profile: ExternalDeviceProfile)
    /// Changes the device as it is saved now. nil when it is no longer saved.
    /// Saves and posts `deviceProfilesDidChange` only when something changed; sets `updatedAt`.
    @MainActor @discardableResult
    public func changeExternalDeviceProfile(_ id: UUID, _ change: (inout ExternalDeviceProfile) -> Void) -> ExternalDeviceProfile?
}
extension ExternalDeviceProfile {
    public mutating func changePodBox(_ change: (inout PodBoxPreferences) -> Void)
    /// false, and nothing changed, for a name of only spaces.
    public mutating func rename(_ name: String) -> Bool
    /// Trims slashes and spaces. Blank is the top of the disk. false for a `..` component.
    public mutating func setMusicFolder(_ path: String) -> Bool
    public mutating func setKind(_ kind: ExternalDeviceKind)            // with adjustedForKind
    public func changesCovers(ifKind kind: ExternalDeviceKind) -> Bool
    /// Clears passedChecks when the disk differs or has no id.
    public mutating func bind(bookmark: Data?, path: String, volumeUUID: String?)
    public func forgetsTries(ifVolume uuid: String?) -> Bool             // false when none were passed
}
extension ExternalDeviceTransferSettings {
    /// These settings with only what differs between `opened` and `edited`.
    public func applying(from opened: ExternalDeviceTransferSettings, to edited: ExternalDeviceTransferSettings) -> ExternalDeviceTransferSettings
}
```

`upsertExternalDeviceProfile` goes away, so no caller can save an old copy whole. `backfillVolumeUUIDs`, `keptPlaylistRenamed`, `takeBackLastPlayImport`, `resolveMountedRoot` and the DEBUG hooks change to these.

- [ ] **Step 1: Failing tests**: `testAChangeKeepsWhatAnotherChangeMade` (rename, then a tick made from an older copy; both there), `testAChangeAfterRemovalBringsNothingBack` (returns nil, list still empty), `testNothingChangedPostsNothing`, `testChangingKeepsProfilesThisBuildCannotRead`, `testABlankNameIsNotTaken`, `testABlankMusicFolderIsTheTopOfTheDisk`, `testDotDotIsNotTaken`, `testAnotherDiskForgetsTheTries` (also for nil UUID; same UUID keeps them), `testApplyingWritesBackOnlyWhatChanged` (opened AAC 192/art 1024; saved since changed to art 600; edited to FLAC: result FLAC, art 600; `templateConfig.omitsMissingYear` survives).
- [ ] **Step 2:** `scripts/test.sh --filter DeviceProfileEditsTests`: fails to compile.
- [ ] **Step 3: Implement**, moving every caller.
- [ ] **Step 4:** the same filter and `--filter "PreferencesStore|DeviceKeep|DevicePlaylist|PodBox"` pass; `swift build` clean.
- [ ] **Step 5: Commit** `feat(devices): change a saved device one field at a time`.

### Task 2: The old tab and CNVRT use it

**Files:** `DevicesPreferencesView.swift`, `DevicePreferencesSections.swift`, `DeviceKeepSection.swift`, `FirmwareSection.swift`, `ConvertPatchBay.swift`, `LibraryViewModel+Conversion.swift`, `LibraryViewModel+ExternalDeviceTransfer.swift`, `LibraryViewModel.swift` (`PendingDeviceConversion`), and the texts below. Test: `CrateDiggerAppTests/DeviceSelectionSettingsTests` (extend the existing device-selection settings tests).

**Interfaces:** Consumes Task 1. Produces `PendingDeviceConversion.openedSettings: ExternalDeviceTransferSettings`, updated each time a device change reaches the waiting send.

- The tab reads the saved device and writes each change with `changeExternalDeviceProfile`. `EditableExternalDeviceProfile`, `saveDraft`, `PodBoxPreferences.following`, the Save key and its lamp are deleted, with the "press Save" notes.
- Name and music folder keep local text, written on Return and on losing focus; Esc restores; a refused text goes back.
- Asks first: folder layout when `hasDeviceCatalog`; a Kind for which `changesCovers`; a root for which `forgetsTries`, with "What you tried on the last one has to be tried again." Each with a key that says what it does and Cancel.
- Ticks, root, Kind, music folder, Remove are off while `syncingQueueProfileID == profile.id`.
- `persistSelectionToDevice` writes `profile.transferSettings.applying(from: openedSettings, to: edited)`, keeping `mode` as saved. A change of the device while its send waits in CNVRT applies the same way to `conversionSelection`, and moves `openedSettings` on.
- Texts: "press Save" leaves `FirmwareActions`, `DevicePlaylistPlanner`, `ArtistPictureSession`, `DevicePlayImporter`, `DeviceKeepSummary` and `DeviceKeepSection`; the remedy for a device known by name reads "Choose its mounted root again under Device."

- [ ] **Step 1: Failing tests** for the waiting send: a bitrate changed on the device while CNVRT holds a FLAC choice keeps FLAC and takes the bitrate; a send cancelled unchanged leaves the device byte for byte.
- [ ] **Step 2:** run, see them fail. **Step 3:** implement. **Step 4:** pass, with `--filter "Firmware|DeviceKeep|DevicePlay|ArtistPicture"` after the text changes; `grep -rn "press Save" Sources` finds nothing about devices.
- [ ] **Step 5: Commit** `feat(devices): device settings count at once, no Save key`.

### Task 3: Pages and what moves between them

**Files:** Create Core `Models/DevicePages.swift`; modify `CompactCommandPolicy.swift`. Tests: `DevicePagesTests.swift`, the existing policy tests.

```swift
public enum DevicePage: String, CaseIterable, Codable, Sendable { case browse, overview, music, artwork, firmware, settings, setup
    public var title: String }   // "iPod Settings" for .settings
public struct DevicePageFacts: Equatable, Sendable { public var kind: ExternalDeviceKind
    public var hasRockboxFolder, hasFirmwareCopy, hasUnfinishedFirmware: Bool }   // now or last seen
public enum DevicePages {
    public static let built: [DevicePage]                       // step 1: browse, overview
    public static func pages(_ facts: DevicePageFacts) -> [DevicePage]
}
public enum DevicePageEvent: Sendable, Equatable { case search, reveal, columnsOrGallery, sameSourceRefreshed, backgroundJobEnded
    case chose(DevicePage) }
/// Per saved device, until the app quits.
public struct DevicePageState: Equatable, Sendable {
    public func page(for profileID: UUID, among pages: [DevicePage]) -> DevicePage          // .overview the first time
    public mutating func handle(_ event: DevicePageEvent, profileID: UUID)
    /// What the panel draws: Browse while CNVRT or the theme picker is open, without forgetting the page.
    public func shown(for profileID: UUID, among pages: [DevicePage], rightColumnTaken: Bool) -> DevicePage
}
```

`CompactCommandPolicy.availability(_:in:onDevicePage:)`, `onDevicePage: Bool = false`. On a page: `.revealSelection, .convertSelected, .transferToDevice, .playNextSelection, .playLastSelection, .rate, .browserKeyboard, .selectAll` and the new `.editTags, .moveToTrash` are `.disabled`; `.find, .goToCurrentSong, .selectDisplay, .newSmartCrate` are as the layout says. In compact the two new ones keep what they do there today; read that before writing the case.

- [ ] **Step 1: Failing tests:** SD card with no Rockbox has five pages; the same with a `.rockbox` folder, a copy, or unfinished work has seven; order as in the spec; Overview first, then last used; two devices keep separate pages; `.search`, `.reveal`, `.columnsOrGallery` give Browse; `.sameSourceRefreshed` and `.backgroundJobEnded` change nothing; CNVRT open shows Browse and closing it shows Firmware again; a page the device no longer has falls back to Overview; every `PlayerCommand` checked for both reasons.
- [ ] **Step 2:** fail. **Step 3:** implement. **Step 4:** pass. **Step 5: Commit** `feat(devices): which pages a device has and what moves between them`.

### Task 4: Last seen

**Files:** Create Core `Services/DevicePages/DeviceLastSeen.swift`. Test: `DeviceLastSeenTests.swift`.

```swift
public struct DeviceLastSeen: Codable, Equatable, Sendable {
    public struct Dated<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable { public var value: Value; public var at: Date }
    public var connected: Dated<Connection>?      // model line, volumeUUID, firmware name and build day, others' names, hasRockboxFolder, hasFirmwareCopy, hasUnfinishedFirmware, videoLimit line, notes (kind, text, items, menuPath)
    public var settings: Dated<[String: String]>? // config values by name that came from a file
    public var music: Dated<Music>?               // songs, videos, lists kept
    public var space: Dated<Space>?               // DeviceSpaceUse's five figures
    public var lastSync: Dated<SyncEnd>?          // finished, stopped, failed; added, removed
}
public struct DeviceLastSeenStore: Sendable {   // <AppSupport>/CrateDigger/DeviceLastSeen/<profileID>.json, atomic
    public init(directory: URL? = nil)
    public func load(profileID: UUID) -> DeviceLastSeen        // empty when absent, damaged or newer
    @discardableResult public func update(profileID: UUID, _ change: (inout DeviceLastSeen) -> Void) -> DeviceLastSeen
    public func remove(profileID: UUID)
}
```

A part whose `volumeUUID` is another disk's is dropped when the device is bound to another disk (`forget(exceptVolume:)`). Removing a device removes its file, with its queue and left-alone list, in one `forgetDevice(id:)` on the view model that the old tab calls too. `SmartCrate`-style lossy decoding: one unreadable part does not lose the others.

- [ ] **Step 1: Failing tests:** round trip; each part keeps its own date when another is updated; damaged file reads empty and a later update repairs it; a part of an unknown shape is dropped alone; another disk's parts are forgotten; remove.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5: Commit** `feat(devices): note on the Mac what was last seen on a device`.

### Task 5: The Overview's cards

**Files:** Create Core `Services/DevicePages/DeviceOverview.swift`; modify `PodBoxAdvisor.swift` (menu paths for `playLogOff` and `musicNotScanned`, read from PodBox's source; if a path cannot be confirmed, leave it nil and report it), `FirmwareActions.swift` if the update key needs exposing. Test: `DeviceOverviewTests.swift`.

```swift
public struct DeviceCard: Identifiable, Equatable, Sendable {
    public enum Level: Int, Comparable, Sendable { case cutOffFirmware = 1, knownByName, syncCannotRemove, featureStopped, firmwareUpdate, playsWaiting, firstTry, stepOnIPod }
    public enum Action: Equatable, Sendable { case openPage(DevicePage), firmware(FirmwareAction), showFirmwareTry, importPlays, cleanUpMacFiles, chooseRoot }
    public let id: String, level: Level, title: String, text: String, menuPath: String?
    public let key: String?, action: Action?, needsDevice: Bool
}
public struct DeviceOverviewFacts: Equatable, Sendable    // isConnected, isMatchedByUUID, lastSeen, firmwareActions, firmwareRecord, notes, stops ([DeviceKeepRemovalStop] and their texts), newPlays, preferences, writesCoverJPG, nextStep, firmwareHoldLine
public struct DeviceOverview: Equatable, Sendable {
    public let line: String, cards: [DeviceCard]
    public init(_ facts: DeviceOverviewFacts)
}
public enum DeviceNotePlaces { public static func isCard(_ kind: PodBoxNote.Kind, preferences: PodBoxPreferences, writesCoverJPG: Bool) -> Bool
    public static func pages(_ kind: PodBoxNote.Kind) -> [DevicePage] }
```

Rules beyond the spec's list: the reasons Sync removes nothing reuse `DeviceKeepSummary`'s own texts; only the first shows, with the count of the others. The stop "nothing ticked" is not a card. While unplugged, cards that need the iPod's present state (plays, next sync, stops) are left out, and the line is "Your iPod is not connected" with its date. The update card's key and title are `FirmwareActions.main`'s; when that is off for the missing try, the key is Show Me How. The good line is only for no card of levels 1 to 4.

- [ ] **Step 1: Failing tests:** one per level with its key; order of all eight mixed; the line for none, for one, for level 1 to 4 (never "fine"/"good"); `Switch to 23 Dec 2026…` when parked; Show Me How before M16a; the note table row by row (all eleven kinds, both settings that decide); unplugged; not an iPod says "device".
- [ ] **Step 2–4:** fail, implement, pass. **Step 5: Commit** `feat(devices): what waits on a device, worst first`.

### Task 6: The panel shows a page

**Files:** Create App `DevicePages/DevicePagesModel.swift`, `DevicePagesShell.swift`, `DevicePageParts.swift`; modify `MainShell.swift`, `LibraryViewModel.swift` (`refreshDevices`, `selectSource`, `selectDevice`), `LibraryViewModel+Search`, `+ArrowNav`, `AppDelegate.swift`, `MainWindowController.swift`, `PreferencesWindowController.swift`. Test: `CrateDiggerAppTests/DevicePagesModelTests.swift`.

```swift
@MainActor final class DevicePagesModel: ObservableObject {   // `model.devicePages`, like smartCratesModel
    @Published private(set) var state: DevicePageState
    @Published private(set) var overview: DeviceOverviewValues?   // only for the device on screen
    func handle(_ event: DevicePageEvent)
}
extension LibraryViewModel {
    /// nil unless a saved device is chosen in SOURCES, connected or not, in the full layout.
    var shownDevicePage: (profile: ExternalDeviceProfile, page: DevicePage)? { get }
    var isOnDevicePage: Bool { get }
    /// The one way in from anywhere: unfolds the full window, chooses the device, shows the page;
    /// a page not built yet opens the old tab at that device.
    func openDevicePage(_ page: DevicePage, profileID: UUID)
}
```

- `MainShell`: on a page the browser well shows the key row and the page; its title is the device's name; search, sort, columns and gallery keys are not drawn; the inspector section is not drawn, and `inspectorCollapsed` is never written. A key pressed opens a collapsed browser panel. A device on Browse draws exactly today's browser with the key row above it.
- Events: `requestSearchFocus`, `toggleSearchField`, typing, → `.search`; `revealTrack`, `revealAlbum`, Go to Current Song, gallery and artist page → `.reveal`; `setColumnCount`, facet and gallery switches by the owner → `.columnsOrGallery`. A refresh through `selectSource` with the same source sends nothing.
- `refreshDevices` finds the unplugged device by the profile of the mounted device that went away, not by path. A device that comes back under another path stays chosen.
- Menu items and the arrow keys go through the policy with `onDevicePage`. Space plays and pauses except while a page's field has focus.
- `DEBUG CRATEDIGGER_DEVICE_PAGE=<page>[:<state>]`, with the guards of `CRATEDIGGER_PODBOX_UI` where a device is needed, shows a page with made-up values: `fine`, `everything` (all eight levels), `unplugged`, `never-seen`, `not-an-ipod`, `held`.

- [ ] **Step 1: Failing tests** on the model: mount path changes keep source and page; unplugged and back; a refresh keeps the page; each event; two devices; `openDevicePage` for a page not built.
- [ ] **Step 2–4:** fail, implement, pass; with no device chosen, a window capture before and after is identical in Real Hardware, light and dark.
- [ ] **Step 5: Commit** `feat(devices): device pages in the browser panel`.

### Task 7: Overview, and noting what was seen

**Files:** Create `OverviewPage.swift`; modify `LibraryViewModel+PodBox`, `+Firmware`, `+DeviceKeep`, `+DeviceSync` to note. Test: extend `DevicePagesModelTests`.

- Picture, name, model, connected or last seen; firmware, songs, videos, lists kept; Send Videos… with its reason line, Eject; the line; the cards; Next Sync. Look: `scratchpad/devui/b/Sources/B/Overview.swift` and `Shell.swift`, rebuilt with the app's parts. No Done key on the art-cache card.
- Values are plain and `Equatable`; the page does not observe `LibraryViewModel` and is not redrawn by playback.
- Noting happens where the app already knows: after the probe and the firmware look; after the catalog is read or patched; when `deviceSpaceUse` was measured; when a sync ends in any way. Nothing new is read from the device. Off the main actor; never for a device not matched to a profile.
- [ ] **Step 1: Failing tests:** facts gathered for the right one of two devices; a held iPod gives its line and no live key; unplugged uses the notes with their dates; never seen says "Connect it to see this".
- [ ] **Step 2–4:** fail, implement, pass; captures of all states, light and dark, at 1200 × 820 and 1400 × 920, looked at.
- [ ] **Step 5: Commit** `feat(devices): the Overview page`.

### Task 8: The bottom bar

**Files:** Create `DeviceBottomBar.swift`; delete `DeviceQueueBar.swift`; modify `BrowserPane.swift`. Core: `DeviceSpaceMeasure` rule in `DevicePages` folder. Tests: Core for when to measure, App for the bar's words.

- On every page and on Browse, gallery included. Holds all of the strip: the send waiting (OPEN CNVRT), queue headline, SETTINGS, CLEAR, WILL FAIL, NOT CONNECTED, plus space, last sync and SYNC. While `isDeviceBusy` it says what runs, and SYNC is off; the firmware hold line comes first.
- `DeviceSpaceMeasure.isDue(lastFree: Int64?, freeNow: Int64, isBusy: Bool, isHeld: Bool) -> Bool`. Free space is read off the main actor. The measure is the quiet, stoppable read that exists (`deviceSpaceUse`), one per device at a time.
- [ ] **Step 1: Failing tests**, **Step 2–4**, **Step 5: Commit** `feat(devices): space, next sync and SYNC on one bar`.

### Task 9: SOURCES and the ways in

**Files:** `SourcesSidebar.swift`, `DevicesPreferencesView.swift` (share the + menu), `OLEDDisplay.swift:2657`, `LibraryPresentations.swift`.

- DEVICES heading always, with +: Detected (only with no iPod held, looked for when the menu opens and never in a body), then the four kinds. Adding chooses the device and shows Overview, with the PodBox layout seeded as today. The menu is one view used by both places.
- The display's device line and NEW FIRMWARE go through `openDevicePage`.
- [ ] Failing test for `newDevice(from:firmware:)` seeding (moved to Core), implement, pass, capture, **Commit** `feat(devices): add a device from SOURCES`.

### Task 10: Proof

- [ ] Whole suites: Core and App, against the known two failures (`VideoConversionTests` under the sandbox, `AVPlayerEngineGaplessTests` now and then).
- [ ] Captures of every state in light and dark, each interface style, 1200 × 820; looked at, one by one, against the pictures the owner chose.
- [ ] A run through on a FAT image (`scripts/fat-sandbox.sh`, `CRATEDIGGER_PODBOX_UI`): choose, Overview, tick in the old tab, SYNC from the bar, detach, attach under another name, remove.
- [ ] Browsing timed on a 14,000-track scratch library before (`33f3fc09`) and after: choosing All Records, typing a search, arrowing down 200 rows.
- [ ] Adversarial review of the whole step's diff; fixes with a test seen failing first.
- [ ] `.claude/rules` are only in the main checkout, which has the owner's own uncommitted changes: write the rule text for this area into the plan's end for the merge, do not edit them there.

---

## What the proof showed (2026-12-26)

- Whole suites on `62336407`: Core 4210 tests, App 495, no failures.
- Run through on a FAT image in the app: choosing, the keys of the row and the cards, the name with Return, Esc and another device chosen, Type and Folder layout with Cancel, Import, SYNC and a cancelled SYNC, detach and attach at another path, Go to Current Song, Space, mini and compact, an Eject refused by an open file, + beside DEVICES, removing. `.rockbox` was unchanged by the SYNC. What it found is fixed in `62336407`.
- 14,000 made-up tracks, longest pause, before (`33f3fc09`) and after: All Records 0.79 to 0.88 s in both, a search 0.42 to 0.50 s in both, 200 rows arrowed in 18 to 20 s in both. Saved devices in the list make no difference.
- Not tried: a disk that hangs, VoiceOver by ear, a drag in the list of devices with the mouse.

## For `.claude/rules` at the merge

The rule files live only in the main checkout, so these go in when the branch is merged.

`device-transfers.md`:
- A saved device changes only through `changeExternalDeviceProfile(_:_:)` (one field at a time, saved at once) and is added only by `addExternalDeviceProfile`. There is no Save key and no whole profile written back: a copy held during a long job would undo what the owner changed meanwhile.
- CNVRT's picks for a device are kept when a send starts and when the route is left, never at the end of a run.
- Say a device's name with `LibraryViewModel.name(of:)`, not `MountedDevice.name`, which is its volume's.

New `device-pages.md` (paths: `**/DevicePages/**`, `**/DevicePages.swift`, `DeviceProfileEdits.swift`):
- Core decides what a page shows (`DevicePages`, `DeviceOverview`, `DeviceGlance`, `DeviceBar`); views draw it. No page reads the device: values are gathered off the views by `refreshDevicePages`.
- `DevicePagesModel` is apart from `LibraryViewModel` so that playback does not draw the pages again. Pages ask for work through `press`.
- `DevicePages.built` lists the pages that exist. A key to one that does not opens the old tab.
- `DeviceLastSeen` is kept on the Mac for a device that is away. It is written through `note`, one after another, and removed with the device.
- A key that needs the device is off while it is away, held by firmware work, or known only by its name.
- `CRATEDIGGER_DEVICE_PAGE=<page>[:<state>]` (DEBUG) shows a page with made-up data.
