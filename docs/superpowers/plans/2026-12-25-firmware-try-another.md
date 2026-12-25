# Firmware part 3: try another firmware — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** From CrateDigger, put RockPod, RockWheel or a picked zip on the iPod beside PodBox, switch to it and back, and switch to the owner's parked August build.

**Architecture:** "Try" is two things that stand on their own. **Add** builds the new firmware beside the live one, reads it back and *parks* it: nothing goes live. **Switch to another firmware** has a long half, done while the present firmware runs (checks, copies on the Mac), and a short half in Apple's disk mode (compare lists, two renames). What the short half needs is on the Mac's disk as proven copies, not in memory, so it also works after the app was closed, and for an iPod whose new firmware does not start.

**Tech Stack:** Swift 5.9, macOS 13+, IOKit for the USB name. No new dependency.

**Spec:** `docs/superpowers/specs/2026-12-24-firmware-design.md`, order-of-work step 4 and "Going back, switching, trying". Read it whole first. The installer it builds on: `docs/superpowers/plans/2026-12-24-firmware-installer.md`.

## Global Constraints

All of the installer plan's constraints hold, in short:

- Never write under `/Volumes/IPOD`, never unmount it, never run the app against it (`sandbox-exec` that denies it). Tests use temp folders and FAT images outside `/Volumes`. Reading `~/Desktop/iPod-firmware/` is allowed; writing there is not. `~/Library/Application Support/CrateDigger/Firmware/` is never touched.
- Safety rules F1 to F12. F1: only `FirmwareInstaller.swift` changes a firmware folder. F3: a proven copy of the live folder is on the Mac before it is parked. F4: nothing is written into the live folder. F8: only a flush between the renames.
- Every step is announced through `willDo` before it is made, so that the cut-off tests can stop there.
- Texts are plain: what happened, what state the iPod is in, what to do. No jargon.
- Core is `public Sendable`, tested; the app is glue. `scripts/test.sh` under `lockf -k /private/tmp/claude-501/s/485597185830/scratchpad/swift.lock`.
- Commits end with `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`. Nothing is pushed, tagged, versioned; CHANGELOG is not edited.

## Facts found while planning (2026-12-25)

- RockPod v5.5 `rockbox-ipodvideo-5g.zip` (18.8 MB, 41 MB unpacked, 435 entries) and RockWheel v3.0.1 `rockbox.zip` (75 MB, 181 MB, 651 entries) have only `.rockbox/`, `Target: ipodvideo`, `ipvd` in the image, and bring `database.ignore`. Both are in `/private/tmp/claude-501/s/485597185830/scratchpad/step4-zips/`.
- RockWheel's `rockbox-info.txt` has `Distribution: RockWheel`; RockPod's has nothing of the kind, so only our receipt tells RockPod.
- The connected iPod gives the USB name `PodBox media player`, vendor `PodBox`, 05AC:1209. In Apple's disk mode (M16a): `iPod` by `Apple`, the same numbers.
- The owner's parked build is `/.rockbox_backup`, version `fd8d6f10a1-260811`, 321 MB, no receipt.
- In M16a, long reading in disk mode stopped after some ten seconds; renames, a disk check, an unmount and a mount worked.

## Calls made here, not in the spec **(my call)**

- A new firmware is parked under its own name when it is ready, instead of waiting as `-ready`. Closing the sheet then leaves nothing unfinished: it is in the list with **Switch To…** and **Remove…**.
- The Mac makes a copy of the added folder too. With it, going back from a firmware that does not start needs no long reading in disk mode.
- Without a live folder (disk mode is certain), Finish and Put Back of a folder that the Mac has a proven copy of, or of `-ready`, no longer read every byte: they compare names and sizes, and hash `rockbox.ipod` and the decoders. Reading 190 MB there would stop as in M16a. With nothing to compare with, all is read as before.
- Putting back a copy of *another* firmware than the one in use stays out: switch to that firmware first. The copy list says so where it leaves one out. **Changed after the attack review:** it is built beside the one in use and then switched to, since Remove promises it.

## Review Focus

1. The new firmware does not start. In disk mode, **Switch To… PodBox** must work without more than about 20 MB read from the iPod.
2. The owner presses Continue too early: PodBox is still or again running (same connection, or a new one with the name `PodBox media player`) → nothing is renamed, the sheet says what is missing.
3. PodBox writes its settings between the copy and the switch (it does, at eject and restart) → those files are in the Mac's copy before the rename, and the parked PodBox has them.
4. The iPod is pulled between the two renames in disk mode → the next connect offers a button that ends in a complete firmware.
5. Another iPod is connected at Continue → refused, by volume ID.

---

### Task 1: The installer adds a firmware, and refreshes a copy

