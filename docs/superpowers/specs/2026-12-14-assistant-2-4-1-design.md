# Library assistant, 2.4.1: themes, album art, artist photos

Status: plan, not started. Three questions for the owner are at the end; the
tasks below assume the recommended answers.

2.4.0 RC 3 (build 128) gave Claude sample rate, bit depth, bitrate and the
quality tier. Playlists (`create_playlist`) and YouTube streams
(`add_streams`) already work. This release adds the three things Claude
cannot do yet. Each follows the rules the owner settled for the assistant
(`2026-10-17-llm-library-assistant-design.md`): tracks by ID only, no path
leaves the Mac, nothing written into a file until the owner has looked at it
in CrateDigger, and every change undoable.

Where it ships: after 2.4.0 GA, the next press on `v2.4` (still
`BETA_BRANCH`) is 2.4.1 beta 1. The 2.5 line (new theme, random album,
Stock iPod) is cut from `main` separately and is not affected.

## 1. Themes: `propose_theme`

Claude describes a look; CrateDigger opens it as an unsaved draft in the
theme editor. Nothing is saved or applied until the owner keeps it.

- Arguments: `name`, `palette` (2 to 6 `#RRGGBB`), optional `contrast`
  (`soft`, `standard`, `high`), optional `base` (`light`, `dark`), optional
  `summary`.
- Core: build a `ThemeDefinition` from a `SimpleThemeRecipe` (the same
  recipe Simple mode uses, so the result is a theme the Simple editor can
  keep editing), sanitised the way third-party recipes already are.
- App: open the editor (`MainWindowController.openThemeEditor`) on that draft
  in Simple mode. If the editor already holds unsaved changes, refuse with a
  message for Claude rather than replace them.
- Undo: nothing to undo until the owner saves; a saved theme is the owner's
  own. Not journalled.
- Read side: `list_themes` (built-in and the owner's, with names and which is
  current), so Claude can riff on an existing one.
- Tests: recipe to definition (palette clamped, bad hex refused, name slug
  unique), schema lists every field.

## 2. Album art: `find_album_art`

Claude names an album (by track IDs from `list_albums`); CrateDigger runs its
own artwork search for it and **stages** what it finds. The owner reviews and
saves in the album's artwork panel, which already shows "unsaved artwork"
for a staged session (`ArtworkStaging`).

- Arguments: `track_ids` (one album), optional `release_mbid` when Claude
  knows the MusicBrainz release, optional `roles` (`front` only, or front
  plus back and booklet).
- Search: the existing `RemoteArtworkService` sources (iTunes, Deezer, Cover
  Art Archive, Discogs), with every MusicBrainz call on the shared gate in
  the **foreground** lane. CrateDigger fetches only from those hosts; Claude
  never hands it a URL to download (see question 1).
- Result: staged files plus roles in the staging sidecar; the tool returns
  how many images were staged and from which source. Nothing is written into
  the album folder or embedded in a file until the owner presses SAVE.
- Refuses while the library is disconnected (`refuseWhileLibraryDisconnected`)
  and for an album whose tracks are not all in one album folder.
- Batch: up to 20 albums a call, each its own staging session; the summary
  lists albums found, nothing found, and failed (a failure is never reported
  as "nothing found").
- Undo: `undo_last_change` clears the staging sessions the call created,
  unless the owner has touched them since.
- Read side: `list_albums` gains `artwork` (`embedded`, `folder_image`,
  `none`) and pixel size, and a `missing_artwork` filter, so "find covers
  for every album without one" is two calls.
- Tests: staging plan per album, sources limited to the known hosts, a
  failed source never becomes "not found", undo leaves a touched session.

## 3. Artist photos: `suggest_artist_photo`

Claude points CrateDigger at an artist; CrateDigger looks for photos from its
own sources and keeps them as **candidates** on the artist page. The owner
picks. The default photo, and so what an iPod gets, changes only by the
owner's hand.

- Arguments: `artist` (name as the library spells it), optional
  `musicbrainz_id` when Claude knows which act it is.
- With an id: treated as a hint, not a confirmation. It is shown on the
  artist page as "Claude suggests this is …" next to the existing "Is this
  them?" answer; confirming stays an owner action. (Writing it straight in
  would let a namesake through, which artist profiles exist to prevent.)
- Without one: runs Look Up Again (`lookUpArtistAgain`) for that artist, in
  the foreground, and returns what the lookup found.
- Never sets `defaultPickedByOwner`, never clears `noPhoto` or `notOnIPod`,
  and goes through `withArtistProfileStore` like every other writer.
- Read side: `artist_info` returns an artist's profile as the page shows it
  (identity state, facts, whether it has a photo), so Claude can say which
  artists still need one.
- Undo: removes the candidates and the hint the call added.
- Tests: owner fields untouched, candidates only, id is a hint.

## Smaller items

- **Bit depth gap.** Lossless tracks scanned before bit depth was recorded
  fail a `min_bit_depth` filter. Say so in the tool result (a count of
  tracks with no depth) so Claude can tell the owner, rather than silently
  leaving albums out.
- **Smart crates.** `create_smart_crate` with a rule (genre, year range,
  quality, sample rate, plays). Cheaper than filing hundreds of tracks, and
  it stays up to date. Optional for 2.4.1.

## Order of work

1. `propose_theme` and `list_themes` (smallest; touches no library data).
2. `list_albums` artwork fields, then `find_album_art`.
3. `artist_info`, then `suggest_artist_photo`.
4. Bit depth note; smart crates if time allows.

Each step: Core logic and tests first, then the app wiring, then a check from
Claude Desktop against a scratch library (`CRATEDIGGER_CRATES_DIR`).

## Questions for the owner

1. **Where album art comes from.** Recommended: CrateDigger's own sources
   only. The alternative, letting Claude pass an image URL, finds more but
   has CrateDigger download from any address Claude names.
2. **Announce it?** The assistant has shipped unannounced so far. 2.4.1 could
   be where it gets a CHANGELOG entry, or it stays hidden in Settings ▸
   Advanced.
3. **Smart crates in 2.4.1** or later?
