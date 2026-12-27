# PodBox settings facts (read only research)

Source read: github.com/anthonyfletcher/podbox, commit a12e86586cb7dd5bcd06c73c041ee0565f37fdf2 (origin/master, 2026-12-25 13:53:39; the repo has no "main" branch). 10 commits newer than a03f3dd4. Nothing was built or run.

Read a second time, row by row, for `PlayerSettingsTable` on 2026-12-26: names, values, defaults, words, paths and **[E]** marks held. What was missing or wrong is corrected in place and marked (2nd).

## How to read this

Source abbreviations (paths under the clone):

- SL = apps-ipod/settings/settings_list.c
- ST = apps-ipod/settings/settings.c
- TAG = apps-ipod/settings/settings_tags.c
- L = apps-ipod/lang/english.lang
- H = docs/podbox/settings-help.txt (line of the stanza header)
- SS, PS, GS, TS = sound_settings.c, playback_settings.c, general_settings.c, theme_settings.c in apps-ipod/screens/settings/

Targets: V = ipodvideo, C = ipod6g (Classic). Where one default is given it is the same on both.

Menu paths start at the main menu row "Settings". **[E]** = the row is hidden unless Settings > Settings Mode is "Everything" (the default is "Standard": SL:1233, TAG). "File: config" means config.cfg / config.cfg.new (see "Files and when they are written").

