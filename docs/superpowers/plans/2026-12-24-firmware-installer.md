# Firmware part 2: the installer — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Update PodBox from CrateDigger, go back, put back a copy from the Mac, and recover from a run that was cut off.

**Architecture:** Pure decisions (what the new folder holds, what a found state offers) are values in Core. One type, `FirmwareInstaller`, writes to the iPod, through `DeviceFileIO`, with every step announced to a hook so a test can cut it off anywhere. Unmount, mount and the disk check sit behind a protocol. The app adds a sheet, buttons in the Firmware section and the rules about being busy.

**Tech Stack:** Swift 5.9, macOS 13+, DiskArbitration, `/usr/sbin/diskutil`, zlib. No new dependency.

**Spec:** `docs/superpowers/specs/2026-12-24-firmware-design.md`. Read it whole first: this plan does not repeat its tables. This plan is its order-of-work step 3. Switching to another firmware (step 4) is not in it.

## Global Constraints

- Agents never write under `/Volumes/IPOD`, never unmount it, never run the app against it. Tests use temp folders and FAT images outside `/Volumes`.
- `~/Library/Application Support/CrateDigger/Firmware/` holds the owner's only copies of a build that cannot be downloaded again. Never write, rename or delete there from a test or a script. Tests give every store its own folder.
- Safety rules F1 to F12 of the spec. F1: only `FirmwareInstaller.swift` calls a mutator on a firmware folder. F8: nothing between the two renames but a flush.
- Core is `public Sendable`; app state is `ObservableObject`. No new `FileManager` mutator in a guarded folder without an `allowedLines` entry that says why it is on the Mac.
- Names are compared with `DeviceWritePolicy.key(forRelativePath:)`.
- Texts are plain: what happened, what state the iPod is in, what to do. Up to SWITCHING the state is "The firmware on IPOD has not changed." The spec's messages are used as written there, with the device's name for IPOD.
- `scripts/test.sh`, under the lock `lockf -k /private/tmp/claude-501/s/485597185830/scratchpad/swift.lock`. Every writer test ends with `assertPlayerStateUntouched` except the installer's own, which compare everything outside root `.rockbox*`.
- Commits end with `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`. Nothing is pushed, tagged or versioned.

## Facts found while planning

- `/dev/rdisk…` of the iPod belongs to root, so `fsck_msdos` cannot be run on it directly. `diskutil verifyVolume <disk>` can: it unmounts, runs `fsck_msdos -n`, prints its text and mounts again at the same place.
- PodBox reads `default-config.cfg` only while there is no `config.cfg`. So changed defaults are added to a `config.cfg` that exists, and one is **never created**.
- At start PodBox renames `config.cfg.new` over `config.cfg`. When both exist, both get the lines.
- When the defaults changed, from the source history: `dock and car sound` on 2026-11-29 (before: `same`), `volume limit` (before: `6`) and `volume adjustment mode` (before: `direct`) on 2026-12-01. A build is given the old value only when its day is earlier than that day; a build of the very day is left alone.
- Themes: `anthonyfletcher/podbox-themes`, one release with the tag `latest`, one `<theme>.zip` for each theme, named as its `.cfg`, all under `.rockbox/`. `all-themes.zip` is ignored.
- The owner's folder has a saved game (`games/saves/*.sus`), so the sheet's sentence about it will show for them.
- An unmounted volume that `diskutil` or DiskArbitration mounts anew goes to `/Volumes` unless it is given its old mount point.

## Review Focus

1. The iPod is unplugged, or stops answering, during any single step → the live firmware is the old one or the new one, complete, or the next connect offers a button that makes it so.
2. Cancel or Quit pressed in the instant SWITCHING begins → either nothing was renamed, or both renames are done.
3. A run that hung, and was given up on, wakes up minutes later → it does nothing more to the iPod.
4. The owner uses the iPod, or another app writes to it, between the copy and the swap → the run starts over once, then stops; no change is lost.
5. The Mac's disk fills up during the backup → the `.part` copy is removed, no older copy was deleted to make room, the iPod was not touched.

---

## Lanes

Tasks 1 and 2 go one after another in one worktree, 3 and 4 in another, at the same time: they share no file. They are merged before task 5. Then 5, 6, 7 in order.

### Task 1: Folder lists and copies on the Mac

