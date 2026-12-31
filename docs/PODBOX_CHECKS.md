# PodBox: checks to run on the real iPod

These are the checks the PodBox design asks you to run yourself, on your own
iPod, before CrateDigger is allowed to do each thing for real. No agent has
run any of them, and none ever will: the build only ever touched temporary
folders and a disk image.

Each check says what to do, what result means go, what means stop, and how
to undo it. The rule behind all of them: **a feature stays off until its
check says go.** Where CrateDigger has a switch for it, the switch is off
now and stays off until you turn it on.

**The iPod's pages.** What CrateDigger knows and does with an iPod is on its
pages in the main window: choose the iPod under **DEVICES** in SOURCES, then
**Browse**, **Overview**, **Music**, **Artwork**, **Firmware**, **iPod
Settings** or **Setup** above the list. Preferences > Devices lists the saved
devices, and **Open** there leads to the same pages. Four checks below (M5, M7,
M15 and M16a) are on the pages as a card with its steps and a key to press when
it went well. **Setup** lists all four under **What was tried on this iPod**,
with **Show Me How** or **Try Again** beside each.

The design behind this list is
`docs/superpowers/specs/2026-11-11-podbox-integration-design.md`
("Manual checks on the real iPod" and "Safety"). The code is on the branch
`feat/podbox`.

## Before you start

- Build the branch (`swift build`) and have the iPod connected only when a
  check says so.
- Do the checks in the order below. Some depend on an earlier one.
- Keep CrateDigger's journal folder, `~/Library/Application Support/CrateDigger/DeviceJournal/`.
  It holds a copy of everything CrateDigger replaced or deleted on the iPod,
  and it is how you undo most things.
- Two things are different about the iPod from a normal drive. macOS stores
  extra information for some files in small hidden files whose names start
  with `._` ("Mac leftovers" in the app). Finder and many apps hide them. In
  Terminal, `ls -la` on a folder shows them. PodBox reads each one as a
  broken music file, which is the whole reason for the cleanup.
- Make a backup copy of the iPod's music folder to the Mac first if you can.
  It is not required by any check, but it makes every "undo" below trivial.

---

## Part 1: the checks that gate what is built now

### M1. Read-only dry run

**Gates:** everything below. **Changes the iPod:** nothing.

