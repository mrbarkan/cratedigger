# Firmware: check for updates, install them, and try other firmwares

## Status

Written 2026-12-24 at the owner's request: "write the design for the update
check and installer. lay ground for support to other firmwares. I'd love to be
able to try different rockbox based firmwares easily from cratedigger".
Third version, after two reviews and a rehearsal on the Mac with a copy of the
owner's real folder. **Approved by the owner on 2026-12-24.** M16a passed the same
day and changed how a switch is done ("Going back, switching, trying"). Branch `feat/firmware`, from
`feat/podbox-sync`, which it needs.

**Built on 2026-12-25: steps 1 to 3 below** (update check, Update, Go Back, Switch
To between installs of one firmware, Remove, Put Back a Copy, and what is offered
after a run that was cut off). Tested on a fake iPod and on a FAT image, cut off
after every single step, and gone through on screen with a copy of the owner's
folder and the real release of 2026-12-23. **M16b is half done:** on 2026-12-25
its steps 1 to 7 passed on the owner's iPod (update from PodBox of 13 Nov to 25
Dec; all 265 files as published, nothing of the owner's missing, the old folder
parked). Steps 8 to 11, a day of use, Go Back and forward again, are open and
come before any release. Not seen on screen: an iPod that really hangs,
a Mac that really sleeps, a release that is replaced in the middle, the questions
answered with Yes, Import Plays First.

**Step 4 was built the same day** (Try Another Firmware, a picked zip, the switch
in two halves) and went through an attack review, whose 22 findings changed what
is said below. Tested on a fake iPod, on a FAT image and with the real zips of
the three projects, and gone through on screen on a FAT image (which found one
more bug, fixed). The whole Core and App suites passed with the FAT classes on
2026-12-25. **Another firmware has never been run on an iPod: M17, by the owner,
comes before any release.** On real hardware still unproven: the USB names,
eject, disk mode, the buttons, and whether RockPod or RockWheel start. Not built:
step 5.

PodBox facts were read from its source at `a03f3dd4` and its release of
2026-12-23, other projects from their release pages the same week, FAT facts
from tests on a disk image. On the owner's iPod one folder was renamed away and
back (M16a). Calls the owner has not seen are marked
**(my call)**.

Decided by the owner on 2026-12-24:

- CrateDigger may look for new firmware once a day.
- The first test may run on their connected iPod.
- Themes come along in an update. They are installed separately from the
  firmware, and EQ has its own settings files, "and so on": none of it, nor
  playlists, firmware options or sound options, is ever overwritten.

This changes two earlier designs (the November spec,
`2026-11-11-podbox-integration-design.md`, and the sync and video design of
2026-12-24), where CrateDigger never writes under `.rockbox`. From here on one
installer may. The November spec's single exception, `known_artists.txt` behind
M13, is unchanged and stays off.

## Why

The owner wants the iPod and CrateDigger to feel like the iPod and iTunes: plug
it in, see there is new firmware, press a button. Today updating means finding
the right zip, copying a hidden folder and hoping. Trying another firmware means
renaming hidden folders by hand, as the owner's iPod shows: beside the live
PodBox is a `.rockbox_backup` with a build of 2026-08-11 that has Doom in it.

**Goals.** See which firmware the iPod runs and whether a newer one exists. Read
what changes before updating. Update with one confirmation, go back with one.
Everything the owner set or added comes along. Keep several firmwares and
switch between them. Adding a firmware is a new entry of data, not new code.

**Non-goals.** Bootloaders: putting Rockbox on an iPod that never had it, or a
firmware that needs its own. Apple's firmware. Browsing themes and games (the
next two designs; this lays their ground). Other players: the first version has
entries for the iPod Video only, and any other model sees just the firmware
line. The Classic follows as data plus its own hand check. **(my call)**

**Anti-goals.** An iPod that does not start. A lost setting, play or theme.
Saying "up to date" when the check failed. An update with no way back. Two
firmwares mixed in one folder. Writing because an iPod was plugged in.

## What the owner sees

In Preferences ▸ Devices, a **Firmware** section:

