# Device pages: an iPod's settings in the main window

## Status

Written 2026-12-25. **Approved by the owner on 2026-12-25.** Second
version, after three checks: could it be built, is it true of the code, does every
setting and warning of today have a place. Branch `feat/device-pages`, from
`feat/firmware`, which it needs. Pictures the owner chose from: `~/Desktop/iPod pages,
two versions/B in the main window` (the iPod's data in them is made up; where a picture
and this text differ, this text counts). Calls the owner has not seen are marked
**(my call)**.

The owner's words: "redesign the whole device settings interface in a way that is
much easier to navigate, learn about firmwares, check settings, etc.", and then
"go with the main window version, like iTunes".

## Why

Today an iPod's settings are one long scroll in Preferences ▸ Devices: up to eight
sections, about forty rows, a caption under nearly each, and switches named after
developer checks ("Verified on this iPod (M5)"). Some rows count at once, others
wait for Save. Nothing says at a glance how the iPod is doing, and nothing explains
what a firmware is. The wider wish is that CrateDigger and PodBox feel like iTunes
and the iPod: choose the iPod, and everything about it is there.

**Goals.** Choosing the iPod shows how it is and what is waiting. Any setting is at
most two clicks away. Someone who has never heard of a firmware can learn what one
is, compare four, and try one. The iPod's own settings can be read on the Mac.
Everything that can be done today still can.

**Not in this.** Changing the iPod's own settings from the Mac. Themes, games and
plugins (each its own design; they get a page of their own later). Any change to how
Sync, plays, artwork or the firmware installer work, or to what they write. A guided
firmware try in which CrateDigger renames the folder itself: that is new writing to
the iPod, so it is its own later step.

**It has failed if** a setting or a warning of today has no place; a change is lost
or half saved; an iPod setting, EQ preset or tick changes without the owner doing it;
or browsing the library gets slower or looks different.

## Approaches

- **A. In Settings.** The same pages in a larger Preferences window. Smaller to build
  and no risk to the main window, but the iPod stays a settings topic, and its music
  is in another window.
- **B. In the main window, like iTunes.** The pages replace the browser columns when
  the iPod is chosen in SOURCES. Closest to the wish. It touches the main window, the
  most delicate part of the app, and needs new Carbon controls. **Chosen by the owner
  on 2026-12-25.**
- **C. A window of its own per iPod.** Dropped before drawing: one more window to find,
  and neither the iTunes feel nor the lower risk.

For the build, the old Preferences tab stays and works until every row has moved
(see Order of work), rather than one large replacement.

## Where it lives

Choosing a device in SOURCES, connected or not, puts a row of keys at the top of the
BROWSER panel: **Browse, Overview, Music, Artwork, Firmware, iPod Settings, Setup**.
A key carries an orange lamp while its page has something waiting.

**Which pages a device has.** Firmware and iPod Settings show when its saved kind is
Rockbox iPod, or when a Rockbox folder, a firmware copy on this Mac or unfinished
firmware work is known, now or when last seen. What was found decides: PodBox also runs
on players that are not iPods. Every other device has the other five. Words say
"device" where the kind is not an iPod.

- **Browse** is today's browser, unchanged but for the bottom bar. The other keys show a
  page instead of the columns. INSPECTOR steps aside so the page has its room; whether
  the owner had it collapsed is not touched. The panel's header then names the device
  instead of search, sort and columns. Pressing a key opens a collapsed browser panel.
- **Which page opens.** Overview the first time, then the page last used for that
  device until CrateDigger quits **(my call)**. The page belongs to the saved device,
  not to its path, so unplugging and connecting it keeps the page, also when it mounts
  under another name (today that can throw the owner back to All Records; fixed here).
- **What turns the panel to Browse:** ⌘F or typing a search, Go to Current Song, any
  command that shows a track, album or artist, and changing the browser's columns or
  gallery. Refreshing the same source after a sync or an edit never does, nor does a
  download that ends in the background.
- **CNVRT and the theme picker** keep their right column: while one is open the panel
  shows Browse, and the page is back when it closes **(my call)**. Choosing a device in
  SOURCES closes CNVRT, as today.
- **Commands that act on the browser's selection** are off on a page, since it cannot be
  seen: everything the compact player turns off, plus Edit Tags and Move to Trash. Space
  still plays and pauses, except while typing in a field.
- **SOURCES** gets a **+** beside DEVICES, and the heading shows even with no device. It
  lists what is connected and not yet added, then the kinds to add by hand, as the + in
  Preferences does today. The right-click menus stay.
