# Facts for the firmware guide

**No longer in the app since 2.4.1 beta 5.** The guide and the comparison were taken out; see `2026-12-31-firmware-page-quitanda-design.md`.

Read on 2026-12-25 from the four projects' own pages, for `2026-12-25-device-pages-design.md`. They are the projects' claims; none was tried on an iPod. Read each line against its page again before it goes into the app.

**Read again on 2026-12-26**, every page named here, for `FirmwareGuide` in Core, which holds the words the app shows. What changed is corrected below and listed under "Corrected on 2026-12-26".

**What is a firmware.** A firmware is the software that runs the iPod itself: the menus, the music player and everything you see on its screen. It lives in a folder on the iPod and is started by a small starter program (the Rockbox bootloader), leaving your music files and Apple's own software in place. You can still start Apple's software by sliding the Hold switch on while the iPod starts up, but each firmware has its own settings and builds or reads its own music list, so things can look different after switching.

## PodBox

A reworked version of Rockbox that puts album covers and artist photos all through the menus and adds many listening extras.

**Good at**

- Covers and artist photos beside lists, with colours that follow what is playing
- Radio-style stations, mood playlists and a yearly listening report made on the iPod
- Audiobooks and podcasts remember where you stopped
- Lyrics that follow the song, plus pages about artists and albums
- Its own games, and video with posters and resume

**Good to know**

- The usual Rockbox plugins and games are gone; it has its own instead
- The first start builds the music library and artwork, which is slow, especially on the iPod Video
- Most videos must be converted before they play
- The tools that speed up its first start are for Windows only (the one that fetches covers and lyrics also runs on a Mac)

Models: iPod Video (5th and 5.5th generation), iPod Classic (6th and 7th), iPod photo and color, greyscale iPod 4G, iPod mini (1st generation). Also the HiFi Walker H2 and related players, with limited testing.  
Version: Latest build (rolling, no version number; built from commit a12e865), 2026-12-25, still so on 2026-12-26  
Size for the iPod Video: About 24.8 MB (without the Windows tools); 26.8 MB with them  
Page: https://github.com/anthonyfletcher/podbox

Sources: https://github.com/anthonyfletcher/podbox, https://github.com/anthonyfletcher/podbox/releases/tag/latest, https://github.com/anthonyfletcher/podbox/blob/master/docs/podbox/ipod-install-guide.md

## RockPod

A version of Rockbox for the iPod Video and iPod Classic with a nicer Cover Flow and colours taken from the album art.

**Good at**

- Flip through albums in a Cover Flow like Apple's
- Screen colours change to match the cover of the song playing
- Keeps all the standard Rockbox menu items
- Themed menus redraw more cleanly and track names lose the leading numbers

**Good to know**

- Its headline digital audio output through the dock works only on the iPod Classic, not the iPod Video
- Its battery and flash-storage improvements are also iPod Classic only
- The Rockbox starter program (bootloader) has to be on the iPod first

Models: iPod Video (5th and 5.5th generation) and iPod Classic (6th and 7th)  
Version: v5.5, 2026-08-01  
Size for the iPod Video: About 18.8 MB  
Page: https://github.com/nuxcodes/rockpod

Sources: https://github.com/nuxcodes/rockpod, https://github.com/nuxcodes/rockpod/releases/tag/v5.5

## RockWheel

A Rockbox-based firmware that looks and works like Apple's own iPod menus and can still be synced with Finder or iTunes.

**Good at**

- Menus and click wheel that feel like the original iPod
- Sync with Finder or iTunes, or drag music folders onto the iPod
- Cover Flow, and large lyrics that follow the song (word by word only when the lyrics have word timings)
- Plays the films, TV shows and music videos synced with Finder or iTunes, on the iPod Video and Classic (since 3.1.0)
- Smart playlists, automatic mixes and a listening history on the iPod
- Every theme has a dark version

**Good to know**

- Videos copied by hand do not appear in it, and it plays H.264 Baseline up to 640x480 only; for the rest you start Apple's software
- Playlists you make on the iPod are not copied back to Finder or iTunes
- Covers for music you drag on yourself may need converting with the RockWheel computer app
- The maker tested the iPod Video on a 30 GB model with a flash card, not on 60 or 80 GB models, and videos not on a 5th generation one
- About 230 MB of free space needed on an iPod Video

Models: iPod Video (5th and 5.5th generation), iPod Photo and colour-screen 4th generation, iPod Classic (beta)  
Version: 3.1.0, 2026-12-26  
Size for the iPod Video: About 75.2 MB  
Page: https://github.com/ssarkisy/RockWheel

Sources: https://github.com/ssarkisy/RockWheel, https://github.com/ssarkisy/RockWheel/releases/tag/v3.1.0, https://github.com/ssarkisy/RockWheel/blob/main/docs/advanced.md

## Rockbox

The original free replacement software for music players, which the other three are built on, developed since 2001.

**Good at**

- Plays a very wide range of music file types, including FLAC
- Detailed sound controls: 10-band equalizer, crossfeed, volume levelling and gapless playback
- Make your own themes or use ones other people have shared
- Many games and small apps
- Menus in many languages, and they can be spoken aloud

**Good to know**

- Video is limited to MPEG-1 and MPEG-2 files and performs very badly on the iPod Video compared with Apple's software
- Official releases are far apart: 4.0 came more than five years after the one before
- Songs with no Album Artist tag no longer get one filled in from the artist

