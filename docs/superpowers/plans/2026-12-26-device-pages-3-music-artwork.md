# Device pages, step 3: Music and Artwork, with the first tries

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The owner ticks what stays on the iPod, sees what the next Sync does and why, brings plays and playlists over, and sets how covers and artist pictures land there, on two pages.

**Architecture:** Core decides what each page shows (`MusicPageValues`, `ArtworkPageValues`) and when a first try counts as done (`DeviceFirstTry`, from the write journal). The views draw it and ask for work through `DevicePagesModel.press`. Everything that writes is what exists today.

**Tech Stack:** as step 1.

**Spec:** `docs/superpowers/specs/2026-12-25-device-pages-design.md`, "Music", "Artwork", "Every change counts at once", "Try one first", "Where the notes go".

## Global Constraints

Those of `2026-12-25-device-pages-1-ground.md`, and:
- What Sync, plays, playlists, pictures and covers write does not change. No new write path; the gates of M5, M7 and M15 hold back exactly what they do today, and marks already passed stay passed.
- A tick is saved through `changeExternalDeviceProfile`, one field at a time, never from a copy held by the view.
- Ticks are off from pressing SYNC until it ends, its questions included.
- Neither page reads the device in a view body or on the main actor. The journal is loaded off the main actor.
- A library of 14,000 songs, 2,000 artists and 300 crates must scroll and filter without a pause that is felt.
- Texts say "device" where the kind is not an iPod.

## Review Focus

1. A ticked list that is gone from the library, or whose drive is away: it is listed first and can be unticked, and nothing is removed for it (Task 1).
2. The first try was done on another iPod that uses the same saved device: it does not count (Task 1).
3. Artists still being read: ticked ones are not called missing (Task 1).
4. Two lists with the same name of different kinds, and names that differ only in case (Task 1).
5. Ticking quickly, many in a row, while a compare runs: no tick is lost and the board ends right (Task 2).

---

### Task 1: What the two pages show, and what counts as tried

**Files:** Create Core `Services/DevicePages/{DeviceFirstTry,MusicPageValues,ArtworkPageValues}.swift`. Test one file each.

```swift
/// A first try the owner does before CrateDigger does all of it.
public enum DeviceFirstTry: String, CaseIterable, Sendable { case picture, playlists, removal   // "M5", "M7", "M15"
    public var check: String
    /// From records of this very volume; a record or a disk with no ID never counts. A later removal does not undo it.
    public static func done(in records: [DeviceFileRecord], volumeUUID: String?) -> Set<DeviceFirstTry>
}
public struct DeviceTryCard: Equatable, Sendable {   // title, text, steps, menuPath, first: Key?, passed: Key, whyNot, isPassed
}
public struct MusicPageValues: Equatable, Sendable    // lead, keep groups with counts, ticked count, hasIncompleteTicks, isLocked + why, nextSync, plays, playlists, tries, notes
public struct ArtworkPageValues: Equatable, Sendable  // covers, coversOffLine, sizes, warning, example rows, pictures, try, notes
```

- `done`: a `created` or `replaced` record with the artist picture role counts for `.picture`, with the playlist role for `.playlists`; a `deleted` record of audio made by a Sync's removal for `.removal`. A try that found it already right counts for the session (a set like `FirmwareTryOpened`, by device and disk).
- `It Shows Up`, `It Plays`, `Works`: off until `done`, off while known only by name or not connected, with the reason. Only the owner's press passes a try. `Try Again` takes it back.
- *Next Sync*, list by list: what each ticked list adds, and the removals by album with why. The words for a stop are `DeviceKeepText`'s, each with its remedy: The Ticks Are Right, Choose… (known by name), Rescan, connect the library drive. Nothing ticked, not compared yet and nothing to do each have a line.
- Plays: count waiting, last import, `Bring plays back when I sync` off until one import by hand, and its caption once on.
- Playlists: `Write One Playlist` before the try and `Write Now` after; the ones made on the iPod with Import. Without PodBox's catalogue: `DevicePlaylistPlanner.noCatalog`.
- Covers: Keep, Make smaller, Leave out are `preserve`, `compatReembed`, `none`. Sizes keep Original and any saved size, and show only for Make smaller. When songs are copied as they are, those choices are off and a line says why. With Keep on Rockbox the grey covers warning. The example uses the saved layout and picks.
- Artist pictures only where the device takes them, or for a Rockbox iPod that is away; off, one folder, by artist.
- [ ] **Step 1: Failing tests** for all of it and the Review Focus. A test walks every row of today's Artwork, Keep, Plays, Playlists and PodBox sections and names its place on a page.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5: Commit** `feat(devices): what Music and Artwork show, decided in Core`.

### Task 2: The Music page

**Files:** Create App `DevicePages/{MusicPage,MusicKeepList,DeviceTryCardView}.swift` and the Carbon controls it needs in `DevicePageControls.swift` (tick, two- or three-way choice, switch, filter field), to be shared by the later steps. Modify `DevicePages.built`, `DevicePagesModel`, `KnownDevices`, `LibraryViewModel+DevicePages`, `+DevicePageSample`. Tests: `DevicePagesModelTests`, `DevicePageInkTests`.

- Look: pictures 02 and 11 of B, and the prototype `Music.swift`. Ticks in columns by kind; the two boards columns fold under the list where the panel is narrow.
- The lists are followed one by one as `DeviceKeepSection` does; artists come from `libraryArtistNames()`. Rows are lazy.
- A tick shows at once and the next compare follows by itself, as today (`wireDeviceKeep`).
- Every key calls what the old section calls.
- [ ] Failing model tests, implement, pass, captures of: many lists, filter, Ticked, nothing ticked, gone lists, each stop, plays waiting, never imported, tries open and passed, made on the iPod, no PodBox, not an iPod, syncing, unplugged, held. **Commit** `feat(devices): the Music page`.

### Task 3: The Artwork page

**Files:** Create App `DevicePages/ArtworkPage.swift`, and the pop-up in `DevicePageControls.swift`. Modify as Task 2.

- Look: picture 03 of B, and the prototype `Artwork.swift`.
- `Send One Picture` names the artist and asks, then runs `writeArtistPicturesFromSheet`'s path for one. Which artist: the first ready one, as `ArtistPictureSession.applySelection` picks.
- `Remove Those CrateDigger Added…` asks as today.
- [ ] Failing tests, implement, pass, captures: each cover choice, copy mode, a saved odd size, pictures off, one folder, by artist, try open, sent, passed, no PodBox, not an iPod, unplugged, held. **Commit** `feat(devices): the Artwork page`.

### Task 4: Proof

- [ ] Whole suites; captures in each interface style and three themes, light and dark, 1200 × 820 and 1400 × 920.
- [ ] On a FAT image: tick, Sync adds, untick, Sync removes one album, Works turns on; write one playlist, It Plays turns on; send one picture, It Shows Up turns on; import plays and undo; unplug on each page. `.rockbox` unchanged but for what playlists write.
- [ ] Browser timing as in step 1, and the tick list with the big library.
- [ ] Two independent reviews (behaviour, looks) and their fixes.
