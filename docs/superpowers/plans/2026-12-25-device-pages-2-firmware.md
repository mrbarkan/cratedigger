# Device pages, step 2: Firmware, with the guide and Compare

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On one page: what runs on the iPod, what a firmware is, the four there are, how they compare, and the copies kept safe.

**Architecture:** The guide's words are data in Core, each with its page and the day it was read. `FirmwarePageValues` in Core decides everything the page shows from what the app already knows; the view draws it. Every key opens the firmware window that exists.

**Tech Stack:** as step 1.

**Spec:** `docs/superpowers/specs/2026-12-25-device-pages-design.md`, "Firmware" and "Try one first"; facts in `2026-12-25-firmware-guide-facts.md` beside it.

## Global Constraints

Those of `2026-12-25-device-pages-1-ground.md`, and:
- No claim about a firmware without the page it was read from. A claim that is no longer on its page is corrected or dropped, never kept.
- Release text and anything else from outside stays plain text, never a link. Addresses opened come from Core's catalogue only.
- `download.rockbox.org` and other rockbox.org file servers are never asked by the app or by you. Rockbox's version, date and size are written by hand.
- The page writes nothing to the iPod and starts no run: keys call `openFirmwareSheet(_:profileID:)`.
- Which key shows and why it is off is `FirmwareActions`' and `FirmwareTryList`'s decision.
- The firmware runner, installer and sheet do not change, except texts.

## Review Focus

1. The iPod is unplugged while the page is open: noted facts with their date, keys off, no spinner that never ends (Task 2).
2. No network, or GitHub's hourly limit: the guide still shows, with the last known version or none, and says the check failed only where the owner asked (Task 2).
3. A long release note, or one with odd characters or markup, does not break the page (Task 3).
4. An iPod model CrateDigger cannot install for, and a player that is not an iPod: no Try keys, a line that says why, no iPod words (Task 2).
5. The try passed on one iPod must not count for another in the same saved device (Task 2).

---

### Task 1: The guide's words

**Files:** Create Core `Services/Firmware/FirmwareGuide.swift`. Test `FirmwareGuideTests.swift`.

```swift
public struct FirmwareGuide: Sendable {
    public struct Said: Equatable, Sendable { public let text: String, page: URL }          // one claim
    public struct Entry: Identifiable, Sendable {
        public let id, name, wish: String                 // wish: "Flip through your albums"
        public let what: Said, goodAt, goodToKnow: [Said], models: Said
        public let homepage: URL
        public let handWritten: Release?                  // Rockbox only: version, date, size text or nil
    }
    public struct Row: Identifiable, Sendable { public let id, title: String; public let cells: [String: String] }  // by entry id; nil reads "Not stated"
    public static let readOn: String                      // ISO day
    public static let whatIsAFirmware: [String]           // two short paragraphs
    public static let entries: [Entry]                    // podbox, rockpod, rockwheel, rockbox
    public static let compare: [Row]                      // the 12 rows of the facts file
    public static func entry(id: String) -> Entry?
}
```

- Read each project's page again (GitHub pages and raw README files, public, with a generic User-Agent; www.rockbox.org pages at most the six named in the facts file, one each). Correct the facts file where a page changed, with the day. What stays unsure is worded so ("The project's page does not say…") or left out.
- The rows' words fit a quarter of the page: at most 44 characters.
- [ ] **Step 1: Failing tests:** four entries whose ids match `FirmwareCatalogue` for three; each claim's page is on that project's host and repository; every compare row has only known ids; no text holds a URL, Markdown or a dash used as punctuation; lengths; `wish` differs per entry.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5: Commit** `feat(firmware): a guide to the four firmwares`.

### Task 2: What the page shows

**Files:** Create Core `Services/DevicePages/FirmwarePageValues.swift`; modify `PreferencesStore` to keep the newest release per source with the day it was read. Test `FirmwarePageValuesTests.swift`.