```
Firmware
PodBox · build of 13 Nov 2026                          [ Check for Updates ]
A newer PodBox is available: 23 Dec 2026.                       [ Update… ]
[x] Look for new firmware once a day when an iPod is connected

Also on this iPod
  Unknown Rockbox build · 11 Aug 2026 · 328 MB    [ Switch To… ] [ Remove… ]

Copies on this Mac: 2 · 340 MB       [ Show in Finder ] [ Put Back a Copy… ]
                                                 [ Try Another Firmware… ]
```

DEVICES gets one line, `PODBOX 23 DEC AVAILABLE`, that opens this section.

**Update** opens a sheet in the main window, shown the way the Videos sheet is:

```
Update PodBox on IPOD?

  13 Nov 2026  →  23 Dec 2026

  What PodBox says about it
  ┌──────────────────────────────────────────────────────────────┐
  │ Before you update: …                                         │
  └──────────────────────────────────────────────────────────────┘
  Stays yours   settings, EQ and sound, themes and their options,
                menus, library, plays, bookmarks, game scores
  New defaults  [x] Keep volume and dock sound as they are now    [ ? ]
  Themes        [x] Get the newest version of Jive too
  Replaced      PodBox's own files
  First         a full copy goes to this Mac (166 MB)

  Music and playlists are not touched. Keep the iPod plugged in.

                                   [ Cancel ]   [ Back Up and Update ]
```

It runs through BACKING UP, PREPARING, CHECKING, SWITCHING. Cancel works until
SWITCHING and leaves the live firmware as it was. Then: "Press Eject. The iPod
asks to restart: answer **Yes**. It may also restart by itself. Until it has,
music may not play."

**Go Back** returns to the install this one was built from: "Go back to PodBox
of 13 Nov 2026? Settings and plays made since the update stay with the newer
version, and are there again when you switch to it." If there are plays not yet
imported, **Import Plays First** is offered.

When a newer build is already parked on the iPod, the main button is **Switch to
23 Dec 2026 (used until 20 Jan)**, not Update; otherwise the owner would get a
second 23 Dec without that month in it.

**Try Another Firmware** lists what CrateDigger knows for the model:

```
  RockPod     5.5 · 1 Aug 2026
  RockWheel   3.0.1 · needs about 200 MB
  Choose a Zip…

  It starts with its own settings and an empty library of its own.
  Your music and playlists are shared by every firmware.
  PodBox stays on the iPod as it is. Switch back at any time.
  CrateDigger has not seen RockPod start on this iPod model.
```

**If something was cut off**, the first line on DEVICES is `FIRMWARE NOT
FINISHED`. It opens a sheet that says what was found and what each button does.

## Approaches

1. **Unzip over the live folder**, as PodBox documents. Smallest. A cable pulled
   halfway leaves new and old files mixed: between the owner's build and today's
   the audio decoders moved to another memory address, so the iPod would start
   and play nothing. It cannot serve a second firmware at all.
2. **Build beside, check, then swap (chosen).** A complete new folder is made
   next to the live one, checked, and two renames make it live. The old folder
   stays whole. Going back and switching are the same operation, so one
   mechanism, tested once, does everything. It needs room for another copy, and
   there is one short moment without a live folder.
3. **Choose at start-up** in a bootloader menu. Nicest to use. Rockbox's iPod
   bootloader cannot, so it means raw disk writes: the one step that can really
   harm an iPod. Not now.

## Facts the design rests on

- **One live firmware.** The bootloader starts `/.rockbox/rockbox.ipod`, else
  `/rockbox.ipod`. The name is fixed in each firmware. The bootloader itself is
  not touched by anything here.
- **On the Video the bootloader is no safety net.** It checks a sum, and then,
  when the root fallback is missing too, can run the damaged image it has just
  loaded (`rb-loader.c`, `bootloader/ipod.c`; the same in Rockbox 4.0).
- **On the Video, no firmware is not a dead iPod.** The bootloader shows an
  error, and USB or the buttons bring Apple's disk mode. Proven in M16a.
- **Old PodBox builds cannot be downloaded.** One release, `latest`, is replaced
  each time. A copy of the owner's 13 Nov install was made and compared on
  2026-12-24 (1,308 files, 166 MB, 13 seconds); it is the only one.