**Files:** create `Services/Firmware/FirmwareTree.swift`, `FirmwareCopyStore.swift`, `FirmwareFolderCheck.swift`, with a test file each. Modify `FirmwareReceipt.swift` (`var build` parts only if needed), `DeviceFirmwareProbe.swift`, the lint's `allowedLines`.

**Interfaces — produces:**
```swift
public struct FirmwareTree: Codable, Equatable, Sendable {
    public struct File: Codable, Hashable, Sendable { public let path: String; public let size: Int64; public let modified: Date; public var sha256: String? }
    public let files: [File]        // sorted by key; "._" files are not in it
    public let folders: [String]    // empty ones too
    public var bytes: Int64
    /// Clusters of `clusterSize`, folders included: the room it needs.
    public func room(clusterSize: Int) -> Int64
    /// Throws FirmwareTreeError.unreadable([paths]) when a folder cannot be listed, or something is neither a file nor a folder.
    public static func read(folder: URL, isCancelled: () -> Bool = { false }) throws -> FirmwareTree
    /// Names, sizes, dates. Never hashes.
    public func hasSameListing(as other: FirmwareTree) -> Bool
    /// Paths whose name, size or hash is not that of `other`; both sides must have hashes.
    public func differences(from other: FirmwareTree) -> [String]
}
public struct FirmwareCopy: Identifiable, Sendable {      // one proven copy
    /// Which install a copy is of: two installs can be the same build.
    public struct Install: Hashable, Sendable { installID: UUID?; imageSHA256: String }
    public struct Info: Codable, Equatable, Sendable {
        folderName: String                              // another name now: somebody duplicated or renamed it, so it is theirs
        volumeUUID, deviceName, title: String; sourceID, build: String?; buildDay: String?
        installID: UUID?; imageSHA256: String; createdAt: Date; isFirst: Bool; tree: FirmwareTree
    }
    public let folder: URL; public let info: Info
    public var firmwareFolder: URL                         // <folder>/.rockbox
}
public final class FirmwareCopyStore: @unchecked Sendable {
    public init(root: URL)                                 // app: Application Support/CrateDigger/Firmware
    public func copies(volumeUUID: String) -> [FirmwareCopy]           // newest first; never a .part, never a folder without our copy.json
    /// Copies, reads back, compares every hash, then gives it its name. Skips "._" files. `source.sha256` are filled in the result.
    public func makeCopy(of folder: URL, info: …, progress: (Int64, Int64) -> Void, checkpoint: () throws -> Void) throws -> FirmwareCopy
    /// nil: proven. Else the paths that are missing or differ.
    public func problems(in copy: FirmwareCopy) -> [String]
    /// What may go now, by the spec's "Keeping and removing"; pure, with `stillThere` = every install on the iPod, by its receipt's ID and image hash. Two that cannot be told apart keep all their copies.
    public static func removable(_ copies: [FirmwareCopy], stillThere: [FirmwareCopy.Install], inUse: Set<URL>) -> [FirmwareCopy]
    public func remove(_ copy: FirmwareCopy) throws
}
public enum FirmwareFolderProblem: Error, Equatable, LocalizedError { case noImage, damagedImage, otherModel(String), decoders, unreadable([String]), differsFromReceipt([String]), differsFromCopy([String]) }
public struct FirmwareFolderCheck: Sendable {
    public let tree: FirmwareTree                          // hashed
    public let changedPackageFiles: [String]               // named, not refused
    public let isProven: Bool                              // by a receipt or a copy
    /// Every file read once. The spec's checks for a folder that is about to go live.
    public static func check(folder: URL, target: String, copy: FirmwareCopy?, checkpoint: () throws -> Void) throws -> FirmwareFolderCheck
}
```
- A copy's folder is `<device> <title> <build day> <yyyy-MM-dd HH.mm.ss>` made safe by `FATName`; a second one in the same second gets ` 2`. It is built as `….part` and holds `.rockbox/` and `copy.json`. A folder without `copy.json`, such as the two made by hand, is never listed and never removed. A `.part` older than the run is removed at the next `makeCopy`, only when it has our `part.json` marker in it.
- File dates are kept. Copy by chunks of 1 MB with `checkpoint()` between them, hash while reading, `fsync`, then read the copy back from disk past the cache (`F_NOCACHE`).
- `DeviceFirmwareProbe.probe`: a receipt that counts sets the flavour to its source's; read only when `cratedigger.json` exists.