- **The bottom bar**, on every page and on Browse, replaces the strip now above the
  columns: space, what the next Sync would do, the last sync, and SYNC. It keeps all the
  strip does: a send waiting in CNVRT, queued tracks with Settings and Clear, tracks that
  will fail, not connected. While something runs it says what, and SYNC is off. Total and
  free space show at once; space by kind shows the last measure, taken again quietly and
  only when free space changed, never while firmware work holds the iPod.
- **Preferences ▸ Devices** becomes a short list: each device, whether it is connected,
  and **Open**, which goes to its Overview. With none it says where the + is. From the
  compact player Open unfolds the full window first; the pages do not show in the compact
  or mini player.
- Every other way into the old tab (the NEW FIRMWARE line on the display, alerts, tips)
  opens the right page. The display itself does not change.

## The pages

**Overview.** The iPod's picture, name, model, connected or last seen; firmware, songs,
videos, lists kept. Send Videos…, with the line that says why when it cannot play them,
and Eject. Then one line on how it is, and one card for each thing waiting, each with its
key. Then what the next Sync adds and removes. The cards, worst first:

1. Firmware work that was cut off.
2. CrateDigger knows this iPod only by its name, so it changes little on it (to Setup,
   Where it is).
3. Sync cannot remove anything, with the reason (see Music).
4. Something stops a feature from working (see the notes below).
5. A firmware update, or a build whose sound files do not match.
6. Plays waiting (Import…).
7. A first try not done, for something that is switched on.
8. A step left on the iPod, such as Update Art Cache. It goes by itself once the iPod has
   done it, as today; there is no Done key.

With nothing waiting it says so in one line. That line never says the iPod is fine while a
card of 1 to 4 shows. The update card's key is the one Core decides: **Update…** or
**Switch to…** when that build is already on the iPod. It opens the update window at once.
Until the firmware try is passed the card says why, and its key is Show Me How.

**Music.** The lists to keep, in columns by kind, with a filter, All or Ticked, and a
count. Ticked things no longer in the library come first, so they can be unticked. The
lead says what unticking does: "Sync copies what you tick. When you untick something it
offers to remove what it copied, shows the list and asks. What you put there yourself
stays." Beside it:

- *Next Sync*, list by list; or the reason nothing can be removed, in the words and with
  the remedy of today (library drive away, known by name, ticks from another version with
  the key **The Ticks Are Right**, a ticked list missing or empty, RESCAN needed, nothing
  ticked); or that it has not compared yet.
- *Plays* (PodBox): Import…, Undo…, Bring plays back when I sync, off until one import by
  hand. Once on, its caption says new plays count without being shown first.
- *Playlists* (PodBox): ticked playlists and crates, not artists, are written after each
  transfer and Sync once tried. Write Now (Write One Playlist before the try), and those
  made on the iPod, which are never changed, with Import.

**Artwork.** Album covers: inside the songs (Keep, Make smaller, Leave out), how large at
most (only for Make smaller; Original and any saved size stay), a cover.jpg in each
folder, and an example of what lands on the iPod. With Keep it warns that large covers
inside songs come out grey on Rockbox. When songs are copied as they are, the choices for
covers inside songs are off and a line says why. Artist pictures (PodBox): off, one folder
or by artist; look for missing ones after each transfer, off by default; Open Pictures…;
Remove Those CrateDigger Added…, which asks as today.

**Firmware.** Four parts, reached from a line of links at the top of one page:

- *In use.* What runs, its date, Core's own line on whether it is the newest or cannot be
  checked, when CrateDigger last looked, Look Again, Update…, What's New, Go Back…, saying
  to which date. The others on the iPod, each with its size, its mark when two share a
  name, "damaged" where it is, Switch To… and Remove…. What is a firmware, in two short
  paragraphs, with a drawing of what all share (music, playlists) and what each keeps for
  itself (settings, plays, music list).