- **Same file name, different firmware.** PodBox and RockPod both publish
  `rockbox-ipodvideo-5g.zip`.
- **An eject hands the disk back to PodBox**, which then reads and writes its
  folder. An unmount alone does not (M16a).
- **Apple's disk mode cannot be trusted with long work.** In M16a it stopped
  answering some ten seconds into reading the firmware folder, and macOS dropped
  the disk after three minutes of retries. The same files read in 12 seconds
  with PodBox running, before and after. Why is not known. Renames, an unmount, a
  mount and a disk check had worked in it just before.
- **PodBox restarts after a swap.** It asks when `rockbox.ipod` has another
  date, and restarts without asking when anything in `library/database` differs,
  dates and order included. It may first save settings into whatever is now
  `/.rockbox`.
- **Parked folders need `database.ignore`**, or the owner's present build may
  scan them for music. Both folders on the iPod have it.
- **FAT32 has no single-step swap and no exclusive rename**, and a rename onto
  an *empty* folder succeeds silently.
- **Reading back right after writing reads the Mac's memory**, not the iPod.
- **The USB name can prove a firmware is running, not that none is.** "PodBox
  media player" and "Rockbox media player" are certain. RockWheel gives Apple's
  own name, and so does PodBox with Identify As changed.
- **PodBox saves only settings that were changed.** So a new build's new
  *defaults* do apply to an untouched settings file. From the owner's build to
  today's, volume stops at 0 dB instead of +6, moves in Perceptual instead of
  Direct steps, and a dock or car gets the music without EQ. PodBox said so in
  the notes of an earlier December release; today's notes do not.

## What comes along in an update

Checked file by file on 2026-12-24 with the owner's real folder and the new
package. The rule needs no list of names, so a file nobody thought of is kept:

> The new folder is everything in the old one, with the package's own files
> laid over it. Where both have a file and it holds the owner's choices, the
> owner's wins.

Names are compared as FAT does, without letter case or Unicode form, and the old
folder's spelling is kept.

| | |
|---|---|
| `/Playlists`, `/Artwork`, music, videos, `/Games` | Outside the firmware folder. The installer cannot name them |
| `config.cfg`, `.resume.cfg` and their `.new` and `.old`: settings, sound, menus, current theme | Kept. Not in the package. All 34 settings the owner has are known to the new build |
| **EQ and sound**: saved EQ presets in `eqs/`, headphone corrections in `eqs/headphones/`, `eq_fits.dat`, `hearing.txt`, saved sound profiles, `sound-usb-dac.cfg`, `sound-dock.cfg`, `sound-bluetooth.cfg` | Kept. The package has none of them |
| Current playlist, `library/`, `logs/`, `notes/`, shortcuts, radio stations, key map, bookmarks, game scores and options | Kept |
| `games/saves/*.sus`, a game left in the middle | Copied, but only the build that wrote it can resume it, and PodBox deletes it when the game is opened. When there is one the sheet says: "A game you left in the middle starts over. Finish it first, or go back to resume it." |
| `themes/*.usercfg`, `themes/*.preferences`: theme options | Kept, **also when the package or a theme brings its own**. PodBox fills in what is new. A `.preferences.new` without its `.preferences`, left by a cut-off save, counts as the owner's file |
| `langs/overrides.cfg` and other added language files | Kept. A `.voice` file is kept too, but a new build refuses an old one, so the sheet says to install it again |
| **Themes installed separately**, all of them, with their fonts, icons, pictures and `.colours`, and looks the owner saved | Kept; see below |
| `tagnavi_user.config`, `tagnavi_custom.config`, `library/user/trim.txt` | Kept. PodBox's own places for the owner's edits |
| PodBox's own files, `tagnavi.config` and `trim.config` among them | Replaced |
| `codecs/`, `tools/` | From the package alone, so no old decoder is left behind. If the old folder has `tools/`, the zip with tools is used |

An edit made straight into one of PodBox's own files is replaced, and stays in
the previous install. With a receipt the sheet names such files. For the first
update there is none, so it says it in words. For this owner it was checked by
hand: their `tagnavi.config`, `trim.config` and Jive files equal published ones.

