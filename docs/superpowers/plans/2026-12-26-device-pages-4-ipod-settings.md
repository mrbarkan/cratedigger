# Device pages, step 4: iPod Settings

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The owner sees, read only, what is set on the iPod itself and where in its menus to change it.

**Architecture:** Core holds one table of settings (`PlayerSettingsTable`) and turns what the probe read into rows (`PlayerSettingsValues`). The page draws them. Nothing new is read from the device and nothing is written to it.

**Tech Stack:** as step 1.

**Spec:** `docs/superpowers/specs/2026-12-25-device-pages-design.md`, "iPod Settings", "Where the notes go", "Not connected". **Facts:** `docs/superpowers/specs/2026-12-26-podbox-settings-facts.md`, the only source for names, values, defaults, words and paths. What it lists under "Not proven" is not claimed on the page.

## Global Constraints

Those of `2026-12-25-device-pages-1-ground.md`, and:
- Read only. The page has no key that changes a setting, and says where it is changed.
- The current volume is not shown: it is in `.rockbox/.resume.cfg`, and the line in `config.cfg` can be old.
- A default is named only for PodBox, for the models `ipodvideo` and `ipod6g`, and for builds from 14 Nov to 25 Dec 2026. Anywhere else a setting that is not in the file reads "Not changed".
- Menu paths only for PodBox. Other firmwares get names and values, and only for names the facts list as the same in stock Rockbox.
- A value the table does not know is shown as it is written, never guessed.
- `themes/default-config.cfg` says what a new install gets, not what a missing line means. A missing line is the compiled default.
- Words on the page: plain. The iPod's own words only in a menu path.

## Review Focus

1. Settings Mode is Standard, the default, and the row is hidden on the iPod: the path alone would lead nowhere (Task 1).
2. A PodBox newer than the table: defaults and paths may have changed (Task 1).
3. `backlight timeout: on` means Always and `off` means Never; bass on a Classic is in tenths (Task 1).
4. A text from the file that is very long, empty, a path, or holds Markdown or control characters (Tasks 1, 2).
5. The iPod is swapped for another one, or a firmware is switched, while the page is open: no value of the old one stays (Task 2).

---

### Task 1: The table and its rows, in Core

**Files:**
- Create: `Sources/CrateDiggerCore/Services/DevicePages/PlayerSettingsTable.swift`, `PlayerSettingsValues.swift`, `PlayerSettingsSample.swift`
- Modify: `Sources/CrateDiggerCore/Models/DeviceFirmware.swift` (what came from a file is there as `fromFiles`; add nothing PodBox-only to other firmwares), `DeviceLastSeen.swift`, `PodBoxAdvisor.swift` (share its line about Settings Mode)
- Test: `Tests/CrateDiggerCoreTests/PlayerSettingsTableTests.swift`, `PlayerSettingsValuesTests.swift`, `DeviceLastSeenTests.swift`

**Interfaces:**
- Consumes: `PodBoxConfig.fromFiles`, `.isUnreadable`, `RockboxBuildInfo.target`, `.buildDay`, `DeviceFirmware.flavour`, `.layout`, `PodBoxNote`, `DeviceNotePlaces`.
- Produces: `PlayerSettingsValues(_ facts: PlayerSettingsFacts)` with `message: DevicePageMessage?`, `lead: String`, `updateLine: String`, `groups: [Group]` (`title`, `rows: [Row]`), `menuNote: String?`, `source: String?`; `Row` has `id` (the cfg name), `name`, `value`, `mark: Mark` (`.changed`, `.usual`, `.notChanged`), `path: [String]`, `isHiddenInMenus: Bool`, `note: String?`; `func filtered(_ text: String, onlyChanged: Bool) -> [Group]`.