```swift
public struct FirmwarePageFacts     // installs, previous, copies, sizes, situation, record, isChecking, actions, tryList parts, passed, isConnected, isMatchedByUUID, isIPod, target, lastSeen, releases, hasOpenedTry, holdLine
public struct FirmwarePageValues: Equatable, Sendable {
    public struct InUse     // name, mark, state line, checked line ("Looked today"), keys, goBack title with its date, notes for What's New, promises
    public struct Other     // line, mark, size text, isDamaged, keys
    public struct GuideRow  // entry id, version line, triedHere line, key (Try…, Switch To…, Choose a Zip…, none), why not
    public struct Try       // steps, canPass, isPassed
    public enum State       // looking, couldNotLook, none, notStarted, cutOff, ready, unplugged, neverSeen
}
/// The newest release of each source for the guide, kept with the day it was read.
public enum FirmwareGuideLook { public static func isDue(last: Date?, now: Date) -> Bool }   // once a day, and only when Get to know is opened
```

- `Go Back to 13 Nov 2026…` when the previous one has a date, else `Go Back…`.
- The try: `canPass` while the firmware folder is in its place, once Show Me How was opened or the folder was seen away for this device in this session, connected and matched; passing asks whether the iPod showed up without its folder and starts as before, and only then sets `M16a`. Check Again takes it back.
- Unplugged: from `DeviceLastSeen`: what runs, others by name, with the date; no keys but the guide's page keys and Show in Finder.
- A failed look in the background is silent; the version line then shows the last one known with its date, or nothing.
- [ ] **Step 1: Failing tests:** each `State`; every key of `FirmwareActions` has a place (a test walks its public buttons); held; damaged; marks; model without packages; not an iPod; look due rules; try rules, also after binding to another disk.
- [ ] **Step 2–4**, **Step 5: Commit** `feat(devices): what the Firmware page shows, decided in Core`.

### Task 3: The page

**Files:** Create App `DevicePages/FirmwarePage.swift`, `FirmwareGuideViews.swift`, `FirmwareSketch.swift`; modify `DevicePages.built`, `DevicePagesModel`, `KnownDevices`, `LibraryViewModel+DevicePages`, `+DevicePageSample`. Test: `DevicePagesModelTests`, `DevicePageInkTests`.

- Look: `~/Desktop/iPod pages, two versions/B in the main window/04, 05, 06, 10` and `scratchpad/devui/b/Sources/B/{Firmware,FirmwareFacts}.swift`; rebuilt with the parts of step 1. Links on top (In use, Get to know, Compare, Kept safe) scroll one page; the link follows the scroll. Reduce Motion cuts.
- Sketches say "A sketch, not a photo". What's New is Core's `readableNotes` with "These notes cover only the newest release", in a box that scrolls.
- Compare is a real table: header row stays readable at 1200 × 820; VoiceOver reads row and firmware with each cell.
- Folder sizes are walked only while the page is on screen, as today (`loadFirmwareSizes`), and never while held.
- Releases are asked for when Get to know comes on screen by the owner's own scroll or link, not on opening the page.
- The Overview's `showFirmwareTry` opens the page at its try; `.firmware(action)` cards keep opening the window. The display's NEW FIRMWARE line opens this page.
- DEBUG states for `CRATEDIGGER_DEVICE_PAGE=firmware:<state>`: `update`, `parked`, `try`, `cut-off`, `none`, `not-started`, `checking`, `failed`, `by-name`, `unplugged`, `never-seen`, `held`, `not-an-ipod`, `other-model`.
- The old tab's Firmware section stays until step 5.
- [ ] Steps: failing model tests, implement, pass, captures of every state looked at in light and dark at 1200 × 820 and 1400 × 920, **Commit** `feat(devices): the Firmware page`.

### Task 4: Proof

- [ ] Whole suites. Captures in each interface style and three themes.
- [ ] On a FAT image with two firmwares and copies: every key opens the right window; Check, What's New; the try opened, refused, passed, taken back; unplug while open.
- [ ] Facts review by someone who did not write them, against the pages.
- [ ] The full guide text is put in one plain file for the owner to read before release.