- [x] Tests: a tree of a `FakeIPod`; `._` left out, `.DS_Store` kept; a symlink and an unreadable folder throw with names; `hasSameListing` for a changed size, a changed date, another letter case, an added empty folder. Copy: byte for byte and dates; a source file that changes during the copy fails and leaves no named copy; cancel in the middle leaves none; a hand-made folder is neither listed nor removed; a `.part` with and without the marker; `problems` finds a changed, a missing and an extra file. `removable`: the first, the newest of each install still there, two newest besides, one in use. Folder check: each problem once; a receipt that agrees; package files changed by hand are named; a copy that differs in one library file is refused.
- [x] Implement, run the firmware and lint classes, commit.

### Task 2: What the new folder will hold

**Files:** create `Services/Firmware/FirmwareInstallPlan.swift`, `FirmwareDefaults.swift` with tests; modify `FirmwareSource.swift`.

**Interfaces — consumes:** `FirmwareTree`, `FirmwarePackage`. **Produces:**
```swift
public struct ChangedDefault: Sendable { public let setting, oldValue: String; public let before: String /* "2026-12-01" */; public let sentence: String }
// FirmwareSource gains: changedDefaults: [ChangedDefault], themeRepository: String?
public struct FirmwareTheme: Sendable { public let name: String; public let files: [FirmwarePackage.File]; public let zip: FirmwareZip
    /// Only themes, wps, fonts, icons and backdrops under .rockbox/, and themes/<name>.cfg among them.
    public init(name: String, zip: FirmwareZip) throws }
public struct FirmwareInstallPlan: Sendable {
    public enum Origin: Equatable, Sendable { case old(String) /* its path in the old folder */, package(Int), theme(Int, Int), text(Data) }
    public struct Item: Sendable { public let path: String; public let size: Int64; public let origin: Origin }
    public let items: [Item]; public let folders: [String]
    public let addedDefaults: [ChangedDefault]
    public let notes: [String]                          // for FirmwareRunReport.notes
    public static func update(old: FirmwareTree, package: FirmwarePackage, themes: [FirmwareTheme], configs: [String: Data], defaults: [ChangedDefault]) throws -> FirmwareInstallPlan
    public static func copy(_ tree: FirmwareTree) -> FirmwareInstallPlan      // Put Back a Copy
    public func room(clusterSize: Int) -> Int64
}
public enum FirmwareUpdateNotes {      // what the sheet says about the owner's own folder; reads names only
    public static func themes(in old: FirmwareTree, notIn package: FirmwarePackage?) -> [String]     // names of themes/*.cfg
    public static func sentences(old: FirmwareTree) -> [String]                                        // saved game, voice file
    public static func editedFiles(old: FirmwareTree /* hashed */, receipt: FirmwareReceipt?, package: FirmwarePackage) -> [String]?   // nil: no receipt, cannot tell
}
```
Rules, in this order. (1) Every old file, except `codecs/`, `tools/`, `cratedigger.json`. A `cratedigger.json` in the package is left out too. (2) Themes, then the package, over it (a theme never over the `.cfg` of another theme the owner has): the same key means the package's bytes at the **old spelling**, for each folder of the path too. (3) The owner's file wins where both have it: `themes/*.usercfg`, `themes/*.preferences`, `config.cfg*`, `.resume.cfg*`, `fixed.cfg`, `.playlist_control*`, `tagnavi_user.config`, `tagnavi_custom.config`, `langs/overrides.cfg`, `sound-*.cfg`, `eq_fits.dat`, `hearing.txt`, `shortcuts*`, `stations.dat`, `keyremap.kmf`, `bt_last.dat`, `most-recent.bmark`, and everything under `eqs/` (EQ presets, and headphone corrections in `eqs/headphones/`), `sound/` (saved sound profiles), `library/`, `logs/`, `notes/`, `video/`, `cue/`, `games/scores/`, `games/saves/`, `games/options/`, `games/data/`. The owner asked for EQ and other custom presets by name: each of these places has its own test, with a package that brings a file of the same name. An old `x.preferences.new` without `x.preferences` keeps a package's `x.preferences` out. (4) `database.ignore` is always there. (5) `rockbox.ipod` only ever from the package. (6) A file where the other side has a folder throws `FirmwarePlanError.clash(path)`.
Then: every old path that a line of the active settings or of the active theme's `.cfg` names (`/.rockbox/…`) and the old folder had must be in the plan, else `FirmwarePlanError.themeFileLost(path)`.
Changed defaults: only for an old build whose day is known and earlier than `before`; for each of `config.cfg` and `config.cfg.new` that exists and does not name the setting, the line `<setting>: <old value>` is added at the end (a final newline is added first when missing; CRLF files get CRLF). Everything before it stays byte for byte.