**Defaults that changed.** A source lists, per build date, settings whose default
changed, with the old value and a sentence. For each one the owner's `config.cfg`
does not mention, the old value is *added* as a line in the new folder's copy, so
the iPod keeps behaving as it did; a line that is there is never changed. It is
one box in the sheet, ticked. For PodBox before December 2026: `volume limit`,
`volume adjustment mode`, `dock and car sound`. The exact values are proven in
M16b. **(my call)** The list is ours to keep, so it can miss one; when releases
were skipped the sheet says "These notes cover only the newest release."

**Rehearsed on 2026-12-24**, on the Mac: the owner's folder plus 29 invented
files (EQ presets, headphone correction, sound profiles, a separately installed
theme, another letter case, a cut-off save), with today's Jive and PodBox laid
over by this rule. Nothing was lost and no file of the owner's changed. That
rehearsal becomes a test.

**Themes.** Every theme that is not in the package comes along unchanged. If the
source has a theme collection (`podbox-themes`) and it holds that theme, the
newest version is laid over it when the box is ticked. Order: old folder, theme,
package, so a font both bring is the package's. A theme zip passes the zip
checks, and may only hold `themes`, `wps`, `fonts`, `icons` and `backdrops`. If
it cannot be fetched or fails, the theme stays as it was, the update goes on and
the end screen says so. A theme from elsewhere is kept, with one line: "Made for
an older PodBox. If it looks wrong, choose Scrim." Then the files the active
theme names are looked for. One that the old folder had and the new one lacks
stops the update before the swap; one that was already missing does not.

A **different firmware** gets none of this. It starts clean, since it may not
understand PodBox's files, and PodBox's own folder waits untouched.

## Design

### Words

A **source** is a project that publishes builds. A **package** is one checked
zip. An **install** is one complete firmware folder: the **live** one is
`/.rockbox`, the others are **parked**.

Every folder CrateDigger builds holds a small **receipt**,
`/.rockbox*/cratedigger.json`: a random install ID, source, build, the package's
SHA-256, the ID of the install it was built from (or, when that had no receipt,
the SHA-256 of its `rockbox.ipod`), and name, size and hash of every file the
packages brought. The Mac keeps a copy. A receipt counts only
while its hash of `rockbox.ipod` equals the file beside it, so a firmware laid
over it by hand is not mistaken for ours. **The disk decides**, never the Mac's
memory: a second Mac sees the same.

### Core types (`Services/Firmware/`)

- `FirmwareSource`: id, name, homepage, `RockboxFlavour`, where releases are
  (GitHub repository, rolling or tagged), asset name patterns per `Target`, how
  its build is read (a date, or a version compared with the tag), theme
  repository, changed defaults, and the sentence about its music library. `FirmwareCatalogue` is a
  Swift array of these: PodBox, RockPod, RockWheel. **(my call)**
- `FirmwareRelease`: title, date of the file itself, notes as plain text, asset
  URL, size, SHA-256.
- `FirmwareInstall`: the existing `DeviceFirmware` plus folder name, receipt and
  source. `DeviceFirmwareProbe` learns to read a named folder. A valid receipt
  sets the flavour, so the whole app gets one answer to "is this PodBox?"
- `FirmwarePackage` opens and checks a zip; `FirmwareInstallPlan` is a pure
  value; `FirmwareInstaller` is the only type that writes, on `DeviceFileIO`.

### Checking for updates

Once a day while an iPod with a known source is connected, and by button. On,
with a switch. Requests carry nothing about the owner or the iPod.

An unknown build is not checked; its row says so.

| Answer | When |
|---|---|
| Up to date | A valid receipt has the release's SHA-256. Without one: `rockbox.ipod` **and every decoder** equal the zip's by CRC |
| Incomplete | `rockbox.ipod` equals, a decoder does not. Update is offered |
| Newer available | The release's file is at least one day newer than the build, in UTC, or its version is higher |
| Newer than the release | The build is from a later day than the release's file |
| Can't tell | Anything else: "There may be a newer build" |
| Could not check | It failed, with the reason. Never shown as up to date |

