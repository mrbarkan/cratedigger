# Device pages, step 5: Setup, and the end of the old tab

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** How music is sent, what this device is, and its upkeep are on one page; Preferences ▸ Devices becomes a short list; nothing a saved device holds is without a place.

**Architecture:** Core decides what Setup shows and which changes ask first (`SetupPageValues`, `DeviceSetupChange`). The view draws it. The old sections are deleted only in Task 3, after a test has gone through every saved field.

**Tech Stack:** as step 1.

**Spec:** `docs/superpowers/specs/2026-12-25-device-pages-design.md`, "Setup", "Every change counts at once", "Where the notes go", "Where it lives" (Preferences ▸ Devices).

## Global Constraints

Those of `2026-12-25-device-pages-1-ground.md`, and:
- Each choice changes one field through `changeExternalDeviceProfile`, on the device as it is saved at that moment. No copy of the profile is held by the view.
- Kind, Where it is, music folder and Remove are off from pressing SYNC until it ends, its questions included, and are checked again when a question is answered.
- Clearing Mac files goes through today's `cleanUpMacFiles` and its questions. "After each transfer" stays off until one cleanup was checked, as today.
- Remove forgets what CrateDigger keeps on the Mac about the device, as `forgetDevice` does today, firmware copies as that function decides. It writes nothing to the device.
- Nothing in Conversion, Sync or the queue behaves in another way than before.
- Outside the device pages and Preferences ▸ Devices everything stays pixel identical in Real Hardware.

## Review Focus