- [x] Tests: each rule; the spec's "What comes along" table line by line; the owner's case (a small folder of the shape of theirs, with EQ presets, sound profiles, a separately installed theme, `Themes/Jive.CFG` in another case, a cut-off save); a property test over 300 generated folders and packages with a fixed seed: no owner file lost, no owner file's bytes changed, no path twice by key, none that is absolute or has `..`; defaults for builds of 28 Nov, 29 Nov, 30 Nov, 1 Dec and an unknown day; no `config.cfg` → none is made. When `CRATEDIGGER_FIRMWARE_REHEARSAL=<old folder>:<package zip>` is set, the same check runs on those (read only) and prints the counts; skipped otherwise.
- [x] Implement, run, run the rehearsal on `Application Support/CrateDigger/Firmware/IPOD PodBox 2026-11-13/.rockbox` with `fwzip/rockbox-ipodvideo-5g.zip`, commit.

### Task 3: Downloading a package and a theme

**Files:** create `Services/Firmware/FirmwareDownloader.swift` with tests; modify `FirmwareReleaseFetcher.swift` (shared request and redirect rules, a theme listing), `FirmwareZip.swift` (`init(contentsOf: URL)`, memory-mapped).

**Interfaces — produces:**
```swift
public struct FirmwareAsset: Codable, Equatable, Sendable { public let name: String; public let url: URL; public let size: Int; public let sha256: String?; public let fileDate: Date }
public protocol FirmwareDownloading: Sendable {
    /// The release's zip, proven by its published SHA-256. On a mismatch the release is read once more, then refused.
    func package(for source: FirmwareSource, target: String, release: FirmwareRelease, into folder: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> (file: URL, release: FirmwareRelease)
    func themes(repository: String) async throws -> [FirmwareAsset]      // <theme>.zip, without all-themes.zip
    func theme(_ asset: FirmwareAsset, into folder: URL) async throws -> URL
}
public struct GitHubFirmwareDownloader: FirmwareDownloading
public enum FirmwareDownloadError { case damaged /* "The download is damaged or was replaced. Try again." */, noDigest, noRoomOnMac(Int64) }
```
- `URLSession` download task to a file, 30 s without a byte is a failure, whole-file cap 150 MB, HTTPS and GitHub hosts only, redirects included. A release without a published SHA-256 is refused (`noDigest`: "PodBox published no checksum for this file, so CrateDigger cannot prove the download."). The file is kept as `<sha256>.zip` in `into`; one that is there already and hashes right is used without a download.

- [x] Tests with a stub `URLProtocol`: a good file; wrong hash then a changed release → the new one; wrong hash twice → `damaged` and no file left; too large by header and by body; a foreign redirect; cancel leaves nothing; the cached file; the theme listing without `all-themes.zip`.
- [x] Implement, run, commit.

### Task 4: Unmount, mount and the disk check

**Files:** create `Services/Firmware/FirmwareVolume.swift` with tests, `Tests/…/FirmwareVolumeSandboxTests.swift` (skipped without `CRATEDIGGER_FAT_SANDBOX`).