**Files:** modify `FirmwareInstaller.swift`, `FirmwareInstallPlan.swift`, `FirmwareCopyStore.swift`, `FirmwareRun.swift`, `FirmwareSituation.swift`; tests beside the present ones, the cut-off bench included.

**Produces:**
```swift
extension FirmwareInstallPlan { public static func fresh(_ package: FirmwarePackage) throws -> FirmwareInstallPlan }  // the package alone, `database.ignore` always
public struct FirmwareAddReport: Equatable, Sendable { public let folderName, title, build: String; public let notes: [String] }
// FirmwareInstaller
public func add(package: FirmwarePackage, zip: FirmwareZip, sourceID: String?, packageSHA256: String?) throws -> FirmwareAddReport
// FirmwareCopyStore: a new proven copy made of `copy` with only what differs read again; the old one stays until the new one is proven
func refreshed(_ copy: FirmwareCopy, from folder: URL, limit: Int64, …) throws -> FirmwareCopy
// FirmwareRunRecord.Kind gains `.add`; FirmwareSituation.Offer gains `.tryAgain` (opens Try Another)
```

- `add`: needs a live firmware that starts; removes leftovers; room on the iPod and, for the copy, on the Mac, before anything is written; builds and reads back exactly as an update does (`build`), receipt without `builtFrom`; `-ready` → free parked name, flush; then a Mac copy with `parkedAs`. A failure of that copy is a note, not an error. The live folder is neither copied nor touched. An install of the very same package that is already parked is refused before writing: `alreadyThere(folder)`.
- `-new`/`-ready` left by an `add` offer Remove and Try Again, never Start Again.

- [x] Tests first: whole folder equals the zip plus receipt and `database.ignore`; live and everything outside `.rockbox*` byte for byte the same; each refusal once; cut off after every step → live untouched and the offers lead to a tidy iPod; `refreshed` with one changed, one new, one gone file, over the limit, a file changing while it is read, and the old copy intact after a failure.
- [x] Build it. The two real zips go through `FirmwarePackage` and `add` on a temp folder and on a FAT image (a test that skips when they are not there).
- [x] `scripts/test.sh --filter Firmware` passes. Commit.

### Task 2: The switch in two halves

**Files:** modify `FirmwareInstaller.swift`, `FirmwareFolderCheck.swift`, `FirmwareRun.swift`; tests.

**Produces:**
```swift
/// Everything long. Changes nothing on the iPod but a missing `database.ignore` in the parked folder.
/// `isFirmwareRunning`: its USB name proves it. When it does not, and the Mac already has what `finishSwitch` needs, nothing long is read.
public func prepareSwitch(folderName: String, acceptsUnproven: Bool, isFirmwareRunning: Bool) throws -> [String]   // notes
/// In Apple's disk mode: compares lists, refreshes the copy of the live folder (20 MB at most), two renames.
public func finishSwitch(folderName: String) throws -> FirmwareRunReport
// FirmwareFolderCheck
static func quickly(folder: URL, target: String, copy: FirmwareCopy?, …) throws -> FirmwareFolderCheck
// FirmwareInstallError gains .notPrepared(device), .changedTooMuch(device)
```

- `prepareSwitch`: disk check; the incoming folder checked whole (question `unproven` as today); a Mac copy of it with `parkedAs` unless there is one that matches; a proven copy of the live folder.
- `finishSwitch`: never a disk check, never a whole read. The incoming folder has the names and sizes of its copy, and `rockbox.ipod` and decoders their hashes. The live folder's newest copy of the same install is refreshed. `swap` as it is. Report: `wasWithoutLive` true, so the end says Menu + Select; `removable` only among one source.
- `switchTo` stays for builds of one firmware, and without a live folder uses `quickly` when there is proof on the Mac or the folder is `-ready`.
- Added while building: when no firmware's name proves that one runs, `prepareSwitch` still makes sure that the Mac's copy of the live folder is whole and within the 20 MB, and else brings it up to date. RockWheel gives Apple's name, and `finishSwitch` would refuse it each time. Room on the Mac is asked for both halves at once.
- `.otherFirmware` changes its text: "This is another firmware, so the switch is made in Apple's disk mode. Press Switch To… beside it."

- [x] Tests first, on the fake volume with a counter of bytes read: Review Focus 1, 3, 4, 5; PodBox → RockPod → PodBox leaves PodBox's folder byte for byte as it was parked; the August build without receipt asks first; 21 MB changed is refused with the iPod unchanged; every cut-off step of both halves; `finishSwitch` without `prepareSwitch`.
- [x] Build it, run the firmware tests and the FAT-image classes. Commit.

