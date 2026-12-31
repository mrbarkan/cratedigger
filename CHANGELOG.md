# Changelog

All notable changes to CrateDigger are documented here. Versions follow
[semantic versioning](https://semver.org); the number in parentheses is the
build, which is monotonic across every release.

## 2.4.1 (134), 2026-12-31

Beta 5 makes the iPod's Firmware page much shorter, with links to Quitanda for
the rest. Beta 4 put box sets in order: volumes and their tracks now list and
play volume by volume. Beta 3 put the cards in Artist Pictures back in line. Beta 2
had CrateDigger look after your iPod. It has its own pages now, keeps it in
step with what you tick, brings plays and playlists back, converts video and
can update or change its firmware. Some of this changes what is on your iPod,
so keep a backup of anything you would miss. Going back to an earlier firmware
and switching to another one have barely been tried on real iPods, so treat
them as the newest part. Beta 1 brought a safer way of writing tags and repairs
to CLEANUP, FIX TAGS, playback and conversion; that safer writing changes your
music files, so try it on copies first if they matter to you. Betas are offered
only to people who turned on Receive beta updates.

### Added

- **Pages for your iPod in the main window.** Pick an iPod under DEVICES in
  SOURCES and you get Browse, Overview, Music, Artwork, Firmware, iPod
  Settings and Setup, much like iTunes. Add a device with the + beside
  DEVICES. Overview shows the space, what waits and what needs a look.
- **Keep an iPod in step.** Tick the playlists, crates, smart crates and
  artists you want on it. SYNC copies what is missing. When you untick
  something it offers to remove the songs it copied itself, lists them and asks
  first. Anything you put on the iPod yourself stays.
- **Plays and playlists travel.** Plays counted on a PodBox iPod come back to
  CrateDigger, your playlists and crates go onto it, and playlists made on the
  iPod can be imported.
- **Video for PodBox.** Convert videos to the form the iPod plays and send them
  to Movies, TV Shows or Music Videos, or keep the converted copy on your Mac.
- **Firmware, from CrateDigger.** See which version runs on your iPod, look for
  a new one, update, go back to the one before, or try another Rockbox based
  firmware. CrateDigger keeps a copy of your firmware on the Mac, and your
  settings, EQ presets, playlists and themes stay.
- **iPod Settings** shows what your iPod is set to, and where to find each
  setting on it.
- **You try things once first.** Before it writes playlists, pictures or
  removes music on an iPod, CrateDigger has you try one and say it worked.
- **FIX TAGS works on the highlighted row.** Highlight an album and it looks
  up the whole album, an artist and it looks up everything by them, a track
  and it looks up that one. Checking everything on screen for missing track
  numbers moved to the key's right-click menu.

### Changed

- **A shorter Firmware page.** It shows what runs on your iPod, whether there is
  something newer, and one line for each firmware you could try. The long guide
  and the comparison are gone. Each firmware now links to its page on
  [Quitanda](https://quitanda.mrbarkan.com/), and an iPod that still runs
  Apple's software gets a link to a guide for the first install. The size of an
  update is shown once you press Update.
- **Device settings count at once.** There is no Save button any more, and
  Preferences, Devices is now a short list with a way to each device's pages.
- **Choose… takes only a whole disk**, and refuses the disk of another device
  you have saved.
- **A music folder change is asked about first**, with what it means for the
  songs already on the iPod.
- **Tag and cover edits keep the rest of the file.** MP3, AAC, AIFF and M4A
  files are now rewritten with the audio and every tag you did not touch
  copied exactly, so DJ cue points, ratings, ReplayGain and gapless
  information survive. A hand edit writes only the fields you changed. If a
  file is laid out in a way that would lose something, CrateDigger leaves it
  alone and tells you.
- **FIX TAGS keeps your years and genres.** Year and Genre start unticked
  where your files already have them. What you untick on one album stays
  unticked for the rest of the run.
- **CLEANUP covers every crate**, not just the last one you looked at.
- **CLEANUP lists other versions as duplicates.** Mono and stereo copies, and
  deluxe and standard editions, are ticked like any other duplicate, with a
  line saying they are different versions. Check those before you trash them.

### Fixed

- **Box sets go volume by volume.** Volumes follow their number, so Volume 10
  comes after Volume 2, and tracks list and play one volume at a time with a
  line above each. Clicking a volume lists only that volume, and the disc
  count on a selected album is readable in the light appearance.
- **Gapless albums stay gapless on a busy Mac.** CrateDigger could drop the next
  track just as it took over and load it again, which left a short gap.
- **Artist pictures stay square.** In Artist Pictures and on the photo tiles in
  Edit Artist, a tall or wide photo no longer stretches its card or covers the
  ones next to it.
- Videos and playlists survive files that were renamed, moved or replaced.
- Copy protected files are refused instead of failing on the iPod.
- Ejecting a device no longer shows it as Macintosh HD.
- An empty play queue closes the file, so its disk can be ejected.
- FLAC files whose picture is not marked as the front cover now show it.
- The display's ticker line is readable in the light appearance.
- **CLEANUP is more careful with your files.** It checks that the copy it
  keeps is really there before trashing the other, asks before trashing every
  copy of a song, keeps the boxes you ticked and unticked, no longer pairs
  different songs that share a title, and ranks DSD and hi-res files properly.
- **Missing tracks no longer take over another track's file** when you use
  Locate Folder, and DSD and CAF files can be found again.
- **Batch covers never replace a larger picture**, and never put one cover in
  a folder that holds several albums.
- **FIX TAGS and DEEP SCAN write only the fields you ticked.** They no longer
  rename files that are not on the release or treat every untagged folder as
  one album, and they now tell you apart "already correct", "could not reach
  the service" and "no match".
- **Tags on more formats.** Editing an AIFF or AAC file no longer loses its
  tags, Ogg and Opus files show their tags and take edits (except files with
  a cover inside, which are left as they are), and emptying a box in Edit Tags
  really clears it.
- **Organizing never deletes a folder that still holds your files.** DSD and
  other formats were not counted before.
- **Moved files are followed everywhere**: playlists, the play and convert
  queues, and where you left off.
- **Conversion.** Tracks with a cover convert to WAV and Opus again, a failed
  conversion leaves no half-written file behind, Overwrite can no longer
  destroy the file it is reading, and pressing Go twice starts one batch.
- **Record Divider keeps your markers** when you open it on a track you have
  already divided.
- **Playback.** Pausing while a track loads stays paused, browsing Radio no
  longer changes what Play does or stops plays being counted, and the display
  shows the real bit depth of 24-bit files.
- **Removing a stream keeps its download** when you have filed it in a crate.
- **Navidrome and Subsonic** say when the login is refused instead of showing
  an empty library.

## 2.4.0 (129), 2026-12-17

Your library by sound quality, crates that fill themselves, and themes you
can make in a minute. A Quality column sorts what you hold into hi-res,
lossless and lossy tiers. Smart crates fill themselves from rules you write
and stay current as you add, tag and play. The new Simple theme editor
builds a whole theme from a few colours, every theme now has an interface
style that changes the shape of the keys and panels, and Funhouse, HIFI
STEREO and SOUL PLAYER join the built-in themes. 2.3.5 never went out as a
stable release, so Relocate Library, listed under 2.3.5 below, is new in
this release too.

### Added

- **Quality column.** The browser can now sort your library by sound
  quality. Choose Quality in any column's menu, beside Format, and your
  records fall into Hi-Res Lossless, Lossless, Lossy High, Lossy Standard
  and Lossy Low, best first. Hi-Res means lossless above 48 kHz or above
  16 bit, and any DSD. High is 256 kbps and up, Standard 160 to 255, Low
  anything under. An album with mixed files shows under each tier it has
  tracks in, which is a quick way to find a half upgraded album.
- **Smart crates.** A smart crate is a crate that fills itself from rules
  and stays up to date as you add, tag and play. Make one with File, New
  Smart Crate, or the plus key above your crates. Rules can read the title,
  artist, album, genre, year, format, quality, bitrate, sample rate, bit
  depth, duration, play count, skip count, rating, last played, date added
  and whether a record has artwork. Match all of your rules or any of them.
  It sits among your crates with a gear beside its name, and you can play,
  queue, convert and send what it holds like any other crate.
- **Albums or tracks.** A smart crate can hold tracks or whole albums. Set
  to albums, a rule such as "bitrate is at most 192" reads the album's
  average, and a rule such as "format is MP3" needs most of the album's
  tracks to agree. That makes "albums I hold in low quality" one rule.
- **Keep only the first.** A smart crate can stop at a number: the 50 most
  played tracks, the 25 albums added most recently, the 10 longest.
- **Bit depth.** CrateDigger now reads the bit depth of your lossless files.
  New scans record it at once. For records already in your library it is
  filled in quietly in the background, starting about a minute and a half
  after launch, so the Hi-Res tier grows by itself over the first run.
- **HIFI STEREO and SOUL PLAYER.** Two new built-in themes. HIFI STEREO is
  Flat Hardware in brushed metal. SOUL PLAYER is Soft Blocks.

- **Interface styles.** Every theme now has a style, which decides how the
  keys, panels, faders and the case itself are drawn and how a key answers a
  press. There are four. Real Hardware is the console as it has always been.
  Flat Hardware sits each key on its own darker base, with no sockets and
  short shadows. Soft Blocks is flat colour with rounder corners, no outlines
  and no shadows, and a key squashes slightly when pressed. Sticker gives
  every part a thick outline and a hard shadow, like a die cut sticker, and a
  pressed key drops onto its shadow. The display, the album art and the
  layout stay the same in every style.
- **Choose a style in either editor.** Simple has a STYLE row above
  MATERIAL. Advanced has the same four keys at the top of Interface. The
  whole console changes as you choose, and the theme browser names a theme's
  style beside it when it is not Real Hardware.
- **Funhouse.** A new built-in theme made for Sticker, after a sheet of
  retro stickers: a sky blue case with mustard keys and hot pink for what is
  on. In dark it becomes a deep blue sheet with the same mustard keys.
- **Sticker Ink.** A new colour in the Advanced editor, beside Key Print,
  for the outline and hard shadow of the Sticker style. Left alone, it
  follows Primary Text on a light theme and Key Print on a dark one.
- **Simple theme editor.** Press NEW in the theme browser or in the editor
  to start a theme from the colours of the one you are using. Enter two to
  six colours and CrateDigger decides which one paints the frame, the
  panels, the text, the accent, the screen glass and the screen text, and
  works out every other colour from them. Hover a colour to see what it
  paints.
- **Shuffle.** SHUFFLE tries another arrangement of the same colours. The
  arrow keys step back and forward through your last 20 steps, colour
  changes included. Pin a colour to a job to keep it there while you
  shuffle.
- **Readable whatever you pick.** Text, key labels, selected rows and the
  display always keep enough contrast against what they sit on. CONTRAST
  sets how much: Soft, Standard or High. A pale screen glass becomes a one
  colour LCD, the way Llama '97's does.
- **One palette, light and dark.** APPEARANCE builds a Light theme, a Dark
  theme or Both from the same colours.
- **Presets for the rest.** MATERIAL picks the shell's finish, ALBUM ART
  picks the LCD look of the compact and mini players' art, and three rows of
  font presets set the screen titles, the labels and readouts, and the
  interface type.
- **A preview that shows what goes where.** Simple draws the full window,
  the mini player and the compact player in your colours, with the album art
  run through the same LCD screen the players use. The app keeps your
  current theme until you press APPLY.
- **Preview in Advanced.** The full token editor is now called ADVANCED, and
  its new PREVIEW key shows the mini player and the compact player while you
  edit.
- **Accent Key Print.** A new colour in the Advanced editor, under Buttons &
  Knobs, for the labels printed on accent coloured keys, so they can differ
  from the text of selected rows. The built-in themes look exactly as
  before.

### Changed

- **Built-in themes, polished.** The small keys of Carbon, Cobalt, Llama '97
  dark and Pocket dark print in a colour of their own so they read better,
  and lit keys on Carbon, Cobalt dark and Llama '97 print dark where white
  was hard to read. Cobalt's case is now bead blasted metal. Llama '97 dark
  takes the light skin's gold as its accent.
- **Saved column layouts are safer.** A layout this version cannot read no
  longer resets the others.
- **Llama '97 and Pocket wear Flat Hardware.** Both built-in themes change
  shape with this update. Llama '97's light look is also recoloured after
  the classic skin: a lavender grey case, pale grey keys, black lists in mint
  green and yellow column headers. Its dark look keeps its colours. To get
  the old shape back, make a copy of the theme in the editor and choose Real
  Hardware. Carbon and Cobalt look exactly as before, and so does any theme
  you made or installed.
- **Key Print reaches every small key.** A theme that sets its own Key Print
  now gets it on the VIEW, THEME and EQ labels, the small keys in the panel
  headers and the mini player's keys, which used to borrow a text colour
  meant for panels. A theme saved from Advanced after its secondary text
  colour was changed may show those small labels in its earlier secondary
  colour; set Key Print to choose.
- **FLAT is for Real Hardware.** The other three styles draw their own
  shadows, so the FLAT switch is dimmed while one of them is chosen and
  comes back, as you left it, with Real Hardware.
- **Moving between Simple and Advanced asks first.** A Simple theme can be
  copied to Advanced or converted; a converted theme can't go back to
  Simple. An Advanced theme, a built-in included, can be copied into Simple.
- **The status lamp is a key.** The lamp at the top right that steps
  through the display animations now sits in a small key that lights when
  you point at it and goes down when pressed, so it reads as something you
  can click.

### Fixed

- **The Mac's media keys work while a stream plays.** Play/pause, next and
  previous (the keyboard keys, AirPods and Control Center) did nothing while
  a radio stream was playing, and Play could open Music instead: CrateDigger
  never told macOS a stream was on, so macOS believed it was paused. Control
  Center now shows the stream's title, channel and thumbnail too.
- **Devices saved by a newer version are kept.** If a later version of
  CrateDigger saved a kind of device this one doesn't know, this version
  now keeps it, instead of losing every saved device the next time it saves
  one.

## 2.3.5 (121), 2026-11-18

Beta 1: Relocate Library points your crates at music you copied or moved to
another drive yourself. Betas are offered only to people who turned on
Receive beta updates.

### Added

- **Relocate Library.** If you copied or moved your music to another drive
  or folder outside CrateDigger, Preferences, General now has Relocate
  Library. Choose the folder the music is in now, and every track with a copy
  at the same place inside it is pointed there, along with its crates, play
  counts and ratings. The old drive does not have to be connected, unless
  your Crates Index is on it. It asks once before changing anything and never
  moves or deletes a file. Tracks with no copy stay where they are, and the
  Music Folder follows when it was the old one.

## 2.3.4 (120), 2026-11-18

Devices, artists and a new look for the case. Sending to a device now
looks at what is already there, copies only what is missing and asks once
about albums that differ. PodBox iPods are recognised, get artist pictures
and stop filling up with hidden Mac files. Every artist gets a page in the
inspector: a portrait, who they are, a short bio and what your library
holds of them, filled in quietly in the background and yours to edit.
Themes can give the case a material and turn the album art in the compact
and mini players into a small LCD, and Pocket joins as a fourth built-in
theme. 2.3.3 never went out as a stable release, so everything listed
under 2.3.3 below is new in this release too.

### Added

- **Pocket, a fourth built-in theme.** Handheld grey by day and console
  purple by night, with a moulded plastic shell, a grey LCD and its own
  logo. In the compact player and the mini player the album art sits in a
  pixel screen set into the case.
- **Shell materials.** The Theme Editor's SHELL MATERIAL section offers
  Moulded Plastic, Brushed Metal, Bead-Blasted Metal and Carbon Weave
  beside Texture Grain, each with its own strength. A theme wears one at a
  time, and the mini player's glass wears it too.
- **Cover screen.** The Theme Editor's COVER SCREEN section turns the album
  art in the compact player and the mini player into an LCD: LCD Grid lays
  a fine grid over the sharp picture, Pixel LCD redraws it in big square
  pixels, and Handheld LCD adds the soft colours of an old handheld screen.
  PIXEL SIZE picks how big the pixels are. A track with no art shows an
  unlit screen. The full player, the gallery and the inspector keep the
  plain picture.
- **Sending to a device looks at what is already there.** Before anything
  is written, CrateDigger compares the albums you are sending with the
  device. Tracks it already has are skipped, missing tracks of a partly
  copied album are filled in beside the rest of it, and new albums go over
  as usual. This is the same for copy devices, converting devices and the
  offline queue with SYNC, and an MP3 you replace with a FLAC is recognised
  as the same track, not copied in beside it.
- **An "Already on" sheet for albums that differ.** When an album on the
  device is a different quality, has different cover art or is another
  release of the same name, one sheet lists them side by side with what
  would be sent. Choose Replace, Keep both or Leave it for each album, or
  set them all at once. Nothing is chosen for you, and Cancel sends
  nothing. Albums you leave alone stop coming back; the sheet can show them
  again, and Preferences > Devices can forget them all.
- **Folder Art is a switch.** Preferences > Devices has a Folder Art option
  for each device, and the Convert panel has a Folder Art row, so a
  cover.jpg beside the tracks can be combined with keeping, re-embedding or
  stripping the art inside the files. Rockbox iPods keep their old
  default (cover.jpg on, art inside the files stripped). Each device also
  remembers its own art setting. Ordinary conversions have the switch too,
  off by default.
- The Devices screen's Artwork cell says when a cover.jpg is written as
  well as art inside the files.
- **PodBox iPods are recognised.** When a device runs the PodBox firmware,
  Preferences > Devices shows which one (model, build and library layout),
  the Devices screen calls it a PodBox, and CrateDigger tells you what the
  iPod will make of your music: Mac files it reads as broken tracks, artist
  pictures switched off, a music folder it does not scan, the play log off,
  names it cannot match, paths that are too long, and compilations without
  an album artist. It only reads the iPod when it is plugged in.
- **A folder layout PodBox reads well.** "PodBox recommended" names folders
  Artist / 2010 Album, which is how PodBox sorts albums, and leaves the year
  out for an album that has none. It is picked in Preferences > Devices for
  a new iPod profile; a layout you already use is never changed.
- **Clean Up Mac Files.** Right-click a device or one of its folders, or use
  Preferences > Devices, to remove the hidden `._` files macOS leaves on an
  iPod's disk. Only files that are provably macOS metadata for a music,
  picture or playlist file are removed, a copy of each is kept on your Mac,
  and nothing happens until you confirm the count. A switch can also tidy
  the folders a transfer just wrote into; it is off until you turn it on.
- **Next steps and Eject after a transfer.** The summary says what to do on
  the iPod (for PodBox: Update Database, Update Art Cache) and has an Eject
  key. The Devices screen reminds you to update the art cache until the
  iPod has.
- **Artist pictures for PodBox.** The Artist Pictures sheet shows the
  artists on your iPod and writes a small square picture for those the iPod
  has none for, either in its Artwork/People folder or as folder.jpg in
  each artist's folder. Pictures come from your own files, an artist.jpg in
  your library, Deezer, or Wikimedia Commons (found through MusicBrainz),
  and are taken without asking only when your albums confirm the artist;
  anything unsure waits for your pick. Only the artist's name is sent. A
  picture you already have on the iPod is never replaced, and the ones CrateDigger
  added can be removed. Pictures after a transfer wait until you mark the
  check passed for that iPod.
- **Artist pages.** Select an artist (or choose Show Artist on a track) and
  the inspector shows who they are: a portrait, where they are from, their
  years, members and genres, the opening of their Wikipedia article (with
  its credit and a link), and what your library holds of them, from albums
  and formats to plays and the tracks you play most. When two acts share a
  name, the page asks which one you mean instead of guessing.
- **Artist info fills itself in.** A quiet background lookup finds each
  artist on MusicBrainz, Wikidata, Wikipedia, Wikimedia Commons and Deezer,
  one at a time and the one you are looking at first. It never slows a FIX TAGS or artwork
  search you started, and it pauses while you scan, convert or copy to a
  device, when CrateDigger is hidden, on Low Power and offline. Only artist
  names are sent. Settings > Integrations > Look up artist info and photos
  turns it off; Look Up Again on an artist page still works.
- **Edit an artist and their photos.** Edit Artist lets you correct any
  fact (what you type always wins over what was looked up), paste the
  right MusicBrainz artist, add as many photos as you like, and choose the
  one shown. The artist photo viewer pages through them, makes one the
  default, and shows where each came from.
- **Artists whose name has no letters get a page.** A band called "@" or
  "!!!" now has an artist page, photos and edits of its own. They are not
  looked up automatically, since a search for "@" finds other acts.

### Changed

- **Preferences explains PodBox.** The iPod's section in Preferences >
  Devices is now called PodBox and says what it is, what "In
  /Artwork/People" means (one portrait per artist in the iPod's own
  People folder, named after the artist, which PodBox looks at first), what
  "In artist folders" writes, and what Verified on this iPod unlocks.
- **Artist Pictures says why some artists can't have one.** PodBox cannot
  show a picture for a name with no letters or digits, wherever the file
  is, and the sheet now says so instead of a vague "cannot be named".
- **The iPod shows the artist's own photo.** The picture CrateDigger writes
  for an artist on a PodBox iPod is now the default photo on their artist
  page, so the two always agree. Picking a picture in Artist Pictures makes
  it the artist's photo too, and No Picture is now Don't Send to iPod,
  which keeps the photo in CrateDigger. A photo found for an artist
  CrateDigger is not sure of waits for you to pick it before it can reach
  the iPod. Pictures you had already chosen carry over the first time you
  open your library.
- **MusicBrainz lookups share one speed limit.** Artwork search, FIX TAGS, DEEP
  SCAN, CD lookup and artist pictures wait their turn at the same gate
  instead of each keeping its own count, so using two together no longer
  gets refused by MusicBrainz.
- **Carbon wears carbon weave** in place of its grain, and its selection
  lamp in the light theme now glows the same orange as the light it
  throws on the row.
- **Llama '97 wears brushed metal.**
- **Shell materials stay on the case.** They stop at the edge of the
  Sources, Browser and Inspector lists, so no texture sits behind a row of
  text. Since the betas, Moulded Plastic is a finer stipple, Carbon Weave
  is softer, and Carbon, Llama '97 and Pocket wear theirs more lightly.
  Themes you made with these materials pick up the same changes; Texture
  Grain is unchanged.
- Themes you made that inherit from Carbon pick up the weave with it, even
  one that sets its own grain. To keep grain, open the theme in the Theme
  Editor, switch Texture Grain on and save.

### Fixed

- **Artist pictures go to the iPod even when nothing else needs sending.**
  Sending albums the iPod already has stopped at "Nothing to transfer"
  before the pictures, so an iPod with pictures switched on could go
  without any. They are now written then, and the message says how many.
- **Adding a cover to an album no longer leaves a stray track.** Embedding
  the cover into each file used a temporary file named like a song beside
  it; quitting while that was still running left an empty one, which
  CrateDigger and PodBox both listed as a track by Unknown Artist. The
  temporary file is now hidden and named so nothing reads it as music,
  quitting waits for the covers to finish, and a track that could not be
  updated is named in a message instead of silently keeping its old art.
- **Device transfers no longer leave half-written files.** Each file is
  written under a temporary name and moved into place when it is complete,
  so a failed or cancelled send keeps the old file, and an unplugged drive
  does not leave a track that stops halfway.
- **Replacing an album never leaves it empty.** The new files are written
  first and the old ones removed only when every new file arrived. Cancel
  keeps the old files.
- **Nothing is written or removed outside the device's music folder**, so
  backups and an iPod's own database are left alone.
- **The device's contents stay up to date after a send.** The browser and
  the offline queue see what was just copied, replaced or removed without a
  rescan. Copy-mode devices no longer silently write "(2)" copies, and
  SYNC no longer converts a file more than once.
- Cancel and the busy light now follow a device send, SYNC or conversion
  all the way to the end, including the final renames, deletions and cover
  files.
- **Sending to a device no longer leaves hidden Mac files behind.** Files
  are copied without the extra information macOS adds on a FAT disk, which
  is what made `._` files that PodBox read as broken tracks, and the one
  `._` file macOS still makes for each file and folder CrateDigger writes
  (to hold a tag it cannot drop) is removed straight after. Converting
  devices convert on your Mac and copy the finished file over, so nothing
  is written to the device half-done.
- **Every write to a device is checked first.** CrateDigger now writes to a
  device only in the places it is meant to (the music folder, covers beside
  it, artist pictures), never in the player's own folders, and replaces or
  removes only files it can show it wrote itself or that you chose to
  replace. A file you added is left alone and reported. A copy of anything
  replaced or removed is kept on your Mac.
- **Names a FAT disk cannot hold are fixed on the way.** Folders and files
  with characters such as ? : or a trailing dot (R.E.M.) are written with
  the characters removed or replaced, so the album lands instead of failing.

## 2.3.3 (116), 2026-11-10

Release Candidate 1: picking a track is instant again, folding into the
compact player and back is a smooth blur, double-clicking the top edge
of the window zooms it again, and the compact player always opens in the
middle of the screen. Beta
1 made shuffle let go when you turn it off, kept the display's animation up
when you switch desktops and turn down, and kept the compact player's artwork
in place. Release candidates are offered only to people who turned on Receive
beta updates.

### Added

- **Quick EQ moves between faders.** With a fader lit, the Left and Right
  arrows, or A and D, light the one beside it, so you can work across the
  whole equalizer from the keyboard. It stops at the first and last band.

### Changed

- **Folding into the compact player goes out of focus and back.** The
  console blurs, the window changes size, and the new view comes into focus
  already at its final size. The window no longer jumps part of the way or
  stutters when you unfold it.
- **The compact player opens in the middle of the screen.** Folding into it
  already did; starting CrateDigger in the compact player now does too,
  wherever you last left it.

### Fixed

- **Selecting is instant again.** Clicking a track, an album or an artist, or
  moving with the arrow keys, could take most of a second to respond in a
  large library.
- **Double-clicking the top edge of the window works again.** On macOS 27 it
  did nothing. It now zooms the window, or expands the compact player to the
  full console, following your Desktop & Dock setting.
- **Turning shuffle off really turns it off.** Next and Previous kept
  following the shuffled order until you played something else. Turning
  shuffle off now puts what is playing back in its album, crate or playlist
  order, and turning it on shuffles everything still to come. The song
  playing carries on either way.
- **The display's animation no longer freezes when you switch desktops.**
  Coming back to the desktop CrateDigger is on left the LED animation stuck
  on its last frame until the next song started.
- **The animation follows the volume properly.** Turning the volume down a
  little made the bars drop almost to nothing. They now fall by as much as
  the sound does.
- **Album art stays in its frame in the compact player.** A cover that is not
  perfectly square, or a YouTube thumbnail, spilled out of its frame and ran
  into the display.
- **Quick EQ keeps hold of the fader you moved to.** Moving the pointer off
  the fader you first pointed at no longer lets go of the one the keys moved
  to, as long as it stays over the equalizer.

## 2.3.2 (114), 2026-10-19

A small update that tidies how the window sizes and sits on screen.

### Fixed

- **The window keeps its minimum size while you drag it.** It could be
  dragged far narrower than the console fits, which cut off the controls
  along the bottom. It now stops at 1200 by 820 points, or the size of the
  screen if that is smaller.
- **The compact player opens in the middle of the screen.** Folding the
  console into the compact player used to leave it hanging from the full
  window's top corner, or wherever you last left it. It now lands centred,
  at the width you last gave it.
- **POSITION and VOLUME sit evenly in the bottom bar.** On a wide window
  the two faders used to crowd the transport keys and leave a wide empty
  gap at each end. Each one now sits in the middle of its half, with the
  same space to the window's edge as to the keys.

## 2.3.1 (113), 2026-10-19

CrateDigger 2.3 is here. A compact player folds the whole console into one
slim unit, Secure Mode rips CDs with every sector read twice and checked,
rip settings start from the medium, small pictures on the display show what
CrateDigger is working on, and the equalizer gets six user presets and Quick
EQ from the keyboard. 2.3.0 went out only as betas, so everything listed
under 2.3.0 below is new in this release as well.

### Added

- **Six user EQ presets.** The equalizer has a full row of six user keys
  under the built-in curves, up from three. The presets you already saved
  stay where they were.
- **Quick EQ.** Turn on QUICK EQ at the top of the equalizer, point at a
  fader and press the Up and Down arrows, or W and S, to move it half a
  decibel at a time. The fader you are pointing at lights up, and while it
  does the arrows move it rather than the volume. Shortcuts with Command
  still work as usual. QUICK EQ stays on until you turn it off.
- **SQUIG.LINK in the equalizer.** A key opens squig.link in your browser,
  where reviewers publish measurements and EQ for hundreds of headphones
  and IEMs.
- **How to import a headphone preset,** in three steps under the faders:
  find your headphones on squig.link, press Auto EQ and then Export in its
  Equalizer tab, then press IMPORT AUTOEQ and drop the file in.
- **Busy Signals.** While a job runs, its screen on the display shows a small
  line drawing of the work: the disc turning as a CD rips, the laser walking
  the sectors in Secure Mode, files going through a press as they convert, a
  crate of records being flipped through as a folder is scanned, a cassette
  filling up as a stream downloads, and packets travelling down a cable to an
  iPod. When the job is done, the picture shows a check or DONE.
- **Jobs on the top line.** On every other screen, a running job shows as a
  tiny "from, to" picture next to the indicators at the top of the display,
  filling up as the job goes. Up to two show at once, with +N for more. A
  finished job blinks there until you visit its screen, and clicking one
  takes you to it. They show in the compact player too.
- The pictures use your theme's colours, keep to one colour when the theme is
  set to monochrome, and hold still when Reduce Motion is on.

### Changed

- **The display stays on DUB when a rip, download or SACD import finishes,**
  so you can see that it finished. A rip still moves on to SCAN when it
  imports what it ripped.
- **An SACD import can no longer start while another job is running,** the
  same as a CD rip or a download.
- **Lighter on your Mac and on MusicBrainz.** The preview loads a 1200 pixel
  image instead of originals of up to 5000, your own files are shrunk for the
  grid in the background, and requests to MusicBrainz keep to one a second.

### Fixed

- **An imported squig.link file is named after the headphone,** the same
  as an AutoEQ file already was, instead of ending in "Filters".
- **Each result shows how many images it has again.** The count beside
  every release had stopped appearing, or said NO IMAGES for releases that
  have plenty, because the archive it came from has been answering slowly or
  not at all. The counts now come from MusicBrainz and appear about a second
  after the results.
- **The right artwork for the release you picked.** Picking one release,
  going back and picking another could show the first one's images under
  the second.
- **Honest messages.** A busy MusicBrainz no longer reads as "No releases
  found", the archive being down no longer reads as "No images", and "No
  scans" no longer appears while Discogs is still loading. Each source shows
  its own progress, with TRY AGAIN when it fails.
- **Searching stops when you move on.** Closing the panel, going back or
  starting a new search stops what was still loading, so an old search can no
  longer replace newer results.
- **Discogs no longer waits for the archive.** Both load at the same time.
- **The MEDIA filter sees every disc in a set,** so a CD and DVD release
  appears under DVD too, and HD means the same thing in the list and in the
  grid.
- **Return runs the search** from either field.

## 2.3.0 (109), 2026-10-12

Release candidate 1: Secure Mode for ripping CDs. The betas brought a compact
player, rip settings by medium, a new key panel, keys that press like
hardware, and smoother motion everywhere. This section collects everything
in 2.3.0. Betas and release candidates are offered only to people
who turned on Receive beta updates.

### Added

- **Secure Mode for ripping CDs.** Turn on SECURE in the rip settings and
  CrateDigger reads every track twice, straight from the disc, and compares
  the two reads sector by sector. Anything that doesn't match, or that the
  drive flags as an error, is read again until two clean reads agree. When
  the rip finishes it tells you whether every track was verified, and if a
  spot never read the same way twice, which track and how far in, so you
  can clean the disc and rip that track again. It takes about twice as long
  as a normal rip, so it is off unless you turn it on. If your drive can't
  report read errors, Secure Mode says so before it starts instead of
  ripping anything unverified.
- **A key for the compact player.** The key panel at the top left now has a
  Compact Player key, so the slim player is one click away. The expand key
  beside the cover brings the full console back.
- **Reduce Motion is respected.** With Reduce Motion turned on in System
  Settings, panes and panels stop sliding and fade or switch at once instead,
  the spinning record and the Rescan arrow hold still, and lists jump to the
  selection rather than gliding. Lights and fades still glow as usual.
- **Pick the medium, then how much of it to keep.** The conversion panel has
  a new MEDIUM menu (CD, MiniDisc, SACD, DVD-Audio, Blu-ray, Blu-ray Audio,
  Vinyl, Tape, or Any Source) and three TIER keys: 1:1 writes an
  uncompressed copy at the medium's own resolution, Lossless compresses it
  without loss, Lossy makes small files. A CD is ripped at 16-bit/44.1 kHz,
  an SACD's DSD becomes 24-bit/88.2 kHz, and vinyl and tape captures keep
  the resolution you recorded them at. The FORMAT and BITRATE rows still
  choose the codec within a tier (ALAC instead of FLAC, MP3 instead of AAC),
  and a lit key goes dark once you edit the settings away from it. Starting
  a CD rip sets the medium to CD.
- **Bit depth and FLAC level.** Lossless formats get a DEPTH row (Source, 16
  or 24 bit), and FLAC a LEVEL row (Fast, Standard, Max). Every level is
  lossless; a higher one only takes longer to make a smaller file.

- **A compact player.** Window ▸ Compact Player (⌥⇧⌘M) folds the main
  window into one slim unit, like a piece of hi-fi: the playing album's cover
  on the left, the full display on the NOW screen with its LED matrix, and the
  transport and volume underneath. No sources, browser or inspector. Press
  the same keys, the small expand key beside the cover, or the green window
  button to get the whole console back.
- **Click the cover to see the artwork.** In the compact player, clicking the
  cover opens the album's artwork viewer, booklet pages and all.
- **Each size remembers its place.** The compact player and the full window
  each reopen where you left them, and CrateDigger reopens in whichever one
  you quit in.
- **Browser shortcuts bring the console back.** Find (⌘F), Go to Current
  Song (⌘L) and the display shortcuts (⌘1 to ⌘8) open the full window first,
  then do what they always do. Commands that act on a selection you can't
  see from the compact player, such as Convert Selected, Play Next and
  ratings, are greyed out there, and the arrow keys leave the hidden browser
  alone.

### Changed

- **A new key panel, top left.** The library keys are now icons in two
  columns: Dig Crate, Rescan, Add to Crate and Transfer To on the left, and
  Go to Current Song, Compact Player, Mini Player and Settings on the right.
  Hover over a key to see its name. The CrateDigger name has a row of its own,
  so a theme with a wide typeface no longer cuts it short.
- **Keys you can press.** The header keys sit in sockets in the panel and go
  down when you press them, and the transport keys now travel too, instead of
  only changing shade.
- **Go to Current Song moved** from the transport to the key panel. The
  transport now has three keys either side of Play, so it sits centred with
  even gaps, the same in the full window and the compact player.
- **Smoother motion throughout.** The whole app now moves to one set of
  timings. Lights come on quickly and fade a little slower, panes and panels
  move on the same gentle spring, the spinning record speeds up and coasts to
  a stop, album covers fade in when they load, and the full-screen player and
  the artwork viewer fade in and out instead of appearing in a flash.
- **Clicking a row no longer scrolls it.** Browser columns and the artwork
  gallery only scroll when the selection is off screen. Go to Current Song
  still brings the playing track to the middle.
- **No bitrate for lossless formats.** ALAC, FLAC, WAV and AIFF have no
  bitrate to choose, so the BITRATE row now only appears for MP3, AAC and
  Opus. The display shows the bit depth for lossless output instead, and the
  size estimate follows each file's own sample rate.
- **Columns open on their selection.** When the browser is rebuilt, for
  example coming back from the compact player or switching views, each
  column scrolls to its selected row instead of starting at the top.

### Fixed

- **A CD rip can be cancelled.** The cancel key did nothing during a rip, so
  the only way to stop one was to wait it out.
- **Searching felt slower than it should.** Typing in the search field
  animated the whole browser list on every keystroke; it now updates at once.
- **Folding into the compact player.** The app no longer ignores clicks while
  the window resizes, the player stays pinned to the top of the window instead
  of drifting up through it, and moving to another display halfway through no
  longer leaves the window stuck half folded.
- **The compact player's status light** sat on top of the display's corner.
  It now sits above the cover.
- **The Rescan arrow spun backwards** for a moment when it stopped.
- **Button labels are centred.** Short labels such as RIP sat slightly left of
  centre.
- **Lossless conversions kept their sample rate.** The SAMPLE row had no
  way to keep the source's rate, so converting a 96 kHz recording to FLAC or
  ALAC quietly brought it down to 44.1 kHz. It now has a Source setting.
- **WAV and AIFF kept 24-bit audio.** They were always written at 16 bits,
  cutting off the bottom of a 24-bit capture. Bringing 24-bit audio down to
  16 is now dithered rather than truncated.
- **Opus conversions work.** The Opus encoder only runs at 48 kHz and turned
  down the 44.1 kHz the panel asked for, so every Opus conversion failed.
- **The older Conversion Options sheet** showed a blank bitrate when 96 kbps
  was picked in the panel, and could not choose Source for the sample rate.
- **The window reopens where you left it.** CrateDigger was putting the main
  window back in the middle of the screen at every launch instead of where
  you last had it.

## 2.2.4 (105), 2026-10-03

The NOW screen gets an LED matrix that dances to the music, playlists take
tracks from the right-click menu, and a disc's tags can be fixed before you
rip it.

### Added

- **An LED matrix on the NOW screen.** Beside the title, a 12 by 6 matrix
  plays one of four animations driven by what you're hearing: Vertical VU
  (the spectrum in stereo halves, left channel on the left and right on the
  right, bass on the outer edges and treble meeting in the middle),
  Horizontal VU (left and right channels), Explosions (a cool burst from the
  centre on every kick, turning hot as it reaches the edges) and Frame
  (light closing in from the edges, bass on the outside, treble inside).
  Monochrome themes draw it in their own ink.
- **The matrix sits with the title instead of fighting it.** It is drawn
  as separate LED segments with gaps between them, like a
  hardware graphic equalizer, so a wider window spaces the columns out
  rather than stretching the lights into bricks. It lines up with the row
  of facts below it and stands as tall as the title's capitals. It lights
  in two colours, cyan and the theme's meter colour for the top of the
  meter, with no muddy blend in between, and its unlit grid fades back
  when the music is quiet.
- **Add to Playlist from the right-click menu.** Tracks, albums and
  artists now offer Add to Playlist beside Add to Crate, listing your
  playlists and New Playlist…, which names a playlist and fills it in one
  step. A selection goes in whole, tracks already in the playlist are
  skipped, and the display confirms how many were added.
- **Click the status lamp to change it.** The small lamp at the top right of
  the window steps through the animations and Off, and View ▸ Display
  Animation picks one directly. Your choice is kept. The lamp still glows
  while the app is busy.
- **Choose which animations the lamp offers.** Settings ▸ Interface ▸
  Display Animations has a tick box for each. The lamp and the View menu
  offer only the ticked ones, plus Off, so ticking just your favourite
  makes the lamp a simple on and off switch for it.
- **Edit a disc's tags before ripping.** With a CD in the drive, tag edits
  (in the inspector, the tag editor or FIX TAGS) are kept for the rip
  instead of being written to the disc, which can't take them. The display
  says STAGED FOR RIP, the browser shows the new tags straight away, and the
  ripped files carry them. Picking a different release or ejecting the disc
  drops them.

### Changed

- **NOW names itself, and the clock moves.** The top left of the display
  reads NOW PLAYING, and the elapsed and total time sit small under the
  artist line, right on the progress line, where the big clock used to take
  up room. A live stream shows ON AIR and its uptime there instead.
- **The meter no longer leans into the bottom-left corner.** Bass carries
  most of a song's energy, so the meter used to pile up on the left and
  leave the treble dark whatever was playing. Each band is now evened out,
  so the whole width moves and loud moments reach the top.
- **RIP lives above the disc's tracks.** It sits beside RE-IDENTIFY and
  CLEAR in the bar that names the disc, instead of under the disc in Sources.
- **RIP opens the Patch Bay on the disc.** Pressing it shows the disc's
  tracks as the queue, with the format, bitrate, sample rate, artwork size
  and folder layout above the key, which now reads RIP CD. Before, the rip
  used whatever the Patch Bay last had, with nowhere to check it from the
  disc. CANCEL backs out without ripping.
- **RIP waits for the pressing.** While a disc matches several releases,
  RIP stays off until you pick one, so the files are named for the right
  one.

### Fixed

- **Dropping tracks on a playlist reports a failed save** instead of
  silently doing nothing.
- **Apple Lossless reads LOSSLESS.** The FORMAT cell on the NOW screen
  called ALAC files lossy.
- **With nothing playing, the NOW screen shows dashes** under FORMAT,
  BITRATE and SAMPLE instead of LOSSY, CONSTANT and AUDIO.
- **A rip adds only itself to the Prep Crate.** It used to scan the whole
  output folder, so every album ever converted there landed in the Prep
  Crate, and again at every launch. If that already happened to you, Clear
  Prep Crate once to stop it.
- **Box sets rip with their disc numbers.** Each disc of a multi-disc
  release now carries its disc number and disc count, so the discs no longer
  pile into one folder as tracks with no disc.
- **The Patch Bay keeps a disc's rip set up** when the disc's cover finishes
  loading. It used to jump to the DUB screen and drop it.
- **RIP no longer stretches across the disc bar** while you pick a release.

## 2.2.3 (98), 2026-09-26

Put a CD in and it's ready to dub; records drag for real this time.

### Added

- **A CD opens itself.** Put an audio CD in the drive, or start CrateDigger
  with one already there, and the disc opens on the DUB screen and starts
  looking itself up. Nothing to click before you can pick the pressing and
  press RIP.
- **DUB is on the DISPLAY key and in the View menu** (Command-6). It used to
  be reachable only by clicking the disc in Sources. With a disc in the
  drive, DUB shows it even while you browse your library.

### Fixed

- **Artists, albums, tracks and crates drag again.** 2.2.2 fixed the window
  stealing the drag, but on macOS 27 the rows still wouldn't start one. They
  now drag to crates, playlists and other apps.
- **A second CD gets its own tags.** Swapping discs kept the first disc's
  identification, so the next one skipped its lookup and could rip under the
  wrong album. Ejecting a disc now forgets it.
- **Lossless rips ignore the lossy bitrate.** Ripping to ALAC or FLAC no
  longer passes along the kbps setting the Patch Bay remembers for MP3 and AAC.

## 2.2.2 (97), 2026-09-25

Dragging works again on macOS 27.

### Fixed

- **Records drag out of the browser again.** On macOS 27, dragging an artist,
  album or track to a crate or a playlist moved the whole window instead.
  The window now moves only by its top edge, beside the window buttons.
- **The mini player can be moved again.** On macOS 27 it stayed where it
  opened. Drag it from anywhere that isn't a control; the progress bar and
  reordering Up Next keep their own drags.
- **Double-clicking a header key no longer resizes the window.** Pressing
  VIEW twice zoomed the window. Double-clicking the top edge still does,
  following your Desktop & Dock setting.

## 2.2.1 (96), 2026-09-23

Safer crates and cleanup: nothing you curated disappears without asking.

### Fixed

- **A new crate or playlist can no longer wipe an existing one.** Creating
  one with a name already in use saved an empty list over it. The name is
  now checked as you type, the sheet says why Create is unavailable, and
  Return creates.
- **Deleting a crate or a playlist asks first, and can be undone.** The list
  goes to the Trash, where you can put it back; your music files were never
  touched and still aren't. Deleting a playlist you aren't looking at no
  longer sends you back to All Records.
- **Library Cleanup's REMOVE ALL never deletes a file.** If a missing track
  came back before you pressed it (a drive plugged in, a folder renamed
  back), the file itself could be erased permanently. It now only forgets
  tracks that are still missing, asks first, and says their play counts and
  ratings go with them.
- **Removing a downloaded stream tells the truth.** If its download was never
  added to a crate, the offline copy goes to the Trash along with it instead
  of being left behind where nothing could find it. Removing the stream you
  had selected no longer starts the next one playing.
- **What's New doesn't come back for a fix release.** Updating from 2.2.0 to
  2.2.1 no longer shows the same list again.

### Changed

- **The Patch Bay's OPTIONS face lost four switches that did nothing.** Keep
  tags, Replay-Gain, Overwrite and Eject after were never read by a
  conversion. They return when they work.

## 2.2.0 (95), 2026-09-23

Your library even with the drive unplugged, a full-screen player, streams you
can download and play offline, a shelf laid out like a mixer, and a large Now
Playing widget.

### Added

- **A large Now Playing widget.** The cover as big as the widget allows,
  with the track, artist, album and progress beneath it. With nothing
  playing it shows the library slideshow or the last album the same way.
- **A volume readout.** Move the fader, or press a volume key, and the
  display briefly shows where you landed, in decibels or percent. Choose
  which under Settings, Playback.
- **An empty Prep Crate explains itself.** Land on an empty Prep Crate and it
  now tells you what the staging area is for and how to fill it, instead of
  reading like a broken library.
- **Download a stream for offline listening.** Save a YouTube mix or video
  and it plays with no network. A Downloads list under Radio shows what you
  have saved, and any of them can be removed without losing the stream. A
  download stays in Radio; add it to a crate from its menu when you want to
  convert it, split its chapters into tracks, or send it to a device.

- **A full-screen player.** View > Full Screen Player, or Shift-Cmd-F, fills
  the screen with the playing cover, the title, artist and album, the elapsed
  and total time, and the shelf's own position, transport and volume
  controls. Esc, CLOSE or a click on the black backdrop brings the window
  back. Space still plays and pauses.
- **Your library stays visible when its drive is unplugged.** If your library
  index lives on an external drive, CrateDigger now keeps a copy of it on this
  Mac. Launch without the drive and your crates, albums, covers, play counts
  and ratings are all still there, dimmed, with a note saying which drive is
  disconnected. Plug it back in and the live library returns by itself.
- **Nothing changes while the drive is out.** Ratings, crate edits, tag and
  artwork changes and moving files wait until the drive is back, and the
  display says why instead of quietly doing nothing. Plays are not counted
  while the library is disconnected.

### Changed

- **Downloads stay in Radio.** A downloaded stream no longer lands in the
  Prep Crate as if you had just dug a folder. It sits under Radio, Downloads,
  and plays offline from there. Add it to a crate from the stream's menu when
  you want it in your library.
- **The CD screen is now DUB.** The screen that shows a CD being ripped also
  shows an SACD being extracted and a stream being downloaded, so it is named
  for the job rather than for one of its three sources.

- **A quieter bottom shelf.** The EQ display and the VU meter are gone from
  the bottom of the window, leaving the position dial, the transport and the
  volume knob. The Simple horizontal VU meter setting goes with them.
- **A small spectrum meter on the NOW screen.** It sits beside the clock
  while a track or a stream plays, and settles flat when you pause.
- **The EQ key in the header opens the equalizer.** It no longer steps through
  presets: pick one on the equalizer's preset keys. Its lamp is lit while the
  equalizer is on.
- **Position and volume are two mixer faders.** They sit either side of the
  transport, the same length, and grow together as the window widens. The
  rail is a bevelled slot cut into the shelf and the fill glows like a light.
  The VOLUME label moves to the outer edge, and its unity mark reads 0dB.
- **Cleanup looks across versions again, carefully.** Tracks in different
  versions of one release are flagged as duplicates only when their tags are
  exactly the same. Differently tagged pressings, such as a JP and a US
  release, stay apart as before.

### Fixed

- **The Art Finder's filters read whole.** MEDIA and COUNTRY showed a
  chevron in front of a clipped label and never the value picked; they now
  read "MEDIA: All" and change as you filter.
- **The Now Playing widget keeps working after an update.** After an update
  the widget could freeze on one picture, its slideshow stopped for good,
  because the previous version's widget was still running. The
  app now retires it the first time the new version opens.
- **A finished download no longer leaves the display reading NO LIBRARY.**
  Finishing a download switched the display to SCAN, which reports on
  whatever you are browsing; sitting in Radio at the time, it read out the
  radio list as an empty library, stuck at 8%. Downloads no longer touch that
  screen.
- **A download is no longer reported as a CD rip.** While it ran, the display
  said CD-RIP and described the stream as a 44.1 kHz 16-bit disc. The DUB
  screen now shows the download for what it is: the channel, the title, the
  percentage and its chapter count.

- **The volume fader no longer snaps back from full.** A double click
  anywhere on the fader used to reset it to 0 dB; now only a double click on
  the 0 dB mark itself does.
- **Volume Up and Down stop on 0 dB.** A step used to be able to jump
  straight over the unity mark; a step that would now cross it lands on it
  instead.
- **The footer's transport is centred.** The play button used to sit closer
  to VOLUME than to POSITION; it is now centred against a same-feature,
  cap-to-cap measurement of both fader rails.
- **An empty crate no longer says no library is loaded.** A named crate with
  nothing in it, and an empty Prep Crate, each get their own explanation now
  instead of the message meant for a library that was never opened.

- **No grain on album art.** The interface grain no longer sits on the
  inspector cover, the gallery covers, the artwork thumbnails or the disc.
- **Column titles read whole.** ARTIST, ALBUM and TRACK in the browser
  header were clipped to half their height on macOS 27.
- **Launching without the library drive no longer looks like an empty
  library.** CrateDigger used to say "No library loaded" and quietly start a
  new, empty library in its place, so anything you changed that session was
  saved there instead of in your real one. It now says the drive is
  disconnected and changes nothing.

### Investigated

- **The makeup gain above 0 dB.** A report that boost past unity was
  inaudible turned out not to be a bug: measured against the audio tap's own
  RMS, the gain applied live, and the gain measured again after a track
  change, were both within 0.03% of the expected value. The boost range
  itself is just short: the whole +5 dB sits in the top 7.7% of the fader's
  travel.

## 2.1.1 (90), 2026-09-15

Ready for macOS 27 Golden Gate.

### Changed

- **Built for macOS 27.** CrateDigger is now built with the macOS 27 SDK.
- **Updates keep working on macOS 27.** The in-app updater moves to Sparkle
  2.10.0, which fixes a macOS 27 problem with the smaller patch updates
  CrateDigger downloads between versions.

## 2.1.0 (89), 2026-09-11

Now playing on your desktop, and an Up Next that moves.

### Added

- **Now Playing widget.** A small and a medium widget for the desktop and
  Notification Center show the cover, the track and a progress bar that moves
  by itself. Tapping one opens CrateDigger. To add it, right-click the desktop
  and choose Edit Widgets.
- **Pick what the widget shows.** Settings, Interface, Now Playing Widget.
  While a record plays: its cover, or its cover followed by the booklet, scans
  or PDF, one page a minute. With nothing playing: a slideshow of covers from
  your whole library, the cover of the last album you played, or a clear
  widget with a line to get you digging. The wide widget puts words beside
  the cover: the record, its artist and year and a crate it lives in, or how
  long ago you last played it.
- **Clear the Prep Crate from the browser.** While the Prep Crate is selected
  and holds tracks, a key beside the browser's search, layout and sort
  controls empties it. It asks first, because clearing also forgets which
  folders you dug.

### Changed

- **Drag to reorder Up Next.** Click, hold and drag a queued track onto
  another to move it there, or below the last one to send it to the end, in
  the Inspector's queue and the mini player's. A lit line shows where it will
  land. The up and down arrows are gone; hover still offers remove.
- **A new mini player deck.** Title, band and album each get their own line,
  with the time beside the album. The transport matches the main window's
  footer, with a round play key in the middle that lights while playing, and
  the position rail sits under the keys. The art tile sits flat on the card,
  the Up Next list runs longer, and every corner follows your theme's
  roundness.
- **One switch for the mini player.** The key that opens the mini player and
  the key that returns to the main window are now a matching pair, and
  Window, Mini Player (⇧⌘M) toggles between the two from either window.

### Fixed

- **Picard disc folders stay one album.** A rip with disc subfolders such as
  `01 - Digital Media` and `02 - Digital Media` used to show as two albums. A
  folder that starts with an optional disc word and a number now counts as a
  disc of its album, while a year folder stays an album of its own.
- **Even VU rows.** The horizontal VU meter's left and right bars now draw at
  the same height.

## 2.0.5 (88), 2026-09-11

One album folder is one album, however its tags disagree.

### Fixed

- **Multi-disc albums stay whole.** A two-disc set whose files were tagged
  `Album (Disc 1)` and `Album (Disc 2)` used to browse as two separate albums
  that sorted apart. Files sharing one album folder are now read as one album,
  so both discs sit under a single cover with the disc order preserved.
- **Compilations and soundtracks stop shattering.** A soundtrack carrying a
  different performer on every track, with no album-artist tag and no
  compilation flag, used to appear as one album per performer. It now reunites
  under Various Artists as a single album.
- **A stray year no longer splits an album.** One track tagged with a different
  year to the rest used to break off into an album of its own. The album now
  takes the year most of its tracks carry.
- **Converting and transferring write one folder per album.** The same
  reunited album identity now drives the output planner, so a soundtrack lands
  in one Various Artists folder instead of a folder per performer, and a
  two-disc set converts into a single folder. This covers conversion, the
  album folder review sheet, the convert queue preview, CD ripping and
  transfers to an external device.
- **FIX TAGS looks an album up once.** A compilation used to fire one metadata
  lookup per performer; it now sends a single query for the whole album.

## 2.0.4 (87), 2026-09-10

Two small fixes to the screen.

### Added

- **The clock rail says what is playing.** When the screen is showing another
  mode, the track name beside the clock now reads NOW PLAYING: first. The label
  only appears while a track is loaded, so a track you have merely selected is
  never passed off as the one on the air.

### Fixed

- **Progress bars reveal their colours instead of stretching them.** The bar
  under a scan, sync, rip or device readout squeezed its whole cyan to orange
  ramp into the lit part, so 16% looked like a finished bar shrunk small. The
  ramp now spans the full bar and progress uncovers it, so orange only arrives
  as the job nears the end.

## 2.0.3 (86), 2026-09-08

The interface type ships with the app, and Llama '97 becomes the skin it was
always meant to be.

### Added

- **Two new theme colours: Column Header and Key Print.** The type on a browser
  column's header, and the labels and glyphs printed on keys and transport caps,
  can now be coloured on their own. Both follow the colours they always borrowed
  until a theme sets them, so nothing existing changes. They exist because a
  theme with black lists inside a light console could not make both legible
  with one colour.
- **Choose which queue the conversion key runs.** The QUEUE tab lists your crate
  queue and every device queue. Click a queue's header to arm it: the lamp
  lights, and the key below reads CONVERT, SYNC TO IPOD or PRE-CONVERT FOR
  IPOD to match. Pressing SETTINGS on a device strip arms that device on the way
  in.
- **ADD 20 MORE in the mini player.** A shuffled source deals twenty tracks. When
  you reach the end of Up Next, one tap deals another twenty from the same
  source.
- **Skins.** Under Llama '97 the app calls a theme a skin: the key on the
  console, the inspector pane, the editor and the Appearance menu. Pick any other
  theme and the word goes back to theme. A small tribute to Winamp.

### Changed

- **Tapping a source in the mini player says what it does.** A line above the
  list reads TAP TO SHUFFLE 20 INTO UP NEXT. It used to deal whatever the main
  window's browser happened to be pointed at, which could be three tracks or
  three thousand.
- **The sync and conversion summary is a list of files.** It used to print the
  raw log as one block of monospace that wrapped into a paragraph. Each file now
  gets a row: an OK, SKIP or FAIL chip, the filename, the folder in smaller type
  underneath, and a failure's reason on its own line.
- **Llama '97's light look is the skin as it shipped.** Silver bevels that are
  actually raised, a black screen running green in both looks, a navy bar under
  the selected row straight out of the original playlist editor, and its own
  type: Silkscreen for the screen, Pixel Operator Mono for the labels, Arial
  for the rows. The fonts travel inside the theme.
- **The device screen remembers the last sync.** A finished sync used to vanish
  from the DEV display the moment you looked at anything else. It now shows the
  device with a Last Sync cell, or a Queue cell when something is still
  waiting.

### Fixed

- **The interface type now ships with the app.** Inter and JetBrains Mono, the
  faces every label and row is drawn in, were never bundled. They rendered on
  the machine the app was built on and fell back to Helvetica everywhere else,
  silently, since 2.0. Both are included now, along with a test that fails if a
  font the app names ever goes missing again.
- **The mini player showed the wrong artwork during a stream.** It drew the last
  local track's record while a YouTube set was on the air. It now shows the
  stream's own thumbnail, and the disc/cover switch greys out until the stream
  stops.
- **ON AIR kept pulsing after the stream had stopped.** Browsing Radio with a
  local track playing kept the lamp breathing. It now pulses only while a
  stream is actually live.
- **CONVERT and SYNC NOW for the same tracks.** Opening a device queue's settings
  landed in a cockpit whose key said CONVERT, while the device strip said SYNC
  NOW. The key now names the run it will perform.
- **Opening the theme editor changed the theme.** An adaptive theme's unset
  colours were filled from the wrong appearance the moment the editor opened,
  repainting the lamp rail and the transport in the other look's defaults, and
  the theme's logo disappeared from the header. Both fixed; the editor now shows
  exactly what you were looking at.
- **Llama '97 named a screen font it did not ship.** The OLED fell back to the
  system font on any Mac but the author's.

## 2.0.2 (85), 2026-09-07

The floating artwork panel is made of glass now.

### Changed

- **The floating artwork panel uses Apple's Liquid Glass.** It used to paint a
  blurred copy of the record under a black wash, which looked like a solid tile
  sitting on your screen. Now it is real glass: whatever is behind the panel
  shows through it, bending at the edges the way the rest of macOS does. Panels
  on older systems still get the frosted look.
- **The controls under the artwork match each other.** Every button in both the
  full screen viewer and the floating panel is now the same shape, the same
  height and the same material, so the row reads as one set of controls instead
  of an assortment.

### Fixed

- **The zoom button.** It was a squared off box wedged in among rounded ones,
  and in the full screen viewer it had stopped drawing altogether, leaving a gap
  where it should have been. It is back, and it looks like everything beside it.
- **The panel's top corners.** The artwork was pushed down from the top edge,
  which left a bare strip above it and made the upper corners look doubled.
- **The panel follows the app's own light or dark setting** rather than the
  system's, so a dark console no longer opens a pale panel.

## 2.0.1 (84), 2026-09-07

A crash fix for playlists.

### Fixed

- **Opening a saved playlist no longer quits the app.** A playlist opens as a
  single flat table, which means the browser's other columns go away as it
  loads. Those columns were still being asked what their neighbour held after
  they had gone, and the app quit rather than answer. Playlists now open the
  way they always should have.

## 2.0.0 (83) — 2026-09-07

1.x made your library beautiful to look at. 2.0 makes it livable.

You can search it, at last, and the crate list tells you which crates the
results are in. The browser's three columns stopped being welded to Artist,
Album and Track: each one shows whatever category you point it at, and every
crate remembers its own arrangement. CrateDigger also keeps a record of what
you actually listen to, which is what the STATS screen reads to show your most
played record, artist and track for the month, the year, or all time.

It comes back where you left it, paused on the same track at the same second
with the same queue. An album recorded in one piece plays without a seam
between tracks. Artwork you fetch is staged and written only when you say so.
The mini player slides a panel out from behind the deck with Up Next and every
crate, playlist and stream one click away. And the console has a new face: a
record on an orange plate for an icon, a logo mark to go with it, and theming
that reaches the parts that light up, so one built around black finally has
LEDs that work.


### Added

- **Gapless playback.** An album recorded in one go, like a live record, a mix
  or most classical, now plays without the hole that used to open between every
  track. The next track is buffered while the current one is still playing, so
  the handover costs nothing. Streams and DSD keep the old path, and Advanced
  ▸ Gapless playback turns it off for an output device that stumbles at a
  track change.
- **A new identity.** The app icon is a record on an orange plate; the old
  graphite chassis had a black disc on a black ground that turned to mush
  below 64px. The logo mark is a record half out of the crate, sized to the
  capitals of whatever face is drawing the name, and the name itself is set in
  the display face the OLED speaks. Both are drawn in the header and in About.
- **Check for Updates and Release Notes in About**, as two keys under the icon.
- **A panel under the mini player.** A key in its top bar slides it out from
  behind the deck, the way the keypad half of a slider phone comes out from
  behind the screen. UP NEXT is the queue: click to jump, drag to reorder,
  hover for remove. SOURCES lists All Records, every crate with its count,
  every playlist and every saved stream; one click shuffles that crate or puts
  that stream on, and the main window follows so expanding lands you where the
  music is. With nothing playing, the panel is already out.
- **Two more pages in the welcome tour**, one on searching and the browser
  columns, one on themes and STATS.
- **Resume where you left off.** Quit mid-record and the transport comes
  back paused on the same track, at the same second, with the same Up Next,
  and the crate it was playing from still marked in the sidebar. Press play
  to carry on. Streams, CDs and remote libraries start fresh, as they always
  have.
- **STATS on the display.** An eighth screen, on the DISPLAY key after DEV
  and in the View menu as Command-5: the record you played most, its artist
  and its plays as the headline, then top artist, top track, hours listened,
  and how many records and tracks you touched. The tag under the number
  switches between this month, this year and all time. Plays are counted per
  calendar month from this build on; all time reads the lifetime count, so a
  library that already had plays keeps them.
- **Drag to reorder the queue.** Rows in the QUEUE tab drag now; the up and
  down keys stay for the keyboard.
- **A logo for every theme.** The header's right side, opposite the CrateDigger
  name, is the theme's mark now. Carbon, Cobalt and Llama '97 each ship one
  drawn in their own palette, for light and for dark. A theme with no logo sets
  its name there instead, so nothing is ever blank.
- **A crop table for it.** The theme editor's BRAND section shows the header row
  at actual size with your mark in it. Choose an image or drop one on the
  section, then drag to move it, pinch or use the SIZE fader to scale it, and
  FIT and FILL do the two framings you usually want. APPLY renders exactly what
  you framed into the theme. ADJUST reopens the mark you already have. A theme
  carrying both a light and a dark version gets a logo for each.
- **Dividers in the gallery.** Sorting by year, A to Z or artist now cuts the
  wall of covers into labelled sections, and the label stays pinned to the top
  of the feed as you scroll past it, with a count of what is under it. Arrow
  keys follow the sections rather than stepping blindly across them.
- **The search key reaches the gallery.** The magnifier in the browser header
  now shows in gallery view too, searching the same records the list does.
- **Lamps and meters are their own colours.** Three new tokens in the theme
  editor: Key Lamp for the LEDs on the VIEW, THEME and EQ keys, Meter High for
  the loud end of the volume, EQ and VU meters, and Buttons under Corner
  Roundness for how square the keys are. Each starts out following the accent
  exactly as before, so no theme you already have changes, but a theme whose
  accent is black can now light its LEDs without giving up black buttons.

- **Search your library.** A field across the top of the browser, results as
  you type, over artist, album, title, file path and format. Every word you
  type has to match something, so "mil blue" finds Kind of Blue and "flac
  live" finds live FLACs. Command-F puts the cursor in it, Escape clears it,
  and the magnifier key in the browser header puts the field away or brings it
  back. Searching a record's name gives you the record, not the one track that
  repeats it, and a search stays out of everything but the browser: convert,
  queue and relink keep seeing the whole crate.
- **The crate list says where the results are.** While a search is running,
  every crate's count becomes its match count, in the search's colour, and a
  crate holding nothing dims instead of disappearing. Click one and you arrive
  with the query still applied. The CRATE / ALL switch beside the field widens
  a search to every crate you own, which is what All Records already was.
- **SEARCH on the display.** A seventh screen, summoned by Command-F or by
  typing: what you typed, how many artists, albums and tracks it found, how
  wide it is looking, and a bar for how much of the crate survived.
- **Any category in any column.** The browser is one, two or three columns,
  and each shows whichever you choose: Artist, Album Artist, Album, Genre,
  Year, Decade, Format, Rating or Track. Click a column's header to change it;
  the layout key in the browser header sets how many columns there are. A view
  can end on an album or a decade rather than a track list, and every crate,
  playlist and device remembers its own arrangement. Nothing changes shape
  until you change a crate.
- **Genre numbers read as names.** Old rips tagged with an ID3v1 number, or
  with the raw two-byte genre atom an old iTunes wrote into an M4A, now show
  as Rock, Alternative, Pop and so on in the browser, the track table and the
  inspector. Files you scan from here on are stored with the name.
- **A lamp of its own for the transport.** The LED behind the play/pause dome,
  shuffle and repeat is a theme colour of its own, Transport Lamp, so a theme
  can retint the transport without dragging the meters and the position bar
  along. Unset, it follows the accent exactly as before. The SEARCH screen's
  annunciator has one too.
- **Throw out a scan while you are looking at it.** The artwork viewer can drop
  the page you are on from the rotation, or move the file to the Trash, so you
  no longer have to remember which one was wrong and go hunting for it in the
  ART tab afterwards.
- **Artwork waits for you now.** Anything you import from the search window, or
  pick off your own disk, is held aside instead of landing in your album folder.
  You look at it, set roles, drop what you do not want, and press SAVE. Removing
  a file you already had is a mark rather than a deletion, so it is reversible
  right up until the moment you save. Leaving the ART tab with work pending
  keeps the work and tells you it is waiting.
- **See the artwork inside your files.** The ART tab shows the picture embedded
  in the audio itself, with its pixel size, alongside the images in the folder.
  It can be removed: saving rewrites the tracks to drop the picture, and it says
  how many files that is before you agree to it. The audio is copied rather than
  re encoded, so nothing is lost but the picture.
- **Your scans and the internet in one window.** FIND ART replaces the two keys
  that used to do half the job each. Images you choose from disk land in the same
  grid as the online results, with their role read from the filename, and go
  through the same review and the same import.
- **Import AutoEQ.** Paste or drop a parametric EQ config from squig.link,
  AutoEQ, oratory1990, Wavelet or Poweramp, and CrateDigger fits it onto the
  twelve faders. It draws both curves, the one the file asks for and the one
  twelve bands can actually produce, so you can see how close the fit is before
  you take it. Save it straight into one of your own slots.
- **Three EQ slots of your own.** Store a curve, name it, load it back. Right
  click a slot to save the current curve into it, rename it, or clear it.
- **Choose which EQs the header key cycles.** Every preset in the equalizer now
  carries a lamp. Lit ones are what the EQ key steps through, so a rotation of
  three presets is three presses instead of seven.
- **Find every album with poor artwork.** Library Cleanup has an Artwork tab
  that sweeps your whole library for albums with no cover or a cover too small
  to look at, lists them worst first, and fetches better ones in one run. It
  never replaces a cover with a smaller one.
- **A field you pick in the inspector.** The row under the cover shows Genre by
  default. Click it to show Bitrate, Sample, Added or Plays instead, and it
  remembers.
- **CrateDigger remembers what you play.** Play counts, skips, when you last
  heard something, when it was added, and a one to five star rating on every
  track. Rate from the inspector or with Command-Option-0 through
  Command-Option-5. None of it is visible in the browser yet; it is the
  foundation the smart crates and the listening stats are built on.
- **Deep Scan: fix tags by listening to the record.** Fix Tags searches with the
  tags a file already has, which is no help at all on a rip with no tags or with
  somebody else's. Deep Scan fingerprints the audio instead, asks AcoustID what
  it is, and offers the answer through the same review sheet, with the tracks
  paired to the record by recording rather than guessed into order. It never
  runs on its own: press DEEP SCAN in the match window when the proposed record
  looks wrong, or take the offer in the alert when nothing matched by name.
- **Receive beta updates.** Settings, Advanced. Off unless you turn it on, and
  turning it on is the only way a stable install is ever offered one of these
  builds. It selects a separate feed rather than tagging the stable one, so
  leaving it alone means a mistake in a beta cannot reach you. Turn it off to
  go back to finished releases.

### Changed

- **A window nobody can see stops animating.** The spinning disc and the LED
  meters redraw 60 and 30 times a second. With the deck hidden behind another
  app none of that reaches a screen, so both now stop until a window comes
  back. Playback and the meters' own measurement are untouched, so the bars
  are correct the instant you look again.

- **The mini player's transport is five keys of one size in a row**, the way a
  portable player has them, in place of the dome with smaller caps around it.
  Its OLED sets its title in the display face and its second line in the mono,
  the same pair as the main display.
- **The welcome tour, the guide and What's New were rewritten** for 2.0. The
  guide had drifted into being wrong: it called crates .cdlib files, called
  Conversion the Patch Bay, and said nothing about search, the browser columns,
  Deep Scan, artwork, resume, devices, radio, the Record Divider or stats.
  What's New had been left at beta 7. The first-run sheet's copy is tightened.
- **The onboarding, welcome and guide screens show the new icon** instead of the
  older circular mark they were still drawing.
- **The display rail leads with what is playing.** The track name and the clock
  moved to the left of the rail, where they read first, and the row of mode
  lamps moved to the right where a status strip belongs. The clock is pinned to
  the edge, so it no longer shifts as the title changes length.
- **The header's two columns line up.** The library keys and the VIEW, THEME and
  EQ keys sit on one grid now, both starting under the traffic lights and both
  ending level with the bottom of the display.
- **The grain stops at the silicone.** Moulded rubber is smooth, so the
  console's texture no longer crosses the transport caps.

- **Artwork downloads while you carry on.** A full Cover Art Archive release is
  dozens of scans, and the window used to sit locked behind a spinner for the
  best part of a minute. The search panel closes the moment you press STAGE, the
  ART tab counts the images in as they land, and the display flashes when the
  set is ready. Browse and listen the whole time. Four images come down at once
  now instead of one, so it finishes sooner too.
- **FIX TAGS shows you what actually changed.** A row correcting "Honeymoon is
  Over" to "Honeymoon Is Over" and a row replacing a title outright used to look
  identical: two long strings side by side, and yours to compare. Only the part
  that differs is picked out now, so a capitalisation tidy up and a wholesale
  rename can be told apart at a glance. The column that repeated the title
  beside it is gone.
- **The artwork viewer keeps the zoom you picked.** Turning a page dropped you
  back to Fit every time, which made comparing the same corner of two scans
  impossible.
- **A dimmer, instead of a focus switch.** How far the app behind the artwork is
  dimmed out is a slider now, rather than the two fixed positions FOCUS offered.
  The viewer's controls read as one set of controls as well: the pager reads as
  a pager, and CLOSE is no longer wedged between BACK and FWD.
- **The playback position moved to the foot of the display.** It is the line
  above TRACK, FORMAT and the rest, filling in as the track plays, so it spans
  the whole glass instead of a short bar squeezed between two clocks. The volume
  meter has left the display entirely: the fader in the footer was already
  saying it.
- **A much bigger cover.** The inspector's cover now takes whatever height the
  text below it leaves, and follows the window as you resize it. The tabs and
  the library tools moved out onto the chassis around the panel, the rows that
  repeated what the display above already said are gone, and a long album title
  sits on one line until you click it.
- **The Patch Bay is now Conversion.** A patch bay is where you plug cables
  between things; this picks a format and a folder layout, so it says so. Its
  keys lost their glow and their rows of lamps for a readout with a hairline
  scale, the folder modes read MIRROR, FLAT, TAGS and CUSTOM instead of one word
  that meant nothing, and the pattern editor only appears when you are using it.
  The destination is a single line you click.
- **Artwork search shows where each image came from.** Cover Art Archive,
  Discogs and your own disk each get a badge and a filter, every image shows its
  true pixel size, and releases can be ordered by the cover they actually carry.
  Discogs scans announce themselves while they load rather than appearing
  unannounced, and can be switched off entirely. The release you imported from
  is remembered, so reopening the search lands on it.
- **Notices are centered on the display.** Messages like "MATCHING TAGS" used to
  sit hard against the annunciators on the left and shove the transport strip
  sideways every time one appeared. They now sit in the middle of the glass and
  no longer move anything else.

### Fixed

- **Development builds lost the app's own fonts after one test run.** The scan
  for resource bundles beside the binary returned whichever the filesystem
  listed first, which became the test bundle, so every custom face fell back to
  the system font. Packaged builds were never affected.
- **About no longer wraps its website link onto two lines**; the window is wide
  enough for the footer.
- **The artwork search staged images you had filtered out of sight.** The
  source chips above the grid, CAA and DISCOGS and DISK, decided which scans
  were drawn but not which ones the buttons acted on. So filtering to one
  source and pressing SELECT ALL ticked everything, including the tiles you
  could no longer see, and STAGE then fetched the lot. An album could end up
  with the same cover twice and a stack of duplicate booklet pages, and the
  counter beside the buttons read a number that did not match the grid in
  front of you. Every control now works on what the chip is showing: SELECT
  ALL, NONE, shift-click ranges, the counter and STAGE. Images the filter
  hides keep their tick and come back selected when you lift it, so a chip is
  a way of looking at the grid rather than an edit to it.

- **The theme editor no longer flips the appearance.** Opening it while in Light
  threw the whole app into Dark, and the other way round, because the editor
  previews the layer it is editing and always started on the theme's declared
  one. It starts on the appearance you are already in.
- **The browser's column titles are the right size again.** The name in each
  column header is a menu, and a menu label on macOS ignores the font the header
  sets, so the facet name rendered in 13pt system type beside 8.5pt monospace.
- **A theme with glare on no longer stretches the editor's preview.** The glare
  and dot screen overlays were sizing the view they sat on rather than the other
  way round, which pushed the preview panel out of shape.

- **Saving staged artwork read the staging session off the main thread**, a
  data race that Swift 6 would refuse to compile. It reads the roles and disc
  numbers beside the files it is writing now, the way it already did for the
  images.

- **Artwork you just found appears straight away.** Images fetched from the
  search window sat as spinning placeholders in the ART tab until you pressed
  SAVE, so the one moment you needed to look at them was the one moment you
  could not.
- **A wrong track number no longer renames your songs.** FIX TAGS trusted the
  number in a file's tags above everything else, so a rip whose numbers had been
  shuffled quietly offered to swap two songs' titles, confidently and with
  nothing to say anything was odd. A title that matches a different track almost
  exactly now wins the argument. A file with no title still goes by its number,
  which is all an untagged rip has to go on.
- **Playlists play again.** Double clicking a track in a playlist did nothing
  at all. A playlist row can be dragged to reorder it, and being a drop target
  swallowed the second click before it ever reached the thing that starts
  playback. Playlists were the only source where that applied, which is why
  everything else was fine.
- **A playlist plays as a playlist.** Starting a track used to build the queue
  from the album that happened to be selected rather than the list in front of
  you, so most rows quietly did nothing and the play button started something
  else entirely. The queue is now the list you are looking at.
- **The inspector describes the track you picked.** In a playlist it showed
  whichever album was selected in a column the playlist does not even display,
  so the cover, year and format belonged to a different record than the one
  playing.
- **A stray PDF no longer takes over the artwork button.** Cover art searches
  can return a PDF, and any PDF in an album folder was treated as that album's
  booklet, so opening artwork went to the page reader instead of the artwork
  viewer for good. A PDF you have given another role is left alone, and PDFs
  now appear in the ART tab so you can remove one.
- **Opening artwork lands on the cover.** An album whose folder held only
  scans or a back cover opened on a page of scanned paper with no way to reach
  the front.
- **Removing embedded artwork looks like it worked, because it did.** The
  files were rewritten correctly but the ART tab went on showing the picture,
  since it was reading metadata cached from before the change.
- **The artwork grid stops moving under the pointer.** Setting a role scrolled
  the grid, so the next click landed on nothing. The close buttons are also
  bigger targets than the thin glyph they were drawn as.
- **A thumbnail is no longer blown up to fill the screen.** Opening artwork used
  the small picture inside your files even when the folder held real scans. It
  uses those now, and falls back to the embedded one only when there is nothing
  else, at its own size rather than stretched.
- **The equalizer reads 0 at the centre.** A fader sitting at zero used to show
  +0, or sometimes -0.

## 1.5.11 (77) — 2026-08-30

Playlists play. Double clicking a track in one did nothing at all, and the
inspector described a different record than the one you were listening to.

### Fixed

- **Playlists play again.** Double clicking a track in a playlist did nothing.
  A playlist row can be dragged to reorder it, and being a drop target
  swallowed the second click before it ever reached the thing that starts
  playback. Playlists were the only source where that applied, which is why
  everything else was fine.
- **A playlist plays as a playlist.** Starting a track used to build the queue
  from the album that happened to be selected rather than the list in front of
  you, so most rows quietly did nothing and the play button started something
  else entirely. The queue is now the list you are looking at.
- **The inspector describes the track you picked.** In a playlist it showed
  whichever album was selected in a column the playlist does not even display,
  so the cover, year and format belonged to a different record.

## 1.5.10 (72) — 2026-08-28

Discogs, where the scans of the physical object live. Back sleeves, inners,
labels and obi strips, for the shelf of vinyl and cassettes that the front
cover alone never described.

### Added

- **Physical-release scans from Discogs.** The artwork sheet offered iTunes and
  Deezer fronts plus whatever the Cover Art Archive held, which for most
  releases is a front and little else. Discogs carries the deep scans: back
  sleeves, spines, labels, inners, inserts, obi strips. They arrive with a
  DISCOGS badge so it is clear what came from where, and a Discogs failure is
  never raised as an error, since the archive's images still stand on their
  own.
- **Three ways to find the release, cheapest first.** The `discogs` link
  MusicBrainz already carries, else the barcode, which is the same number
  printed on the same physical object, else artist and title with the album
  checked against the result before anyone's folder gets someone else's scans.
  Each rung costs a request only when the rung above it missed. Measured on
  releases that previously had one image each: Paracosm went to 3, 22, A
  Million to 10, Teen Dream to 21.
- **An optional Discogs token.** Settings, Integrations. Blank stays fully
  working; a token raises the rate limit from 25 requests a minute to 60.
- **Release notes worth reading.** What's New had not been rewritten since
  1.5.0, so nine releases of upgraders saw the same five theme editor notes. It
  now covers what actually shipped, and folds theming into one standing summary
  instead of five entries.

### Changed

- **The artwork sheet loads in two stages.** Walking the Discogs ladder takes
  several seconds. The archive's images now go on screen at about 1.5 seconds
  and the Discogs scans append behind them, rather than everything waiting on
  the slower source.
- **The website says what the app does.** It offered no way to download
  CrateDigger, and described crates as `.cdlib` files two storage formats ago.
  There is now a download route, accurate crate and artwork copy, and a public
  roadmap for 2.0 at cratedigger.mrbarkan.com/roadmap.html.

### Fixed

- **A slow MusicBrainz no longer reads as a failed search.** Artwork search
  reported "Network error: The request timed out" on queries that were merely
  still running. MusicBrainz search is far slower than anything else here, the
  same query answering in 0.8s and 5.2s within one session, so it gets 25
  seconds of its own instead of the 12 that suit iTunes and Deezer.
- **One slow rung no longer discards the whole search.** The search walks
  progressively looser queries, and any rung throwing threw all of them away.
  The strict quoted rung fails most often, which is exactly the case an oddly
  tagged album depends on falling through. Only a search where every rung
  failed is a failed search now.
- **The artist and album fields line up.** They were sized independently from
  their own contents, which could render the artist column shorter and lower
  than the album column.

## 1.5.9 (71) — 2026-08-27

Go to Current Song takes you back to the record you're hearing — from any crate.
The theme editor gained a pin and its own colour for every lamp on the display.

### Added

- **A pin on the theme editor.** The editor's whole point is watching the app
  restyle behind it, which stopped working the moment you clicked the browser
  and the panel dropped behind the window. It now floats above the app by
  default; the pin in its top-right corner drops it back into the pile.
- **Every display lamp has its own colour.** NOW, CNVRT, SCAN, SYNC, CD and DEV
  — the annunciators on the glass and the strip in the DISPLAY button — are now
  six separate tokens in the theme editor instead of borrowed accents, so you
  can tell the screens apart without retinting half the interface. Leave one
  unset and it follows the accent it always did: nothing you've themed changes.
- **Alternate row striping in the browser.** A new Alternate Rows token stripes
  the Artist, Album and Track columns. It ships transparent, so the lists look
  exactly as they did until you give it a colour.
- **A yt-dlp path in Settings.** Advanced now has a yt-dlp row alongside ffmpeg
  and ffprobe, so a custom install can be pointed at without the environment
  variable. Radio is the only thing that uses it.
- **Collapsing Local Library keeps the crate you're playing.** The chevron folds
  the rest away and leaves the one you're listening to on screen.

### Changed

- **Clearer names in the theme editor.** The token labelled "Alternate Rows"
  never painted alternate rows — it shades the bottom of a panel, and is now
  called Panel Shade. The accent tokens say outright which of them light the VU
  meters, the EQ panel, the POSITION bar and the VOLUME fader.
- **The Devices settings pane is laid out properly.** The divider runs the full
  height, add and remove sit in a bar under the list where macOS puts them, and
  Save and Remove are pinned below the form instead of scrolling off the bottom
  of the window with the last section.

### Fixed

- **Go to Current Song works.** The button asked the browser to scroll to the
  playing album and then immediately scrolled it back to where you were, so
  nothing moved. Pressing it now centres the record you're hearing, whether or
  not it was already selected, and expands the browser if the conversion cockpit
  had collapsed it.
- **Go to Current Song crosses crates.** Playing out of one crate and browsing
  another, the button did nothing at all: it only ever looked in the crate on
  screen. It now switches back to the crate the queue came from and reveals the
  track there.

## 1.5.8 (70) — 2026-08-27

The VU meters really do move on radio this time — including live streams, which
1.5.7 said were impossible.

### Fixed

- **The VU meters work on every stream, live ones included.** 1.5.7 pointed the
  meters at the radio player, but they still sat flat: every YouTube stream —
  not just live ones — arrives as HLS, and macOS won't hand out the audio from
  an HLS player. CrateDigger now measures its own output at the audio-hardware
  level instead, so the needles follow whatever you're listening to. Requires
  macOS 14.4 or later; on older systems the meters rest at zero as before.

## 1.5.7 (69) — 2026-08-26

CrateDigger installs its own updates now. The theme editor gained an undo, and
the VU meters finally move when you're listening to radio.

### Added

- **Updates install themselves.** "Check for Updates…" downloads the new
  version, verifies it was signed by us, installs it and relaunches — no more
  fetching a DMG and dragging the app across by hand. It also checks quietly
  once a day, and prereleases stay on their own channel, so a stable install is
  never offered a release candidate.
- **Undo in the theme editor.** UNDO steps back through your last ten changes —
  any change, including the screen presets and the COPY TO LIGHT/DARK that
  previously had no way back. A slider drag or a typed name counts as one step,
  not fifty.

### Changed

- **Texture grain stays on the console.** Grain used to fall across the display
  too, which made the screen look like a sticker printed on the front panel. It
  now stops at the bezel, leaving the glass to its own scan lines, halftone and
  glare. The dial is called Texture Grain.

### Fixed

- **The VU meters work on radio.** They were reading levels from the library
  player, which radio pauses when a stream starts, so they sat flat through
  every broadcast. They now follow whatever is actually making sound. Live
  streams are the exception and rest at zero: their audio arrives in a form
  macOS won't let the app measure.
- **Closing the theme editor closes the color picker.** The system picker used
  to stay floating over the app with nothing left to write to.

## 1.5.6 (68) — 2026-08-26

Emergency fix: 1.5.5 wouldn't open. Nothing else changed.

### Fixed

- **1.5.5 quit the moment you opened it.** The packaged app went looking for
  its bundled fonts and themes in a folder that only exists on the machine that
  built it, and killed itself when they weren't there — every Mac, every
  launch. It now finds them where they actually ship, and falls back to the
  system fonts and no built-in themes rather than quitting if they ever go
  missing.

## 1.5.5 (67) — 2026-08-24

Halftone actually prints now, selection stops following the accent, and the
floating artwork panel sits on glass instead of behind a neon outline.

### Fixed

- **HALFTONE did nothing on the display.** Two faults, both measured: the dot
  screen's blend wasn't grouped with what it blended against, so on the OLED it
  resolved to no change at all, and the dots were coarser than the type they
  print — an 8pt cell against 7.5–13pt readouts left nearly every stroke in a
  gap. The screen is finer now and bites: lit type drops 12% at 0.3 where it
  moved 3% before. GLARE had the same grouping fault and is fixed with it.
- **Halftone on a pale screen.** The dots were always dark ink, which only
  works on a lit panel: on an iPod- or calculator-style glass with dark type it
  dimmed the background and left the type alone. The ink is now chosen from the
  glass — dark dots on a lit screen, light dots on a pale one.

### Changed

- **Selected rows have their own colours.** The browser and sidebar selection
  read the accent tokens directly, so retinting a theme's accent moved every
  selected row with it. Selection now has `selectionGlow` and `selectionWash`
  of its own, next to the existing lamp and text tokens, defaulting to exactly
  what each built-in used before.
- **The floating artwork panel sits on glass.** A frosted plate lit by the
  record — the cover blown up and blurred behind a scrim — instead of a
  transparent surround ringed by a cyan outline that lit on hover. The rim just
  firms up under the pointer now.
- **VIGNETTE is gone.** It was a corner-darkening dial that earned nothing the
  theme's own colours couldn't do. One less thing in the INTERFACE section.

## 1.5.5 (66) — 2026-08-24

Effects. The console and the display can now be textured — film grain and a
lens vignette on the hardware, a reflection and a print dot-screen on the
glass — each with a switch and a dial in the theme editor, and each shipping
off. The theme editor's effects are split the way they're felt: what happens
to the interface, and what happens to the screen in it.

### Added

- **Interface effects: GRAIN and VIGNETTE.** Grain lays film noise over the
  whole console; vignette darkens the corners the way a lens does. Both sit in
  a new INTERFACE section of the theme editor alongside FLAT, and both are
  themeable directly as `effects.grain` and `effects.vignette`.
- **Display effects: GLARE and HALFTONE.** Glare sweeps a reflection across the
  display glass; halftone lays a print dot-screen over it, breaking the lit
  type into dots like a scanned photo of a screen. `effects.oledGlare` and
  `effects.oledHalftone`, next to SCAN LINES and MONOCHROME.
- **Every effect has a switch and a slider.** Each one ships off, so the switch
  lights it to a strength you can actually see and the slider takes it from
  there. The value shown is read back from the renderer, not a copy of it.

### Changed

- **OLED BLUE matches the hardware it's named after.** Its phosphor was a pale
  sky blue; sampled off a photo of the real panel it's a far more saturated
  aqua (`#81F0FC`), and its type is a proportional screen sans rather than a
  monospace. The real panel's yellow-green status strip is a second emitter and
  isn't modelled — the preset stays one phosphor.
- **The theme editor's DEPTH section is now INTERFACE.** It holds the console's
  effects, shadows included; the display's own effects stay under DISPLAY
  SCREEN with the screen presets.

### Fixed

- **Scan lines fall across the type, not behind it.** The rake was applied to
  the glass *under* the panes, where it could only ever texture the background
  between the letters. All three display effects now composite over the
  finished screen, which is where a rake, a reflection and a dot screen
  actually sit.

## 1.5.4 (65) — 2026-08-24

Housekeeping for the display. The glass ships clean now — no scan lines unless
you ask for them — and the rake got a switch and a dial of its own. The data
rail along the bottom is fixed hardware: five columns at one height, in the
same place on every screen. Two new screen presets, one of which is the way
back to stock.

### Added

- **CARBON screen preset.** The first button in the Display Screen row, and the
  reset: one click puts the glass back exactly as CrateDigger ships it — the
  near-black panel, warm-white type, full accent colours and the shipped
  display face. It reads its colours off the built-in theme, so it can't drift
  from what the app actually paints.
- **OLED BLUE screen preset.** The classic music-player OLED: pale blue pixels
  on true black, no rake. Where nothing is drawn, the glass is genuinely off.
- **SCAN LINES switch.** The CRT rake over the display now has its own switch
  and an intensity slider in the theme editor, next to MONOCHROME, writing
  `effects.oledScanlineOpacity` — so it's dialable by hand instead of arriving
  only as part of a preset.

### Changed

- **The shipped glass no longer rakes.** Both built-in themes now default to no
  scan lines; the CRT-flavoured presets (LCD GREEN, AMBER, RED LED) still bring
  their own. Type 0.018 into the slider for the old faint rake.
- **The SORT readout is off the display.** The browser's sort state was printed
  in the corner of the NOW screen, where it duplicated the column headers you
  were already looking at.

### Fixed

- **The bottom data rail stops resizing between screens.** Its hairlines used
  to move with the number of facts a screen had — three on SYNC, four mid-sync,
  five elsewhere — and a long value could shrink the row under them. It is now
  five fixed columns at a fixed height everywhere, so nothing shifts as the
  glass switches views.

## 1.5.3 (64) — 2026-08-21

The theme editor learned what a screen is. Seven one-click looks for the
display — green LCD, amber, VFD, LED, backlit, iPod, e-paper — plus two
switches that describe the hardware rather than the paint: a true single-colour
panel, and a console with no cast shadows. Carbon and Linen are one theme now,
and the header rail carries what's playing instead of readouts you could
already see.

### Added

- **Screen presets in the theme editor.** LCD GREEN, AMBER, VFD CYAN, RED LED,
  BACKLIT, IPOD and PAPER each set the display's six colours, its scanline
  strength and the face its titles are set in, in one click. IPOD is two
  panels: reflective grey-green in Light, blue-white backlit in Dark. A preset
  paints both versions of a light/dark theme — the glass is hardware, and
  hardware doesn't change when the room lights do.
- **MONOCHROME switch.** Real LCD, VFD and LED panels emit one colour. With
  this on, everything drawn on the glass — lit annunciators, meters, warnings,
  the ON AIR lamp — is the screen's own phosphor at whatever brightness it had,
  and the theme's accents stay on the chassis. Themeable directly as
  `effects.oledMonochrome`.
- **FLAT switch.** Drops every cast shadow in the interface — panels, keys, the
  display glass, album covers — while the bevels, gradients and glows stay. The
  same console, printed rather than moulded. Themeable as `effects.flat`.

### Changed

- **Carbon and Linen are one theme.** Carbon now carries both a light and a
  dark layer and follows your Light/Dark/System setting, instead of shipping as
  two themes you had to switch between. A preference still pointing at Linen
  moves to Carbon on launch; picking "light" is now the app's appearance
  setting.
- **Llama '97 redrawn.** Dark is the player everyone remembers — black
  playlist, phosphor-green track text, grey-blue bevelled chrome, blue
  selection, square corners — and it now ships with the monochrome panel on.
  Light is the same console in muted purple with white type on black glass.
- **The header rail carries playback, not settings.** The dB readout and the
  LIST / LIGHT / FLAT readouts are gone — they repeated three buttons sitting a
  few inches to their right. The volume meter is pinned to the right edge, and
  the track title and position bar stretch into the space that frees up. On the
  now-playing screen, where the title and clocks are already set in 44pt above,
  the rail keeps just the bare position bar.

## 1.5.2 (63) — 2026-08-19

Radio repairs. YouTube changed something, an out-of-date yt-dlp couldn't keep
up, and the three things that should have told you so were all broken: the
error said nothing useful, the update button reported success without updating,
and the failure notice pushed the transport controls off the bottom of the
screen.

### Fixed

- **The window no longer resizes itself to fit its contents.** Anything tall in
  the browser — the radio FIX panel was the one you'd hit — grew the window past
  the bottom of the display and took the transport footer with it. Measured at
  892pt before the panel and 1249pt after; the window now keeps the size you
  gave it.
- **Stream errors name the actual problem.** A failing chunk reported "there was
  a bad response from the server" no matter what happened, because the HTTP
  status was attached to an error type that discards it. A 403 now says it's a
  403 and that yt-dlp is the likely cause, and the FIX panel offers the remedy
  that matches instead of a generic list.
- **The UPDATE YT-DLP button tells the truth.** `brew upgrade yt-dlp` exits
  successfully whether or not it upgraded anything, so when Homebrew's formula
  was weeks behind — which is routine — the app congratulated you and nothing
  changed. It now checks the version actually moved, and when it hasn't, offers
  to download yt-dlp's own latest release and use that copy instead. Your
  package-managed install is left alone, and Playback ▸ Stream Engine ▸ Set
  yt-dlp Path… switches back.

## 1.5.1 (62) — 2026-08-18

Sending music to a device used to happen in three places at once, and the CNVRT
queue filled itself with tracks nobody chose. Both are now one thing you can
point at: a queue you fill deliberately, shown where you are looking.

### Added

- **Device strip.** Browsing a device now opens with a line across the top of the
  browser saying what is waiting for it, how big it is, and whether the device is
  plugged in — with SETTINGS, SYNC NOW and CLEAR right there.
- **Queued tracks are marked in the browser.** Artists and albums holding
  something bound for a device carry an orange dot in place of their bullet, so
  you can see what is spoken for while you dig.
- **Convert Queue.** Right-click anything and choose *Add to Convert Queue* to
  line it up. The Patch Bay's QUEUE tab lists it under CRATE QUEUE, with its own
  CLEAR.
- **Device queues in the Patch Bay.** The QUEUE tab shows every device queue
  above the crate queue, each with a PRE-CONVERT key that bakes it at the
  device's current settings so the eventual sync is a plain copy.
- **Every weight of every typeface.** The Theme Editor's font rows expand to map
  a real face to each weight — light, medium, semibold and bold — instead of
  synthesising them from one face. The OLED headline honours them too.
- **Screen Shade.** The dark wash over the OLED glass is now a theme colour
  rather than a fixed value, so light themes stop looking muddy.
- **Faster YouTube playback.** Progressive YouTube audio is fetched in bounded
  byte ranges instead of one open-ended request, which YouTube throttles by
  roughly 500x. A stream that would not start now starts.

### Changed

- **Queuing for a disconnected device no longer converts anything.** It records
  what you picked and stops. Convert it when you want, at settings you can still
  change, with PRE-CONVERT — or leave it and let SYNC convert on the way over.
- **Scope is Queue, Prep or Selection.** "All Loaded Tracks" is gone: no setting
  now means "everything", so the queue can no longer fill itself with a whole
  library you did not choose.
- **Sending to a device holds its route.** Finishing a send keeps the device and
  empties the queue, so filling one album by album no longer means re-choosing
  it. Format changes made while a device is routed save to that device instead of
  overwriting your own defaults.
- **The floating artwork viewer** carries one control bar instead of scattered
  buttons.
- *Re-stage with Current Settings* is now *Re-convert with Current Settings*, and
  keeps the entry in place rather than removing and re-adding it.

### Fixed

- Selecting CNVRT pushed the OLED's annunciator rail off the top of the glass.
- The OLED printed a hardcoded output path, which was wrong for anyone with their
  own output folder and wrong for every device transfer.
- Queue badges were keyed by track ID, so re-digging a folder silently cleared
  every one of them. They follow the file now.
- The zoom control in the floating artwork viewer lost its background.
- A long pre-convert could discard tracks queued while it was running.
- A YouTube stream that 403s on a just-resolved URL re-resolves once instead of
  going straight to the error panel.

## 1.5.0 (61) — 2026-08-13

Make it look like yours. CrateDigger's skins were always plain JSON files you
could hand-edit; now there's an editor for them, and a theme can carry its own
light and dark versions instead of shipping as a pair.

### Added

- **Theme Editor.** Press THEME in the header for the theme browser, then EDITOR
  to start changing one. Every colour, corner radius and typeface is a control,
  and the app repaints as you work — the preview is the application behind the
  panel, not a mock-up of it.
- **One theme, light and dark.** A theme set to BOTH carries both looks and
  follows your system setting. Each version stores only what it changes, so the
  shared palette is still written once. COPY TO LIGHT/DARK starts one version
  from the other.
- **Fonts, with real weights.** Choose any font on your Mac for the interface,
  the readouts or the display, and pick which style is the base. The family's
  actual weights are mapped, so bold headings use a drawn bold rather than a
  smeared regular. A font file can also be bundled inside a theme so it travels
  with it.
- **Cobalt**, a fourth built-in theme — and a worked example of the format:
  shared accents, separate light and dark layers, custom corner radii and a
  mapped font family.
- **DUPLICATE** forks the theme you're editing, so "start from this one" doesn't
  mean saving, closing and reopening a copy.
- **What's New**, shown once after an update and replayable from Help.
- **Appearance** is now a top-level menu, beside Playback.
- Installed themes can be **deleted** from the theme browser. The four that ship
  with the app are marked DEFAULT and can't be removed.

### Changed

- The THEME key opens the theme browser in the inspector — the way CNVRT opens
  the Patch Bay — instead of cycling blindly through an ever-growing list.
- Light / Dark / System now applies **to the theme you're using**, which stays
  selected, rather than switching the theme off. The themes that ship with the
  app are listed first and marked DEFAULT.
- Every editable token is named for what it paints ("Top Highlight", "Screen
  Glass") with a note saying where it appears, and the notes are searchable.
- Themes that are skipped at load — a malformed file, a duplicate id — are now
  listed instead of being dropped in silence.

### Fixed

- Editing an installed theme rewrote a *new* file derived from its id rather
  than the file it came from. Where a theme's folder was named differently from
  its id, the two collided and the edit was discarded on reload.
- A theme that overrode only fonts didn't re-letter the interface until
  something else happened to redraw.
- Choosing a font from the system panel never reached the theme.
- LIGHT/DARK changed a flag and nothing visible.
- A wide themed font could wrap the app name in the header and push the
  toolbar buttons out of the row.
- Built-in themes were each loaded twice on some launches, reporting themselves
  as duplicates.
- The themes that ship with the app were missing entirely when CrateDigger was
  run from Xcode, because only one of the two places a bundled resource can
  live was being searched.

## 1.4.0 (59) — 2026-08-12

Album art that Rockbox players can actually draw, and a device queue you can
fill in more than one go.

### Added
- **Folder cover art for Rockbox iPods.** Those players read a cover file in
  the album folder before they look inside the track, and they render a large
  embedded cover in greyscale once they have to scale it down to the theme's
  art size — which is why covers arrived in black and white. Transfers to a
  Rockbox iPod now leave the picture out of the files and write a 400 px
  `cover.jpg` beside them instead. Applies to every route onto the device:
  converting to a mounted player, copying originals, and the offline queue's
  SYNC.
- **FIX ART.** Select a connected device and press FIX ART in the inspector to
  write those covers for everything *already* on it — the art is read back out
  of the tracks on the device, so a player filled before this existed is fixed
  without re-sending a thing. The audio files aren't touched.

### Changed
- **A transfer narrates itself on the OLED.** The CNVRT screen now shows the
  running count, a progress bar, and the file being written (titled with the
  device name when it's a transfer). The progress bar inside the Patch Bay's
  queue list is gone — that pane is a list of what's in scope again.

### Fixed
- **Sending a second batch to a device adds to the queue.** Picking albums in
  one crate, sending them, then picking more in another crate replaced the
  queue instead of adding to it, so the first batch was silently dropped.

## 1.3.3 (58) — 2026-08-11

A small fix pass on the DEV screen and the switcher keys.

### Fixed
- **Connected players report their real free space.** A mounted iPod (or any
  FAT32/exFAT player) read as "0.0 GB FREE · 100% USED" — macOS reports no
  capacity for those volumes through the key the app was asking for. Free space
  now falls back to the plain volume reading, which also makes the "not enough
  room" warning before a conversion or a device sync accurate on those players.
- **The OLED keeps its size on the DEV screen.** Selecting a device grew the
  glass past the header; the screen is now fixed hardware for every view, and
  the device readout was trimmed to sit inside it.
- **The display key matches the other keys.** The strip above VIEW / THEME / EQ
  rendered 14pt narrower than them — the column had been silently clamped to a
  width the three keys below it overflowed.

## 1.3.2 (57) — 2026-08-09

Housekeeping for the filing workflow: staging that remembers what you filed,
grouping that stops asking questions it can answer itself, and a way out of a
tag check you didn't mean to start.

### Added
- **Media format icons.** Tag an album as CD, Vinyl, Cassette or Digital and the
  medium shows as an icon beside its name in the browser — including on each
  pressing under a grouped release, which is where a vinyl rip and a CD remaster
  most need telling apart. Right-click an album → **Media**, or use the FORMAT
  pill in the artwork inspector. Untagged albums look exactly as before.
- **Stop a tag check.** FIX TAGS on a large selection is thousands of file
  reads; the button now turns into **STOP** while it runs. Tags already healed
  from the files are kept.
- **Double-click the header to zoom.** The top strip of the window now behaves
  like a title bar, honouring your Desktop & Dock setting for what a double-click
  should do.

### Changed
- **Grouping versions no longer asks for a primary.** It picks the best copy
  (lossless first, then sample rate and bitrate, earliest year breaking ties).
  "Set as Primary" on a pressing still moves it.
- **Filing from the Prep Crate keeps you in the Prep Crate.** Adding an album to
  a crate used to jump you to that crate, which meant navigating back for every
  album in a backlog. It now follows the records only once staging is empty.

### Fixed
- **Digging a crate no longer stops the music.** A dig cleared the playback
  queue before scanning; it merges into the Prep Crate, so there was never
  anything to clear.
- **The Prep Crate no longer refills with albums you already filed.** Staging
  was rebuilt on launch by rescanning your dig folders, handing back everything
  you'd put away. It now skips anything a crate already holds — on launch, and
  on a re-dig of the same folder.

## 1.3.1 (56) — 2026-08-08

Fixes from the first day of 1.3.0, plus a browser that can finally show you a
playlist as a playlist.

### Added
- **The Track view is a table.** Pick your columns — track no, title, time,
  artist, album artist, album, genre, year, format, bitrate, sample rate, disc —
  by right-clicking the header bar. Click a header to sort, click again to
  reverse. Your choice is remembered.
- **Playlists open as a list, in their order.** They were being shown as
  Artist · Album · Track, which says nothing useful about a playlist, and the
  M3U's order was thrown away on load. The leading column is now the playlist
  position, and **you can drag rows to rearrange them** — the file is rewritten
  as you go. Sorting by a column is a view of the playlist rather than a change
  to it, so the # header takes you back to its own order.

### Fixed
- **Dragging several tracks dragged only one.** A multi-selection now travels
  intact, albums and artists too.
- **Fixing tags gave up on files with a damaged embedded cover.** A cover stored
  under the wrong image format — common enough to hit a whole album at once —
  made the tag write fail and the file kept its old tags. Those files now save,
  with the unreadable cover removed and a note telling you which ones so you can
  re-add artwork from the ART tab.
- **A failed tag write no longer fills the screen.** The error dialog was
  printing FFmpeg's entire analysis of every file that failed. It says what went
  wrong now, in one line.

## 1.3.0 (55) — 2026-08-08

A pass over the hardware: the transport now looks and feels like moulded
silicone, the interface keys went flat, and the DISC cut editor works.

### Added
- **Artwork search shows the real size of every image.** Tiles that used to
  claim "HD" on the strength of a metadata hint now report the original's
  actual pixels — HD above 1000px, the exact dimensions otherwise, and always
  in the tooltip. The Cover Art Archive advertises a 1200px tier even for 600px
  scans, so the old badge was routinely wrong.

### Changed
- **The transport is silicone.** Play/pause and the seven keys around it are
  moulded caps with the symbol printed under the surface — matte, no highlight
  ring. Playing lights an LED behind the cap that blooms from the middle, at
  about a third of the old glow. The mini player uses the same caps.
- **Interface buttons went flat** — one fill, a hairline edge, no gradient or
  shadow — and every key in the app now draws its label at the same size and
  tracking.
- **The EQ, spectrum and VU meters run the VOLUME fader's colours**, so the
  whole footer lights from one palette and follows the theme's accents.
- **VOLUME reveals a fixed colour ramp** as you slide instead of squeezing the
  gradient into the filled part, so a given colour always means the same level.
  POSITION is a single accent.
- **ADD TO CRATE lights its label** instead of turning the whole key into a lamp.
- The floating artwork viewer's controls sit on a matte slab, so they no longer
  disappear against light artwork.

### Fixed
- **The DISC cut editor responded to nothing.** Dragging the disc moved the
  whole window, and neither the drag nor the rotate/zoom sliders changed what
  was on screen. All three causes are fixed; the ADJUST CUT button also moved
  down out of the artwork and appears on hover.
- **The expand button in artwork search selected the image instead of previewing
  it.**
- **The browser highlighted rows you hadn't clicked** after switching sources — a
  multi-artist selection from the previous crate was never cleared.
- **The mini player stayed dark in the light theme.**
- **Radio could wedge under load.** Every yt-dlp call blocked a thread in the
  pool the whole app schedules on. Failures now also report yt-dlp's real
  reason instead of a generic message.
- Artwork toolbar buttons no longer truncate to "ADD ART…" / "SEARCH O…".

## 1.2.33 (54) — 2026-08-05

Housekeeping for the library index — the file that remembers every track you've
scanned.

### Changed
- **Saving the library no longer rewrites it when nothing changed.** Saving a
  crate re-filed every track it held, so adding one album to a big crate rewrote
  the entire index. Only real changes cause a write now, which on a large
  library is the difference between a visible pause and nothing at all.
- **The index is written in a stable order.** It used to come out shuffled every
  time the app restarted, so backup software saw the whole file as new on every
  save even when nothing had been edited. An unchanged library now writes
  identical bytes, so Time Machine and cloud sync have almost nothing to copy.
  Your next save rewrites it once as it settles into the new order.

### Fixed
- **A damaged library index is no longer overwritten.** If the index existed but
  couldn't be read — cut short by a crash, a full disk, an ejected drive —
  CrateDigger started up empty and the next save replaced the whole library with
  whatever had been added since. It now stops and tells you, leaving the file
  alone so it can be restored.

## 1.2.32 (53) — 2026-08-05

### Fixed
- **Cover art sent to a device is actually resized now.** A device profile that
  asks for smaller covers (the Rockbox iPod preset caps them at 600 px) was
  being ignored for any artwork tagged at a print DPI — a 1200 px cover marked
  300 DPI measured as 288 pt, looked "small enough" to the resize check, and got
  embedded at full size. Those covers are now capped by real pixel dimensions,
  so transfers carry art at the size the device asked for instead of the
  original, and the size shown in the inspector matches the file.

## 1.2.31 (52) — 2026-08-05

Finishing the CD path: ripped albums arrive with their cover, and the CD screen
tells you what's in the drive.

### Added
- **Ripped albums come with their cover.** Once a disc is identified,
  CrateDigger fetches that release's artwork and embeds it as it rips — no
  separate trip through artwork search afterwards.
- **Adjust the cut on a scanned disc.** A CD laid on a scanner is never quite
  centred or straight, so its label sat crooked and off-centre on the spinning
  disc. The DISC tab has an ADJUST CUT mode: the disc holds still, you drag it
  into place, and sliders handle rotation and zoom. Your scan is never altered —
  the framing is remembered alongside the album and can be redone or reset at
  any time.
- **The CD screen shows the disc in the drive.** Previously it only appeared
  while a rip was running, so an inserted disc showed nothing. It now names the
  identified release with its year, track count and total running time — the
  check you want before pressing RIP — and says plainly when a disc isn't in the
  database.

### Fixed
- **Deleting artwork updates the Artwork Viewer.** An image removed in the
  inspector stayed on screen in an already-open viewer.
- **The CD screen tells the truth while ripping.** It reported the output format
  as FLAC whatever you had chosen, a rip speed that was never measured, and a
  fixed library path instead of your actual destination. All three are real now,
  alongside a measured elapsed time.
- **Rips follow your conversion options.** The artwork handling on the OPTIONS
  tab never reached a rip, and every rip was forced to stereo — a mono or
  quadraphonic disc now rips as it was pressed.

## 1.2.2 (50) — 2026-08-05

Fixes for ripping, found by actually ripping a CD.

### Fixed
- **Converted and ripped files keep their tags.** A ripped CD came out with only
  its album artist — the title, artist, album, year and genre were all lost.
  CrateDigger had been relying on those being copied across from the original
  file, which works when the original has tags, but an audio CD's tracks have
  none at all. They are now written directly. Any field you have left blank
  still inherits whatever the original file had.
- **Rip progress moves while it's ripping.** The display sat at zero for the
  whole rip and jumped straight to finished. It now counts up track by track and
  names the one being written.

### Changed
- **Add artwork a folder at a time.** The artwork panel's ADD button now takes
  several images at once, or a whole folder of scans, instead of one file per
  trip through the file picker. Each image is filed by its name — `back.jpg`
  becomes the back, `booklet_03.tif` a booklet page, `cd1.png` the disc — so a
  scanned sleeve arrives already sorted rather than piling into Cover. A single
  unlabelled image still becomes the cover, as before.

## 1.2.1 (49) — 2026-08-05

CDs now identify themselves before you rip them, plus repairs to the tool
windows introduced in 1.2.0.

### Added
- **Audio CDs identify themselves.** Insert a disc and CrateDigger works out
  what it is — artist, album, year and every track title — *before* you rip a
  single second. It reads the disc's table of contents, which is unique enough
  to name the exact pressing, so it works even on discs that arrive with no
  information at all (the usual case: macOS shows them as "1 Audio Track",
  "2 Audio Track"…). Where one disc belongs to several releases — an album on
  its own and the same disc inside a box set — CrateDigger asks which you meant
  rather than guessing, since it changes the album name. A disc nobody has
  catalogued yet offers a link to add it.
- **Rips are filed like everything else.** A rip now follows your folder pattern
  and naming settings, with the real track titles. Previously every ripped track
  was called "Track 1", "Track 2"… inside a folder named "Audio CD", tagged with
  the artist "Audio CD", regardless of your settings.

### Fixed
- **The tool windows work properly again.** Edit Tags opened almost too small to
  read; Library Cleanup opened taller than the screen with its buttons off the
  bottom; and Cancel and Close did nothing in any of them. All four now open at
  a sensible size, stay within the screen, have proper minimum and maximum
  sizes, and close when you tell them to.
- **The header's VIEW / THEME / EQ buttons line up.** They had drifted to three
  different widths — EQ's row of indicator lights was pushing its button wider
  than the others. All three are now the same size, with their indicators
  aligned.
- **APPLY ALL is more careful.** When fixing tags across several albums at once,
  only confident matches are applied without you seeing them. Anything looser
  stays in the queue for you to review rather than being written to your files
  unseen.

### Changed
- Edit Tags, Fix Tags, Match Tags and Library Cleanup share one visual style
  now, instead of three slightly different ones.

## 1.2.0 (47) — 2026-08-05

Queue control, a sleep timer, and tool windows you can actually move.

### Added
- **Play Next and Play Last.** Right-click any artist, album or track — or use
  ⌘⌃N / ⌘⌃L — to queue it behind whatever is playing, without interrupting it.
  A new QUEUE tab in the inspector lists what's coming up, and lets you reorder
  it, drop individual tracks, or clear the lot.
- **Sleep timer.** Playback ▸ Sleep Timer: 15, 30, 45, 60 or 90 minutes, or
  "After This Track" / "After This Album / Playlist" to stop on a musical
  boundary instead of mid-song. Timed modes show a countdown.
- **A conversion queue you can see.** The Patch Bay now has QUEUE, SETTINGS and
  OPTIONS tabs. QUEUE lists exactly which tracks a conversion will process and
  the filename each one will be written as, with live progress while it runs.
- **Real album-art options for conversion.** OPTIONS lets you keep the original
  art, re-embed a compatible copy, or strip it — and cap its size independently.
  Previously the choice was inferred, so "keep the art but make it smaller" and
  "remove the art" were both impossible to ask for.
- **A queue view for disconnected devices.** Browsing a device that isn't
  plugged in now shows what's waiting for it: how many tracks, how large the
  transfer will be, how much is staged on this Mac, and whether any queued track
  has lost its source file. Sync or clear the queue from the same strip.
- **Radio: a Fix button that knows what broke.** When a stream fails,
  CrateDigger now explains why and offers the repair that fits — updating yt-dlp
  when YouTube has changed under it, waiting out a rate limit, or picking a
  different station when the video is simply private or gone. The raw log is one
  click away.
- **Suggested stations.** Radio now ships a browsable list of long-running
  stations you can add in a single tap, instead of starting from an empty URL
  field.
- **More album art found automatically.** Artwork search now also consults
  Deezer when the iTunes Store has nothing, which fills in a lot of small-label,
  non-US and electronic releases.

### Changed
- **Edit Tags, Fix Tags, Library Cleanup and Search Album Artwork are now
  windows, not sheets.** They can be moved, resized, and left open beside the
  browser, and each remembers where you put it.
- The Patch Bay's "collapse the browser for a roomier panel" prompt is gone.
  Collapsing panes still works from the chassis controls.

### Fixed
- **Tracks with no duration now show one.** Some files — commonly variable
  bitrate MP3s, and certain FLAC and AIFF encoders — reported no length, leaving
  a dash where the time should be. CrateDigger now falls back to a second source
  for the duration. Existing libraries pick this up on the next dig or Refresh
  Tags.
- **A failed radio stream no longer stays "on air".** After a stream failed to
  start, the display kept showing ON AIR and the station name even once you'd
  moved on and played something from your library.
- **Keyboard navigation is visible again.** Moving between browser columns with
  the arrow keys now lights the column you're steering, and dims the selection
  in the columns you aren't.

## 1.1.2 (46) — 2026-08-05

A stability and performance release. The headline fix is a crash that could
take the app down while saving tags.

### Fixed
- **Crash while saving tags.** Certain tag values — most often ones picked up
  from an online release match, or read from an ID3 tag that uses a separator
  byte inside a field — could abort CrateDigger outright the moment it wrote
  them to a file. Those values are now cleaned up before they reach ffmpeg, and
  no tag can take the app down this way again. Converting files was open to the
  same crash and is fixed too.
- **Repeat All now wraps on the transport buttons.** Pressing Next on the last
  track of a queue stopped playback instead of looping back to the first;
  Previous on the first track restarted it instead of jumping to the last.
  Letting a track play out always wrapped correctly — now the buttons agree.
- **A broken file no longer starts playback on its own.** If CrateDigger hit a
  file it couldn't read while you had a queue loaded but paused, it skipped
  past it *and* started playing. It now skips quietly and stays paused.
- **Volume survives a DSD handoff.** Changing the volume while a DSD track
  played bit-perfect didn't reach the regular playback engine, so falling back
  to PCM could jump to an old level.
- **Trashed files stay out of your library.** Scanning an external drive walked
  into its hidden Trash folder and imported audio you'd already deleted.
- **Device sync no longer loses tracks queued mid-sync.** Staging tracks for a
  device while a sync was already running could silently drop them from the
  queue. Syncing also no longer reports "not enough space" for a queue whose
  files are mostly on the device already.

### Changed
- **Faster tag matching.** Applying an online match to an album now writes the
  whole album in one pass instead of once per file, with progress on the OLED.
  A new APPLY ALL button accepts the current album and every remaining one in
  the queue in a single go.
- **Lighter mini player.** The mini player redrew its entire panel — artwork,
  display, transport and all — several times a second just to advance the time
  counter. Only the clock readout and progress bar refresh now.
- **Quieter launch with saved radio stations.** CrateDigger fetched artwork and
  titles for every station at once on startup, which could spike the CPU. They
  now load one at a time, and a station that stops responding gives up after 30
  seconds instead of hanging around for the session.
- **Faster device syncs.** Long transfers spent an increasing amount of time
  rewriting their own queue file between tracks.

## 1.1.1 (45) — 2026-07-23

### Added
- **DSD playback.** `.dsf` and `.dff` files now scan into the library like any
  other format, labeled by their real rate (DSD64 / DSD128 / DSD256). Pressing
  play decodes them on the fly with the bundled ffmpeg — your originals are
  never touched — so VU meters, the EQ, seeking, and scrobbling all keep
  working. The OLED shows "DECODING DSD…" while a track spins up.
- **SACD ISO import.** File ▸ Import SACD ISO… rips a SACD image straight into
  per-track, fully tagged DSF files, filed as `Artist/[Year] - Album` and landed
  in the Prep Crate — like ripping a CD. Requires the open-source `sacd_extract`
  tool (CrateDigger can't bundle it for licensing reasons); the app shows the
  one-time build recipe if it's missing.
- **DSD Output menu (experimental).** Playback ▸ DSD Output adds a bit-perfect
  DoP mode for DSD-capable DACs. It ships opt-in and defaults to the reliable
  PCM decode path while the native mode is still being verified on hardware.

### Fixed
- **Adding an album to a crate twice could duplicate its files.** Re-committing
  tracks that were already imported silently created " (1)" copies on disk.
  The importer now recognizes byte-identical files and reuses the existing
  copy, and committing tracks out of the Prep Crate removes them from staging
  so an accidental second commit can't happen.
- **Duplicated tracks showed as blank gaps in the browser.** Crates damaged by
  the double-import bug rendered ghost rows (a 24-track album showing 12 titles
  and empty space); the library now repairs those entries on load so every
  track is visible again.
- **Cleanup missed exact-duplicate files.** Duplicate detection skipped tracks
  whose duration was unknown; byte-identical copies are now caught by exact
  file-size match, so the " (1)" duplicates surface in Library Maintenance and
  can be cleared (crate references repoint to the kept copy automatically).
- **DSD files showed a codec name instead of their rate.** Real-world DSFs
  probe with a bytes-per-second sample rate; they now label correctly as
  DSD64/128/256 instead of "DSD_LSBF_PLANAR".

---

## 1.1.0 (44) — 2026-07-22

### Fixed
- **Scanning could hang the whole app.** Reading tags runs ffprobe, which blocks
  its thread; the scanner ran one per CPU core directly on Swift's concurrency
  pool, so a large dig (or several folders at once) could park every pool thread
  and freeze the UI until the scan finished. Probes now run on their own queue —
  a 644-file scan that took >14 min to unstick now finishes in ~2 s.
- **Big libraries used far more memory than they needed.** Every track kept its
  own copy of its album cover, because reading cached artwork back out of the
  in-memory store silently duplicated the image each time. Covers are now shared
  across the tracks that use them (~5× less artwork memory on a real library),
  which also removes a crash on very large multi-folder imports.

## 1.1.0 (43) — 2026-07-22

Silent refresh of the 1.1.0 DMG (same release, updated build):

- Staging tracks for an offline device now says which conversion got baked
  ("12 tracks ready to sync · M4A 192 kbps"); the per-device settings live in
  Preferences ▸ Devices.
- New right-click action on queued tracks: **Re-stage with Current Settings**
  — staged conversions are frozen at stage time, so this re-bakes them after
  you change the device's format. Copy-mode queues (nothing staged) say so
  and don't offer it.

## 1.1.0 (42) — 2026-07-22

### Added
- **Theming ("skins").** The Carbon look is now a themeable skin system, the
  way a Winamp `.wsz` reskins Winamp: drop a `.cdtheme` folder into
  `~/Library/Application Support/CrateDigger/Themes/` and cycle it from the
  THEME key — no rebuild, no restart. Themes override colors, shadows,
  fonts, geometry, and (new since the beta) the OLED glass itself —
  foreground phosphor, ON AIR lamp, and scanline strength via the new
  `effects` block. Ships with three bundled themes: **Carbon, Linen, and
  Llama '97**. Full guide: `docs/THEMING.md`.
- **Library cleanup, reworked.** Duplicate detection now runs off-main with
  strict/broad modes, duration guards, a reviewable checkbox UI, per-group
  ignore (persisted), and crate repointing when duplicates are trashed.
- **FIX TAGS goes online.** One press matches releases online and offers the
  fields to fix — now with a per-album queue (position readout, SKIP, end
  summary) and batch disc numbers.
- **Pre-transfer device sync.** Saved devices stay in Sources while offline;
  stage tracks to a sync queue (PENDING badges) and SYNC pushes everything
  when the device reconnects, with a live DEV readout on the OLED.
- **Check YouTube Streaming** (Playback ▸ Stream Engine): one click verifies
  the yt-dlp radio pipeline end-to-end and offers the matching repair —
  install via Homebrew, or the right update command — then re-checks itself.
- **Artwork, top to bottom:** Search & Add Album Covers for a whole gallery
  selection; the full physical-package taxonomy (Matrix / Runout, Sticker,
  Sleeve, Spine, Obi, Poster, Wrapped Cover) with Cover Art Archive scans
  arriving pre-classified; a role-ordered ART grid with remove; Split Folder
  for albums mixing two codecs; and a thumbnail-only disk cache that stops
  hoarding full-size copies of every cover.
- **Activity lamp** in the titlebar's top-right corner — the traffic lights'
  opposite number — glowing while the library works.
- Gallery arrow-key navigation, ⌘A select-all, visible multi-selection;
  Go to Current Song (⌘L); collapsible Sources sections; Move Index Files
  alongside the renamed, explained Folders preferences; the Major Mono
  display face returns to the OLED's big names.

### Changed
- The play dome is honest hardware now: one printed ⏯ glyph that never
  changes — dark with a pitch-black print when paused, theme-lit when
  playing. The display toggle is a thin strip of light in the screen's own
  color; THEME acknowledges each press with a dash LED; EQ gained a CUSTOM
  lamp; ON AIR breathes while streaming and flashes while connecting.
- Album-artwork search is looser: edition decorations ("(Deluxe Edition)",
  "[2017 Remaster]") are stripped on retry and MusicBrainz walks a
  strict-to-loose query ladder, so tagged titles find their release.
- The VU/RTA OLED screen is retired (it earned neither its slot nor its CPU);
  an audio-reactive visualizer is planned in its place.

### Fixed
- Disc numbers survive committing out of the Prep Crate, and track/disc
  numbers are written even when totals are missing — multi-disc albums no
  longer collapse into one "DISC 1".
- Imported albums classify their artwork automatically and promote the real
  cover — no more random booklet page as the album's face until you sorted
  the ART grid by hand.
- Album versions: ghost empty rows, garbage edition labels, and same-tagged
  pressings merging across folders are all fixed; the Group sheet shows
  per-version stats and a reveal-in-Finder button.
- Artwork stale disk cache, silent save failures, and unstable cover picks;
  grouped now-playing tracks reveal their browsable album.

## 1.1.0 (40) — BETA 1 — 2026-07-14

### Added
- **Theming ("skins").** CrateDigger's Carbon look is now a themeable skin
  system, the same way a Winamp `.wsz` reskins Winamp: drop a `.cdtheme`
  folder (colors, shadows, fonts, geometry, plus optional custom typefaces)
  into `~/Library/Application Support/CrateDigger/Themes/`, pick it from the
  new THEME menu, done — no rebuild, no restart. Themes can partially
  override another installed theme via `inherits`, so a 3-color reskin is as
  valid as a full one. Ships with two bundled themes, Carbon and Linen; see
  `docs/THEMING.md` for the format if you want to build your own.

This is a beta build — the theming system is new and hasn't seen wide use
yet. Everything from 1.0.2 (FIX TAGS, artwork search image counts, the empty
media-case placeholder, the disc tray, and the mini player / EQ / Now
Playing fixes) is included.

## 1.0.2 (39) — 2026-07-14

### Added
- **FIX TAGS.** A one-press repair for tracks that lost their track number on
  import (e.g. scanned before ffmpeg/ffprobe was set up). Re-checks each
  affected track against its file, fills in blanks automatically, and shows a
  review sheet for any tag that genuinely disagrees with the file — including
  albums where every track's number collided (all "11", for example).
- **Artwork search shows how many images each release actually has.** Every
  result in the album-art search now carries an "N IMAGES" badge from the
  Cover Art Archive, loaded in the background as you scroll, so you can tell
  which edition is worth opening before you click into it.
- **An empty case stands in for missing artwork**, instead of an abstract
  generated poster — a CD jewel case for CD/digital albums, a bare vinyl
  inner sleeve (with ring wear) for vinyl.

### Changed
- The DISC tab (and mini player) now always shows the disc that's actually
  loaded and playing, like a hardware deck's tray — it no longer follows
  whatever album you're browsing.
- Reduced background CPU/IPC usage: the system Now Playing display is only
  updated on a seek or state change instead of five times a second, and the
  12-band EQ is skipped entirely while every band is flat.

### Fixed
- Alt cover art no longer gets picked as an album's main cover art.
- Cover art now loads reliably in the mini player.

## 1.0.1 (38) — 2026-07-08

### Added
- **Floating artwork panel (FLOAT).** The album-art viewer can pop out into a
  small, chromeless, always-on-top panel that stays open while you keep working
  in the app — reference a cover or read a booklet while editing tags. Its frame
  lights up on hover, and it drags and resizes freely.
- **System media keys & Now Playing.** Hardware media keys (F7/F8/F9), AirPods
  gestures, Control Center, and the macOS Now Playing widget now drive playback,
  and show the current track's title, artist, album, and artwork.
- **Freeform folder-pattern editor.** The conversion PATTERN is now a row of
  draggable tags. Reorder them by dragging, and tap the gap between two tags to
  toggle `/` (new folder) ↔ `·` (same folder) — so you can build any structure,
  e.g. `Album Artist / Year Album / tracks`. A live preview shows the result, a
  Genre tag was added, and the layout persists per external device.

### Changed
- The Convert patch bay shows a discrete "more below" indicator when settings
  rows scroll out of view.

## 1.0.0 — 2026-07-05

- First public release.