**Interfaces — produces:**
```swift
public enum FirmwareDiskVerdict: Equatable, Sendable { case clean, harmless([String]), faulty(String) }
public enum FirmwareVolumeError: Error, Equatable, LocalizedError { case inUse, notMounted, gone, otherVolume, noAnswer, checkFailed(String) }
public protocol FirmwareVolume: AnyObject, Sendable {
    var uuid: String { get }
    /// Where the volume with this UUID is mounted now; read fresh each time.
    func root() throws -> URL
    func clusterSize() throws -> Int; func freeBytes() throws -> Int64
    func remount() throws                       // unmount without force or eject, mount again; the new place is root()
    func checkDisk() throws -> FirmwareDiskVerdict
    func flush() throws                          // sync_volume_np, full and waiting
}
public final class MountedFirmwareVolume: FirmwareVolume { public init(volumeRoot: URL, uuid: String) throws }
```
- DiskArbitration with a private queue; no force, no eject. An unmount that is refused is tried again for 5 s, then `inUse`. A volume that was mounted outside `/Volumes` is mounted at its old place. After the mount the UUID is compared.
- `checkDisk` runs `/usr/sbin/diskutil verifyVolume`, at most 10 minutes, then kills only that process. Lost clusters and a wrong `..` entry are `harmless`, any other fault `faulty`, a volume in use `inUse`, text we do not know with a non-zero exit `faulty`. Afterwards the volume must be mounted again; if not, one mount is tried.
- Every other call gives up after 20 s with `noAnswer`.

- [x] Find the real texts first: damage throwaway FAT images (a lost chain, a wrong `..`, a cross link, a bad free count, a file longer than its chain), run `diskutil verifyVolume`, and keep its output as fixtures. An image is made and detached by the test script only; check `mount` afterwards.
- [x] Tests: verdicts from the fixtures; on the sandbox: remount returns to the same place, refuses while a file is open, `root()` when another volume has the old path; UUID mismatch.
- [x] Implement, run with and without the sandbox, commit.

### Task 5: The installer

**Files:** create `Services/Firmware/FirmwareInstaller.swift` (the only writer), `FirmwareRun.swift` (steps, stop token, record), `FirmwareSituation.swift`, tests for each, `Tests/…/FakeFirmwareVolume.swift`. Modify `DeviceFileIO.swift` (folder primitives), `DeviceSessionGate.swift` (`.installFirmware`: user action and UUID), the lint (`doorFiles`, `doorRules`, `allowedLines`), `FATSandboxTests` or a sibling.

