# PodBox: plays back, playlists, video, and keeping an iPod in sync

## Status

Written 2026-12-24. The owner chose the scope and answered three questions that
day: PodBox work comes before Stock iPod support; SYNC may remove music, behind
a very clear confirmation; video conversion is part of the first version. They
then asked for the sprint to be finished without approving each design, so the
calls marked **(my call)** have not been seen by them.

Builds on `2026-11-11-podbox-integration-design.md` ("the November spec"). Its
Safety section and invariants I1 to I12 hold for everything here. PodBox facts
were read from its source at `a03f3dd4` (2026-12-23), not tried on a player.

## Why

CrateDigger fills an iPod well, but nothing comes back and nothing stays in
step. iTunes did all three. The owner uses a PodBox iPod every day.

**Goals.** Plays and skips come back. Playlists and crates go over. A video can
be converted for the iPod, or to a folder on the Mac, and sent to the right
shelf. An iPod can be told what to keep, and SYNC makes it so.

**Non-goals.** A video library on the Mac. Posters or episode data from the
internet. Lyrics, liner notes, audiobook features. Ratings (they wait for M9).
Scrobbling iPod plays. Reading PodBox's private `.dat` files. Writing anything
under `.rockbox`.

**Anti-goals.** Deleting a file CrateDigger did not send. Deleting because a
drive was unplugged or a crate was renamed. Counting a play twice. Writing
anything when a device is only plugged in.

## 1. Plays (November spec, phase 3)

As designed there, with these changes:

- **`playback.log` and its rotated copies only.** Since 2026-11-14 PodBox's
  `last.fm` mode writes both that log and `/.scrobbler.log`, so reading both
  would count every play twice. The scrobbler log is not imported at all.
- Rotated names are `playback_NNNN.log`; check the numbering in `playback.c`.
- 3b (scrobbling, ratings) is not built.
- The preview is the gate: it always shows, and Import is a button in it. It
  is also how the owner runs M6, so no separate switch.
- `ListeningStore` is only written after `refuseWhileLibraryDisconnected()`.

## 2. Playlists (November spec, phase 4)

As designed: BOM, one `<prefix>/<path>` a line, top level of the playlist
folder, journal-owned, foreign files never overwritten, no prefix no playlists.

- Behind a per-device switch, off, that the owner turns on after M7. Reuse the
  way M5 is recorded for artist pictures.
- What is kept is `KeptPlaylist` (kind + name). Section 4's rules use the same
  type, so a crate is ticked in one place.
- The player's own playlists are listed and can be imported to the library.

## 3. Video

### Rules (PodBox `viewers/video_viewer/video_format.c`, `files/video_class.c`)

- Plays on `ipodvideo`, `ipod6g` and `erosqnative`, from builds of 22 Dec 2026.
  A known older build or another model: the sheet says so and offers only a
  folder on the Mac.
- Written as `.m4v` always (PodBox issue 126: `.mp4` fails on a Classic 7G).
  H.264 Baseline, level 3.0, one reference frame, no B-frames, yuv420p, at most
  640x480; AAC stereo; `+faststart`. At most 30 frames a second **(my call)**.