- *Get to know.* PodBox, RockPod, RockWheel and Rockbox, chosen by wish ("Flip through
  your albums"). For each: what it is, what it is good at, what is good to know, version,
  date, size, whether CrateDigger has been tried with it on this model, its page, and
  Try… or Choose a Zip…, as today. On a model CrateDigger cannot install for, the keys
  are gone and a line says why.
- *Compare.* The four side by side. Where a project's page does not say, "Not stated".
- *Kept safe.* The copies on this Mac, their size, Show in Finder, Put Back….

Which keys show and why one is off stays Core's decision (`FirmwareActions`), and all of
them open the firmware window that exists. States with a drawn place: no firmware folder,
not started yet, cut-off work, checking, check failed, known only by name, a newer library
than CrateDigger knows. While firmware work holds the iPod, every page shows its line (keep
it plugged in, or unplug and restart it) and every key that reads or writes the iPod is off.

*The guide's words* are data in Core, each with the page it came from and the day it was
read, which the page shows. Starting text: the facts read on 2026-12-25 from the four
projects' own pages, kept in `docs/superpowers/specs/2026-12-25-firmware-guide-facts.md`
with their "unsure" list. Each line is read against its page again when built, and the
owner sees the full text before it is released. Version, date and size of RockPod,
RockWheel and PodBox are looked up when the owner opens Get to know, at most once a day;
Rockbox's are written by hand, as its servers ask automated visitors to stay away. Release
text stays plain text, never links. The drawings of the four screens are sketches and say
so, until there are photos of the owner's own iPod.

**iPod Settings** (called "On the iPod" in the pictures, which reads as the music on it).
What is set on the iPod itself, read only: sound (volume limit, EQ, replaygain, dock and
car), look (theme, colours, font, brightness, language), music and plays (play log, playlist
engine, folders it scans). Each has a plain name, its value and the menu path on the iPod,
with All or Changed and a filter. One line at the end, only where CrateDigger can install
firmware on that player: "An update keeps your EQ presets and the themes you added. Another
firmware has its own; yours are there again when you switch back."

- It shows what is read when the iPod connects, so it reads nothing more. The current volume
  is not shown: PodBox keeps it in another file and `config.cfg` holds an old one (seen in
  the owner's folder) **(my call)**. A setting PodBox's source shows to be in a file that is
  not read today is left out too.
- A setting missing from the file is at the firmware's own default. The page names that
  default only for PodBox, and only for builds whose source was read; on a newer PodBox it
  names the last one read and says so at the top; otherwise it says "Not changed". Menu paths are from the newest build read, named at the bottom. Other firmwares
  get names and values, no paths **(my call)**.
- If the file cannot be read, or the firmware has not started yet, the page shows no values
  and says what to do.

**Setup.** How music is sent: Convert or Copy, format, only what older iPods can play,
folder layout, albums left alone (Ask Again). What was tried on this iPod, each with Works
or Not yet. This iPod: name and picture, kind, where it is, music folder. Upkeep: after
each transfer remove the hidden files macOS left, off until one Clear Now… was checked, as
today; look for new firmware once a day (for every iPod). Remove This iPod…, which says it
forgets settings, ticks, tries and whatever waits to be sent, and touches nothing on the
iPod.

*Format* is new here **(my call)**: format and bitrate as already saved for the device, the
ones CNVRT opens with and Sync uses. Songs already converted and waiting keep the old one;
Setup says how many, with Convert Again. What is changed in CNVRT is kept for the device, as
today. A layout of one's own and the sample rate are still set in CNVRT; Setup shows them.

## Where the notes go

The eleven notes CrateDigger makes today keep their text. Play log off and Music folder not
scanned gain the menu path they lack. Those that stop something from working are Overview
cards; the rest sit on the page they concern, so Overview does not nag about things nobody
can fix in a minute **(my call)**.

| Note | Overview card | Page |
|---|---|---|
| Mac files read as music (Clear Now…) | yes | Setup |
| Music folder not scanned | yes | iPod Settings, Music |
| Play log off | yes | iPod Settings, Music |
| Not started yet, newer library layout | yes | Firmware |
| Artist pictures off on the iPod | when artist pictures are on | Artwork |
| Only embedded covers used | when cover.jpg is on | Artwork |
| Artist names that need a newer PodBox, or cannot match | no | Artwork |
| Paths too long, compilations without album artist | no | Music |

## Every change counts at once

There is no Save key. Each change is made on the device as it is saved at that moment, one
field at a time, on the main actor. So a change made elsewhere (a renamed crate, an undone
import) is never undone by an old copy on screen, and a field that finishes after Remove
does not bring the iPod back. One Core function does it, and everything that saves a device
uses it: the pages, the old tab, choosing the root again, and CNVRT, which writes back only
what was changed in it. A page change also reaches a send waiting in CNVRT.

- Text counts on Return or on leaving the field. Esc puts the old text back. An empty name is
  not taken. An empty music folder is, as today (the top of the disk); one with `..` is not.
- **Asks first:** a new folder layout when the device already has albums, as today. A Kind
  that would change the cover choices. A place that is another disk, or one that gives no
  disk ID: "What you tried on the last one has to be tried again." Remove.
- Ticks, Where it is, Kind, music folder and Remove are off from pressing SYNC until it ends,
  its questions included. Other changes meanwhile count from the next sync.
- A tick only changes what the next Sync does. Sync still shows what it would remove and asks.

## Try one first

The four "Verified" switches become cards with steps in plain words: artist pictures,
playlists, Sync removing music, changing the firmware. What each holds back today stays the
same, and so do the saved marks, so nothing already passed has to be done again.

- A card has a key for the first one (Send One Picture, which names the artist and asks) and
  one for when it worked (It Shows Up). The second is off until CrateDigger's own records on
  the Mac show the first one was done on this iPod, by its disk ID, even if it was removed
  since. If there was nothing to do because it is already right, that counts too.
- Sync removing music has no first key: the card lists the steps, and Works turns on after a
  Sync has removed an album.
- The firmware try is done by hand with today's steps, which leave no record. It Came Back is
  on only while the firmware folder is in its place, and only once Show Me How was opened or
  CrateDigger has seen the folder away on that disk since the app was opened. It then asks
  whether the iPod showed up without the folder and starts as before. Check Again (its Try
  Again) starts from the first step. An iPod is one by its kind or by the build on it; any
  other player has no such try.
- Where the first key cannot work (pictures off, known only by name, not connected) it is off
  and says why. Only the owner's click passes a try. Setup can take it back (Try Again).

## Not connected

CrateDigger notes on the Mac what the pages show, each part with its date: firmware, the
others beside it, settings and notes when the iPod connects; songs, videos and lists after
its music was read; space by kind once measured; and how each sync ended. Unplugged, the
pages show that with "Last seen 24 Dec", keys that need the iPod are off, and one line says
to connect it. What the next Sync would do is not guessed: the bar shows what is queued.
Ticks and Setup still work. Until something was noted the page says "Connect it to see this".
The notes go when the device is removed.

## How it is built

- **Core, tested:** which pages a device has; which page follows which event; the cards and
  their order; where each note goes; the one-field change; what counts as tried; the last-seen
  record; the firmware guide; the names, defaults and menu paths of the iPod's settings, with
  the builds they were read from. The probe also keeps whether a value came from a file or is
  a default, and PodBox's defaults stop being applied to other firmwares on this page.
- **App:** `UI/ExternalDevices/DevicePages/`, one file per page plus the shell and the bottom
  bar. Page state lives in a small `DevicePagesModel`, like `SmartCratesModel`. Pages take
  values, not the whole view model, so they do not redraw with playback.
  `CompactCommandPolicy` gets the page as a second reason, so there is one list.
- **New Carbon controls:** switch, two- or three-way choice, pop-up, field, settings row,
  board. In every theme and all interface styles, light and dark, with text at 4.5:1 or
  better, VoiceOver names, keyboard focus, and Reduce Motion through `CarbonMotion`.
  Everything outside the device pages stays pixel identical in Real Hardware.
- Pages fit the smallest full window (1200 × 820) without scrolling sideways; two columns
  become one where needed.
- Sheets still open from `LibraryPresentations`. The pages write nothing to a device
  themselves: their keys call what exists today, and the write door's lint covers the new
  folder.
- Texts in Core and in the app that say "Preferences ▸ Devices", "press Save" or "check M7"
  are rewritten, and `docs/PODBOX_CHECKS.md` with them.

## Order of work

Each step leaves the app whole, with the old tab still working.

1. The one-field change, used by the old tab at once, which loses its Save key. Then the key
   row, Overview, the bottom bar, last seen, and the + in SOURCES.
2. Firmware, with the guide and Compare.
3. Music and Artwork, with the first tries.
4. iPod Settings.
5. Setup. Then the old tab becomes the short list, once a test has checked that every field of
   a saved device has a place.

## How it is checked

Core tests as above. A DEBUG hook opens any page in any of the states named here with made-up
data; every page is captured in light and dark, in each interface style and at the smallest
window, and looked at. A run through on a disk image, never on the iPod. Browsing is timed on
the big library before and after.

By the owner, read only, as **M18**: compare iPod Settings with the iPod, row by row, and
follow each menu path once.

## Left to the builder

Exact sizes and spacing, symbols, the wording of short captions, how the last-seen record is
stored, how the cards are animated.