1. Quit CrateDigger. Build the debug app (`swift build`).
2. In Terminal, from the repo folder:
   `CRATEDIGGER_PODBOX_DRYRUN=/Volumes/IPOD .build/debug/CrateDiggerApp`
   (use your iPod's real mount name if it is not IPOD). It prints a report
   and exits. It opens nothing for writing.
3. Read the report.

**Go:** it says PodBox, library layout 5, target `ipodvideo`, build date
2026-11-08, player path prefix `/<HDD0>`; the cleanup plan lists a number of
Mac leftovers close to the number of `._` lines the iPod itself shows in its
unreadable-files list; the last line says `0 files would be written`.

**Stop:** anything else, or any file on the iPod showing a new date. Do not
run anything further and tell whoever is building this what the report said.

**Undo:** nothing to undo.

### M2. How names are stored (read-only)

**Gates:** non-ASCII artist pictures (M5 with an accented name), and later
the path rules for playlists. **Changes the iPod:** nothing.

1. In the M1 report, find the "names" section. Look at the raw bytes it
   shows for the `Gdansk` folder with the accent (`Gda` followed by n with an
   acute accent, then `sk`), and at the list of names under `Music` that
   contain `? * " < > |` or end in a dot.
2. Note whether accents are stored as one character (NFC) or as a letter
   plus a separate accent (NFD).

**Go:** the report tells you which form is used, and you have the list of odd
names.

**Stop (partly):** names stored as letter plus accent (NFD). Artist picture
file names are written to match the player, so repeat M5 below with an artist
whose name has an accent before trusting accented names. Everything else
carries on.

**Undo:** nothing to undo.

### M3. Look at three of the Mac leftovers (read-only)

**Gates:** M4, the cleanup. **Changes the iPod:** nothing.

1. In the M1 report, pick three of the listed `._` files.
2. In Terminal, for each: `xxd -l 8 "/Volumes/IPOD/<path of the file>"`.
3. Read the report's size table.

**Go:** all three start `00 05 16 07 00 02 00 00`; every candidate is 128 KB
or smaller; nothing listed lies under `.rockbox`, `.rockbox_backup`,
`.backup` or `iPod_Control`.

**Stop:** any miss. The cleanup stays unused. Tell whoever is building this
which file and what it held.

**Undo:** nothing to undo.

### M4. The first cleanup (this one deletes, with a backup)

**Gates:** the cleanup after each transfer, and any whole-volume cleanup.
**Changes the iPod:** removes `._` files only, and keeps a copy of each on
the Mac first.

1. Browse the iPod in CrateDigger (Sources, the device). Right-click **one
   album folder** and choose **Clear Mac Leftovers in This Folder...**.
2. Read the confirmation. It gives the count ("N Mac leftovers found.
   M other files are left alone."). Confirm.
3. In Terminal, run `ls -la` on that folder. The `._` files should be gone
   and every real file still there.
4. Eject the iPod, let it rescan (or choose Update Database in its
   Maintenance menu), reconnect it. Play a track from that album.
5. Check the iPod's unreadable-files list no longer names that folder.
6. In the summary, press **Show Copies in Finder** (it is dimmed when the
   cleanup kept no copy, because it removed nothing). It opens
   `~/Library/Application Support/CrateDigger/DeviceJournal/<profile id>/backups/<session>/`,
   the folder for this cleanup, holding a copy of each removed file. The log
   also names the session.
7. Only then do the whole iPod: press **Clear Now...** on its **Setup** page,
   under **Upkeep**, or choose **Clear Mac Leftovers...** from its context menu
   in SOURCES.

**Go:** the album plays; its `._` files are gone and nothing else is; the
unreadable list no longer names it; the backups exist.

**Stop:** anything else missing, or the album no longer plays. Copy the files
back from `backups/<session>/` (same relative path), and do not use the
cleanup again.

**Undo:** copy the files from the backup folder back to the same paths on the
iPod. They are only Mac metadata, so the iPod works without them either way.

**Then, if you want it:** turn on **Clear Mac leftovers after each Sync** on
the iPod's **Setup** page. It cannot be turned on before a cleanup was made,
and it only tidies the folders a transfer just wrote into. Preventing new `._` files
needs no switch: CrateDigger never makes them in the first place when it
writes through its new route.

### T1. The first transfer through the new route

**Why this is on the list:** every transfer to a device now goes through one
guarded route (policy, journal, a temporary file then a rename, no Mac
metadata). The tests prove it on a disk image made like the iPod's. This is
the first time it meets the real iPod. **Changes the iPod:** adds one album.

1. Pick a small album that is **not** already on the iPod, and no more than
   a few tracks.
2. Send it the way you normally do (copy or convert, to the iPod profile).
   If the "Already on" sheet appears, that is expected only for an album that
   is already there, so cancel and pick another.
3. When it finishes, read the summary. It ends with the steps to do on the
   iPod, and has an **Eject** key.
4. In Terminal, run `ls -la` on the new album's folder. There should be the
   audio files and `cover.jpg` if you use folder art, and **no** `._` files
   and no `.cdtmp` files.
5. Eject with the key. On the iPod, follow the steps the summary gave
   (normally the iPod picks up new music when it restarts; if the album does
   not show, Settings > Library > Maintenance > Update Database).
6. Play the album. Check the cover shows.
7. Look at `~/Library/Application Support/CrateDigger/DeviceJournal/<profile id>/journal.jsonl`.
   It should have one line per file written.

**Go:** the album is complete, plays, has no `._` or `.cdtmp` files, and the
iPod's unreadable list does not name it.

**Stop:** a missing or short file, a `.cdtmp` left behind, a `._` file next to
a new file, or the iPod not seeing the album after Update Database.

**Undo:** delete the album folder from the iPod in Finder. CrateDigger never
replaced anything in this check, so there is nothing to restore.

**Also worth trying once, with care:** an album by an artist whose name ends
in a dot (for example `R.E.M.`). CrateDigger writes it as `R.E.M` on the iPod
(FAT cannot keep a trailing dot). If you already have an `R.E.M.` folder on
the iPod, new files for that existing folder will be refused with a message,
not written. See "Known limits" below.

### M5. The first artist picture

**Gates:** artist pictures after a transfer, and the `/Artwork/People`
folder. **Changes the iPod:** adds one picture file (and removes it if you
undo).

Pictures are off until you turn them on. This check uses the Artist Pictures
sheet, so CrateDigger does only what you press. The picture CrateDigger writes
for an artist is that artist's **default photo** in CrateDigger (the one on
their artist page), made into a small square for the iPod. The background
artist lookup (Settings > Integrations > Look up artist info and photos, on by
default) may already have found one, so a row can be ready before you press
anything; for this check, turn that switch off first if you want the iPod to
get only a picture you chose here.

1. Pick **one** artist on the iPod whose name has `&`, an accent, or a leading
   "The" (the three cases the name matching is built for). Make sure the iPod
   shows no picture for them now.
2. Open the iPod's **Artwork** page. Under **Artist pictures**, set **Where they
   go** to **One folder**. Leave **Look for missing ones online** off. A card
   says **Try one picture first**; do not press anything on it yet.
3. Press **Open Pictures...**. Find that artist. If the row has no picture,
   choose **Choose File...** and pick a picture of your own (this sends
   nothing over the network). Or press **Find Missing** if you are happy for
   CrateDigger to send the artist's name to Deezer, MusicBrainz, Wikidata and
   Wikimedia Commons. Accept the picture for that artist only. Whatever you
   pick becomes the artist's default photo in CrateDigger as well; the artist
   page shows it too.
4. Press **Apply**. (**Send One Picture** on the card does the same for the
   artist it names.) Until you have marked this check passed, Apply writes
   **one** picture only: the first one you changed in the sheet (else the
   first ready one), and the footer says "Writing one picture first. Look at
   it on the iPod, then press It Shows Up on its Artwork page to write the
   rest." The other ready pictures stay ready. Eject the iPod.
5. On the iPod: Settings > Library > Maintenance > **Update Art Cache**, then
   open that artist. Before you run Update Art Cache, look at the artist once
   and note whether the picture is already there (that is check M12).
6. Back on the Mac, in Terminal run `ls -la /Volumes/IPOD/Artwork/People`.

**Go:** the picture shows on the iPod for that artist; there is no `._` file
in `/Artwork/People`; the file name looks like the artist's name in plain
letters and digits. Then, and only then, press **It Shows Up** on the card on
the iPod's **Artwork** page. That lets pictures be written after a
transfer, and lets Apply write every ready picture, after a confirmation
that gives the count.

**Stop:** no picture shows, or something odd shows for another artist, or a
`._` file is in the folder. Remove `/Artwork/People/<name>.jpg` (or use the
**Remove Those CrateDigger Added...** on the Artwork page, which keeps a copy on the Mac), run Update Art Cache
again, and do not press **It Shows Up**.

**Undo:** in the Artist Pictures sheet, the artist's DEVICE row now offers
**Remove from iPod** (in its menu) when CrateDigger wrote that picture for
that artist and it is unchanged; it keeps a copy on the Mac. Your own
pictures on DEVICE rows cannot be changed from the sheet at all (the row
says so). To keep one artist off the iPod without losing their photo in
CrateDigger, choose **Don't Send to iPod** on their row (it used to be called
No Picture). **Remove Those CrateDigger Added...** on the Artwork page takes
away every picture CrateDigger added, with the same rules; its summary has
**Show Copies in Finder**. Or delete the one file by hand and run Update Art Cache.