1. A saved device with values no picker offers (64 kbps, 1024 pixels, a layout of one's own, a format of a newer build): shown as they are, and never changed by opening the page (Task 1).
2. A name or folder being typed while the device is unplugged, another one is chosen, a page is turned, or CrateDigger quits: saved for the device it was typed for (Task 2).
3. The Kind is changed while SYNC starts behind the question (Task 2).
4. Songs converted and waiting in one format, the setting now another, and Convert Again pressed twice or during a SYNC (Task 2).
5. A device removed while its page, a sheet or a job of it is open (Task 2).

---

### Task 1: What Setup shows, in Core

**Files:**
- Create: `Sources/CrateDiggerCore/Services/DevicePages/SetupPageValues.swift`, `DeviceSetupChange.swift`, `SetupPageSample.swift`
- Modify: `DevicePageKey.swift` (actions `chooseRoot`, `clearMacFiles`, `convertAgain`, `askAgainAboutAlbums`, `remove`, `choosePicture`, as far as they are not there)
- Test: `Tests/CrateDiggerCoreTests/SetupPageValuesTests.swift`, `DeviceSetupChangeTests.swift`, `DeviceFieldPlacesTests.swift`

**Interfaces:**
- Consumes: `DeviceOverviewFacts`, `ExternalDeviceProfile` and its edits (`rename`, `setMusicFolder`, `setKind`, `changesCovers(ifKind:)`, `bind`), `RockboxLayoutPreset`, `AudioEncodingSettings.bitrateOptions`, `DeviceTryCard`, `DeviceCapabilities.appleDoubleSweep`.
- Produces: `SetupPageFacts(device:, stagedCount: Int, leftAloneCount: Int, hasAlbums: Bool, looksDailyForFirmware: Bool, busy: String?)`; `SetupPageValues(_:)` with `message`, `sending`, `tries: [TryRow]`, `device`, `upkeep`, `notes`; `DeviceSetupChange` (`kind`, `layout`, `mode`, `format`, `bitrate`, `compatibility`, `picture`, `cleansAfterTransfer`) with `func question(for: ExternalDeviceProfile, hasAlbums: Bool) -> Question?` and `func apply(to: inout ExternalDeviceProfile)`.

What is on the page:
- **How music is sent:** Convert or Copy; with Convert: Format, Bitrate (only for mp3, aac, ogg, opus), Only what older iPods can play; Folder layout with its example (a Rockbox iPod only, as today); sample rate and a layout of one's own as lines that say they are set in CNVRT; "12 converted songs are waiting. They keep the format they were made in." with Convert Again, only when there are any; Albums left alone with Ask Again.
- **What was tried on this iPod:** the four tries in a row each, Not yet with Show Me How, or Works with Try Again. Both lead to the card on the page it belongs to; Try Again takes nothing back by itself, the card's own key does. Not on a device that has none.
- **This iPod** (This device): Name, Picture, Kind, Where it is with Choose…, Music folder.
- **Upkeep:** one row, "Clear Mac leftovers after each sync", with Clear Now… beside its switch, and above it the note "Mac files read as music" when there is one, with the text it has today; Look for new firmware once a day ("For every iPod"); Remove This iPod….

- [ ] **Step 1: Write the failing tests**

`SetupPageValuesTests`: `testCopyHidesWhatOnlyConvertingNeeds`; `testBitrateOnlyWhereTheFormatHasOne`; `testAStoredValueNoPickerOffersIsShown` (64 kbps, a custom layout, 48,000 Hz); `testWaitingSongsAreCountedAndSayWhatConvertAgainDoes` (0 → no row, 1 → "1 converted song is waiting. It keeps the format it was made in."); `testAlbumsLeftAlone` (0 → "None", no key); `testTriesSayWorksOrNotYet`, with Try Again or Show Me How and the page each leads to, known by name only: "Not yet" for all; `testLayoutOnlyForARockboxIPod`; `testClearingIsOffWhereMacOSLeavesNoFiles` with its reason, and when not connected; `testAfterEachTransferWaitsForACheckedCleanup`, and one already switched on stays on; `testTheMacFilesNoteKeepsItsText`; `testWhileSyncingFourAreOffWithTheReason`; `testKnownByNameLeadsToChoose`; `testRemoveSaysWhatItForgets` (settings, ticks, tries, songs waiting, and that nothing on the iPod is touched); `testNotAnIPodSaysDevice`; `testNoWordOfTheDevelopers`.

`DeviceSetupChangeTests`: `testEachChangeTouchesOneField` (every other field compared); `testAKindThatChangesTheCoversAsks` and one that does not, not; `testANewLayoutAsksOnlyWhenThereAreAlbums`; `testAChangeToTheSameValueChangesNothing`; `testAnotherDiskAsks` with "What you tried on the last one has to be tried again."

`DeviceFieldPlacesTests.testEveryFieldOfASavedDeviceHasAPlace`: encodes a device with every field set and walks the keys, those of `transferSettings`, `templateConfig` and `podBox` too. Each must be in a table that names its page, or "kept by CrateDigger" (`id`, `createdAt`, `updatedAt`, `volumeUUID`, `rootBookmark`, `keptListsAreIncomplete`). A new field without a place fails the test.

- [ ] **Step 2: Run them to see them fail**, types stubbed: `scripts/test.sh --filter "SetupPage|DeviceSetupChange|DeviceFieldPlaces"`.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them to see them pass**, then `--filter "DevicePage|DeviceOverview|DeviceProfileEdits"`.
- [ ] **Step 5: Commit** `feat(devices): what Setup shows, decided in Core`

### Task 2: The page

**Files:**
- Create: `Sources/CrateDiggerApp/UI/ExternalDevices/DevicePages/SetupPage.swift`, `SetupBoards.swift`, `LibraryViewModel+SetupPage.swift`, `KnownDevices+Setup.swift`
- Modify: `DevicePagesModel.swift`, `LibraryViewModel+DevicePageKeys.swift`, `LibraryViewModel+DevicePageSample.swift` (`setup:<state>`: convert, copy, own-values, waiting, by-name, syncing, unplugged, sd-card, not-tried, all-tried), `LibraryViewModel+DeviceSync.swift` (`restageWithCurrentSettings` for a device's whole queue, by profile ID, not by the current source), `DevicePages.built`
- Test: `Tests/CrateDiggerAppTests/SetupPageModelTests.swift`

- [ ] **Step 1:** Two columns from 1100 pt, else one, as picture 08 shows. The picture picker is today's `DeviceIconPicker`, opened from the picture. Shared controls only.
- [ ] **Step 2:** Name and music folder through `DeviceTextFields`: Return, leaving the field, the page, the device or the window saves; Esc restores; a refused text says why beside the field.
- [ ] **Step 3:** Convert Again asks nothing, says what it did in one line, and is off while SYNC or a conversion runs.
- [ ] **Step 4:** Overview's "known only by its name" card opens Setup at Where it is. The line of the space bar for Mac files leads here.
- [ ] **Step 5:** Tests: each key reaches its function once; a text typed for one device is not saved to another; a question answered after SYNC began changes nothing and says so.
- [ ] **Step 6:** Every state in light and dark at 1200 x 820, convert and own-values at 1400 x 920, in each interface style and one theme with a wide font.
- [ ] **Step 7: Commit** `feat(devices): the Setup page`

### Task 3: The old tab becomes a short list

**Files:**
- Rewrite: `DevicesPreferencesView.swift` (list, connected or last seen, Open, + and, with none, where to add one)
- Delete: `DeviceKeepSection.swift`, `DevicePreferencesSections.swift`, `FirmwareSection.swift`, `DevicePageRowsTests.swift`, whatever only they used
- Modify: `AppDelegate.swift` (the NEW FIRMWARE line, alerts), `PreferencesWindowController.swift`, the Core texts that say "Preferences ▸ Devices" (`DevicePlaylistPlanner`, `DevicePlayImporter`, `ArtistPictureSession`, `DeviceKeepSummary`, `FirmwareActions`, `PodBoxAdvisor`), `docs/PODBOX_CHECKS.md`, `README.md` where it names the tab
- Test: `Tests/CrateDiggerCoreTests/DevicePageTextsTests.swift`, `Tests/CrateDiggerAppTests/DevicesListTests.swift`

- [ ] **Step 1: Write the failing tests:** `testNoTextLeadsToTheOldTab` reads the sources of both targets and fails on "Preferences ▸ Devices", "press Save" for a device, "check M5", "check M7", "check M15", "M16a", "mounted root" outside comments; `testTheListSaysConnectedOrLastSeen`; `testOpenLeadsToOverviewAlsoFromTheCompactPlayer`.
- [ ] **Step 2: See them fail, then change the texts and the list.** Every way into the old tab opens the page that fits: the NEW FIRMWARE line Firmware, a question of the iPod's disk Setup, all others Overview.
- [ ] **Step 3:** `DeviceFieldPlacesTests` and the whole suites pass after the deletion.
- [ ] **Step 4:** Look at the list in light and dark, with none, one and five devices.
- [ ] **Step 5: Commit** `feat(devices): Preferences lists the devices, their pages hold the rest`

### Task 4: Proof of the whole

- [ ] FAT images: rename; another kind; another disk with the same name; a new layout with albums there; Convert, change the format, Convert Again, SYNC; clear hidden files with one of the owner's `._` files that is no twin; remove the device, add it again: ticks and tries are gone, the image is byte for byte the same.
- [ ] Saved devices written by 2.4.1 open with every value as it was, and a page visit without a press writes nothing to the preferences (compare the plist before and after).
- [ ] Browsing the library of 14,000 songs is as fast as `feat/firmware`, and `scripts/style-compare.sh` finds no pixel changed outside the pages and the DEVICES heading.
- [ ] Two reviews of the whole branch: wiring (Opus) and looks (Opus). Then fixes.
- [ ] Rule text for `.claude/rules/device-pages.md`, to be added on `main` by the merge.