The release comes from GitHub's API, 60 requests an hour per address without an
account, so a refusal says to try later and the daily check is not repeated. A
failed daily check leaves a newer release found before in place, and one that
never reached GitHub is tried again within the hour.
CRCs come from the end of the zip with an explicit from-to range (GitHub refuses
"the last N bytes"). Only the current release's notes are shown, as plain text;
PodBox replaces them each time.

### The package

Downloaded whole to a file over HTTPS, redirects over HTTPS only, with Try
Again. SHA-256 is read before the download; on a mismatch the release is read
again once, since it may have been replaced meanwhile, then refused. Then:

- Our own small reader: the zip's central directory, stored and deflate only,
  through the system's zlib. No new dependency, and no `unzip` that writes
  before we look. Encrypted, ZIP64 and multi-part zips are refused.
- At most 150 MB zipped, 500 MB unpacked, 10,000 entries. CRC of each.
- No links, absolute or `..` paths, names FAT cannot hold, or two names that
  differ only by case. Only entries under `.rockbox/` are taken. A bootloader
  beside it means "needs its own bootloader" and is refused.
- `rockbox-info.txt` has the iPod's own `Target`.
- `rockbox.ipod` has the model's letters (`ipvd`), and its first four bytes,
  big-endian, equal the model number (5) plus every byte after the eighth.
- `.rockbox/codecs` holds at least mpa, aac, alac, flac and vorbis, and all its
  decoders, and encoders where a build has them, have one target, one version and **one load address**.

PodBox's `-no-tools` zip is preferred. The Mac keeps the packages of the
installs it can still go back to. A zip the owner picks passes the same checks
except the published SHA-256. The sheet names the maker the zip gives itself and
says that nothing proves it, or that the maker is not known. The zip of the
firmware in use is refused, and another build of the same maker comes with the
word that Update is what keeps settings and plays. **(my call)** That is
also the way for official Rockbox: its download servers ask automated visitors
to stay away, so the app opens the page instead. **(my call)**

### Folders on the iPod

All directly in the root; a folder moved up from inside another leaves a fault.

| Name | What |
|---|---|
| `/.rockbox` | live |
| `/.rockbox-cd-new` | being built. Never offered; removed, or gone on with in Put Back a Copy |
| `/.rockbox-cd-ready` | built and checked |
| `/.rockbox-cd-<source>-<build>[-n]` | parked by CrateDigger |
| `/.rockbox-cd-trash` | being removed. Never offered |
| `/.rockbox_backup`, `/.rockbox-old-*`, … | not ours. Listed; touched only by a button on that row |

`DeviceWritePolicy` refuses every root name that begins with `.rockbox` to all
other writers. The `._` sweep, the dry run and the capability check follow the
same rule.

### Update, step by step

0. **Look.** iPod matched by volume ID. Nothing else running; the app's quiet
   device reads stopped, its own playback from the iPod stopped, and its
   reaction to this iPod unmounting and mounting held until the end. No
   unfinished install. The disk is checked once and an update does not start on
   a faulty one. Room on the iPod, only when a folder is built there: the live folder plus the package, in whole
   clusters, plus 50 MB. On the Mac: the live folder plus the zip plus 500 MB.
   Idle sleep is held off for the whole run.
1. **Back up** the live folder to `Application Support/CrateDigger/Firmware/`,
   without `._` files, dates kept, and compare every file by hash. It is written
   as `….part` and gets its own name, with a list of sizes and hashes, only when
   proven. A `.part` is never offered or counted, and goes at the next run.
2. **Prepare** `/.rockbox-cd-new`: `database.ignore` first, then the folder
   described above, then the receipt, `rockbox.ipod` last with a new date.
   Written through `DeviceFileIO.copyDataOnly`, and the `._` twins macOS adds in
   a signed build are removed as elsewhere.
3. **Check.** Flush, **unmount without eject and without force**
   (DiskArbitration), mount again, find the volume by its ID. The list of files
   must be exactly the planned one and every hash equal. Then it becomes
   `/.rockbox-cd-ready`.