Models: iPod 1st to 6th generation (including iPod Video and Classic), iPod mini, iPod nano 1st and 2nd generation, and many non-Apple players  
Version: 4.0, 2025-04-01  
Size for the iPod Video: Not confirmed  
Page: https://www.rockbox.org/

Sources: https://www.rockbox.org/, https://www.rockbox.org/download/, https://www.rockbox.org/wiki/ReleaseNotes400, https://www.rockbox.org/wiki/WhyRockbox, https://www.rockbox.org/wiki/PluginMpegplayer, https://www.rockbox.org/wiki/DataBase

## Compare

| | PodBox | RockPod | RockWheel | Rockbox |
|---|---|---|---|---|
| look | Art-rich, colours follow covers | Cover Flow, colours follow covers | Like Apple's menus | Depends on the theme |
| music library (from tags or folders) | Own library; tags, art from folders | Rockbox's Database | Finder/iTunes sync, or file tags | Tags database, or browse folders |
| cover art | Yes, in lists and carousel | Yes | Yes, with Cover Flow | Yes, theme and PictureFlow |
| artist pictures | Yes, you supply or fetch | Not stated | Not stated | Not stated |
| video | Yes, H.264/MPEG-4 up to 640x480 | Not stated | Yes, H.264 up to 640x480, synced only | MPEG-1/2 only, poor here |
| playlists | Saved, automatic, radio, moods | Not stated | Synced, regular, smart, mixes | Yes, including On-The-Go |
| play counts or log | Yes, with yearly report | Not stated | Yes, history and Last.fm | Yes, database and Last.fm log |
| themes | Two built in, four more | Two in the project (Adwaitapod, Themify 2) | Five own, light and dark | Yes, many shared |
| games and extras | Arcade games, books, lyrics | Not stated | 5 games, 8 optional; photos | Many games and apps |
| sound (EQ and such) | 10-band EQ, virtual speakers | Rockbox EQ and crossfeed | 10-band EQ and effects | 10-band parametric EQ, crossfeed |
| updates (how often) | Rolling builds; frequency not stated | Many in March 2026; latest August | Several a month since November 2026 | Rare releases; daily dev builds |
| based on | Rockbox and RockPod | Rockbox | Rockbox | Original project |

## Unsure

- Official Rockbox 4.0 download size for the iPod Video was not confirmed. download.rockbox.org's robots.txt disallows all automated visitors; its top-level file index was fetched once before that was read, and nothing further was fetched from it.
- RockPod: the README names the Database screen and does not say how it is built, so the app does not say "from tags".
- RockPod: artist pictures, video, playlists, play counts, games and the full list of sound features are not stated. It probably inherits Rockbox's, but that was not confirmed.
- Rockbox wiki pages are old in places (the video and Last.fm pages are not dated to 4.0). The feature table in WhyRockbox may lag behind the current release.
- PodBox has no version number and its build is replaced often, so the date and size will change; update frequency is not stated by the project.
- The statement that Hold starts Apple's software is from the PodBox and RockWheel documents (both for a Rockbox-style bootloader); it was not confirmed separately on RockPod or official Rockbox pages. With PodBox's own bootloader it is Menu instead of Hold.
- RockWheel's advanced guide gives copying the zip onto an iPod Video that already starts Rockbox as its way to install by hand on Windows (read 2026-12-26). It does not say what, if anything, is missing then.
- The Rockbox wiki has a page ReleaseNotes410 since 2026-12-25; the download page still gives 4.0 as the newest release on 2026-12-26.
- None of these facts were tried on a real iPod; they are the projects' own claims.

## Corrected on 2026-12-26

- **RockWheel plays video now** (3.1.0, out on 2026-12-26): "does not play video" and "No" in the comparison were wrong from that day. Its version, date and size changed too.
- RockWheel's lyrics light up word by word only when they have word timings; reworded.
- PodBox's own credits name RockPod as the starting point of its app layer: "based on" now says both.
- PodBox's "tools for a computer are Windows only" is true of the three that speed up the first start, not of the one that fetches covers and lyrics; narrowed.
- RockPod's library "from tags" is not on its page; dropped. The two themes are in the project, only one of them as a file of the newest release; reworded.
- "Trying one adds a starter program": CrateDigger does not add it, so the sentence is gone.
- Left out of the app, though true: Rockbox's Last.fm log and RockWheel's Last.fm (needs its own app), as the comparison has room for one claim from one page in a cell.

## Second check, 2026-12-26

Someone who did not write the guide read all 91 of its claims against the pages. 64 held; the rest were reworded in `FirmwareGuide.swift`, which counts where it differs from the text above. What changed:

- PodBox and RockWheel play video on the iPod Video and Classic only. PodBox's games do not run on the iPod mini, and its four extra themes are for the Video and Classic.
- PodBox needs Rockbox's starter program first, as RockPod does. Its moods need a long analysis on the iPod.
- RockPod has Rockbox's playlists: its page says all standard menu items are there.
- Rockbox's page calls video very bad on players with a video chip, such as the iPod Video, not on all. Its "6g" is the Classic. It says 4.0 came five years after the last release, not that releases are rare.
- RockWheel's lyrics need timed ones. Copy protected songs and videos do not play in it.
- "You can have several" is true of CrateDigger's own folders, and now says so.

Watch before release: Rockbox's wiki had a page for 4.1 release notes in the making, and RockWheel 3.1.0 came out on the day of this check.