**Interfaces — consumes:** all of the above. **Produces:**
```swift
public enum FirmwarePhase: Sendable { case downloading, checkingDisk, backingUp, preparing, checking, switching }
/// Every single change on the iPod, announced before it is made. Tests throw from it.
public enum FirmwareStep: Equatable, Sendable { case makeFolder(String), write(String), rename(from: String, to: String), undoRename(from: String, to: String), remove(String), flush, remount }
public final class FirmwareRunToken: @unchecked Sendable {
    public func stop()                                  // Cancel, Quit, sleep, or given up on
    public func checkpoint() throws                     // throws CancellationError once stopped
    /// true once, and only when not stopped; from then on stop() has no effect until endSwitching().
    public func beginSwitching() -> Bool
    public func endSwitching()
    public var lastActivity: Date                       // each checkpoint moves it
}
public struct FirmwareRunRecord: Codable, Equatable, Sendable { volumeUUID; startedAt; kind; goesLive: String; livesOnAs: String? }   // on the Mac, one per volume
public struct FirmwareRunReport: Equatable, Sendable { public let parkedAs: String?; public let liveTitle, liveBuild: String; public let notes: [String]; public let wasWithoutLive: Bool; public let removable: [String] }
public final class FirmwareInstaller: Sendable {
    public init(volume: FirmwareVolume, copies: FirmwareCopyStore, records: FirmwareRunRecordStore, target: String, deviceName: String, token: FirmwareRunToken, willDo: @escaping @Sendable (FirmwareStep) throws -> Void = { _ in }, progress: @escaping @Sendable (FirmwarePhase, Double?) -> Void)
    public func update(package: FirmwarePackage, zip: FirmwareZip, release: FirmwareRelease, themes: [FirmwareTheme], keepsDefaults: Bool) throws -> FirmwareRunReport
    public func switchTo(folderName: String) throws -> FirmwareRunReport            // Go Back, Switch, Finish, Put Back
    public func putBack(_ copy: FirmwareCopy, acceptsDamagedLive: Bool) throws -> FirmwareRunReport
    public func remove(folderName: String) throws                                    // copy, compare, -trash, delete
    public func removeUnfinished() throws                                            // -new, -ready, -trash
}
public struct FirmwareSituation: Equatable, Sendable {
    public enum Offer: Equatable, Sendable { case removeUnfinished, startAgain, finish(String), putBack(String), choose([String]), putBackCopy, finishRemoving }
    public let isUnfinished: Bool; public let offers: [Offer]; public let hasRootImage: Bool; public let closesRecord: Bool
    public static func look(volumeRoot: URL) -> Found                                // names only
    public static func decide(_ found: Found, record: FirmwareRunRecord?) -> FirmwareSituation   // the spec's table
}
```
Decisions:
- **Which zip:** the release is asked for with the live install's `updateSource`, never with `FirmwareCatalogue.source(id:)`: for a folder with `tools/` it names the zip with tools first.
- **Order of an update:** the package and the themes are downloaded and checked before the iPod is touched. Then disk check, room on the Mac and the iPod (exact, from the plan), copy, prepare, check, swap. Room short: "IPOD needs 40 MB more for a second copy of the firmware."
- The new folder's old files are written **from the Mac's proven copy**, not read from the iPod again. Zip entries are unpacked in memory, one by one.
- Paths are made in one place: `at(_ folder: FirmwareFolderName, _ inside: String)`; `FirmwareFolderName` can only be `.rockbox` or a name starting `.rockbox` directly in the root, and `inside` passes the same name rules as a package. Nothing is written into `.rockbox`.
- New in `DeviceFileIO`, internal, used by the installer alone and named in the lint: `makeFolder(_:)` (one level, must not exist), `renameFolder(_:to:)` (`lstat` says free, then `rename`), `removeTree(_:)` (no symlink followed, never the root). Each file and folder has its own provenance twin settled, as the executor does. `._` files found in a folder of ours are ignored by the check; other processes' twins are not ours to delete.
- The receipt is written after every other file but `rockbox.ipod`. Its `files` are those the package and themes brought. Put Back a Copy keeps the copy's receipt's source, build and files with a new install ID; without one, `sourceID` from the copy, else no receipt.
- **Check:** `remount()`, then the tree of `-new` must equal the plan (key, size, hash). Then rename to `-ready`.
- **Swap:** live listing equals the one taken with the copy, else (update, put back, switch alike) the run starts over once from the copy, then stops with "Something else is writing to IPOD. Close it and try again." UUID; both names free; record written; `beginSwitching()`; rename, flush, rename, flush; a failed second rename is undone at once, and if the undo fails too the error says so and the record stays open; record closed; `endSwitching()`.
- The parked name is `.rockbox-cd-<source or "unknown">-<yyyyMMdd or version>` with `-2`, `-3` when taken.
- `switchTo` runs `FirmwareFolderCheck` on the incoming folder, adds a missing `database.ignore`, and makes the copy of the live one first. Without a live folder there is no copy and no first rename. In this part it refuses a folder whose source is not the live one's ("CrateDigger cannot switch to another firmware yet.") unless there is no live folder.
- `putBack` without a live folder goes on in an existing `-new` whose marker names the same copy: files with the planned size stay, the rest are written, and a file the check finds wrong is written once more.
- `.rockbox` that is there without a `rockbox.ipod` counts as a damaged live one: it is parked, never deleted.
- After a run with a proven copy, `removable(…)` copies go. `report.removable`: installs CrateDigger made of the same source, older than the one just parked.
- Core logs phase, counts and results; paths private.

- [x] Tests on a `FakeIPod` with a fake volume: a full update equals the plan, the old folder is byte for byte the parked one, and everything outside root `.rockbox*` is untouched; the receipt counts; Go Back restores exactly and offers forward again; Put Back with, without and with a damaged live folder. **Cut-off test:** record all steps of an update, a switch and a put-back; for each step n throw there (once as an error, once as "the iPod is gone": every later call fails too), then `look` + `decide`, press each offer, and the live folder must be a complete install and no owner file lost. Second rename fails; undo fails; record cannot be written; live changed once, twice; name taken; empty folder at the name; no room on either side; another volume at the path before the swap; `stop()` before, during and after `beginSwitching`; a stopped token's run that wakes up does nothing; two Macs (no record); interrupted removal. `decide`: every row of the spec's table.
- [x] The same update, switch, put-back and 12 cut-offs spread over the run on the FAT image with `MountedFirmwareVolume`, with a disk check at the end that is clean or harmless.
- [x] Mutation check by hand: remove the listing comparison, the free-name check, the undo and the `beginSwitching` guard one at a time; a test must fail each time. Say so in the report, commit.