4. **Swap.** First everything that can fail: the live folder is listed again,
   `._` files aside, and if any name, size or date differs from the backup,
   `-ready` is removed and the run starts over from step 1, once; a second
   difference stops it. Volume ID; both names free; the record written on the Mac. Then
   only: rename, flush, rename, flush. **If the second rename fails, the first
   is undone at once.** What the folders say counts, not the answer: a rename can
   report an error and be made. The record is written when `-new` is begun, so
   that Start Again knows an update from a copy being put back, and again right
   before the renames together with the parked name in the copy's list. It is
   closed after a good switch or when what is unfinished is removed.
5. **After.** Probe again, one full refresh, and the end message. If there was no
   live folder at the start, or the run was in disk mode, it is "Press Eject, then
   hold Menu + Select until the logo shows." The Mac copies the receipt. `finishDeviceSession` is not called.

Quitting before SWITCHING cancels and quits. During SWITCHING it waits, seconds.

### Going back, switching, trying

**Go Back** and **Switch To** are steps 0, 1 and 4 on a folder that is already
there: what is live is always copied to the Mac first. They need no room on the
iPod, so a full one can still go back. Go Back looks for the parked folder the
receipt names; if none or several match, the owner chooses. The incoming folder
passes the checks for `rockbox.ipod`, `Target` and decoders, and every file in it
must be readable. With a receipt, `rockbox.ipod` and the decoders must equal it;
other package files that differ are only named, since PodBox and the owner may
change them. If this Mac has the copy made at parking, all of it must equal that,
unless the folder's own dates say that it was used since, on another Mac: then its
receipt vouches for it, or the owner is asked, and the older copy stays. FAT keeps
local time, so a folder and its copy may differ by one shift, the same for every
file. **(my call)** A folder without either is
a question before anything is changed: "Not made by CrateDigger. It looks
complete, but that cannot be proven." A
missing `database.ignore` is added; the owner asked for that very folder.

Going back never puts the new library under the old firmware.

**Put Back a Copy** is steps 0 to 5 with a copy from the Mac, checked against its
own list, in place of the old folder and the package. It gets a new install ID.
A copy of another firmware than the one in use, or of a maker nobody knows, is
built and read back beside the live one, parked, and then switched to as any
other. **(my call)**
With no live folder, step 1 and the first rename fall away. If the live folder
cannot be copied whole, the sheet names the files and the owner may go on: it is
parked as it is and not removed. Without a live folder this long write has to
happen in disk mode, so it goes file by file: each is flushed, and when the iPod
stops answering, the next connect goes on with what is missing in `-new`. Step 3
then proves all of it. A parked install that passes its checks is always offered
first, since that needs only a rename.

**Trying a new firmware** is steps 0 to 5 with the package alone.

**Another firmware is only switched to in Apple's disk mode**; otherwise PodBox
could write its settings into the other firmware's folder. **Only the swap
happens there.** Everything long comes first, with the firmware running: steps 0
to 3 for a new one, steps 0 and 1 and the incoming folder's checks for a parked
one. Then the sheet:

1. CrateDigger ejects the iPod. Wait until it shows its menu.
2. Hold Menu + Select until the logo shows, then hold Select + Play.
3. The iPod shows "Do not disconnect". Press Continue.

Continue only works when the iPod left the USB bus after step 1 and came back,
and does not give the name of a running firmware. **RockWheel gives Apple's name
too**, as do a PodBox set to it and Apple's own system, and it shows "Do not
disconnect" as well. When the live firmware is not known to give a name of its
own, the sheet asks whether it started or the iPod went straight to "Do not
disconnect", with Eject Again as the default. A second sign that tells the two
apart by itself has to be measured on the iPod. **(my call)** PodBox had the disk back in
between, so step 4 differs here: files of the live folder that changed since the
copy are copied to the Mac again and compared, up to 20 MB, instead of starting
over. The incoming folder must still have its list of names and sizes, and its
`rockbox.ipod` its hash. Then the two renames. Closing the sheet forgets it;
nothing goes on by itself later. Afterwards: "Press Eject, then hold Menu +
Select until the logo shows." After that Eject the sheet stays, with how to come
back when the new one does not start. PodBox to PodBox may be done while it runs.

