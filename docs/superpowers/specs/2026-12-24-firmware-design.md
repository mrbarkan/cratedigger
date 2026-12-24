# Firmware: check for updates, install them, and try other firmwares

## Status

Written 2026-12-24 at the owner's request: "write the design for the update
check and installer. lay ground for support to other firmwares. I'd love to be
able to try different rockbox based firmwares easily from cratedigger".
Waiting for the owner's approval. Nothing is built.

PodBox facts were read from its source at `a03f3dd4` and its release of
2026-12-23, other projects from their release pages the same week, FAT facts
from tests on a disk image. **None of it was tried on an iPod.** Calls the owner
has not seen are marked **(my call)**.

This changes two earlier designs, which said CrateDigger never writes under
`.rockbox`: the November spec (`2026-11-11-podbox-integration-design.md`, "the
November spec") and the sync and video design of 2026-12-24. From here on:
**one installer may, and nothing else.**

## Why

The owner wants the iPod and CrateDigger to feel like the iPod and iTunes:
plug it in, see there is new firmware, press a button. Today updating means
finding the right zip, copying a hidden folder and hoping. Trying another
firmware means renaming hidden folders by hand, as the owner's own iPod shows:
beside the live PodBox it holds a `.rockbox_backup` with a build of 2026-08-11
that still has Doom and Quake in it.

**Goals.** See at a glance which firmware the iPod runs and whether a newer one
exists. Read what changes before updating. Update with one confirmation. Go
back with one. Keep several firmwares and switch between them. Never lose
settings, play counts or music. Adding a firmware is a new entry of data, not
new code.

**Non-goals.** Bootloaders: installing Rockbox on an iPod that never had it, or
a firmware that brings its own bootloader. Apple's firmware. Browsing themes
and games (the next two designs; this lays their ground). Players other than
the iPod Video and Classic in the first version. Building firmware.

**Anti-goals.** An iPod that does not start. Saying "up to date" when the check
failed. An update with no way back. Two firmwares mixed in one folder. Writing
anything because an iPod was plugged in.

## What the owner sees

In Preferences ▸ Devices, a **Firmware** section:

```
Firmware
PodBox · build of 13 Nov 2026                          [ Check for Updates ]
A newer PodBox is available: 23 Dec 2026.       [ What's New ]  [ Update… ]

Also on this iPod
  Unknown Rockbox build · 11 Aug 2026 · 328 MB               [ Switch To… ]
  .rockbox_backup

                                                [ Try Another Firmware… ]
```

DEVICES gets one line, `PODBOX 23 DEC AVAILABLE`, that opens this section.

**Update** opens a sheet. It never starts by itself.

```
Update PodBox on IPOD?

  From   13 Nov 2026
  To     23 Dec 2026

  Before you update                                    (from PodBox)
  ┌──────────────────────────────────────────────────────────────┐
  │ Holding Select on the radio now opens a menu …               │
  └──────────────────────────────────────────────────────────────┘
  Kept       your settings, library, play counts and game saves
  Replaced   PodBox's own files. 4 of them differ from the new
             ones and may hold your changes.                [ Show ]
  Theme      Jive is updated too, from PodBox's theme collection.
  First      a full copy goes to this Mac (195 MB)

  Your music is not touched.

                                   [ Cancel ]   [ Back Up and Update ]
```

While it runs: BACKING UP, PREPARING, CHECKING, SWITCHING. Cancel works until
SWITCHING, and leaves the iPod exactly as it was. The end screen says what to do
next, once: "Press Eject. The iPod asks to restart: answer **Yes**."

**Go Back** is a button in the same section for as long as the previous version
is kept: "Go back to PodBox of 13 Nov 2026? Plays and settings recorded since
the update stay with the newer version. They come back if you switch to it
again." When there are plays that have not been imported, it offers **Import
Plays First**.

**Try Another Firmware** lists what CrateDigger knows for this model, and
**Choose a Zip…** for anything else:

```
Try another firmware on IPOD

  RockPod     5.5 · 1 Aug 2026     by nuxcodes
  RockWheel   3.0.1                needs 181 MB
  Choose a Zip…

  It starts with its own settings and its own library, empty.
  Your music and playlists are shared by every firmware.
  PodBox stays on the iPod as it is. Switch back at any time.

  CrateDigger has not seen RockPod start on this iPod model.
```

The last line goes once the owner answers "Did it start?" with yes for that
firmware and model (kept on the Mac only).

**If something was cut off**, the first thing on DEVICES when the iPod is back
is `FIRMWARE NOT FINISHED`, and a sheet with two buttons, **Finish** and **Put
Back**, plus how to get the iPod to connect: hold Menu + Select until the logo
shows, then Select + Play.

## Approaches

1. **Unzip over the live folder.** What PodBox documents. Smallest, and good
   enough by hand. A cable pulled halfway leaves new and old files mixed, and
   the iPod may well start that way: between the owner's build and today's the
   audio decoders changed version, so it would start and play nothing. It also
   cannot serve a second firmware at all.
2. **Build beside, check, then swap (chosen).** A complete new folder is made
   next to the live one under another name, checked, and then two renames make
   it the live one. The old folder stays whole, so going back is two renames.
   Switching between firmwares is the same operation, so one mechanism, tested
   once, does everything. It needs room for a second copy (195 MB of the
   owner's 149 GB free) and there is one short moment, between the renames, with
   no live folder.
3. **Choose at start-up**, with a bootloader menu. Nicest to use. Rockbox's
   iPod bootloader does not support it, so it means our own bootloader work with
   raw disk writes: the one step that can really harm an iPod. Not now.

## Facts the design rests on

- **One live firmware.** The bootloader starts `/.rockbox/rockbox.ipod`, else
  `/rockbox.ipod`. The folder name is fixed when a firmware is built. So
  "installed" means "is named `/.rockbox`", and nothing about the bootloader
  changes.
- **The bootloader is no safety net.** It checks a sum and then, when the root
  fallback is missing too, can run the damaged image it has just loaded
  (`rb-loader.c`, `bootloader/ipod.c`; the same in Rockbox 4.0). **Nothing gets
  the name `/.rockbox` before it has been read back and compared.**
- **No firmware is not a dead iPod.** With no live folder the bootloader shows
  an error, and USB or the buttons bring Apple's disk mode, which is not on the
  disk's FAT volume. Read in source; the first hand check proves it.
- **`rockbox.ipod` names its model**: four letters (`ipvd` for the Video) and a
  sum seeded with the model number (5, Classic 71). Good against the wrong
  model, not against damage.
- **Old PodBox builds cannot be downloaded.** One release named `latest` is
  replaced each time. The copy made before the first update is the only way
  back to 13 Nov, so it is a condition, not a courtesy.
- **Same file name, different firmware.** PodBox and RockPod both publish
  `rockbox-ipodvideo-5g.zip`. A package is its source and its SHA-256.
- **PodBox reacts when the disk is given back.** It asks to restart when
  `rockbox.ipod` has a new date, and restarts without asking when the files in
  `library/database` have other dates than before. After either answer it can
  still write its settings into whatever is now `/.rockbox`.
- **Parked folders must carry `database.ignore`** or the owner's present build
  scans them for music. The live folder and `.rockbox_backup` both have it.
- **FAT32 has no single-step swap**, and renaming onto an *empty* folder
  succeeds silently.
- **Reading a file back right after writing it reads the Mac's memory**, not
  the iPod. Only after an unmount and a mount is it a real check.
- **The USB name tells who is answering**: "PodBox media player" with PodBox
  running, "Rockbox media player" for the others. Read off the owner's iPod:
  PodBox. Apple's disk mode says something else, to be recorded in M16.
- **The owner's theme, Jive, is not in the PodBox zip.** It comes from the
  separate `podbox-themes` project and PodBox says themes go with a firmware.

## Design

### Words

A **firmware source** is a project that publishes builds. A **package** is one
downloaded, checked zip. An **install** is one complete firmware folder on the
iPod: the **live** one is `/.rockbox`, the others are **parked**. A **receipt**
is what the Mac remembers of an install CrateDigger made.

### Core types (`Services/Firmware/`)

- `FirmwareSource`: id, name, author, homepage, `family` (`podBox`, `rockbox`),
  `releases` (`.gitHub(repository, tag)` where the tag is a rolling one or the
  newest release), per `Target` a list of asset name patterns, `needsBootloader`,
  where its themes come from, and a one-line description. `FirmwareCatalogue` is
  a JSON file inside the app holding a list of these. It is not fetched.
- `FirmwareRelease`: source, title, publish date, commit when known, notes as
  plain text, asset name, URL, size and SHA-256.
- `FirmwareIdentity`: what an install is, from its folder alone: target, build
  text and date, family, and the source when a receipt or the contents prove it,
  else "Unknown Rockbox build". `DeviceFirmwareProbe` learns to read a named
  folder; today it only knows `.rockbox`.
- `FirmwarePackage`: opens and checks a zip.
- `FirmwareInstaller`: the only type that writes. `FirmwareInstallPlan`: pure,
  what it will do. `FirmwareInstallRecord`: the steps done, on the Mac.

### Checking for updates

By button, or once a day when an iPod is connected if the owner turns on "Look
for new firmware when an iPod is connected". **(my call)** It starts off: today
nothing is fetched for a device unless asked.

One request to GitHub for the release. The answer is one of four, never two in
one:

| Answer | When |
|---|---|
| Up to date | The receipt's SHA-256 equals the release's; or, with no receipt, the CRC-32 of the live `rockbox.ipod` equals the one in the zip's own list, read from the zip's last 64 KB |
| Newer available | Neither matches and the release is of a later day than the build |
| Can't tell | Neither matches and the days are the same or unknown: "There may be a newer build" |
| Could not check | Anything failed, with the reason. GitHub allows 60 requests an hour per address, so a refusal says to try later |

Notes: the current release's, always. PodBox replaces its notes each time, so
for older ones we show those we can find, under "Notes we could find since your
build". Notes are other people's text: shown as plain text, links not live.

### The package

Downloaded to the Mac with resume, over HTTPS, from the source's own hosts. Its
SHA-256 is read from the release *before* the download; if it does not match
afterwards the release is read again once (it may have been replaced meanwhile),
then refused. Then all of this, or nothing is installed:

- every entry's CRC; no links; no absolute or `..` paths; no names FAT cannot
  hold or that differ only in letter case; a cap on unpacked size and count
- only entries under `.rockbox/` are taken. Anything beside it is listed. A
  bootloader file beside it means "needs its own bootloader": refused
- `rockbox-info.txt` says the iPod's own `Target`
- `rockbox.ipod` has that model's letters and sum
- the decoders in `.rockbox/codecs` are all there and agree with each other
  (PodBox's `tools/codecs` holds Windows files and is not looked at)

PodBox's `-no-tools` zip is preferred: the rest is Windows programs. Every
installed package is kept on the Mac, since old ones cannot be fetched again.

A zip the owner picks passes the same checks, minus the published SHA-256, and
the sheet says who made it is not known. That is how official Rockbox gets on
at first: its servers ask automated visitors to stay away, so the app opens its
download page instead of fetching. **(my call)**

### Folders on the iPod

All are direct children of the root; a folder moved up from inside another one
leaves a fault on FAT.

| Name | What |
|---|---|
| `/.rockbox` | live |
| `/.rockbox-cd-new` | being built; never live |
| `/.rockbox-cd-<source>-<build>[-n]` | parked by CrateDigger |
| `/.rockbox_backup`, `/.rockbox-old-*`, … | someone else's. Listed; never renamed, changed or deleted unless the owner presses Switch To or Remove on it |

`DeviceWritePolicy` refuses the whole `.rockbox*` family, by prefix, to every
other writer, and the `._` cleanup and the music scans skip it.

### Update, step by step

0. **Look.** The iPod is matched by volume ID, nothing else is running, the
   charge or power state is not known so the sheet says to leave it plugged in,
   there is room on both sides for the unpacked size plus a margin, and there
   is no unfinished install.
1. **Back up** the whole live folder to
   `Application Support/CrateDigger/Firmware/<profile>/backups/…`, with dates,
   the `.new` files included, and `._` files left out. Every file is hashed on
   both sides. A file that cannot be read stops the update.
2. **Prepare** `/.rockbox-cd-new`, `database.ignore` first: everything from the
   backup, with the package laid over it, `codecs` and `langs` taken from the
   package alone. That is PodBox's documented result, built elsewhere. Kept from
   the old folder although the package has them: a theme's `.preferences` (the
   owner's Theme Options). Dates of the owner's files are kept; `rockbox.ipod`
   gets a new one so PodBox notices.
   The active theme, when it is not in the package but in the source's theme
   collection, is brought up to date the same way. When it is in neither, the
   sheet says it may look wrong and that Scrim is there to fall back on.
3. **Check.** Flush, unmount, mount again, read the new folder back and compare
   every hash. A mismatch deletes the new folder and stops.
4. **Swap.** Record the step; check the parked name is free; rename the live
   folder to it; flush; record; rename the new one to `/.rockbox`; flush;
   record. Then probe again.
5. **Say what to do next**, and write the receipt with its list of files.

### Going back and switching

Both are step 4 alone, on a folder that already exists, after that folder has
passed the package's own checks on `rockbox.ipod`, `Target` and codecs, and has
its `database.ignore`. A folder with a receipt is also compared with it, apart
from the files its firmware writes.

Going back uses the old folder with its own library. Never the new library
under the old firmware: an older build does not step a library back.

A **new firmware** is steps 0 to 5 with nothing brought over. A second firmware
never sees the first one's folder, because installing one over another converts
or removes files the first one needs.

**Another firmware is only switched to in Apple's disk mode. (my call)** With
PodBox running, PodBox would still write its settings into the other firmware's
folder and might start it in a way nobody has tried. The sheet shows the
buttons, watches the USB name and goes on by itself when the iPod is back. An
update of the same firmware, and going back to an earlier build of it, is
allowed with the firmware running; that is what PodBox supports.

CrateDigger keeps the previous version and asks before removing anything older.
Removing a parked install is a separate button with its own confirmation, only
after the Mac has a checked copy of it. Parked installs can also be moved to the
Mac and back.

### When it is cut off

Each step is written to the Mac before it is done, with the volume ID, so the
state after a pulled cable is known. On the next connect the app only looks:

| Found | Offered |
|---|---|
| `/.rockbox`, and a new folder that was never finished | Remove the unfinished copy, or start again |
| No `/.rockbox`, parked and checked new folder there | Finish, or Put Back |
| No `/.rockbox`, no record (another Mac, or done by hand) | The installs found, to choose from |
| A `/rockbox.ipod` in the root | A note: it starts when `/.rockbox` cannot, and hides a fault |

Before Finish or Put Back the disk is checked (`diskutil verifyVolume`), since a
pulled cable can leave FAT inconsistent. A fault stops here and names Disk
Utility; CrateDigger does not repair a disk by itself.

### What CrateDigger itself must notice

- `isDeviceBusy` and the quit wait include an install. No transfer, SYNC or
  cleanup runs beside it, and it does not start beside one.
- After a swap the firmware is probed again, and pictures, playlists, plays and
  video follow the new one's abilities. Under a plain Rockbox the PodBox
  features go quiet rather than write.
- Checks the owner passed (M5, M7, M15) are remembered per firmware family, so
  a pass on PodBox does not count for another.
- Plays are read from the live install. Before a switch or Go Back the app
  offers to import them. A parked install's log is not read.
- Music, its catalogue, the journal and the ticks do not change: the music is
  outside the firmware folders. The other firmware needs one database update to
  see it, and the end screen says so.
- A folder's family is read from its receipt first. `library/format.dat` alone
  no longer means PodBox once a fork can carry that file.

## Safety rules

- **F1. One installer.** Only `FirmwareInstaller` writes or renames `.rockbox*`,
  through its own file with its own entry in the write-door lint. The ordinary
  policy still refuses it.
- **F2. The owner starts it.** Nothing is installed, swapped, finished or
  removed because of a mount, a check or a timer.
- **F3. A checked copy first.** No live folder is parked before the Mac holds a
  copy with equal hashes.
- **F4. Never write into the live folder.** Not one file, not even a fix.
- **F5. Nothing unchecked goes live.** Read back after a new mount, all of it.
- **F6. The right iPod.** Volume ID, checked again before each rename.
- **F7. Never onto a name in use.** Checked right before each rename, empty
  folders included.
- **F8. Unknown is not up to date**, and unknown is not compatible.
- **F9. What CrateDigger did not make stays** until the owner acts on that very
  item.
- **F10. Music is outside.** The installer cannot name a path that is not under
  `/.rockbox*`.

## Order of work

1. **Ground.** The catalogue and types, the zip reader and package checks, the
   probe on any folder, the prefix rule in the policy, receipts. No device is
   written to.
2. **Update check** and the Firmware section, read only. Lists parked installs.
   Can be released by itself.
3. **Update and Go Back** for PodBox, behind check M16.
4. **Switch and Try Another**: the owner's `.rockbox_backup`, a picked zip, then
   RockPod and RockWheel, behind M17.
5. Themes, then games: each its own design, on the same sources, packages and
   checks. A theme goes *into* a firmware folder, so F4 needs a careful, narrow
   exception there; that is why it is not slipped in here.

ProkBox5g and ModernPodOS bring their own bootloader and are left out. Others
are a catalogue entry each once their zip passes the checks.

## Tests

- Package checks against zips made in the test: each refusal once.
- Planner as pure values: every table above, and generated folders proving that
  no owner file is missing from the new folder and nothing outside `/.rockbox*`
  is ever named.
- Installer on `FakeIPod` and on the FAT image: **cut off after every single
  step**, then Finish and Put Back each lead to a complete, startable folder.
  No space, a file that changes meanwhile, a name taken, another volume at the
  same path, damage that only shows after the new mount.
- `assertPlayerStateUntouched()` stays for every other writer. The lint covers
  the new folder.
- A real download only by hand.

## Hand checks

Order matters. A spare iPod Video with the Rockbox bootloader is better for M16
than the daily one, if the owner has one.

- **M16a. The way back works at all.** With a checked copy on the Mac: park the
  live folder, restart, see what the iPod shows, connect, Put Back. This
  proves the one moment the design cannot avoid.
- **M16b. Update PodBox** and use it a day: settings, plays, ratings, theme,
  playing, video. Then Go Back, then forward again.
- **M17. Another firmware**: switch to the August build in disk mode, play a
  song, switch back; PodBox has its plays and settings.

## Questions for the owner

1. Is there a spare iPod Video for M16a, or is it the daily one?
2. Should the app look for new firmware by itself once a day when an iPod is
   connected (off at first), or only when asked?