### Task 6: The app

**Files:** create `UI/ExternalDevices/LibraryViewModel+FirmwareInstall.swift`, `FirmwareSheetController.swift`; modify `FirmwareSection.swift`, `LibraryViewModel+Firmware.swift`, `+PodBox.swift` (`isDeviceBusy`, probe held), `LibraryViewModel.swift` (one `@Published firmwareSheet`, `refreshDevices` held), `LibraryPresentations.swift`, `AppDelegate.swift` (quit), `OLEDDisplay.swift` (FIRMWARE NOT FINISHED), Core `FirmwareText.swift`; `.claude/rules` text goes into `CLAUDE.md`'s firmware rule on this branch; `docs/PODBOX_CHECKS.md` (steps of M16b).

- **Verified on this iPod (M16a)** in the Firmware section, saved with Save like M5 and M7: until it is on, Update, Go Back and Put Back a Copy are off and the caption says why: "CrateDigger can only install once you have seen this iPod come back without a firmware folder. The steps are in the PodBox checks." Never ticked by code.
- Buttons: the live row has **Update…** (answers `newer` and `incomplete`), or **Switch to 23 Dec 2026…** when a parked install has the release's SHA-256; **Go Back…** when the live receipt names a parked install; each parked row **Switch To…** (same source as the live one only) and **Remove…**; "Copies on this Mac: 2 · 340 MB", **Show in Finder**, **Put Back a Copy…** (a list with device, build and date).
- The sheet has one model with the phases asking, running, done, failed and unfinished; layout and parts as `VideosSheetController`. Contents as the spec's pictures. Theme rows: a box for each theme of the owner's found in the collection, ticked. If the collection cannot be read, no box and "Themes come along as they are."
- Go Back with uncounted plays offers **Import Plays First**.
- During a run: `isInstallingFirmware` in `isDeviceBusy`; quiet reads stopped; playback stopped when the current file is on this volume; `refreshDevices`, probes and the DEVICES ticker held and run once at the end; `ProcessInfo` activity against idle sleep; a busy job on DEVICES. The work runs on a thread of its own.
- A second with no activity for 20 s shows "The iPod stopped answering. …" with **Close**; Close stops the token. The run's thread may still hang; `isDeviceBusy` ends for the app, and a new run is refused until that thread has ended ("The last run is still waiting for the iPod. Unplug it.").
- `willSleep` stops the token. Quit: before SWITCHING it stops and quits when the run has ended; during it waits.
- After a mount, a stopped run and a wake: `FirmwareSituation.look` with the quiet reads. Unfinished → the ticker's first line FIRMWARE NOT FINISHED and a button in the section; both open the sheet. Nothing starts by itself.
- End texts from the spec, with an **Eject** button, and **Remove Older Ones…** when the report has some.
- `CRATEDIGGER_PODBOX_UI` accepts an install on its image; nothing else changes about that hook.

- [x] Core tests for all new texts and for which buttons show (a pure `FirmwareActions.available(state:record:copies:passed:)`).
- [x] Implement; build; run the app and Core suites.
- [x] Commit.

### Task 7: Review and a run on screen

- [x] Three reviewers with different eyes: the iPod's safety (F1 to F12, each traced to code and test), the owner's data and the plan rules, the app's wiring (busy, quit, sleep, a hung run, two iPods). One adversary who writes failing tests against them. One fixer; then the full suites.
- [x] On screen, with a renamed binary under `sandbox-exec` that denies `/Volumes/IPOD`, a 1 GB FAT image made from the owner's copied folder and the real GitHub release: update, cancel in PREPARING, update again, quit in PREPARING, Go Back, Switch forward, Put Back a Copy, pull the image in PREPARING and in CHECKING. Compare folders by hash after each. Captures in light and dark.
- [ ] Report to the owner. M16b is theirs, on the real iPod, with a fresh copy first.

## Left for the next plan

Another firmware (RockPod, RockWheel, a picked zip, the August build): the disk-mode sheet, the USB rule for Continue, the up-to-20 MB re-copy, Try Another Firmware.

Built since, on 2026-12-25: `2026-12-25-firmware-try-another.md`. M16b steps 1 to 7 passed on the owner's iPod that day; steps 8 to 11 are open.