**Also in the sheet:** a CHECK row keeps its candidates after you close the
sheet, so you can pick later. **Find Missing** skips an artist it found
nothing for in the last 30 days; that row says when, and **Look Again** in
its menu asks now.

**If the iPod already shows pictures for most artists** (from your own
files), that is expected: CrateDigger never writes a picture for an artist
the iPod already finds one for. A message such as "the catalog does not match
the device, rescan first" means CrateDigger's list of the iPod's music is out
of date. Rescan the iPod in CrateDigger and try again.

### M12. Did the iPod redraw by itself?

**Changes the iPod:** nothing. Do this inside M5.

After M5 step 4, and before you run Update Art Cache, look at
`.rockbox/library/cache/art/stamps.dat`'s date (`ls -l` on it; do not open or
edit it) before and after the eject. Note the result.

**Either answer is fine.** It only decides whether the on-screen reminder
says "run Update Art Cache" or "PodBox will do it".

The DEVICES reminder "NEXT ON IPOD · UPDATE ART CACHE" now clears as soon as
`stamps.dat` changes in any way from what it was when CrateDigger wrote the
art (it notes the date then), so an iPod whose clock was never set clears it
too.

### M6. The first look at your plays

**Gates:** nothing in the app holds you back; stop at the preview if it is
wrong. **Changes the iPod:** nothing, the play log is only read.

1. Quit CrateDigger. To keep your real play counts out of it, copy your
   crates folder somewhere else and start a renamed debug app on the copy, in
   Terminal, from the repo folder:
   `cp .build/debug/CrateDiggerApp .build/debug/PlaysCheck`, then
   `CRATEDIGGER_CRATES_DIR=<the copy> .build/debug/PlaysCheck`.