Groups and rows, in this order (cfg name in brackets):
- **Sound:** Volume stops at [`volume limit`]; Volume steps [`volume adjustment mode`]; Equalizer (EQ) [`eq enabled`]; Sound profile last loaded [`sound profile`], only when set; Headphone correction [`eq headphone correction`], only when set; Even out loudness [`replaygain type`]; Dock and car [`dock and car sound`]; Fade between songs [`crossfade`]; Loudness when quiet [`loudness`]; Hearing correction [`hearing correction`], only when not off; Bass, Treble, Balance [`bass`, `treble`, `balance`]; Channels [`channels`]; Crossfeed [`crossfeed`].
- **Look and power:** Theme [`theme`]; Colours follow the cover [`dynamic colors`]; Album covers in lists [`database album art`]; Artist pictures in lists [`database artist art`]; Text [`font`]; Brightness [`brightness`]; Light stays on [`backlight timeout`]; Goes to sleep after [`idle poweroff`]; Language [`lang`].
- **Music and plays:** Remembers what you play [`play log`]; Playlists it makes for you [`playlist engine`]; Looks for music in [`database scan paths`]; Looks for new music after USB [`tagcache_scan_on_eject`]; Year from the folder's name [`year from folder`]; Featured artists [`featured artists`]; Playlists are kept in [`playlist catalog directory`]; Shuffle, Repeat [`shuffle`, `repeat`]; Goes back to where a song stopped [`autoresume enable`].
- **Menus:** Menus show [`settings mode`]: "The usual settings" or "Everything".

- [ ] **Step 1: Write the failing tests**

`PlayerSettingsTableTests`:
- `testTheTableSaysWhatTheFactsSay`: every row's cfg name, default for both models, path and hidden mark, written out in the test from the facts file, compared one by one.
- `testDefaultsChangedOnTheirDay`: `volume limit` at build 2026-11-30 is `6` on `ipodvideo` and `12` on `ipod6g`, at 2026-12-01 `0`; `volume adjustment mode` `direct`, then `perceptual` on 2026-12-01; `idle poweroff` `10`, then `5` on 2026-12-02.
- `testARowIsOnlyThereFromTheBuildThatHasIt`: `dock and car sound` from 2026-11-29, `loudness` from 2026-12-01, `hearing correction` from 2026-12-13.
- `testNoRowIsTheCurrentVolume`: no row has the cfg name `volume`.

`PlayerSettingsValuesTests`:
- `testValuesInPlainWords`: `backlight timeout: on` → "Always", `off` → "Never", `90` → "1 min 30 s"; `volume limit: -5` → "−5 dB", `6` → "+6 dB"; `bass: 15` on `ipod6g` → "+1.5 dB", on `ipodvideo` → "+15 dB" as written; `replaygain type: track shuffle` → "Per song when shuffling"; `idle poweroff: 0` → "Never"; `database scan paths: /` → "The whole iPod"; `play log: last.fm` → "On, also for Last.fm"; `font: /.rockbox/fonts/18-noto-sans.fnt` → "18-noto-sans"; no `lang` line → "English".
- `testAMissingLineIsTheDefaultOfThatBuild`: mark `.usual`, value from the table; at 2026-12-26 and later, with no day, or on another model: value "Not changed", mark `.notChanged`.
- `testALineThatSaysTheDefaultIsNotAChange`: `eq enabled: off` → `.usual`.
- `testAHiddenRowSaysHowToShowIt`: with no `settings mode` line, `play log` has `isHiddenInMenus` and `menuNote` says to choose Settings ▸ Settings Mode ▸ Everything first; with `settings mode: everything` neither.
- `testHearingCorrectionAndReferenceAreOnlyThereWhenTheMenuHasThem`.
- `testAnUnknownValueIsShownAsItIs`: `crossfeed: later` → "later", `.changed`; a value over 60 characters is cut with "…"; control characters go; Markdown stays text.
- `testAnUnreadableFileShowsNoValues`, `testOneNotStartedYetShowsNoValues`: `groups` is empty and `message` says what to do (start it once, connect it again). No message says "config.cfg".
- `testOtherFirmwaresGetNamesAndValuesOnly`: a stock Rockbox: no paths, no defaults named, no PodBox-only rows, no PodBox words in `lead`; a name the facts do not list as the same is not there.
- `testChangedAndFilter`: `onlyChanged` keeps `.changed`; the filter finds by name, value and path, without regard to case and accents; a group left empty is gone; nothing found gives no groups.
- `testUnplugged`: from last seen, with "Last seen 24 Dec"; never noted: "Connect it to see what is set on it."
- `testNotesSitOnTheirPage`: play log off and folder not scanned are here, with their path.
- `testNoWordOfTheDevelopers`: no "cfg", "replaygain", "crossfeed type", "config", "boot" in names, values, messages; "iPod" only for iPods.

