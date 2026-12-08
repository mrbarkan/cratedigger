# Quality column and smart crates (2.4) — Design

**Date:** 2026-12-07
**Branch:** `feat/smart-crates`, from `v2.4` (beta line)
**Builds on:** `2026-09-02-phase-2-3-smart-crates-health-design.md` (Parts A and
B) and the plan `plans/2026-09-02-phase-2-smart-crates.md`. Where this document
and those disagree, this one wins.

## Why

The owner wants to see the library by audio quality: which albums are held in
higher quality, which in lower. Asked for "something simple, straight in the
browser", then for smart crates: a crate made from rules over genre, play
count, sample rate, average bitrate, format.

## Approaches considered

1. **A Quality browser column** (chosen, built first). One new facet beside
   Format, with fixed tiers. Small, and the view picker, selection and search
   carry over.
2. **Raw Bitrate and Sample Rate columns.** Precise, but a long list of
   numbers the owner would have to interpret. Not built.
3. **A quality badge or sort on album rows.** New UI on the 14k-row lists and
   it does not filter. Not built.
4. **Smart crates** (chosen, built second, pulled forward from v3). Saved,
   named, combinable questions. The September design, amended below.

The owner picked both 1 and 4. The amendments below are the builder's calls,
made after the owner said to go ahead without further questions.

## Part 1: the Quality column

- `AudioTrack.bitDepth: Int?`, recorded by the scan (ffprobe
  `bits_per_raw_sample`, else `bits_per_sample`; AVFoundation
  `mBitsPerChannel`). Nil for lossy audio and for every track scanned before
  this build, until rescanned.
- Core `AudioQuality`, best first: Hi-Res Lossless (lossless above 48 kHz or
  above 16 bit, or DSD), Lossless, Lossy · High (256 kbps and up), Lossy ·
  Standard (160 to 255), Lossy · Low (under 160), Unknown Quality.
- `BrowserFacet.quality`, rows best-first by default. An album with mixed
  files appears under each tier it has tracks in.

## Part 2: smart crates, amendments to the September design

### Left out (they belong to the health panel, still v3)

- The `fileExists` and `isDuplicate` flag fields, `RuleContext.Requirements`,
  the missing-path and duplicate lookups, and the "deferred" freshness tier.
  Every rule here is cheap, so every count is live. `hasArtwork` stays.
- Part C (HEALTH screen) entirely.

### Added fields

| Kind | Field | Notes |
|---|---|---|
| number | bit depth | `AudioTrack.bitDepth`; absent when nil |
| number | disc number | if the track carries one |
| choice | quality | `AudioQuality`; value stored as its raw value |

`format` stays a choice field. Its menu is the distinct formats the library
holds, plus whatever value the rule already names.

### Scope: tracks or albums

`SmartCrate.scope: Scope` with `.tracks` (default; a file without the key
decodes as `.tracks`, and the key is written only for `.albums`) and
`.albums`.

In album scope the unit is an album as the browser groups it
(`OutputPathPlanner.albumFolderKeys(for:)`, the reconciled key), and a matched
album contributes **all** its tracks. A rule reads the album like this:

- **Number fields:** the average over the album's tracks that have a value;
  absent when none has one. (Average bitrate, average plays per track,
  average rating.)
- **Date fields:** the latest value among the tracks; absent when none.
- **Text, choice and flag fields:** the rule is asked of each track, and the
  album matches when more than half of its tracks match. One stray tag does
  not decide an album either way.

The match mode (`all` / `any`) then combines the per-rule album answers
exactly as it combines per-track answers.

### Limit

`SmartCrate.limit: Limit?`, written only when set:

```swift
public struct Limit: Codable, Sendable, Equatable {
    public var count: Int            // clamped to 1...
    public var by: RuleField         // number or date fields only
    public var descending: Bool      // true = highest / most recent first
}
```

"The 50 most played tracks" is: any rule set, limit 50 by play count,
descending. Units (tracks, or albums in album scope) that matched are ordered
by the field, absent values last whichever way it sorts, ties broken by file
path (for an album, its first track's path) so the result is stable; the first
`count` are kept. `members` still returns tracks in the input order.

A limit with an empty rule list still matches nothing: a limit narrows a rule
set, it does not replace one. The editor says so. (To get "top 50 of
everything" the owner adds a rule that is always true, such as play count is
at least 1.)

### Storage, as today's library needs it

- `<name>.cdsmart` in the Crates Index Folder, pretty-printed, key-sorted.
- The extension joins `LibraryIndexFiles`, so Move Index and the offline copy
  carry it.
- Create, edit, rename and delete each start with
  `guard !refuseWhileLibraryDisconnected()`. Browsing a smart crate while
  disconnected works from the offline copy.
- A smart crate may not take the name of an ordinary crate or another smart
  crate (compared case- and diacritic-folded); names are sanitised the way
  crate names already are.

### The source

- `LibrarySource.smartCrate(name:)`. It is part of the local library for
  search (`keepsSearch`), gets its own saved browser view key, and its tracks
  come from the whole local library (every track in the track store), not
  from the crate being browsed.
- It is read-only as a container: no drop onto it, no "Remove from Crate", no
  import into it. Everything that acts on tracks (play, queue, convert, send
  to device, edit tags, add to an ordinary crate) works unchanged.
- It recomputes when it is selected, when the local library changes, when it
  is edited, and when listening data changes while it is the shown source
  (coalesced; never per time tick).
- Empty state (`BrowserEmptyKind`): "No records match this crate's rules",
  with a key that opens the editor.
- Sidebar: same section as crates, alphabetical with them, a small glyph as
  the only tell, live count, live search match count.

### The editor

An AppKit sheet presented from the root (`LibraryPresentations`), so the
compact player shows it. Name, scope switch (Tracks / Albums), match mode
(All / Any), rule rows (field, operator, value), add and remove, the optional
limit row, and a live count ("412 tracks" or "38 albums · 412 tracks").
Reached from File ▸ New Smart Crate…, the sidebar's add menu, and a smart
crate row's context menu (Edit Rules…, Rename, Delete). The menu command is
classified in `CompactCommandPolicy`.

## Non-goals (unchanged from September unless listed above)

No nested groups; no crate membership as a field; no rules over remote, CD,
playlist or device sources; no live folder watching; no automatic fixing.

## Testing

Core: every field and operator, both match modes, both scopes, the limit
(order, ties, absent last), absence versus zero, decode of a file with no
scope and no limit, store round trip. App: what is a decidable value goes in
Core with a test; the wiring is checked in the running app against a scratch
library.

## As built (2026-12-07)

Where the build differs from the text above, the build is right:

- **Absent values satisfy the negations** ("is not", "does not contain", "not
  in the last N days"), so "genre is not Jazz" includes untagged tracks.
- **Album scope, number "is" and "is not"** go by the majority of the album's
  tracks, not the average; orderings and the limit keep the average.
- **The library a rule is asked of** is what All Records shows (the
  de-duplicated union of the crates), not every record in the track store.
- **"Is not empty"** was added for number and date fields.
- **Sample rate** is stored and compared in Hz; the editor reads a value under
  1000 as kHz and grouping separators as grouping.
- **Bit depth backfill**: tracks scanned before this build get their bit depth
  from a quiet background pass, so the Hi-Res tier and bit depth rules work on
  an existing library without a rescan.
- **Saved browser views** now decode entry by entry.
- A new smart crate can be made when no Crates Index Folder was ever chosen
  (it lands in the same fallback folder as ordinary crates).