"Since" is a git commit date. History of apps-ipod starts at 4ad0866ff0 (2026-11-14), so a default with no date is unchanged since then (checked by comparing that commit's table with the one read).

## SOUND

| cfg name | Kind; values as written = on screen | Default | File | Menu path after Settings | Shown as / notes | First sentence of help | Source |
|---|---|---|---|---|---|---|---|
| `volume` | number, dB. V -90..6, C -60..12 | -25 | **.resume.cfg(.new)**; config may hold an old copy | Sound Settings > Volume | whole dB; also capped by `volume limit` | "Output level, and the same value the volume buttons move." (H:202) | SL:1076; firmware/export/wm8758.h:28; cs42l55.h:28 |
| `volume limit` | number, dB, same range as volume | 0 on both, since 2026-12-01 (before: codec maximum, +6 V / +12 C) | config | Sound Settings > Maximum Volume Limit | integer dB | "A ceiling the volume control cannot pass, and the top of the volume bar." (H:206) | SL:1089; system/volume.c:36-39; commit 185ab5db3a |
| `volume adjustment mode` | choice: `direct`=Direct, `perceptual`=Perceptual | perceptual, since 2026-12-01 (before: direct) | config | System > Volume Adjustment Mode **[E]** | | "Direct moves the volume in fixed decibel steps." (H:461) | SL:1264; TAG:114 |
| `eq enabled` | on/off: `off`, `on` | off | config | Sound Settings > Equalizer > Enable EQ | | "Master switch for the ten-band equaliser." (H:363) | SL:1936; SS:651; eq_settings.c:623 |
| `sound profile` | text: a profile's name | empty; setting exists since 2026-11-29 | config | Sound Settings > Sound Profiles (loading or saving one sets it) | name of the profile **last loaded or saved**, not a statement that the sound still matches it | none | SL:1909; screens/settings/sound_profiles.c:83-96 |
| `replaygain type` | choice: `track`=Track Gain, `album`=Album Gain, `track shuffle`=Track Gain If Shuffling, `off`=Off | compiled: `track shuffle`. A new install: `off` (themes/default-config.cfg) | config | Playback Settings > Replaygain > Replaygain Type | | "Uses the loudness information many rippers write into files, so albums recorded at different levels play at a similar volume." (H:181) | SL:1776; PS:158 |
| `crossfade` | choice: `off`=Off, `auto track change`=Automatic Track Change Only, `man track skip`=Manual Track Skip Only, `shuffle`=Shuffle, `shuffle or man track skip`=Shuffle or Manual Track Skip, `always`=Always | off | config | Playback Settings > Crossfade > Enable Crossfade | | "Overlaps the end of one track with the start of the next." (H:195) | SL:1791; PS:117 |
| `dock and car sound` | choice: `same`=Same as Headphones, `own`=Own, `off`=Off | **off**; exists since 2026-11-29 | config (the `own` set itself: .rockbox/sound-dock.cfg) | Sound Settings > Outputs > Dock and Car Sound > Dock and Car Sound. While a dock is playing, that submenu moves to the top row "Playing to Dock or Car" | only in builds with USB accessory support; V and C have it. `off` sends the music without any sound settings (2nd) | "Which sound settings reach a dock, receiver or car playing over USB." (H:435) | SL:1920; SS:529,556,651 |
| `hearing correction` | choice: `off`=Off, `light`=Light, `medium`=Medium, `strong`=Strong | off; exists since 2026-12-13 | config | Sound Settings > Hearing > Hearing Correction (row shown only after a hearing test was kept) | | "Boosts what each ear hears less well, from the kept hearing test: Light makes up a quarter of the shortfall, Medium a third and Strong half, never more than 8 dB." (H:232) | SL:1876; SS:415 |
| `loudness` | on/off | off; exists since 2026-12-01 | config | Sound Settings > Loudness Compensation | | "Quiet music loses its bass first." (H:245) | SL:1896 |
| `loudness reference` | number, dB. V -60..6, C -60..12 | -10; since 2026-12-01 | config | Sound Settings > Reference Volume (only while loudness is on) | whole dB | "The volume you play music loud at with these headphones." (H:250) | SL:1900 |
| `bass` | number. **V: dB, -12..12 step 1. C: tenths of dB, -105..120 step 15** | 0 | config | Sound Settings > Bass | C: `-105` means -10.5 dB, `15` means 1.5 dB | "Lifts or cuts the low end." (H:239) | SL:1094; wm8758.h:29; cs42l55.h:29; system/volume.c:344-362 |
| `treble` | as bass | 0 | config | Sound Settings > Treble | as bass | "Lifts or cuts the high end." (H:242) | SL:1095; wm8758.h:30; cs42l55.h:30 |
| `balance` | number, %, -100..100 | 0 | config | Sound Settings > Balance | | "Shifts the output towards one ear." (H:256) | SL:1092; firmware/export/audiohw.h:697 |
| `channels` | choice: `stereo`=Stereo, `mono`=Mono, `custom`=Custom, `mono left`=Mono Left, `mono right`=Mono Right, `karaoke`=Karaoke, `swap`=Swap Left & Right | stereo | config | Sound Settings > Effects > Channels | "Stereo Width" (`stereo_width`, %) matters only with `custom` | "What ends up in each ear: normal stereo, both channels mixed to mono, one channel in both ears, the two swapped, or karaoke, which cancels whatever is common to both and so removes most centred vocals." (H:260) | SL:1099; SS:418 |
| `crossfeed` | choice: `off`=Off, `meier`=Simple (Meier), `custom`=Custom, `virtual`=Virtual Speakers | off; `virtual` exists since 2026-12-01 | config | Sound Settings > Effects > Spatial > Crossfeed > Type | | "Bleeds a little of each channel into the other, with a delay, so headphones sound less like two separate sources bolted to your head." (H:280) | SL:1814; SS:271,328,418 |

## LOOK

| cfg name | Kind; values | Default | File | Menu path after Settings | Shown as / notes | First sentence of help | Source |
|---|---|---|---|---|---|---|---|
| `theme` | file name: `/.rockbox/themes/NAME.cfg` | compiled: empty. New install: scrim | config | Appearance > Load Theme | records the theme last loaded; later tweaks do not clear it. **The line that names the theme** | none | SL:2405; ST:795-850; themes/default-config.cfg |
| `wps` | file name: `/.rockbox/wps/NAME.wps` | `-` (built in); new install scrim | config | Appearance > Skins > While Playing Screen | `-` = none | "The skin drawn while music is playing." (H:1255) | SL:2396; TS:667 |
| `sbs` | file name: `/.rockbox/wps/NAME.sbs` | `-`; new install scrim | config | Appearance > Skins > Base Skin | | "The base skin -- the frame drawn behind lists and menus." (H:1259) | SL:2398 |
| `fms` | file name `.fms` | empty; new install scrim; since 2026-12-17 | config | no row in Skins (set by a theme) | | none | SL:2400; TS:667 |
| `foreground color` | text: 6 hex digits rrggbb | compiled e1f0ee; shipped theme ffffff | config | Appearance > Interface Colours > Foreground Colour | | "The colour of text and lines." (H:1282) | SL:1466; ST:920-933 |
| `background color` | 6 hex digits | compiled 000c21; shipped theme 000000 | config | Appearance > Interface Colours > Background Colour | there is no light/dark interface switch; this colour is what makes it light or dark | "The colour behind them." (H:1285) | SL:1468 |
| `dynamic colors` | on/off (colours that follow the cover) | compiled off; shipped theme on | config | Appearance > Interface Colours > Dynamic Colours | not on players with a grey screen (2nd) | "Recolours the interface from the artwork of whatever is playing." (H:1372) | SL:2486; TS:682 |
| `dynamic colors background` | choice: `auto`=Auto, `light`=Light, `dark`=Dark | auto | config | Appearance > Interface Colours > Dynamic Colours Background (only while Dynamic Colours is on) | this is the only "light or dark" setting, and it concerns dynamic colours | "Which of the album's two colours becomes the background." (H:1377) | SL:2490 |
| `font` | file name: `/.rockbox/fonts/NAME.fnt` | `-`; shipped `18-noto-sans.fnt` | config | Appearance > Font | | "The typeface used throughout the interface." (H:1262) | SL:2270 |
| `database album art` | on/off (art rows, albums) | on | config | Appearance > Interface Elements > Art Rows > Album Art Rows; also Library > Music > Appearance > Album Art Rows | | "Draws album thumbnails beside the rows in the database browser and the album charts." (H:1122) | SL:2856; TS:644-654 |
| `database artist art` | on/off (art rows, artists) | compiled **off**; shipped theme **on** | config | same two places > Artist Art Rows | | "Draws artist photographs beside the rows in the database browser and the artist charts, from /Artwork/People or the artist's folder." (H:1127) | SL:2858 |
| `database artist cover` | on/off ("Album Cover If No Photo") | off | config | same places **[E]** | | "Shows the cover of an artist's latest album when there is no photograph of them, instead of the placeholder: beside their row, in Artist Portraits, and on the now-playing screen when it shows the artist photograph." (H:1132) | SL:2862; TAG:301 |
| `brightness` | number, no unit. V 1..32, C 1..63 | V 16, C 32 | config | Battery & Power > Brightness | plain number | "Panel brightness." (H:1674) | SL:1413; ipodvideo.h:158-160; ipod6g.h:261-263; GS:1042 |
| `backlight timeout` | `off` = **Never**, `on` = **Always**, else seconds (1..10, 15, 20, 25, 30, 45, 60, 90, 120, 180, 240, 300, 600, 900, 1200, 1500, 1800, 2700, 3600, 4500, 5400, 6300, 7200; other values accepted) | 15 | config | Battery & Power > Backlight > On Battery | stored -1 = "off"/Never, 0 = "on"/Always | "How long the backlight stays on after the last button press." (H:1636) | SL:1143,259-261,245 |
| `backlight timeout plugged` | as above | 15 | config | Battery & Power > Backlight > When Plugged In | as above | "...while the player is charging." (H:1640) | SL:1149 |
| `lang` | file name: `/.rockbox/langs/NAME.lng` | empty = built-in English | config | System > Language & Text > Language | no line = English | "The language of the interface." (H:1756) | SL:2406; ST:1674-1684 |

## MUSIC AND PLAYS

| cfg name | Kind; values | Default | File | Menu path after Settings | Shown as / notes | First sentence of help | Source |
|---|---|---|---|---|---|---|---|
| `play log` | choice: `off`=Off, `on`=On, `last.fm`=On + Last.fm | on | config | Playback Settings > Logging **[E]** | `on` writes .rockbox/library/user/playback.log; `last.fm` writes that **and** /.scrobbler.log | "Records what was played and when." (H:586) | SL:3097; TAG:194; audio/playback.c:396-440; system/library_files.h |
| `playlist engine` | on/off (row says "Enabled") | off | config | Library > Playlist Engine > Enabled | | "Measures how each track actually sounds -- its tempo, loudness, tonal balance and key -- so a playlist can be built from a song rather than from its tags." (H:767) | SL:1748; GS:306 |
| `database scan paths` | text: folders separated by `:` | `/` | config | Library > Database > Select Directories to Scan **[E]** | an empty line scans nothing (2nd: tagcache.c, "tagcache path empty, skipping") | "Restricts scanning to chosen folders, so spoken-word or sample libraries stay out of the music database." (H:877) | SL:1771; database/tagcache.c:7315-7321; GS:100,103 |
| `year from folder` | on/off | off | config | Library > Database > Year From Folder Name **[E]** | applies at the next scan | 'Takes the year from the track's folder when its name starts with one, as in "1998 - Album", instead of from the tags; a disc folder such as CD1 takes it from the folder above.' (H:884) | SL:2135 |
| `featured artists` | on/off | off | config | Library > Music > Featured Artists | | 'Reads guest credits -- the "feat. Somebody" in a title or artist -- and lets you browse by them: Music gains a Featured Artists row, an artist's album list gains the records they only guest on, and Go to Artist on a track offers its guests.' (H:1016) | SL:2592; GS:1444 |
| `skip ipod games` | on/off | on | config | Library > Database > Skip iPod Games **[E]** | | "Leaves the sounds of the click-wheel games iTunes copies to the player, in iPod_Control/Games_RO, out of the music database." (H:893) | SL:2138 |
| `playlist catalog directory` | text: a folder path | `/Playlists` | config | No Settings row. Set from a folder's context menu in Files: Manage... > Set As... > Playlist Directory (2nd: it is not directly in the context menu); reset with "Reset Playlist Catalogue Directory" in the Playlists screen's own menu | the reset leaves an empty line, which means `/Playlists`; a chosen path may start with the disk, `/<HDD0>/...` (2nd) | none | SL:2921; rbpaths.h (HOME_DIR "Playlists"); screens/context_menu.c:2622-2630; playlist_settings.c:167-170; root_menu.c:1069 |
| `tagcache_scan_on_eject` (underscores) | on/off | on | config | Library > Database > Scan on Eject **[E]** | one half of "automatic database update" | "Rescans after a USB session, which is the moment new music normally arrives." (H:764) | SL:2124 |
| `tagcache_scan_on_startup` | on/off | off | config | Library > Database > Scan on Startup **[E]** | the other half | "Rescans the library at every boot." (H:759) | SL:2131 |
| `shuffle` | on/off | off | config | Playback Settings > Shuffle | | "Plays the current list in a random order." (H:471) | SL:1113 |
| `repeat` | choice: `off`=Off, `all`=All, `one`=One, `shuffle`=Shuffle, `ab`=A-B | off | config | Playback Settings > Repeat | | "What happens at the end of the list: stop, start again, repeat the one track, reshuffle and go again, or loop between two marks you set." (H:475) | SL:1116 |
| `autoresume enable` | `off`=No, `on`=Yes | off | config | Playback Settings > Automatic Resume > Automatic Resume | per-track resume position | "Remembers how far through each track you were, and returns there rather than starting from the beginning." (H:175) | SL:1732; PS; GS:1093 |
| `autoresume next track` | `never`=No, `all`=Always, `custom`=In Custom Directories Only | never | config | ... > Resume on Automatic Track Change **[E]** | folders: `autoresume next track paths`, default `/podcast:/podcasts` | "Whether an automatic position is also remembered when a track changes on its own." (H:632) | SL:1737 |
| `resume rewind` | number, seconds, 0..60 step 5 | 0 = Off | config | Playback Settings > Fast-Forward/Rewind > Rewind Before Resume **[E]** | 0 shows "Off" | "Backs up a few seconds when resuming, so you hear a little of what came before rather than restarting mid-word." (H:532) | SL:3071; PS:65 |

"Resume" as a whole (where playback left off) is not a setting; the position is stored in .resume.cfg.

## Notes

### Menus: what can differ

- Root rows of Settings (screens/main_menu.c:242): Search, Sound Settings, Playback Settings, Library, Appearance, Battery & Power, System, Settings Mode, Changed Settings. The screen opens on Sound Settings with Search scrolled above it (root_menu.c, settings_scrn).
- The owner can reorder and hide **main menu** rows ("root menu order", `!` marks a hidden one; default order is not written). The "Settings" row itself cannot be hidden (root_menu.c:1857-1869). So it may sit anywhere in the main menu, but it is always there.
- Rows **inside** Settings cannot be moved or hidden by the owner. The editable layouts (Appearance > Menus > Edit Menus, TS:771) are the main menu, Music and the other library menus, the main menu's "System" screen and the context menus.
- "Standard" hides rows tagged TAG_ADVANCED / MENU_ADVANCED, and a submenu with nothing left (widgets/menu.c, item_hidden). The whole Library > Database submenu is therefore absent in Standard.
- The setting itself: `settings mode` = `standard` (Standard) or `everything` (Everything); there are no "simple"/"advanced" values.
- The main menu also has a "System" screen; it is **not** Settings > System.

### Files and when they are written

- .rockbox/config.cfg holds **only values that differ from the compiled defaults** (ST:974-1018, 1023-1140). A missing line means the compiled default, not the value in default-config.cfg.
- At run time the firmware writes **config.cfg.new** and **.resume.cfg.new**; the next boot renames them over config.cfg / .resume.cfg (ST:139-162, 265-275). So read `.new` if present, otherwise the plain file. Do not merge the two config files: a value put back to its default is simply absent from `.new`.
- default-config.cfg is read only when there is no config.cfg, at boot; config.cfg is then written at once (ST:282-290). fixed.cfg is loaded last and wins (ST:295).
- Load order: config.cfg, then .resume.cfg, then fixed.cfg.
- When: not instantly, and not only at shutdown. A change asks for a write "soon" (about 1.5 s) if the disk is spinning or is flash; on a sleeping hard disk it waits for the next disk activity (ST settings_save; firmware/storage.c:176-196). Pending writes are flushed before USB hands the disk over, at power-off and on falling asleep (system/shutdown.c:101-135, 455-480). Writes go to a `.part` file and are renamed, so a file is not half written.
- .resume.cfg(.new) holds `volume` and status values (IDX, CRC, ELA ...); it has no header line. It is also written while running after playback and screen changes, on storage idle and at most once every 5 minutes (ST:1146-1158, 1210-1218).
- **Volume in config.cfg can be old.** config.cfg also gets a `volume:` line when volume is not -25 (ST:982-995 tests the sound flag before the resume flag), but a volume change alone does not rewrite config.cfg (the change check covers global_settings only, ST:199-224, and volume lives in global_status). Take `volume` from .resume.cfg(.new), then fixed.cfg.
- While an output with its "Own" sound set is playing, config.cfg keeps the headphones' values (ST settings_write_config).
- Setting names are matched ignoring case; values are compared case-sensitively (ST string_to_cfg).
- Loading a theme first resets every theme-owned setting to its compiled default (ST:805-850), then applies NAME.usercfg (the owner's own tweaks); config.cfg ends up with the result.

### What a new iPod starts with

Read 2026-12-26 for `PlayerSetting.firstSetting`. `themes/default-config.cfg` goes into the zip as `.rockbox/default-config.cfg` (bundle-theme.sh:49, 68), is read once on an iPod with no settings file, and what differs from the compiled defaults is then in `config.cfg` for good. Of the rows on the page it sets:

| cfg name | First setting | Compiled default |
|---|---|---|
| `theme` | scrim | empty |
| `font` | /.rockbox/fonts/18-noto-sans.fnt | `-` |
| `dynamic colors` | on | off |
| `database artist art` | on | off |
| `database album art` | on | on |
| `replaygain type` | off | track shuffle |

- The same since 4ad0866ff0 (2026-11-14). The one later commit of the file (c547063c9d, 2026-12-17) only added `fms`.
- **Not marked (decided 2026-12-26):** a row with no line in the file is shown at the built-in default and unmarked, also where a new iPod starts otherwise. An older iPod that never had the line cannot be told from a new one whose owner put the value back.
- That file is for `ipodvideo`, `ipod6g` and every model without one of its own. `ipod4g`, `ipodcolor` and `ipodmini1g` have their own (scrim160, scrim220, scrim138; bundle-theme.sh:39-47), which the page does not know.
- **On the page (decided 2026-12-26):** a line with such a value is not marked as changed, since the owner did not choose it, and neither is the built-in default. The file outlives an update, so this holds for later builds too. Everything else in the file is marked as changed.

### How the iPod reads a line (settings.c `string_to_cfg`, read 2026-12-26)

The page shows what the iPod uses, for a PodBox that is not newer than the source read. Other firmwares, newer builds and builds with no date are shown as written.

- A choice or on/off setting given a word it does not know is left as it was. Words are compared with their case.
- A whole number is read with `atoi` (0 without digits) and held to its range: `brightness` V 1..32, C 1..63; `idle poweroff` 0..60; `loudness reference` V -60..6, C -60..12.
- Sound settings (`balance`, `bass`, `treble`) are read with `atoi` and not held.
- `volume limit` is read with `atoi`; `system/volume.c` takes the smaller of it and the codec's greatest volume.
- `backlight timeout` takes `off`, `on`, else `atoi`; anything below 0 is never on.
- An empty `database scan paths` line stays empty: `tagcache.c` then scans nothing.
- Volume, bass and treble are whole dB on `ipodvideo`, `ipod4g`, `ipodcolor`, `ipodmini1g` and `erosqnative`; the Classic writes bass and treble in tenths (release.sh TARGETS; the codec headers).

### Older defaults and newer builds on the page

- A value equal to an older default in `FirmwareDefaults`, on a player CrateDigger installs on, is not marked as changed: CrateDigger writes it down when it updates PodBox.
- On a PodBox newer than the source read, a row with no line shows the last default read, and the page says so.

### Note on the Mac app as it is now

PodBoxConfig reads config(.new), default-config.cfg and fixed.cfg, not .resume.cfg(.new). For volume that gives the possibly old copy.

### Other settings an owner may well ask for

| cfg name | Values / on screen | Where | Why |
|---|---|---|---|
| `settings mode` | `standard`, `everything` | Settings > Settings Mode (SL:1233) | says whether the owner can even see the **[E]** rows |
| `idle poweroff` | minutes, 0 = Off; default 5 (was 10 until 2026-12-02); row "Sleep After" since 2026-12-02 on players that can sleep; before, and on the others, "Idle Poweroff" (2nd) | Battery & Power (SL:1244; H:1682) | "when does it sleep?" |
| `eq headphone correction` | a **file name with its ending** (`NAME.txt`; the iPod shows it without), default empty; since 2026-12-03, commit e67d808564 (2nd); row "Headphone Correction" | Sound Settings > Equalizer (SL:1944) | the nearest thing to "which headphone preset" |
| `replaygain preamp` | tenths of dB, -120..120, default 0; row "Pre-amp" | Playback Settings > Replaygain **[E]** (SL:1782; H:189) | explains a library that is quiet or loud |
| `split album artists` | on/off, default off | Library > Music (SL:2594; H:1027) | changes where albums appear |
| `screen colour` | `off`, `night` (Night), `auto` (Auto Night), `mono` (Black and White); default off; since 2026-12-12 | Appearance > Screen Colour (SL:1203) | explains a warm or grey screen |
| `usb mode` | `mass storage`, `charge` (Charge Only), `drive only` (Drive Only); default `mass storage` (usb.h:170; SL:3083) | System > USB | explains an iPod that does not mount |
| `start in screen` | `previous`, `root`, `files`, `db`, `wps`, `menu`; default `root` (Main Menu) | System > Startup/Shutdown (SL:2437) | common question |

### Settings asked about that do not exist

- Gapless: no setting.
- Last.fm / scrobbler: no separate setting; it is the `last.fm` value of `play log`.
- "Automatic database update": not one setting; it is the two tagcache_scan_on_* settings.
- Equalizer preset name: nothing records which EQ preset was loaded.
- Light or dark interface: only the colours themselves (and `dynamic colors background`).
- Resume: no on/off for resuming where you left off.

### Stock Rockbox, RockPod, RockWheel

From apps/settings_list.c in this clone (stock Rockbox as vendored here), the **same cfg name** exists for: volume, volume limit, volume adjustment mode, perceptual volume step count, eq enabled, eq precut, replaygain type, replaygain preamp, crossfade, bass, treble, balance, channels, crossfeed, wps, sbs, fms, lang, foreground color, background color, font, brightness, backlight timeout, backlight timeout plugged, play log, database scan paths, playlist catalog directory, shuffle, repeat, autoresume enable, autoresume next track, resume rewind, idle poweroff, usb mode, start in screen, root menu order.

Same name does **not** mean same values or default: there `play log` is only off/on (apps:2612); `crossfeed` has no `virtual` (apps:1970); `repeat` has `ab` only on builds with A-B repeat (apps:1257); `volume limit` defaults to the codec maximum (apps:1073-1083); `volume adjustment mode` defaults to direct (apps:1422).

Not in that table: theme, dynamic colors (both), database album/artist art, playlist engine, year from folder, featured artists, split album artists, skip ipod games, tagcache_scan_on_eject/startup, settings mode, screen colour, sound profile, loudness (both), hearing correction, dock and car sound, eq headphone correction.

**RockPod and RockWheel: nothing is certain.** Their source is not in this clone.

## Not proven

- Nothing was run or read from a real device; all behaviour is from source. No real config.cfg was compared.
- Every RockPod / RockWheel name.
- That `bass`/`treble` on the Classic are written as tenths rests on the codec table (cs42l55.h:29-30: one decimal, step 15) and the codec driver; no written file was seen.
- "About 1.5 s" is the code's delay (firmware/storage.c:179, HZ*3/2) checked on the storage thread's tick; real timing depends on the disk.
- Whether a build for one of these iPods can be configured with other compile switches than the headers give (dock sound, loudness range).
- Themes other than the shipped scrim one may set any theme-owned value; the "shipped theme" column says nothing about them.