2. Connect the iPod. This copy has settings of its own, so add the iPod first
   (the + beside DEVICES in SOURCES lists it under Detected). If CrateDigger has scanned it before, the DEVICES screen
   says how many new plays are waiting ("NEW PLAYS · IMPORT"); skips alone
   show nothing there.
3. Choose **Import Plays…**: right-click the iPod in Sources, or press
   **Import…** on its **Music** page, under **Plays**. The first
   time, CrateDigger scans the iPod before it shows anything.
4. Read the preview: MATCHED is what Import would count, NOT MATCHED and MORE
   THAN ONE MATCH are left out, and the lines under the list say what else was
   in the log.

**Go:** the two "Zebra" lines from 2026-11-11 are under MATCHED, for your
library's Zebra, dated 22:25 and 22:37, "0:28 of 4:51" and "0:33 of 4:51", and
both say SKIP. Plays you have made since are listed with the right track, day
and time. Press **Import** on the copy and look at one track's play count and
at STATS. Then choose **Import Plays…** again: nothing is new. Then **Undo
Last Import…** (the same menu, and the same place on the Music page): the counts
go back.

**Stop:** any other track, time or count for a line you recognise. Press
**Cancel**, and tell whoever is building this what the line said.

**Undo:** **Undo Last Import…** takes the last import back, connected or not.
It also turns **Bring plays back when I sync** off, or the next SYNC would
import the same plays again.

**Then, if you want it:** do the import once on your real library, and turn on
**Bring plays back when I sync** on the iPod's **Music** page. It cannot be turned
on before that. From then on each SYNC counts the new plays first,
without the preview, and its summary says how many.

### M7. The first playlist

**Gates:** playlists after a transfer or SYNC, and writing more than one at a
time. **Changes the iPod:** adds one playlist file to `/Playlists`.

1. In CrateDigger, make a playlist of about three tracks that are already on
   the iPod. Give it a name no playlist on the iPod has, such as `CD Test A`.
2. Open the iPod's **Music** page and tick only that playlist. A card says **Try
   one playlist first**.
3. Press **Write One Playlist** on it. Until this check is marked passed it writes
   **one** playlist per press, and transfers write none. The summary says
   what was written and what was left out, and has an **Eject** key.
4. In Terminal, run `ls -la /Volumes/IPOD/Playlists`: one new file,
   `CD Test A.m3u8`, no `._` file beside it, and your own playlists with the
   dates they had.
5. Eject. On the iPod, open Playlists and play it.

**Go:** it is listed and the right tracks play in the right order. Then, and
only then, press **It Plays** on the card. From then on the ticked playlists, crates and smart crates are brought up to date at the
end of each transfer and SYNC, and **Write Now** under **Playlists on the iPod**
writes them all.

**Stop:** it is not listed, does not open, or plays something else. Do not press
**It Plays**, and undo.

**Undo:** untick the playlist, then press **Write One Playlist** (or **Write
Now** once the check is passed): it removes the file CrateDigger wrote, if nobody has changed it since, and keeps
a copy on the Mac (**Show Copies in Finder**). Or delete that one file by hand.

**Also there:** playlists made on the iPod are listed under **Made on the
iPod** on the same page, each with **Import**. That only reads the iPod and makes a
new playlist on the Mac.

### M14. One episode and one music video

**Gates:** sending more videos than these. There is no switch for it: Send
Videos... is there for any iPod whose PodBox plays video, so keep to these two
until this check says go. **Changes the iPod:** adds up to two videos and
their posters, in `/TV Shows` and `/Music Videos`.

1. Pick one TV episode and one music video from your Mac, a few minutes long
   if you can, with sound you would notice being late (someone talking, a
   drummer).
