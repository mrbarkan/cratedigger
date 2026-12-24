# Firmware, part 1: ground and update check

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** CrateDigger shows which firmware an iPod runs and which others are parked on it, and says once a day whether a newer one exists. It writes nothing to a device.

**Architecture:** Pure types in `Sources/CrateDiggerCore/Services/Firmware/`: a catalogue, a zip reader, package checks, receipts, a finder for installs and the update answer. One small network type. `LibraryViewModel+Firmware` runs the check, and a Firmware section in Preferences ▸ Devices shows it. The installer (order of work 3) comes in the next plan and uses these types.

**Tech Stack:** Swift 5.9, macOS 13+, Foundation, CryptoKit, the system's zlib (`import zlib`). No new package.

**Spec:** `docs/superpowers/specs/2026-12-24-firmware-design.md` (order of work 1 and 2).

## Global Constraints

- **Nothing in this plan writes, renames or deletes on a device.** No agent touches `/Volumes/IPOD`; it is the owner's daily iPod. Tests use `FakeIPod` and temporary folders.
- No new package dependency; no launching `unzip` or `ditto`.
- Requests carry nothing about the owner, the iPod or the library. User-Agent is `ReleaseProviderSupport.userAgent`.
- "Could not check" is never shown as up to date. Unknown is never up to date.
- Zip caps: 150 MB zipped, 500 MB unpacked, 10,000 entries.
- Release notes are other people's text: plain text, never a live link.
- Error messages say what went wrong and what to do.
- State is `ObservableObject`, as in the rest of the app. Follow Preferences' existing look.
- Tests: `scripts/test.sh --filter <Class>`, under `lockf -k /private/tmp/claude-501/s/485597185830/scratchpad/swift.lock`.
- Commits end with `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`. Never push, tag, or change the version or CHANGELOG.

## Review Focus