**In disk mode little is read.** Update, Try Another, Remove and Put Back a Copy
beside a live firmware do not start on an iPod that is known to be there. On a
Rockbox iPod with Apple's USB name, reads that nobody asked for (the sync line,
the daily check, folder sizes) wait, also after the app was started again. A
running RockWheel goes without them too. **(my call)** An update leaves the Mac a
proven copy of the new folder, from the read that proves it, so Go Back from one
that does not start reads only what this Mac does not have.

**Keeping and removing.** The iPod keeps the previous install of each firmware;
after a good update the end screen offers to remove older ones made by
CrateDigger. Remove copies the folder to the Mac, compares it, renames it to
`-trash` and then deletes it, so a half-removed folder never looks like an
install. The Mac keeps, per iPod, the very first copy, the newest copy of every
install there ever was, the one made of each folder when it was parked, and the
two newest besides. When a parked folder is removed that no longer equals its
copy, that copy is kept for good. The last copy of an install never goes: it may be a firmware
that nobody publishes any more. An older one goes only after a new one is proven,
never the one being put back. **(my call)**

### When it is cut off

The app only looks: when an iPod is connected, when a run stops and after the Mac
wakes. The state comes from the folders; the record adds what was meant.
Unfinished means that a row here offers a button.

| Found | Offered |
|---|---|
| Live, and `-new` or `-ready` | Remove the unfinished copy; Start Again, or Put Back that same copy again when that was being done, after First Aid if the disk check asks for it. **Never Finish**: the iPod may have been used since |
| No live, and `-ready` or the folder being switched to | Finish, after the checks for Go Back; Put Back, if there is a parked one |
| No live, only installs without a record | Choose one, after the same checks |
| No live, nothing that passes | **Put Back a Copy** from this Mac, the one that was begun first |
| Live, and no `-new` or `-ready` | Nothing; an open record is closed |
| `-trash` | Finish removing |
| `/rockbox.ipod` in the root | A note: it can start when `/.rockbox` cannot, and hides a fault |

Before Finish or Put Back the disk is checked. Lost clusters and a wrong `..`
entry, which a pulled cable leaves, do not block it; Disk Utility is named
afterwards. Any other fault stops here. A disk in use is reported as that. After
the Mac slept, the run counts as cut off.

### When it cannot go on

Every message says what happened, what state the iPod is in and what to do. Up
to SWITCHING the state is always "The firmware on IPOD has not changed."

| | |
|---|---|
| Room | "IPOD needs 40 MB more for a second copy of the firmware." |
| Download differs | "The download is damaged or was replaced. Try again." |
| Wrong model | "This firmware is for the iPod Classic. IPOD is an iPod Video." |
| Own bootloader | "This firmware needs its own bootloader, which CrateDigger does not install." |
| Disk fault | "The disk of IPOD has a fault, often from a pulled cable. Repair it with First Aid in Disk Utility, then try again." |
| Keeps changing | "Something else is writing to IPOD. Close it and try again." |
| Unreadable file | Names it. "CrateDigger only updates after a complete copy." |
| Unmount refused | "Another app is using IPOD. Close it and try again." |
| No mount after our own unmount | "Unplug the iPod and connect it again." |
| Check fails | "What was written does not match. Try another cable or port." |
| iPod stops answering for 20 seconds | "The iPod stopped answering. Unplug it, hold Menu + Select until the logo shows, and connect it again." Never a wait without an end: the work runs off the main thread, and the sheet can be closed |
| iPod gone, or unmounted by anything else | "The iPod was disconnected. Connect it again. CrateDigger will show what is left to do." An open sheet does so by itself once the iPod is back; nothing starts without a press |

### What the rest of the app must notice

- `isDeviceBusy`, the quit wait and the busy stamp include an install. No
  transfer, SYNC or cleanup beside it.
- After a swap everything follows the new firmware's abilities. Under a plain
  Rockbox, PodBox features go quiet. `passedChecks` keeps its shape and means
  PodBox; another firmware unlocks nothing by it.