2. In the sidebar, right-click the iPod and choose **Send Videos...** (or drop
   the two files on the iPod's name). Check the kind, the show, season and
   episode, and the artist. Leave **Size** on **Small** and press **Send to**
   your iPod.
3. When the report shows, press **Eject**, restart the iPod and give it a
   minute to go through its files.
4. On the iPod, find the episode under TV Shows and the music video under
   Music Videos. Look at the poster. Play each from the start, jump to near
   the end, and watch the sound against the picture in both places.
5. Leave the episode in the middle, play a song, then open the episode again.
6. Do steps 2 to 5 once more with **Size** on **Large**, ticking **Replace
   it** on both.
7. In Terminal, `ls -laR "/Volumes/IPOD/TV Shows" "/Volumes/IPOD/Music Videos"`.

**Go:** both sizes are on the right shelf with the right names; the poster
shows (an episode has one only if a picture came with it on the Mac: PodBox
uses one poster per show); the sound is in step at the start and near the end;
the episode carries on where you left it; there is no `._` file in either
folder.

**Stop:** a video is missing, will not open, stutters, runs out of step, or
restarts the iPod. Note which size and which file, and send no more videos.

**Undo:** delete the two videos and their `.jpg` files from those two folders,
then eject. CrateDigger keeps no copy of a video it wrote to the iPod: your
original on the Mac was never touched.

---

### M15. One album out of one test crate

**Gates:** letting a SYNC remove more than one album at a time. The card is
**Try removing one album first** on the iPod's **Music** page.
**Changes the iPod:** adds two albums, then removes one of them.

1. Make a crate called `iPod Test` holding two albums that are **not** on the
   iPod yet. Do this on a day when nothing else is ticked for this iPod, or
   note what is.
2. On the iPod's **Music** page, tick `iPod Test`.
   DEVICES says how many tracks are to be added. (A playlist
   you ticked earlier for the iPod is a tick here too: its music is counted.)
3. Press **SYNC**. When the report shows, check that both albums are on the
   iPod. Nothing was removed, and no window asked to.
4. Take one of the two albums out of the crate in CrateDigger. DEVICES now
   says how many tracks are to be removed.
5. Press **SYNC** again and read the window. It must list that album and
   nothing else. Press **Return** and **Space**: nothing is removed. Press
   **Cancel**, and look: the album is still on the iPod.
6. Press **SYNC** once more and choose **Sync Without Removing**. The album is
   still there, and the report says so.
7. Press **SYNC** a last time and choose **Remove N Tracks and Sync**. Then
   press **Eject**, and let the iPod go through its files.

**Go:** only that album is gone from the iPod, its `cover.jpg` with it. The
other album plays, everything you put on the iPod yourself is there, and both
albums are still in your library and still play on the Mac. Press **Works** on
the card.

**Stop:** the window lists anything but that album, or something else is
missing afterwards. Press **Cancel**, untick everything on the Music page, and
note what was listed.

**Undo:** put the album back in the crate and press **SYNC**: it is copied
from the Mac again. CrateDigger keeps no copy of the music it removes, only of
the cover, because it removes a track only while your library still has it.

---

### M16a. The way back from an iPod without a firmware folder

**You did this by hand on 2026-12-24 and it passed.** The steps are here for
another iPod. The card **Try it once first** on its **Firmware** page has them
too, with that iPod's own name filled in.

**Gates:** Update, Switch To, Go Back and Put Back a Copy. The key is
**It Came Back** on that card. CrateDigger never presses it by itself, and it
is off until CrateDigger has seen the folder away and back again.
**Changes the iPod:** one folder gets another name, and then its own back.

1. Connect the iPod. In Disk Utility press **Unmount**, then **Mount**. Do not
   eject. PodBox must stay on its USB screen all the time.
2. In Terminal, with your iPod's name for `IPOD`:
   `mv /Volumes/IPOD/.rockbox /Volumes/IPOD/.rockbox-away`
3. Eject the iPod and restart it: hold **Menu + Select** until the logo shows.
   Note what it shows. It cannot start PodBox now, which is meant.
4. Connect it. Its disk must come up on the Mac. If it does not: hold
   **Menu + Select** until the logo shows, then hold **Select + Play** until it
   says that it can be disconnected.
5. Give the folder its name back, and restart the iPod:
   `mv /Volumes/IPOD/.rockbox-away /Volumes/IPOD/.rockbox`

**Go:** the disk came up in step 4, and PodBox is as it was after step 5. Press
**It Came Back**, then **Yes**.

**Stop:** the disk does not come up in step 4, also not with the buttons. Do not
press it: CrateDigger could not help an iPod it cannot see.

**Undo:** step 5.

---

### M16b. The first update from CrateDigger

**So far:** steps 1 to 7 passed on 2026-12-25 on the owner's iPod: the update
from PodBox of 13 Nov to PodBox of 25 Dec put all 265 files there as published,
nothing of the owner's was missing, and the old folder was parked. **Steps 8 to
11 are still open.**

**Gates:** releasing the firmware installer.
**Changes the iPod:** the firmware folder. Your music and playlists are not
touched. The PodBox you have now stays on the iPod under another name.

Take a day when you have no other use for the iPod. Charge it first.

1. **Make a fresh copy yourself**, one that does not depend on CrateDigger.
   Connect the iPod, quit CrateDigger, and in Terminal, with your iPod's name
   for `IPOD`:
   - `mkdir ~/Desktop/iPod-firmware`
   - `cp -RX /Volumes/IPOD/.rockbox ~/Desktop/iPod-firmware/`
   - Eject the iPod and connect it again, so that the next line reads the iPod
     and not the Mac's memory.
   - `diff -r /Volumes/IPOD/.rockbox ~/Desktop/iPod-firmware/.rockbox && echo Same`

   It must say `Same` and nothing else. Keep this copy, also after the check.
2. On the iPod, note or photograph: the highest volume and how far one step of
   the wheel moves it, your EQ, one of your sound profiles, your Jive options,
   the main menu, and the play count of one song.
3. Open CrateDigger, then the iPod's **Firmware** page. M16a has to be passed:
   the card **Try it once first** is no longer there.
4. Press **Look Now** or **Look Again**, then **Update…**. Read the window. It must say
   that your settings, EQ and sound profiles, themes, menus, plays, bookmarks
   and game scores come along. Leave the boxes ticked.
5. Press **Back Up and Update**. Wait until **BACKING UP** moves, then press
   **Cancel**. It must say that the firmware has not changed.
6. Press **Try Again**, then **Back Up and Update**. Leave the iPod plugged in
   until the window says that the new PodBox is on it. It takes some minutes.
7. Press **Eject**. The iPod asks to restart: answer **Yes**. It may also
   restart by itself. It may go through your music once.
8. Compare with step 2: highest volume, volume steps, EQ, sound profile, Jive,
   menus, playlists, plays. Play an album, a playlist and a video, and once
   with a dock or in the car if you use one.
9. Use it for a day. Play some songs, and change one setting.
10. Connect it, press **Go Back…** and then **Go Back**, and eject. PodBox is
    the one from before, with the settings it had then: the change from step 9
    is not there, and that is right.
11. Connect it, press **Switch To…** beside the newer one (or **Switch to …**
    with its date, where that is offered), then **Switch**, and eject. The change
    and the plays from step 9 are there again.

**Go:** everything in step 8 is as you noted it, and steps 10 and 11 brought
back what they should.

**Stop:** anything from step 2 is different, or the iPod does not start. Do not
update again, and note what the window and the iPod said.

**Undo:** **Go Back…**. If the iPod does not start: hold **Menu + Select**
until the logo shows and connect it. DEVICES says **FIRMWARE NOT FINISHED**, or
the Firmware page offers **Switch To…** and **Put Back a Copy…**. If the disk
does not come up, use the buttons from M16a, step 4. As a last way, in Terminal:
`mv /Volumes/IPOD/.rockbox /Volumes/IPOD/.rockbox-broken`, then
`cp -RX ~/Desktop/iPod-firmware/.rockbox /Volumes/IPOD/`.

---

### M17. Switching to another firmware and back

**Gates:** releasing Try Another Firmware and the switch between firmwares.
**Changes the iPod:** the firmware folders only. Your music and playlists are
not touched.

Charge the iPod and take a day when you do not need it. Keep the copy you made
in M16b, step 1. Do the parts in this order: each is riskier than the one
before. Stop after any part you like.

All buttons are in CrateDigger, on the iPod's **Firmware** page, and in the
window they open. The other firmwares that are on the iPod stand under **Also on
this iPod**, new ones under **Try another**. If that window offers **Import Plays First**,
press it before you go on.

**The three steps.** A switch to another firmware is made while the iPod is in
Apple's disk mode, and the window leads you through it:

1. CrateDigger ejects the iPod. Leave the cable in and wait for the iPod's menu,
   or for it to say that it can be disconnected.
2. Hold **Menu + Select** until the logo shows, then hold **Select + Play**.
3. The iPod shows **Do not disconnect**. Press **Continue**.

If the window says that the old firmware started again, press **Eject Again**
and do the steps once more.

#### A. PodBox to PodBox, and back (also M16b, steps 8 to 11)

1. With PodBox running, change one setting and write it down. Play a song, then
   connect the iPod.
2. Press **Go Back…**, then **Go Back**. Press **Eject** and answer **Yes** on
   the iPod. PodBox is the one of 13 Nov, with the settings it had then.
3. Connect it. Press **Switch To…** beside PodBox of 25 Dec (or **Switch to 25
   Dec 2026…**, where that is offered), then **Switch**. Press **Eject** and
   answer **Yes**. Your change and your plays are there again.

#### B. RockPod, and back

4. Connect the iPod with PodBox running. Under **Try another**, press **Try…**
   beside RockPod, choose RockPod, read the window and press **Add and Switch**. Leave the
   iPod plugged in while it works.
5. Do the three steps.
6. Press **Eject**, then hold **Menu + Select** until the logo shows. RockPod
   starts. Open **Database** on the iPod and answer **Yes**. Play a song.
7. Connect it. Press **Switch To…** beside PodBox of 25 Dec, then **Switch**,
   and do the three steps. Press **Eject**, then hold **Menu + Select** until
   the logo shows. PodBox has its plays and settings.

#### C. RockWheel, and back (only if you want it)

Do part B with **RockWheel**. One thing differs on the way back. RockWheel looks
like Apple's disk mode to the Mac, so after the three steps there is no
**Continue**: the window asks you what you saw. If the iPod went from the logo
straight to **Do not disconnect**, press **It Went Straight There**, and the
switch goes on. If you saw RockWheel's own logo or menu, or you are not sure,
press **Eject Again** and do the steps again.

#### D. The August build, and back

8. Press **Switch To…** beside **Unknown Rockbox build** of 11 Aug 2026, then
   **Switch**. If the window asks **Switch to it without proof?**, read it and
   press **Switch All the Same**. Do the three steps, press **Eject**, hold
   **Menu + Select** until the logo shows, and play a song.
9. Switch back to PodBox of 25 Dec as in step 7. If the window has no
   **Continue** and asks what you saw, answer as in part C. Its folder now has
   another name on the iPod than `.rockbox_backup`. That is meant.

**Go:** each firmware starts and plays, and PodBox has its plays and settings
after each return.

**Stop:** something of PodBox's is different or missing after a return, or the
window says something that does not match the iPod. Note what both said.

**If the new firmware does not start:**

1. Hold **Menu + Select** until the logo shows, then hold **Select + Play**
   until the iPod says **Do not disconnect**.
2. Connect it. Press **Switch To…** beside PodBox of 25 Dec, then **Switch**.
3. Do the three steps. CrateDigger cannot know that the firmware failed, so it
   asks what you saw: press **It Went Straight There**.
4. Press **Eject**, then hold **Menu + Select** until the logo shows.

If DEVICES says **FIRMWARE NOT FINISHED**, open it and press the first button.
If the disk does not come up at all, use the buttons from M16a, step 4.

**As a last way**, only if CrateDigger cannot help: with the iPod in disk mode,
rename in Terminal and copy nothing, because long copying can stop in disk mode.
Run `ls -d /Volumes/IPOD/.rockbox*` and find the parked PodBox of 25 Dec
(`.rockbox-cd-podbox-…` with its date). Then
`mv /Volumes/IPOD/.rockbox /Volumes/IPOD/.rockbox-broken`, then
`mv /Volumes/IPOD/<that folder> /Volumes/IPOD/.rockbox`, and eject.

---

### M18. iPod Settings against the iPod

**Gates:** nothing in the app holds you back; what the page says is only worth
something if it is true. **Changes the iPod:** nothing, as long as you only
look (step 3 names one switch to put back). CrateDigger only reads its settings.

1. Connect the iPod with PodBox running and open its **iPod Settings** page.
   Leave **Show** on **All**. Photograph or print the page, or keep it open.
2. Eject the iPod and wait for its menu.
3. Go through the page row by row. Follow the menu path under each row once on
   the iPod, and compare the value there with the one on the page. Leave each
   menu with **Menu**, without choosing anything. Rows the page calls hidden
   show only after the step it names at the top; choosing that changes one
   setting, so note how it was and put it back.
4. On the Mac, set **Show** to **Changed**. Every row there should be one you
   remember changing, or that came with a theme.

**Not a mistake:**
- Some values read **Yes** or **No** on the iPod and **On** or **Off** here.
- A new PodBox writes only what differs from its defaults. A row without a line
  in the iPod's settings shows what PodBox starts with, and is not marked as
  changed.
- A setting you change on the iPod shows here only after you have connected it
  again.

**Go:** every path leads to the setting it names, and every value is the same.

**Stop:** a path that leads nowhere or to something else, or another value. Note
the row, the path and both values, and tell whoever is building this. Do not
change the setting to match.

**Undo:** nothing to undo.

---

## Part 2: the checks for things not built yet

These match later phases of the design. Nothing in the app uses them today,
so there is nothing to run now. They are here so the list is complete.

| # | Opens | Changes the iPod | What to do | Go | Stop and undo |
|---|---|---|---|---|---|
| M8 | Lyrics | One named file | Send one track with a synced lyric, play it, open the lyrics screen | Lines show in time, accents correct | Delete `<stem>.lrc8`; lyrics stay off |
| M9 | Ratings | The player writes one file | Rate three tracks on the iPod, run Settings > Library > Maintenance > Export Modifications, copy `/.rockbox/database_changelog.txt` to the Mac | First line is `## Changelog version 1`; it becomes a test fixture | A different format: ratings wait for a parser written from the real file |
| M10 | Recommending Re-embed on PodBox | One named folder | Convert one album with art Re-embedded into `Music/_CrateDigger Test/`, eject, rescan | The album is in the library with a colour cover, and an `.m4b` keeps its chapters | Tracks missing or grey art: delete the folder; the note says "set the iPod to Image Files" instead |
| M11 | `/Artwork/Covers` | One named file | For one album in a flat test profile, write `/Artwork/Covers/<Artist> - <Album>.jpg`, Update Art Cache | That cover shows for that album only | Delete the file; the feature is not built further |
| M13 | Featured artists (known artists file) | One named file | Turn Featured Artists on, let CrateDigger write the file with one guest name, restart the iPod | The name stays whole in the Artists list | Delete `/.rockbox/library/user/known_artists.txt`; the feature stays off |

---

## Known limits and things you should know

These came out of the build and review, and some need a decision from you.

- **FIX ART only adds.** It gives a `cover.jpg` to album folders that have
  none (in any case: `Cover.JPG` counts) and leaves every existing cover as
  it is, whoever made it. Its confirmation says how many folders get a cover
  and how many already have one. It replaces nothing, so it keeps no copies.
- **Folders that end in a dot.** FAT drops a trailing dot, so CrateDigger
  refuses to write anywhere whose name ends in one. New albums are written
  with the dot removed (`R.E.M` for `R.E.M.`). A folder that already ends in a
  dot on the iPod (an old `R.E.M.` folder) is refused: filling gaps in it,
  Replace and covers there fail with a message, and nothing is written. Your
  call: rename the folder on the iPod by hand, or accept it.
- **Not everything goes through the new route yet.** Transfers, SYNC, covers,
  the cleanup, artist pictures and playlists do. These do **not**, and still write the
  way they did before: an ordinary conversion or CD rip whose output folder
  is the iPod, a Record Divider export to it, and, on an iPod you are
  browsing in the library, Edit Tags, embedding or stripping art, Move to
  Trash and saving an artwork manifest. They were not changed. If you use
  them on the iPod, check for `._` files afterwards, and run Clear Mac
  Leftovers. Your call whether to route them too.
- **Library folders the scanner cannot read.** Audio hidden by a FAT
  attribute is not seen by CrateDigger's scan, so such a folder can make the
  picture planner refuse with a message naming the folder. Clear the attribute
  or leave that folder alone.
- **Custom folder layouts keep "Unknown Year".** Only the new PodBox layout
  drops it for albums with no year. Existing layouts are left as they were so
  an album already on the iPod is not written a second time.
- **Network use.** Artist pictures can contact Deezer, MusicBrainz, Wikidata
  and Wikimedia Commons, and the artist lookup also Wikipedia. Only the
  artist's name goes out (plus ids those services return). It identifies
  itself as `CrateDigger/<version> (https://cratedigger.mrbarkan.com)`, the
  same for every install, which names the site's domain. The iPod side sends
  nothing unless you turn on **Look for missing ones online** on its Artwork page or
  press **Find Missing**; the background artist lookup, which fills in artist
  pages and their default photos, is on by default and is turned off in
  Settings > Integrations > Look up artist info and photos.
- **MusicBrainz limit now shared.** Artwork search, FIX TAGS, DEEP SCAN, CD
  lookup and artist pictures now all wait at one shared gate (about one
  request a second), so running two together is a little slower, not blocked.
- **What happened to your Mac during the build.** One agent launched the
  debug app without isolating it for about three minutes. The effects, as far
  as checked: your app preferences file was modified, the offline copy of your
  library index was refreshed (normal launch housekeeping), and the saved
  device catalogs were deleted by this build's one-time reset (the next time
  you browse each device it rescans; that reset would have happened on the
  first launch of this build anyway). A read-only look found no file changed
  on the iPod. A later, isolated launch also wrote and then deleted a
  scratch preferences file and restarted the system preferences daemon.
- **Not exercised by any test.** The app's glue for Find Missing, Apply and
  Remove in the Artist Pictures sheet was never run, by rule (it needs a
  device and the network). T1 and M5 are where it runs for the first time.