### Task 3: Is a firmware running? The wait for disk mode

**Files:** create `Services/Firmware/FirmwareUSB.swift`, `FirmwareDiskModeWait.swift`; tests.

**Produces:**
```swift
public struct FirmwareUSBSighting: Equatable, Sendable { public let device: UInt64; public let product, vendor: String?; public var isFirmware: Bool }
public enum FirmwareUSB { /// The USB device a mounted volume hangs on. nil for a disk image.
    public static func sighting(volumeRoot: URL) -> FirmwareUSBSighting? }
public struct FirmwareDiskModeWait: Equatable, Sendable {
    public enum Step { case ejecting, restarting, stillFirmware(String), ready, gaveUpEject(String) }
    public init(before: FirmwareUSBSighting?)
    public mutating func ejected(); public mutating func see(_ sighting: FirmwareUSBSighting?)
    public var step: Step { get }; public var canContinue: Bool { get }
}
```
- `isFirmware`: product contains "media player" and vendor or product names PodBox or Rockbox, without letter case.
- Ready only when it was seen away after the eject, and is back as a *new* USB device that does not give a firmware's name. Back with a firmware's name: "IPOD started PodBox again. Eject it…" and the wait begins anew.
- The device is the USB device's registry ID, found by walking up from the disk; never blocks on the iPod.

- [x] Tests: the table of sightings, the same device twice, a disguised PodBox (name `iPod`) that did not leave the bus. A read-only look at the connected iPod may be made by hand, not by a test. Commit.

### Task 4: Actions, flow and words

**Files:** modify `FirmwareActions.swift`, `FirmwareRunFlow.swift`, `FirmwareSheetText.swift`, `FirmwareText.swift`, `FirmwareFinishStep.swift`; create `FirmwareTryList.swift`; tests.

- `FirmwareAction` gains `.tryAnother`. Button **Try Another Firmware…**, on under the same conditions as Update (M16a), only with a live firmware whose model has sources. **Switch To…** shows on every parked install with an image, whoever made it.
- `FirmwareTryList`: the catalogue's sources for the model but the live one's, each with its release or why it could not be read, size to download, and the parked folder that is that very release (then the row offers Switch To). Plus **Choose a Zip…** and a link to rockbox.org that opens the page.
- `FirmwareJob` gains `.add`, `.prepareSwitch(folder, acceptsUnproven:)`, `.finishSwitch(folder)`. After `.add` comes `.prepareSwitch` of the folder it made; after that the stage `.diskMode(folder)`, in which nothing runs and the sheet can be closed; Continue starts `.finishSwitch`. Two builds of one firmware go on as today.
- Words as in the spec: the four lines of Try Another, the three steps, the end ("Press Eject, then hold Menu + Select until the logo shows."), the source's `musicNote`, and how to come back: "If it does not start: hold Menu + Select until the logo shows, then hold Select + Play. Connect the iPod and press Switch To… beside PodBox." A picked zip: "CrateDigger does not know who made this firmware."

- [x] Tests first for every new state, row and text; the flow's stop, sleep and no-answer in each new stage. Commit.

### Task 5: The app

**Files:** modify `LibraryViewModel+FirmwareInstall.swift`, `FirmwareSheetController.swift`, `FirmwareSection.swift`, `FirmwareScenario.swift`.

- Try Another reads the releases when the sheet opens, one failing does not hide the others. A picked zip is checked before the question, and again (same SHA-256) when the run begins; a security-scoped or plain URL is read once into memory-mapped data.
- The disk mode stage ejects through `ejectDevice`, watches mounts and the USB name once a second off the main thread, and holds back the app's own reading of this iPod until Continue or Close. It may be away as long as it likes. Continue takes the *newly* mounted volume and checks its ID.
- Before a switch with plays not yet imported: **Import Plays First**, as now.
- `FirmwareScenario` learns `add <source>|<zip>`, `diskmode`, `back <usb name>`, for a disk image, where the USB name is told by the script. DEBUG only.

- [x] Build, app tests, then a run on screen on a FAT image. Commit.

### Task 6: Checks and papers

- [x] Attack review: the installer's two new halves; the USB wait and the flow; the texts read as an owner would. Each finding proven with a failing test, then fixed.
- [ ] On screen, on a FAT image holding a copy of the owner's folder: add RockPod, switch, back; add RockWheel; a picked zip; a wrong zip; close in the disk mode stage; pull the image at Continue; the August-like folder. Light and dark.
- [ ] Whole suites: Core, App, FAT classes.
- [ ] `docs/PODBOX_CHECKS.md` M17 as steps an owner can follow; the spec's Status; the installer plan's note.
- [ ] Report to the owner. M16b and M17 are theirs, before any release.