- Plays are read from the live install only, so a switch or Go Back offers to
  import first.
- Music, catalogue, journal and ticks do not change. The end screen of another
  firmware says how it finds the music.

## Safety rules

- **F1. One installer** writes or renames `.rockbox*`, in one file with its own
  entry in the write-door lint and its folder among the guarded ones.
- **F2. The owner starts it.** Nothing is installed, swapped or removed because
  of a mount, a check or a timer.
- **F3. A proven copy on the Mac first**, before any live folder is parked; a
  damaged one only after the owner says so in Put Back a Copy.
- **F4. The installer never writes into the live folder.**
- **F5. A folder CrateDigger built goes live only after all of it was read back
  after a new mount.** Others only after their checks and a plain warning.
- **F6. The right iPod**, by volume ID, before every phase and the swap.
- **F7. Never onto a name in use**, empty folders included.
- **F8. Between the two renames nothing happens but a flush.**
- **F9. The owner's files win.** No update drops or replaces one from the table
  above.
- **F10. Unknown is not up to date**, and unknown is not proven.
- **F11. What CrateDigger did not make** is touched only by its own button.
- **F12. Everything else is outside.** The installer cannot name a path that
  is not under a root `.rockbox*`.

## Order of work

0. **M16a by hand** (below). Passed on 2026-12-24.
1. **Ground.** Catalogue, zip reader and checks, the probe on any folder,
   receipts, the prefix rule. No device is written to.
2. **Update check** and the Firmware section, reading only.
3. **Update, Go Back, Put Back a Copy** for PodBox, shown after "Verified on
   this iPod" is ticked for M16a.
4. **Switch and Try Another**: the parked August build, a picked zip, RockPod,
   RockWheel.
5. Themes, then games: each its own design, on the same sources and checks.

ProkBox5g and ModernPodOS bring their own bootloaders and are left out.

## Tests

- Package checks on zips made in the test: each refusal once.
- The plan as a pure value: every table above; generated folders that prove no
  owner file is lost and nothing outside a root `.rockbox*` is named.
- **The owner's case**: a small folder of the same shape as theirs. After an
  update settings, EQ presets, sound profiles, theme options, separately installed themes, plays and
  scores are byte for byte the same, but for lines added to `config.cfg` for
  changed defaults. Also in another letter case.
- Installer on `FakeIPod` and the FAT image: **cut off after every single
  step**, then each offered button leads to a complete folder. Second rename
  fails, record cannot be written, live folder changed meanwhile, no room, name
  taken, other volume at the path, two Macs, interrupted removal, sleep.
- `assertPlayerStateUntouched()` stays for every other writer.
- `._` twins only show in a signed build: one run by hand.

## Hand checks, on the owner's iPod

Each starts with a fresh proven copy on the Mac and a word to the owner.

- **M16a. The way back works. Passed 2026-12-24**: PodBox stayed on USB through an
  unmount; without a live folder the iPod said it can't load rockbox.ipod; it
  came back as "iPod" by "Apple" (05AC:1209); after the rename back PodBox
  started, the disk was clean and all 1,308 files were there, three of them and
  one new file written by PodBox since. Long reading in disk mode failed (see
  Facts). The steps were: (1) Unmount and mount without eject: PodBox
  stays on its USB screen. (2) Rename `/.rockbox`, eject, restart: what does the
  iPod show? (3) Connect: does the disk come up, and under what USB name?
  (4) Rename back, restart, PodBox is as before. If the disk does not come up:
  hold Menu + Select, then Select + Play.
- **M16b. Before release.** Update, use it a day: settings, EQ, highest volume and
  volume steps, Jive, menus, playlists, plays, playing, video. Go Back, then forward.
  **The update itself passed on 2026-12-25; the rest is open.**
- **M17. Before release of step 4.** PodBox to PodBox and back, then RockPod and
  back, RockWheel if wanted, and the August build. After each return PodBox has its
  plays and settings. The steps are in `docs/PODBOX_CHECKS.md`.

## Left to the builder

Names of helpers, sheet layout within Carbon's parts, the wording of notes and
progress, the order of the catalogue.