- **Small** fits 320x240 (default, the author's advice). **Large** fits 640x480
  (for TV out). Never scaled up. Interlaced sources are deinterlaced, rotation
  is applied, sizes are even.
- Copied without re-encoding only when a probe proves every rule, headers
  included. When in doubt, convert.
- Audio: the track in the language the owner picks, else the default track.
  Subtitles: off, or one track burned in.
- FAT32 holds no file over 4 GB: refuse with a message before converting.

### Sorting and names

| Kind | Path at the volume root (or the chosen Mac folder) | `stik` |
|---|---|---|
| Movie | `Movies/Title (Year)/Title (Year).m4v`, `poster.jpg` | 9 |
| TV | `TV Shows/Show/Season N/Show SxxEyy.m4v`, `TV Shows/Show/poster.jpg` | 10 |
| Music video | `Music Videos/Artist - Title.m4v`, `Artist - Title.jpg` | 6 |

The kind is guessed from the source's tags, then its name (`S01E02`, `1x02`),
then its folder, then "Artist - Title" beside a short length; the owner corrects
it in the sheet. Tags written: title, year, show, season, episode, artist, stik.
Posters come only from the source: its cover, or an image beside it.

### Writing

- New roles `video` (`.m4v`) and `videoPoster` (`.jpg`), allowed only in those
  three root folders, enabled only for players that show video.
- ffmpeg writes to a staging folder on the Mac. The finished file is checked
  against the rules above, then goes through `DeviceTransferDoor`.
- Ours already there: skipped, or replaced when the owner ticks it. A foreign
  file there: left alone and reported.
- Videos run one at a time **(my call)**. Cancel stops the running ffmpeg and
  removes its partial file. Progress comes from ffmpeg.
- `isDeviceBusy`, `beginBusyJob`/`endBusyJob`, `finishDeviceSession` and the
  space check apply as for any send. Room is checked again before each file.

### Where it is

File ▸ Convert Videos…, "Send Videos…" on a device, and dropping video files on
a device. All open the same sheet. A dropped video never enters the library.

## 4. Keeping an iPod in sync

Per device, matched by volume UUID, any Rockbox or generic device profile that
uses the write door.

- **Keep on this iPod**: ticked crates, smart crates, playlists and artists.
  Nothing ticked means the feature is off and nothing changes.
- **What was sent.** The journal's audio records gain `libraryPath`. A separate
  small file per device keeps the set of device files the rules have covered.
  Anything that changes a track's path repoints it, as `ListeningStore.repoint`.
- **Plan** (pure, Core): wanted is every track the ticked sources resolve to.
  *To add*: wanted, not on the device by the existing matcher. *To remove*: a
  device file that **all** of these hold for: the journal proves we sent it and
  its size and date are unchanged; an earlier sync copied it for a tick; its
  library track still exists, in the store and on disk; no ticked source wants
  it. Music sent by hand is therefore never removed **(my call)**, even when it
  was ticked for a while, and a synced track sent again by hand is the owner's
  from then on.
- An album the device has another release of is added whole or not at all: the
  review's Replace takes the whole of the device's album away.
- **When removal is off for the whole run**, with the reason shown: the library
  is disconnected; a ticked source cannot be found or read; any ticked source
  that had tracks last time now resolves to none; a ticked list names files
  that are neither in the library nor on the Mac; the device catalog does not
  match the disk, also after SYNC has read the device again. With nothing
  ticked the feature is off, so unticking the last thing removes nothing, and
  Preferences says so.
- Plugging in only reads. DEVICES then shows one line: "12 TO ADD · 3 TO REMOVE
  · 48 NEW PLAYS".
- **SYNC** does the queue, then additions through the normal review, then
  removals, then playlists. Removals run before additions only when the
  additions do not fit without them.
- Plays are brought back by the same press when "Bring plays back when I sync"
  is on for the device. It is off until one import has been done by hand.

### The confirmation

Shown every time anything would be removed, never remembered, no "don't ask
again".

```
Remove 3 albums from IPOD?

These are no longer ticked for this iPod:
   Beach House · Bloom              10 tracks   82 MB
   Can · Tago Mago                   7 tracks  171 MB
   Zebra · Zebra                     9 tracks   74 MB

They will be deleted from the iPod. Your library on
this Mac is not touched.

[ Cancel ]   [ Sync Without Removing ]   [ Remove 26 Tracks and Sync ]
```

The whole list is there and scrolls. A part of an album says "3 of 12 tracks".
The remove button is destructive and **no key presses it**: Return does nothing,
Escape cancels. Every file is proven again at the moment of deletion. Removed
files are not backed up, since the library copy was just proved to exist; the
journal records them. A cover of ours goes once nothing else is left in its folder.

### Space

The device page splits used space into music, spoken word, video and other, plus
free, and shows what the plan would add and remove.

## Approaches considered

- **Remove everything not ticked**, as iTunes did. Rejected: it deletes music
  the owner put there by hand.
- **Read PodBox's database for plays.** Rejected: a private format that changes
  between builds; the log is text and holds more.
- **Mix videos into the library.** Rejected: album grouping and `LoadedTrack`
  are built for audio, and it would touch nearly everything.

## Checks owed on the real iPod

M6 (plays preview), M7 (playlists), and new ones, added to
`docs/PODBOX_CHECKS.md`: **M14** one episode and one music video, small and
large: shelf, poster, sound in step, resume. **M15** tick one test crate, sync,
untick one album, sync: only that album goes.