1. The iPod is unplugged while its files are being read for a check: no crash, no stored answer, no "Incomplete".
2. A zip whose directory lies about offsets or sizes (past the end, overlapping, huge): refused, never a crash or a huge allocation.
3. A release replaced while we look, or with no file for this model: "Could not check" with the reason.
4. A `.rockbox` with `._` twins beside every file (the owner's has 246): twins are never taken for decoders or installs.
5. Midnight and time zones: a build and its release on either side of midnight UTC.

---

### Task 1: The prefix rule, and a probe for any firmware folder

**Files:**
- Modify: `Sources/CrateDiggerCore/Services/DeviceFiles/DeviceWritePolicy.swift`, `DeviceFiles/AppleDoubleSweeper.swift`, `Services/PodBox/PodBoxDryRun.swift`, `Models/DeviceFirmware.swift`, `Services/PodBox/DeviceFirmwareProbe.swift`
- Test: `DeviceWritePolicyTests`, `AppleDoubleSweeperTests`, `DeviceFirmwareProbeTests`

**Interfaces — produces:**
- `DeviceWritePolicy.isDenied(component: String) -> Bool`: true when the component's key is a denied tree **or begins with `.rockbox`**. `deniedTrees` keeps every entry. All four users of the list call this.
- `DeviceFirmwareProbe.probe(volumeRoot:folderName:fileManager:) -> DeviceFirmware?` with `folderName: String = ".rockbox"`. For another folder the volume-level reads (`.scrobbler.log`, the player's playlists) are skipped.

- [ ] Tests first: `.rockbox-cd-new`, `.rockbox-cd-podbox-261113`, `.ROCKBOX-old-2026`, `.rockbox_backup2` are refused for every role and every delete reason, at the root and below `Music`, also with an empty music folder; `.rock` and `Rockbox` are not. The one `known_artists.txt` exception still works as its tests say. The sweep and the dry run do not enter `.rockbox-cd-x`. The probe reads a build from `.rockbox_backup` while `.rockbox` holds another.
- [ ] Run, see them fail; implement; run the three classes and `DeviceWriteDoorLintTests`; commit.

### Task 2: Zip reader, image and package checks

**Files:**
- Create: `Services/Firmware/FirmwareZip.swift`, `RockboxImage.swift`, `FirmwarePackage.swift`
- Test: `FirmwareZipTests`, `RockboxImageTests`, `FirmwarePackageTests`, helper `ZipMaker.swift` (makes stored and deflated zips in memory, and broken ones on request)

**Interfaces — produces:**
```swift
public struct FirmwareZip: Sendable {
    public struct Entry: Hashable, Sendable { public let path: String; public let isFolder: Bool; public let crc32: UInt32; public let size: Int; public let compressedSize: Int }
    public let entries: [Entry]
    public init(data: Data) throws                       // FirmwareZipError
    public func contents(of entry: Entry) throws -> Data // size and CRC checked
    /// The directory alone, from the archive's last bytes.
    public static func entries(tail: Data, archiveSize: Int) throws -> [Entry] // .directoryStartsAt(Int) when the tail is too short
    public static func crc32(_ data: Data) -> UInt32
}
public enum RockboxImage {
    /// "ipodvideo" is ("ipvd", 5), "ipod6g" is ("ip6g", 71). nil: a model we do not know.
    public static func model(forTarget target: String) -> (letters: String, number: UInt32)?
    public static func isIntact(_ data: Data, target: String) -> Bool
}
public struct RockboxCodecHeader: Hashable, Sendable { public let target: UInt16, apiVersion: UInt16, loadAddress: UInt32; public init?(_ data: Data) }
public struct FirmwarePackage: Sendable {
    public struct File: Hashable, Sendable { public let path: String; public let entry: FirmwareZip.Entry } // path inside .rockbox
    public let files: [File]; public let leftOut: [String]; public let build: RockboxBuildInfo
    public init(zip: FirmwareZip, target: String) throws // FirmwarePackageError: LocalizedError
}
```
- A path longer than 255 UTF-16 units as a whole is an unsafe name. `codecs/*.codec` is matched as FAT compares names, without letter case.
- Image: first four bytes, big-endian, equal the model number plus every byte after the eighth, mod 2^32; bytes 4–7 are the letters.
- Codec header, little-endian: u32 magic `0x52434F44` (a decoder) or `0x52454E43` (an encoder, which builds that can record also keep in `codecs/`), u16 target, u16 version, u32 load address.
- `FirmwarePackageError` cases and texts: `wrongModel(found:wanted:)` "This firmware is for the iPod Classic. This iPod is an iPod Video."; `ownBootloader` "This firmware needs its own bootloader, which CrateDigger does not install."; `notFirmware`, `damaged(String)`, `unsafeName(String)`, `tooLarge`, `decodersDisagree`, `decoderMissing(String)`.

- [ ] Zip tests: stored and deflated entries read back; wrong CRC, wrong size, encrypted, ZIP64, multi-disk, unknown method, cut-off file, directory offset past the end, an entry whose data overlaps the directory, 10,001 entries, an unpacked total over the cap (from the directory, before anything is inflated), an entry that inflates to more than it declares: each throws. A comment at the end is fine. A data-descriptor entry is read from the directory's sizes. The tail alone gives the same entries, and `.directoryStartsAt` when it is short.
- [ ] Image tests with a made-up image: intact; one byte changed; right sum with wrong letters; shorter than 8 bytes; unknown target.
- [ ] Package tests: a good one; files beside `.rockbox/` listed in `leftOut`; `bootloader-ipodvideo.ipod` there gives `ownBootloader`; `..`, absolute, backslash, `a:b`, trailing dot, a symlink entry, and `A.fnt` beside `a.fnt` refused; another `Target`; no `rockbox-info.txt`; decoders with two load addresses; no `flac.codec`; `tools/codecs/x.codec` and `._mpa.codec` ignored. `database.ignore` missing is allowed (the installer writes its own).
- [ ] A test that reads the real package when `CRATEDIGGER_FIRMWARE_ZIP` names one, and skips otherwise.
- [ ] Implement, run, commit.

### Task 3: Catalogue, release, receipt, installs, answer

**Files:**
- Create: `Services/Firmware/FirmwareSource.swift`, `FirmwareRelease.swift`, `FirmwareReceipt.swift`, `FirmwareInstall.swift`, `FirmwareUpdateCheck.swift`, `FirmwareReleaseFetcher.swift`
- Modify: `PreferencesStore.swift`, `DeviceWriteDoorLintTests.swift` (guard `Services/Firmware`)
- Test: one class per file; fixtures from the three real answers in `/private/tmp/claude-501/s/485597185830/scratchpad/rel/*.json`, cut to the fields read

**Interfaces — consumes** Task 1's probe and Task 2's `FirmwareZip`. **Produces:**
```swift
public struct FirmwareSource: Identifiable, Sendable {
    public enum Tag: Sendable { case fixed(String), newest }
    public enum BuildMark: Sendable { case day, version }
    public let id, name: String; public let repository: String; public let tag: Tag
    public let flavour: RockboxFlavour; public let buildMark: BuildMark
    public let assetNames: [String: [String]]   // Target → names, best first
    public let homepage: URL; public let musicNote: String
}
public enum FirmwareCatalogue { public static let sources: [FirmwareSource]; public static func source(id: String) -> FirmwareSource? }
public struct FirmwareRelease: Codable, Equatable, Sendable {
    public let sourceID, title, tag, notes, assetName: String; public let assetURL: URL; public let size: Int; public let sha256: String?; public let fileDate: Date
    public static func parse(_ json: Data, source: FirmwareSource, target: String) throws -> FirmwareRelease
}
public struct FirmwareReceipt: Codable, Equatable, Sendable {
    public static let fileName = "cratedigger.json"
    public let installID: UUID; public let sourceID, build: String; public let packageSHA256: String?; public let imageSHA256: String
    public let builtFrom: UUID?; public let builtFromImageSHA256: String?; public let files: [File]   // path, size, sha256
    public static func read(inFolder folder: URL) -> FirmwareReceipt?   // nil unless imageSHA256 equals the rockbox.ipod beside it
}
public struct FirmwareInstall: Identifiable, Equatable, Sendable {
    public let folderName: String; public let firmware: DeviceFirmware; public let receipt: FirmwareReceipt?
    public var isLive: Bool; public var sourceID: String?; public var title: String   // "PodBox", else "Unknown Rockbox build"
}
public enum FirmwareInstallFinder {
    public static func installs(volumeRoot: URL) -> [FirmwareInstall]           // live first, then parked by name
    public static func size(of install: FirmwareInstall, volumeRoot: URL, isCancelled: () -> Bool = { false }) -> (files: Int, bytes: Int64)?
}
public enum FirmwareUpdateAnswer: Codable, Equatable, Sendable { case upToDate, incomplete, newer, ahead, cannotTell, failed(String) }
public enum FirmwareUpdateCheck {
    /// CRC-32 by path inside the folder: rockbox.ipod and codecs/*.codec. nil when any of them cannot be read.
    public static func liveCRCs(folder: URL, isCancelled: () -> Bool = { false }) -> [String: UInt32]?
    public static func answer(install: FirmwareInstall, release: FirmwareRelease, live: [String: UInt32]?, archive: [String: UInt32]?) -> FirmwareUpdateAnswer
    public static func isDue(last: Date?, now: Date) -> Bool   // nil, a day or more ago, or in the future
    /// What a failed check leaves; nil for nothing.
    public static func record(ofFailure error: Error, byHand: Bool, previous: FirmwareCheckRecord?, installKey: String, now: Date) -> FirmwareCheckRecord?
}
public protocol FirmwareReleaseFetching: Sendable {
    func release(for source: FirmwareSource, target: String) async throws -> FirmwareRelease
    func archiveCRCs(of release: FirmwareRelease) async throws -> [String: UInt32]
}
public struct GitHubFirmwareFetcher: FirmwareReleaseFetching { public init(session: URLSession? = nil) }
```
Catalogue, `ipodvideo` only:

| id | name | repository | tag | flavour | mark | asset names |
|---|---|---|---|---|---|---|
| `podbox` | PodBox | `anthonyfletcher/podbox` | fixed `latest` | podBox | day | `rockbox-ipodvideo-5g-no-tools.zip`, `rockbox-ipodvideo-5g.zip` |
| `rockpod` | RockPod | `nuxcodes/rockpod` | newest | stockRockbox | day | `rockbox-ipodvideo-5g.zip`, `rockbox-5g.zip` |
| `rockwheel` | RockWheel | `ssarkisy/RockWheel` | newest | stockRockbox | version | `rockbox.zip` |

- `sourceID`: a valid receipt's; else `podbox` when the flavour is podBox; else nil. A `Distribution:` line in `rockbox-info.txt` naming a source's name counts too.
- Finder: folders in the root whose key begins with `.rockbox`, not symlinks, holding `rockbox.ipod`; never `-new`, `-ready` or `-trash` of `.rockbox-cd`.
- Answer, in this order: valid receipt with the release's SHA-256 → `upToDate`. CRCs of both sides known: image and every archive decoder equal → `upToDate`; image equal, a decoder differs or is missing → `incomplete`. Then the mark: day → `newer` when the UTC day of `fileDate` is after the build day, `ahead` when it is before it; version → `newer` when the tag's numbers are higher than the build's (`v3.0.1` over `2.2.1`), `upToDate` never from a number alone. Else `cannotTell`.
- Fetcher: `https://api.github.com/repos/<repo>/releases/tags/<tag>` or `/releases/latest`, `Accept: application/vnd.github+json`, 15 s, 2 MB cap. CRCs: `Range: bytes=<from>-<to>` for the last 64 KB, more when the directory starts earlier (at most 2 MB), only a 206 accepted. HTTPS only; first host `api.github.com` or `github.com`, redirects only to those or `*.githubusercontent.com`. No cookies, no cache.
- Failure texts: 403 or 429 "GitHub is limiting requests from this network. Try again in an hour."; offline "This Mac is offline."; no answer at all "CrateDigger could not reach GitHub. Check the internet connection and try again."; 404 "<name> has no release to read right now. Try again later."; no file "<name>'s newest release has nothing for this iPod model."; else "GitHub gave an answer CrateDigger could not read. Try again later."
- `PreferencesStore`: `checksForFirmware: Bool` (default true), `firmwareCheck(profileID:) -> FirmwareCheckRecord?` and its setter. `FirmwareCheckRecord: Codable, Equatable { checkedAt: Date; installKey: String; answer: FirmwareUpdateAnswer; release: FirmwareRelease? }`; `installKey` is folder build text, receipt ID and a mark of the decoders' names, sizes and dates, so a changed firmware or repaired decoders make the record void.

- [ ] Tests: parsing of the three fixtures (names, digest without `sha256:`, no asset for a model, a draft or malformed answer, notes with CRLF); every row of the answer rules, with 23:50 and 00:10 UTC on both sides and a Mac in another time zone; receipts that count, do not count and are garbage; the finder on a `FakeIPod` with a parked backup, a `-new`, a symlink, a file named `.rockbox-x` and `._.rockbox_backup`; `liveCRCs` with `._` twins present and with an unreadable decoder; `isDue`; the fetcher against a stub `URLProtocol` (range sizes, 200 instead of 206, 403, a redirect to a foreign host); preferences round trip and a record from a newer app that does not decode.
- [ ] Implement, run, commit.

### Task 4: The check in the app and the Firmware section

**Files:**
- Create: `Sources/CrateDiggerApp/UI/ExternalDevices/LibraryViewModel+Firmware.swift`, `FirmwareSection.swift`; Core `Services/Firmware/FirmwareText.swift` with its test
- Modify: `LibraryViewModel.swift` (one `@Published var firmwareStates: [UUID: FirmwareState]`, posting the usual notification), `LibraryViewModel+PodBox.swift` (call after the probe), `DevicesPreferencesView.swift`, `OLEDDisplay.swift` (ticker), `CLAUDE.md` (extension count and a short rule), `docs/PODBOX_CHECKS.md` (M16a passed; M16b, M17 named)

**Interfaces — produces:** `FirmwareState { installs: [FirmwareInstall]; sizes: [String: Int64]; record: FirmwareCheckRecord?; isChecking: Bool }`; `refreshFirmware()` after each probe; `checkFirmware(profileID:)` for the button; `checkDueFirmware()` after each probe, every hour and when the switch is turned on; `FirmwareText` (pure): the install line "PodBox · build of 13 Nov 2026", the answer line, the ticker.

- Automatic check: `checksForFirmware`, a profile matched by volume UUID, a live install with a source, `isDue`, and nothing busy: it waits for a running job. iPods are checked one after another. Each check first lists the installs again. Reading the iPod is a quiet read (`quietDeviceRead`) that Eject stops, and so is the walk for sizes; a stopped read or a device gone meanwhile stores nothing. A failure is stored with its date, so the daily check does not repeat, but it does not replace a `newer` found before, and when GitHub was never reached nothing is stored. The button always checks and always shows its failure.
- Section, above PodBox's: the live line; **Check for Updates**; the answer; for `newer` and `cannotTell` a **What's New** disclosure with the notes as plain text, "These notes cover only the newest release.", and **Open PodBox's Page** (the catalogue's address, not one from the answer); the daily switch; **Also on this iPod** with title, date and size of each parked install. Unknown live build: "CrateDigger does not know who made this build, so it cannot look for a newer one." A known maker without a file for the model: "CrateDigger cannot look for new firmware for this iPod model yet." Under the switch: "For every iPod. Takes effect at once, without Save." It says "Installing from CrateDigger comes in a later version." nowhere: what is not there is not mentioned.
- Sizes are walked only when the section is on screen.
- Ticker on DEVICES, below the update-art-cache step and above MUSIC DIR: prefix `NEW FIRMWARE`, text `PODBOX 23 DEC AVAILABLE`. Clicking opens Preferences ▸ Devices.

- [ ] `FirmwareText` tests for every answer, unknown dates, and dates in a fixed locale.
- [ ] Implement; build; run the app and Core suites once.
- [ ] Look at it: a renamed copy of the debug binary, `CRATEDIGGER_PODBOX_UI` with a FAT image outside `/Volumes` holding a made-up iPod (live 13 Nov, a parked backup), scratch home and crates folder; captures in light and dark. Commit.

## Left for the next plan

Download to disk, the installer, Update, Go Back, Put Back a Copy, switching. Changed defaults and theme sources join `FirmwareSource` there.