`DeviceLastSeenTests`:
- `testSettingsAreNotedAndOldRecordsStillRead`: a record without them decodes; one with them round-trips; only the names in the table are kept, and no `volume`.

- [ ] **Step 2: Run them to see them fail** — `scripts/test.sh --filter "PlayerSettings|DeviceLastSeenTests"`, with the types stubbed so that it compiles.
- [ ] **Step 3: Implement.** `source` reads "Menus as in PodBox of 25 Dec 2026." and, for a newer build, "This PodBox is newer than the one CrateDigger knows, so a menu may have moved." `updateLine` is the sentence the spec fixes. `lead`: "You change these on the iPod. Open Settings there and follow the line under each one."
- [ ] **Step 4: Run them to see them pass**, then `--filter "DevicePage|DeviceOverview|PodBoxAdvisor|DeviceFirmwareProbe"`.
- [ ] **Step 5: Commit** `feat(devices): what iPod Settings shows, decided in Core`, with the facts file.

### Task 2: The page

**Files:**
- Create: `Sources/CrateDiggerApp/UI/ExternalDevices/DevicePages/IPodSettingsPage.swift`
- Modify: `DevicePagesModel.swift`, `KnownDevices.swift` (facts from the firmware already read; nothing new is read), `LibraryViewModel+DevicePageSample.swift` (`settings:<state>`: changed, usual, everything, newer, classic, rockbox, unreadable, not-started, unplugged, never-seen), `DevicePages.built`

**Interfaces:**
- Consumes: `PlayerSettingsValues` of Task 1; the choice, field, board, row and menu path controls of steps 1 to 3.
- Produces: the page `settings`; `DevicePages.built` has it.

- [ ] **Step 1:** Three boards side by side from 1100 pt of page width, else two, as picture 08 shows ("/Users/mrbarkan/Desktop/iPod pages, two versions/B in the main window/", read only). All or Changed and the filter at the top right. A changed value is bold and reads "changed" to VoiceOver; a usual one is quiet. One line about hidden menus at the top, not on each row; a hidden row has a small mark with the same words as its hint. When nothing is changed or found, one line says so with a key that shows all again.
- [ ] **Step 2:** The filter and the choice live in the view, are kept while the page is open, and are cleared when another device is chosen.
- [ ] **Step 3:** The cards for play log off and folder not scanned on Overview lead here, to their row.
- [ ] **Step 4:** Build, then look at every state with the DEBUG hook, light and dark, 1200 x 820 and 1400 x 920, in each interface style and one theme with a wide font.
- [ ] **Step 5: Commit** `feat(devices): the iPod Settings page`

### Task 3: Proof

- [ ] FAT image with a `.rockbox` of made-up settings: compare every row with the file by hand; change the file on the image, eject and mount: the page follows; `.rockbox/config.cfg.new` wins when it is there.
- [ ] No file of the image is opened by opening the page (file-call log), and none is ever written.
- [ ] Swap two images with different settings while the page is open; unplug; remove the device.
- [ ] Two reviews: facts and wiring (each row against PodBox's source, a second time, by someone who did not write the table), and looks.
- [ ] M18 in `docs/PODBOX_CHECKS.md`: compare iPod Settings with the iPod row by row, and follow each menu path once.
