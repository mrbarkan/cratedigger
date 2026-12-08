#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// One rule against one track, then whole crates: match modes, album scope
/// and the limit. The cases worth care are a missing value, an empty string,
/// and a zero that must not read as absent.
final class SmartCrateEvaluatorTests: XCTestCase {

    // MARK: - Fixtures

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    static func track(
        path: String = "/music/air/moon safari/01 la femme.flac",
        title: String = "La Femme d'Argent",
        artist: String = "Air",
        album: String = "Moon Safari",
        format: String? = "FLAC",
        albumArtist: String? = "Air",
        genre: String? = "Electronic",
        comment: String? = nil,
        year: Int? = 1998,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        duration: Double = 0,
        kbps: Int? = nil,
        rate: Int? = nil,
        depth: Int? = nil,
        artworkHash: String? = nil
    ) -> LoadedTrack {
        LoadedTrack(
            track: AudioTrack(fileURL: URL(fileURLWithPath: path), title: title, artist: artist, album: album,
                              durationSeconds: duration, formatName: format, bitrateKbps: kbps,
                              sampleRateHz: rate, bitDepth: depth, year: year, trackNumber: trackNumber,
                              discNumber: discNumber, artworkHash: artworkHash),
            metadata: ConversionMetadata(title: title, artist: artist, albumArtist: albumArtist, album: album,
                                         trackNumber: trackNumber, discNumber: discNumber, year: year,
                                         genre: genre, comment: comment)
        )
    }

    private func matches(_ track: LoadedTrack, _ field: RuleField, _ op: RuleOperator,
                         _ value: RuleValue = .blank, context: RuleContext = RuleContext()) -> Bool {
        SmartCrateEvaluator.matches(track, rule: SmartRule(field, op, value), context: context)
    }

    private func context(_ records: [(LoadedTrack, ListeningStats)] = [],
                         covered: Set<UUID> = []) -> RuleContext {
        var stats: [String: ListeningStats] = [:]
        for (track, record) in records { stats[ListeningStore.key(for: track.track.fileURL)] = record }
        return RuleContext(statsByPath: stats, coveredTrackIDs: covered, now: Self.now, calendar: Self.utc)
    }

    private func stats(plays: Int = 0, skips: Int = 0, lastPlayed: Date? = nil,
                       added: Date = Date(timeIntervalSince1970: 0), rating: Int = 0) -> ListeningStats {
        ListeningStats(playCount: plays, skipCount: skips, lastPlayed: lastPlayed, dateAdded: added, rating: rating)
    }

    private func titles(_ crate: SmartCrate, in tracks: [LoadedTrack],
                        context: RuleContext = RuleContext(), albums: SmartCrateAlbums? = nil) -> [String] {
        SmartCrateEvaluator.members(of: crate, in: tracks, context: context, albums: albums).map(\.track.title)
    }

    // MARK: - Text

    func testTextComparesCaseAndDiacriticInsensitively() {
        let track = Self.track(title: "Jóga", artist: "Björk")
        XCTAssertTrue(matches(track, .artist, .equals, .text("bjork")))
        XCTAssertTrue(matches(track, .artist, .equals, .text("  BJÖRK ")), "the rule's value is trimmed")
        XCTAssertTrue(matches(track, .title, .contains, .text("JOG")))
        XCTAssertFalse(matches(track, .artist, .equals, .text("Portishead")))
    }

    func testTextOperators() {
        let track = Self.track()
        XCTAssertTrue(matches(track, .album, .beginsWith, .text("moon")))
        XCTAssertFalse(matches(track, .album, .beginsWith, .text("safari")))
        XCTAssertTrue(matches(track, .album, .endsWith, .text("Safari")))
        XCTAssertTrue(matches(track, .album, .doesNotContain, .text("Talkie")))
        XCTAssertFalse(matches(track, .album, .doesNotContain, .text("moon")))
        XCTAssertTrue(matches(track, .artist, .notEquals, .text("Portishead")))
        XCTAssertFalse(matches(track, .artist, .notEquals, .text("AIR")))
        XCTAssertFalse(matches(track, .album, .equals, .text("Moon")), "is means the whole value")
    }

    func testPathReadsTheWholeFilePath() {
        let track = Self.track()
        XCTAssertTrue(matches(track, .path, .contains, .text("moon safari")))
        XCTAssertTrue(matches(track, .path, .endsWith, .text(".FLAC")))
    }

    /// An absent tag and a blank tag are the same answer to "is empty". They
    /// fail every positive comparison and satisfy the negations: a track with
    /// no comment does not contain "rip".
    func testEmptyTextIsEmptyWhetherAbsentOrBlank() {
        let noComment = Self.track(comment: nil)
        let blankComment = Self.track(comment: "   ")
        XCTAssertTrue(matches(noComment, .comment, .isEmpty))
        XCTAssertTrue(matches(blankComment, .comment, .isEmpty))
        XCTAssertFalse(matches(noComment, .comment, .isNotEmpty))
        XCTAssertFalse(matches(noComment, .comment, .contains, .text("rip")))
        XCTAssertFalse(matches(noComment, .comment, .equals, .text("rip")))
        XCTAssertFalse(matches(noComment, .comment, .beginsWith, .text("rip")))
        XCTAssertFalse(matches(noComment, .comment, .endsWith, .text("rip")))
        XCTAssertTrue(matches(noComment, .comment, .doesNotContain, .text("rip")))
        XCTAssertTrue(matches(noComment, .comment, .notEquals, .text("rip")))
        XCTAssertTrue(matches(blankComment, .comment, .notEquals, .text("rip")), "blank is absent")
        XCTAssertTrue(matches(Self.track(), .title, .isNotEmpty))
    }

    func testAlbumArtistFallsBackToArtist() {
        XCTAssertTrue(matches(Self.track(albumArtist: nil), .albumArtist, .equals, .text("Air")))
        XCTAssertTrue(matches(Self.track(albumArtist: "Various Artists"), .albumArtist, .beginsWith, .text("various")))
    }

    /// The browser's genre column decodes a numeric tag before showing it, so
    /// a rule has to see the same word the column shows.
    func testGenreIsDecodedTheWayTheBrowserDecodesIt() {
        XCTAssertTrue(matches(Self.track(genre: "17"), .genre, .equals, .text("Rock")))
        XCTAssertTrue(matches(Self.track(genre: "(17)"), .genre, .equals, .text("rock")))
        XCTAssertFalse(matches(Self.track(genre: "17"), .genre, .equals, .text("17")))
        XCTAssertTrue(matches(Self.track(genre: nil), .genre, .isEmpty))
        XCTAssertTrue(matches(Self.track(genre: " "), .genre, .isEmpty))
    }

    // MARK: - Choice

    func testFormatIsTheBrowsersFormatColumn() {
        XCTAssertTrue(matches(Self.track(format: "FLAC"), .format, .equals, .text("flac")))
        XCTAssertTrue(matches(Self.track(format: "FLAC"), .format, .notEquals, .text("MP3")))
        XCTAssertFalse(matches(Self.track(format: "FLAC"), .format, .equals, .text("FLA")))
        // No recorded name: the extension stands in, as it does in the column.
        XCTAssertTrue(matches(Self.track(path: "/m/a.mp3", format: nil), .format, .equals, .text("MP3")))
    }

    func testQualityComparesTheTiersRawValue() {
        let hiRes = Self.track(format: "FLAC", rate: 96_000, depth: 24)
        let cd = Self.track(format: "FLAC", rate: 44_100, depth: 16)
        let low = Self.track(path: "/m/a.mp3", format: "MP3", kbps: 128)
        XCTAssertTrue(matches(hiRes, .quality, .equals, .text(AudioQuality.hiRes.rawValue)))
        XCTAssertTrue(matches(cd, .quality, .equals, .text("lossless")))
        XCTAssertTrue(matches(cd, .quality, .notEquals, .text("hiRes")))
        XCTAssertTrue(matches(low, .quality, .equals, .text("lossyLow")))
        XCTAssertFalse(matches(low, .quality, .equals, .text("Lossy · Low")), "the value is the raw value, not the title")
    }

    func testFormatChoicesAreTheLibrarysFormatsPlusTheRulesOwn() {
        let tracks = [
            Self.track(path: "/m/1.flac", format: "FLAC"),
            Self.track(path: "/m/2.flac", format: "flac"),
            Self.track(path: "/m/3.mp3", format: nil),
            Self.track(path: "/m/4.m4a", format: "AAC"),
        ]
        XCTAssertEqual(SmartCrateEvaluator.formatChoices(in: tracks).map(\.value), ["AAC", "FLAC", "MP3"])
        XCTAssertEqual(SmartCrateEvaluator.formatChoices(in: tracks, including: "OPUS").map(\.value),
                       ["AAC", "FLAC", "MP3", "OPUS"])
        XCTAssertEqual(SmartCrateEvaluator.formatChoices(in: tracks, including: "mp3").map(\.value),
                       ["AAC", "FLAC", "MP3"])
    }

    /// A rule whose value is the wrong shape for its field is a corrupt file,
    /// not a crash.
    func testAMalformedRuleMatchesNothing() {
        XCTAssertFalse(matches(Self.track(), .artist, .equals, .number(4)))
        XCTAssertFalse(matches(Self.track(), .artist, .contains, .text("")))
        XCTAssertFalse(matches(Self.track(), .artist, .isAtLeast, .text("Air")))
        XCTAssertFalse(matches(Self.track(), .year, .equals, .text("1998")))
        XCTAssertFalse(matches(Self.track(), .hasArtwork, .equals, .text("yes")))
    }

    // MARK: - Numbers

    func testNumberOperators() {
        let track = Self.track(year: 1998)
        XCTAssertTrue(matches(track, .year, .equals, .number(1998)))
        XCTAssertTrue(matches(track, .year, .isAtLeast, .number(1990)))
        XCTAssertTrue(matches(track, .year, .isAtMost, .number(1998)))
        XCTAssertFalse(matches(track, .year, .isAtLeast, .number(1999)))
        XCTAssertTrue(matches(track, .year, .notEquals, .number(1972)))
        XCTAssertTrue(matches(track, .year, .isNotEmpty))
    }

    /// A track with no year must not match `year is 0`, and must match
    /// `year is empty`.
    func testMissingYearIsEmptyNotZero() {
        let track = Self.track(year: nil)
        XCTAssertTrue(matches(track, .year, .isEmpty))
        XCTAssertFalse(matches(track, .year, .isNotEmpty))
        XCTAssertFalse(matches(track, .year, .equals, .number(0)))
        XCTAssertFalse(matches(track, .year, .isAtMost, .number(2030)))
        XCTAssertFalse(matches(track, .year, .isAtLeast, .number(0)))
        XCTAssertTrue(matches(track, .year, .notEquals, .number(1998)), "no year is not 1998")
    }

    /// "Genre is not Jazz" includes the untagged, and so does a choice field's
    /// "is not" (quality always has a value, so genre stands in for the text
    /// path both kinds share).
    func testAnAbsentValueSatisfiesIsNot() {
        let untagged = Self.track(genre: nil)
        XCTAssertTrue(matches(untagged, .genre, .notEquals, .text("Jazz")))
        XCTAssertFalse(matches(untagged, .genre, .equals, .text("Jazz")))
        XCTAssertFalse(matches(Self.track(genre: "Jazz"), .genre, .notEquals, .text("jazz")))

        let noFormat = Self.track(path: "/music/loose/untitled", format: nil)
        XCTAssertTrue(matches(noFormat, .format, .notEquals, .text("FLAC")))
        XCTAssertFalse(matches(noFormat, .format, .equals, .text("FLAC")))

        let track = Self.track()
        let unrated = context([(track, stats(rating: 0))])
        XCTAssertTrue(matches(track, .rating, .notEquals, .number(5), context: unrated), "unrated is not five stars")
        XCTAssertFalse(matches(track, .rating, .isAtMost, .number(5), context: unrated))
    }

    func testSpecsReadOffTheTrack() {
        let track = Self.track(path: "/m/1.flac", trackNumber: 3, discNumber: 2,
                               duration: 245, kbps: 912, rate: 96_000, depth: 24)
        XCTAssertTrue(matches(track, .bitrate, .isAtLeast, .number(900)))
        XCTAssertTrue(matches(track, .sampleRate, .equals, .number(96_000)), "sample rate is in Hz")
        XCTAssertTrue(matches(track, .bitDepth, .equals, .number(24)))
        XCTAssertTrue(matches(track, .duration, .isAtLeast, .number(240)), "duration is in seconds")
        XCTAssertTrue(matches(track, .trackNumber, .equals, .number(3)))
        XCTAssertTrue(matches(track, .discNumber, .isAtLeast, .number(2)))

        let bare = Self.track(path: "/m/2.mp3")
        for field in [RuleField.bitrate, .sampleRate, .bitDepth, .duration, .trackNumber, .discNumber] {
            XCTAssertTrue(matches(bare, field, .isEmpty), "\(field)")
            XCTAssertFalse(matches(bare, field, .isAtMost, .number(1_000_000)), "\(field)")
        }
    }

    /// Rating stores unrated as zero, so this one field maps zero to absent.
    /// Nothing else does: a play count of zero is a real zero.
    func testUnratedIsEmptyButZeroPlaysIsZero() {
        let track = Self.track()
        let unrated = context([(track, stats(plays: 0, rating: 0))])
        XCTAssertTrue(matches(track, .rating, .isEmpty, context: unrated))
        XCTAssertFalse(matches(track, .rating, .isAtMost, .number(3), context: unrated))
        XCTAssertFalse(matches(track, .rating, .equals, .number(0), context: unrated))

        XCTAssertFalse(matches(track, .playCount, .isEmpty, context: unrated), "zero plays is a count, not an absence")
        XCTAssertTrue(matches(track, .playCount, .equals, .number(0), context: unrated))
        XCTAssertTrue(matches(track, .skipCount, .isAtMost, .number(0), context: unrated))

        let rated = context([(track, stats(plays: 7, skips: 2, rating: 4))])
        XCTAssertTrue(matches(track, .rating, .isAtLeast, .number(4), context: rated))
        XCTAssertTrue(matches(track, .rating, .isNotEmpty, context: rated))
        XCTAssertTrue(matches(track, .playCount, .isAtLeast, .number(7), context: rated))
        XCTAssertTrue(matches(track, .skipCount, .equals, .number(2), context: rated))
    }

    /// A track the listening store has never heard of was played zero times,
    /// which is what "play count is 0" asks. It still has no rating and no
    /// dates.
    func testATrackWithNoListeningRecordWasPlayedZeroTimes() {
        let track = Self.track()
        let empty = context()
        XCTAssertTrue(matches(track, .playCount, .equals, .number(0), context: empty))
        XCTAssertTrue(matches(track, .skipCount, .equals, .number(0), context: empty))
        XCTAssertFalse(matches(track, .playCount, .isEmpty, context: empty))
        XCTAssertFalse(matches(track, .playCount, .isAtLeast, .number(1), context: empty))
        XCTAssertTrue(matches(track, .rating, .isEmpty, context: empty))
        XCTAssertTrue(matches(track, .lastPlayed, .isEmpty, context: empty))
        XCTAssertTrue(matches(track, .dateAdded, .isEmpty, context: empty))
    }

    // MARK: - Dates

    /// "Is before" and "is after" speak of whole days: the named day itself
    /// is neither before nor after.
    func testBeforeAndAfterAreAboutWholeDays() {
        let track = Self.track()
        // 2027-01-15 12:00 UTC, the rule names some time on the same day.
        let noon = Self.utc.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 12))!
        let sameDay = Self.utc.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 20))!
        let dayBefore = Self.utc.date(from: DateComponents(year: 2027, month: 1, day: 14, hour: 3))!
        let dayAfter = Self.utc.date(from: DateComponents(year: 2027, month: 1, day: 16, hour: 23))!
        let played = context([(track, stats(lastPlayed: noon))])

        XCTAssertFalse(matches(track, .lastPlayed, .isBefore, .date(sameDay), context: played))
        XCTAssertFalse(matches(track, .lastPlayed, .isAfter, .date(sameDay), context: played))
        XCTAssertTrue(matches(track, .lastPlayed, .isBefore, .date(dayAfter), context: played))
        XCTAssertTrue(matches(track, .lastPlayed, .isAfter, .date(dayBefore), context: played))
        XCTAssertFalse(matches(track, .lastPlayed, .isAfter, .date(dayAfter), context: played))
    }

    /// "In the last N days" is measured against the injected clock, never
    /// against the wall clock, or this test would pass only today.
    func testInTheLastDaysUsesTheInjectedClock() {
        let track = Self.track()
        let twoDaysAgo = Self.now.addingTimeInterval(-2 * 86_400)
        let played = context([(track, stats(lastPlayed: twoDaysAgo))])

        XCTAssertTrue(matches(track, .lastPlayed, .inLastDays, .days(7), context: played))
        XCTAssertTrue(matches(track, .lastPlayed, .inLastDays, .days(2), context: played), "the boundary is inside")
        XCTAssertFalse(matches(track, .lastPlayed, .inLastDays, .days(1), context: played))
        XCTAssertTrue(matches(track, .lastPlayed, .notInLastDays, .days(1), context: played))
        XCTAssertFalse(matches(track, .lastPlayed, .notInLastDays, .days(7), context: played))
    }

    /// Never played is an absence, not a very old play.
    func testNeverPlayedIsAnEmptyLastPlayed() {
        let track = Self.track()
        let never = context([(track, stats(plays: 0, lastPlayed: nil))])
        XCTAssertTrue(matches(track, .lastPlayed, .isEmpty, context: never))
        XCTAssertFalse(matches(track, .lastPlayed, .isNotEmpty, context: never))
        XCTAssertFalse(matches(track, .lastPlayed, .inLastDays, .days(3650), context: never))
        XCTAssertTrue(matches(track, .lastPlayed, .notInLastDays, .days(1), context: never),
                      "never played was not played in the last day")
        XCTAssertFalse(matches(track, .lastPlayed, .isBefore, .date(Self.now), context: never),
                       "never played is not the same as played long ago")
        XCTAssertFalse(matches(track, .lastPlayed, .isAfter, .date(Self.now), context: never))
        XCTAssertTrue(matches(track, .lastPlayed, .notInLastDays, .days(30), context: context()),
                      "no listening record at all")
    }

    func testDateAddedComesFromTheListeningStore() {
        let track = Self.track()
        let added = context([(track, stats(added: Self.now.addingTimeInterval(-3 * 86_400)))])
        XCTAssertTrue(matches(track, .dateAdded, .inLastDays, .days(7), context: added))
        XCTAssertTrue(matches(track, .dateAdded, .isBefore, .date(Self.now), context: added))
    }

    // MARK: - Flags

    func testArtworkFlagReadsTheContextsCoverage() {
        let track = Self.track()
        let covered = context(covered: [track.track.id])
        XCTAssertTrue(matches(track, .hasArtwork, .isTrue, context: covered))
        XCTAssertFalse(matches(track, .hasArtwork, .isFalse, context: covered))
        XCTAssertTrue(matches(track, .hasArtwork, .isFalse, context: context()))
        XCTAssertFalse(matches(track, .hasArtwork, .isTrue, context: context()))
    }

    // MARK: - Match modes

    private var library: [LoadedTrack] {
        [
            Self.track(path: "/m/air/1.flac", title: "One", artist: "Air", format: "FLAC", genre: "Electronic", year: 1998),
            Self.track(path: "/m/air/2.mp3", title: "Two", artist: "Air", format: "MP3", genre: "Electronic", year: 2004),
            Self.track(path: "/m/miles/3.flac", title: "Three", artist: "Miles Davis", album: "Kind of Blue",
                       format: "FLAC", albumArtist: "Miles Davis", genre: "Jazz", year: 1959),
        ]
    }

    func testMatchAllRequiresEveryRule() {
        let crate = SmartCrate(name: "Old FLAC", match: .all, rules: [
            SmartRule(.format, .equals, .text("FLAC")),
            SmartRule(.year, .isAtMost, .number(1990)),
        ])
        XCTAssertEqual(titles(crate, in: library), ["Three"])
    }

    func testMatchAnyTakesTheUnion() {
        let crate = SmartCrate(name: "Jazz or MP3", match: .any, rules: [
            SmartRule(.genre, .equals, .text("Jazz")),
            SmartRule(.format, .equals, .text("MP3")),
        ])
        XCTAssertEqual(titles(crate, in: library), ["Two", "Three"])
    }

    /// A crate you have not finished writing holds nothing, with or without a
    /// limit. A sidebar row that silently meant "your whole library" would be
    /// a worse answer.
    func testNoRulesMatchesNothing() {
        for scope in SmartCrate.Scope.allCases {
            for mode in MatchMode.allCases {
                let crate = SmartCrate(name: "Unfinished", match: mode, rules: [], scope: scope,
                                       limit: SmartCrate.Limit(count: 50, by: .playCount))
                XCTAssertTrue(titles(crate, in: library).isEmpty)
                XCTAssertEqual(SmartCrateEvaluator.summary(of: crate, in: library, context: RuleContext()).tracks, 0)
            }
        }
    }

    func testMembersKeepTheInputOrder() {
        let crate = SmartCrate(name: "All FLAC", rules: [SmartRule(.format, .equals, .text("FLAC"))])
        XCTAssertEqual(titles(crate, in: library), ["One", "Three"])
    }

    func testSummaryCountsTracksAndAlbumsOnlyWhenItCan() {
        let crate = SmartCrate(name: "Air", rules: [SmartRule(.artist, .equals, .text("Air"))])
        let plain = SmartCrateEvaluator.summary(of: crate, in: library, context: RuleContext())
        XCTAssertEqual(plain, SmartCrateSummary(tracks: 2, albums: nil), "no grouping passed, none built")

        let grouped = SmartCrateEvaluator.summary(of: crate, in: library, context: RuleContext(),
                                                  albums: SmartCrateAlbums(tracks: library))
        XCTAssertEqual(grouped, SmartCrateSummary(tracks: 2, albums: 1))

        var albums = crate
        albums.scope = .albums
        XCTAssertEqual(SmartCrateEvaluator.summary(of: albums, in: library, context: RuleContext()),
                       SmartCrateSummary(tracks: 2, albums: 1))
    }

    // MARK: - Album scope

    /// Three albums, each in its own folder: a hi-res FLAC album, a mostly
    /// MP3 album with one FLAC in it, and a two-track MP3 album.
    private var shelves: [LoadedTrack] {
        func row(_ folder: String, _ album: String, _ n: Int, _ format: String, kbps: Int,
                 genre: String? = "Rock", hash: String? = nil) -> LoadedTrack {
            Self.track(path: "/m/\(folder)/0\(n).\(format.lowercased())", title: "\(album) \(n)", artist: "Band",
                       album: album, format: format, albumArtist: "Band", genre: genre, year: 2001,
                       trackNumber: n, kbps: kbps, artworkHash: hash)
        }
        return [
            row("a", "Alpha", 1, "FLAC", kbps: 1000),
            row("b", "Beta", 1, "MP3", kbps: 320, genre: "Jazz"),
            row("a", "Alpha", 2, "FLAC", kbps: 800, hash: "cover-a"),
            row("b", "Beta", 2, "MP3", kbps: 320),
            row("b", "Beta", 3, "FLAC", kbps: 900),
            row("c", "Gamma", 1, "MP3", kbps: 128, genre: "Jazz"),
            row("c", "Gamma", 2, "MP3", kbps: 192),
        ]
    }

    private func albumCrate(_ rules: SmartRule..., match: MatchMode = .all, limit: SmartCrate.Limit? = nil) -> SmartCrate {
        SmartCrate(name: "Albums", match: match, rules: rules, scope: .albums, limit: limit)
    }

    func testAlbumsAreGroupedAsTheBrowserGroupsThem() {
        let albums = SmartCrateAlbums(tracks: shelves)
        XCTAssertEqual(albums.albumCount, 3)
        XCTAssertEqual(albums.members, [[0, 2], [1, 3, 4], [5, 6]])
        XCTAssertEqual(albums.albumOfTrack, [0, 1, 0, 1, 1, 2, 2])
        XCTAssertEqual(albums.albumCount, LibraryIndex.build(from: shelves).albumCount)
    }

    /// A number rule reads the album's average, and a matched album brings
    /// every one of its tracks, in input order.
    func testANumberRuleReadsTheAlbumsAverage() {
        // Averages: Alpha 900, Beta 513.3, Gamma 160.
        XCTAssertEqual(titles(albumCrate(SmartRule(.bitrate, .isAtLeast, .number(500))), in: shelves),
                       ["Alpha 1", "Beta 1", "Alpha 2", "Beta 2", "Beta 3"])
        XCTAssertEqual(titles(albumCrate(SmartRule(.bitrate, .isAtMost, .number(160))), in: shelves),
                       ["Gamma 1", "Gamma 2"])
    }

    /// "Is" and "is not" on a number are asked of each track, more than half
    /// deciding, as for text: an average is exactly 1999 only by luck, and one
    /// stray track must not cost an album its year.
    func testIsAndIsNotOnANumberGoByMajorityInAlbumScope() {
        // Alpha averages 900 and holds no 900 kbps track; Beta is two 320s and a 900.
        XCTAssertEqual(titles(albumCrate(SmartRule(.bitrate, .equals, .number(900))), in: shelves), [])
        XCTAssertEqual(titles(albumCrate(SmartRule(.bitrate, .equals, .number(320))), in: shelves),
                       ["Beta 1", "Beta 2", "Beta 3"])
        XCTAssertEqual(titles(albumCrate(SmartRule(.bitrate, .notEquals, .number(320))), in: shelves),
                       ["Alpha 1", "Alpha 2", "Gamma 1", "Gamma 2"])

        let a = Self.track(path: "/m/x/1.flac", title: "X1", album: "X", year: 1999)
        let b = Self.track(path: "/m/x/2.flac", title: "X2", album: "X", year: 1999)
        let c = Self.track(path: "/m/x/3.flac", title: "X3", album: "X", year: 2011)
        let d = Self.track(path: "/m/y/1.flac", title: "Y1", album: "Y", year: 1999)
        let e = Self.track(path: "/m/y/2.flac", title: "Y2", album: "Y", year: 2011)
        let tracks = [a, b, c, d, e]
        XCTAssertEqual(titles(albumCrate(SmartRule(.year, .equals, .number(1999))), in: tracks),
                       ["X1", "X2", "X3"], "two of three; exactly half is not more than half")
        XCTAssertEqual(titles(albumCrate(SmartRule(.year, .notEquals, .number(1999))), in: tracks), [])
        // The orderings still read the average: X is 2003, Y is 2005.
        XCTAssertEqual(titles(albumCrate(SmartRule(.year, .isAtLeast, .number(2004))), in: tracks), ["Y1", "Y2"])
        XCTAssertEqual(titles(albumCrate(SmartRule(.year, .isAtMost, .number(2003))), in: tracks), ["X1", "X2", "X3"])
    }

    /// The average is over the tracks that have a value, and an album where
    /// none has one is empty rather than zero.
    func testAnAlbumsAverageSkipsTracksWithNoValue() {
        let a = Self.track(path: "/m/x/1.flac", title: "X1", album: "X", year: 1990, depth: 24)
        let b = Self.track(path: "/m/x/2.flac", title: "X2", album: "X", year: 1990)
        let c = Self.track(path: "/m/y/1.mp3", title: "Y1", album: "Y", format: "MP3", year: 1990)
        let tracks = [a, b, c]
        XCTAssertEqual(titles(albumCrate(SmartRule(.bitDepth, .isAtLeast, .number(24))), in: tracks), ["X1", "X2"])
        XCTAssertEqual(titles(albumCrate(SmartRule(.bitDepth, .isEmpty)), in: tracks), ["Y1"])
        XCTAssertEqual(titles(albumCrate(SmartRule(.bitDepth, .isAtMost, .number(100))), in: tracks), ["X1", "X2"])

        let rated = context([(a, stats(rating: 5)), (b, stats(rating: 0)), (c, stats(rating: 0))])
        XCTAssertEqual(titles(albumCrate(SmartRule(.rating, .isAtLeast, .number(5))), in: tracks, context: rated),
                       ["X1", "X2"], "an unrated track does not drag the average down")
        XCTAssertEqual(titles(albumCrate(SmartRule(.rating, .isEmpty)), in: tracks, context: rated), ["Y1"])
    }

    /// Plays are real zeros, so they do count toward the average.
    func testAveragePlaysCountsTheUnplayedTracks() {
        let tracks = shelves
        let played = context([(tracks[0], stats(plays: 10))])
        // Alpha: (10 + 0) / 2 = 5.
        XCTAssertEqual(titles(albumCrate(SmartRule(.playCount, .isAtLeast, .number(5))), in: tracks, context: played),
                       ["Alpha 1", "Alpha 2"])
        XCTAssertEqual(titles(albumCrate(SmartRule(.playCount, .isAtMost, .number(0))), in: tracks, context: played).count, 5)
    }

    /// A date rule reads the latest value among the album's tracks.
    func testADateRuleReadsTheAlbumsLatest() {
        let tracks = shelves
        let dated = context([
            (tracks[0], stats(lastPlayed: Self.now.addingTimeInterval(-100 * 86_400))),
            (tracks[2], stats(lastPlayed: Self.now.addingTimeInterval(-2 * 86_400))),
            (tracks[1], stats(lastPlayed: Self.now.addingTimeInterval(-40 * 86_400))),
        ])
        XCTAssertEqual(titles(albumCrate(SmartRule(.lastPlayed, .inLastDays, .days(7))), in: tracks, context: dated),
                       ["Alpha 1", "Alpha 2"])
        XCTAssertEqual(titles(albumCrate(SmartRule(.lastPlayed, .notInLastDays, .days(7))), in: tracks, context: dated),
                       ["Beta 1", "Beta 2", "Beta 3", "Gamma 1", "Gamma 2"], "a never-played album included")
        XCTAssertEqual(titles(albumCrate(SmartRule(.lastPlayed, .isEmpty)), in: tracks, context: dated),
                       ["Gamma 1", "Gamma 2"])
    }

    /// Text, choice and flag rules are asked of each track, and the album
    /// matches when more than half say yes. Exactly half is not more than
    /// half.
    func testOtherRulesNeedMoreThanHalfTheAlbum() {
        // Beta is two MP3 and one FLAC: MP3 by majority, not FLAC.
        XCTAssertEqual(titles(albumCrate(SmartRule(.format, .equals, .text("MP3"))), in: shelves),
                       ["Beta 1", "Beta 2", "Beta 3", "Gamma 1", "Gamma 2"])
        XCTAssertEqual(titles(albumCrate(SmartRule(.format, .equals, .text("FLAC"))), in: shelves),
                       ["Alpha 1", "Alpha 2"])
        // Gamma is one Jazz and one Rock: neither has more than half.
        XCTAssertEqual(titles(albumCrate(SmartRule(.genre, .equals, .text("Jazz"))), in: shelves), [])
        XCTAssertEqual(titles(albumCrate(SmartRule(.genre, .equals, .text("Rock"))), in: shelves),
                       ["Alpha 1", "Beta 1", "Alpha 2", "Beta 2", "Beta 3"])
    }

    /// In album scope a negation follows the per-track answers, for text and
    /// for numbers alike.
    func testAbsentValuesSatisfyNegationsInAlbumScope() {
        let a = Self.track(path: "/m/x/1.flac", title: "X1", album: "X", genre: nil, year: nil)
        let b = Self.track(path: "/m/x/2.flac", title: "X2", album: "X", genre: nil, year: nil)
        let c = Self.track(path: "/m/x/3.flac", title: "X3", album: "X", genre: "Jazz", year: nil)
        let d = Self.track(path: "/m/y/1.flac", title: "Y1", album: "Y", genre: "Jazz", year: 1990)
        let tracks = [a, b, c, d]
        XCTAssertEqual(titles(albumCrate(SmartRule(.genre, .notEquals, .text("Jazz"))), in: tracks),
                       ["X1", "X2", "X3"], "two untagged of three are not Jazz")
        XCTAssertEqual(titles(albumCrate(SmartRule(.year, .notEquals, .number(1990))), in: tracks),
                       ["X1", "X2", "X3"], "an album with no year is not 1990")
        XCTAssertEqual(titles(albumCrate(SmartRule(.year, .isAtMost, .number(3000))), in: tracks), ["Y1"])
    }

    func testAFlagRuleIsAMajorityToo() {
        let tracks = shelves
        let albums = SmartCrateAlbums(tracks: tracks)
        let covered = RuleContext(coveredTrackIDs: RuleContext.coveredTrackIDs(in: tracks, albums: albums))
        XCTAssertEqual(titles(albumCrate(SmartRule(.hasArtwork, .isTrue)), in: tracks, context: covered, albums: albums),
                       ["Alpha 1", "Alpha 2"], "one covered track covers its album")
        XCTAssertEqual(titles(albumCrate(SmartRule(.hasArtwork, .isFalse)), in: tracks, context: covered, albums: albums).count, 5)
    }

    /// The match mode combines the per-rule album answers, exactly as it
    /// combines per-track ones.
    func testMatchModesCombineAlbumAnswers() {
        let both = albumCrate(SmartRule(.format, .equals, .text("MP3")), SmartRule(.bitrate, .isAtLeast, .number(500)))
        XCTAssertEqual(titles(both, in: shelves), ["Beta 1", "Beta 2", "Beta 3"])
        let either = albumCrate(SmartRule(.format, .equals, .text("FLAC")),
                                SmartRule(.bitrate, .isAtMost, .number(200)), match: .any)
        XCTAssertEqual(titles(either, in: shelves), ["Alpha 1", "Alpha 2", "Gamma 1", "Gamma 2"])
    }

    /// A grouping left over from another track list is not trusted.
    func testAStaleGroupingIsBuiltAgain() {
        let stale = SmartCrateAlbums(tracks: Array(shelves.prefix(2)))
        XCTAssertEqual(titles(albumCrate(SmartRule(.format, .equals, .text("FLAC"))), in: shelves, albums: stale),
                       ["Alpha 1", "Alpha 2"])
    }

    // MARK: - Limit

    private func plays(_ counts: [Int?], in tracks: [LoadedTrack]) -> RuleContext {
        context(zip(tracks, counts).compactMap { track, count in count.map { (track, stats(plays: $0, rating: $0)) } })
    }

    func testALimitKeepsTheTopByItsFieldInInputOrder() {
        let tracks = shelves
        let played = plays([3, 9, 1, 7, 5, 0, 2], in: tracks)
        let rock = SmartRule(.artist, .equals, .text("Band"))

        let top3 = SmartCrate(name: "Top", rules: [rock], limit: SmartCrate.Limit(count: 3, by: .playCount))
        XCTAssertEqual(titles(top3, in: tracks, context: played), ["Beta 1", "Beta 2", "Beta 3"])

        let bottom2 = SmartCrate(name: "Bottom", rules: [rock],
                                 limit: SmartCrate.Limit(count: 2, by: .playCount, descending: false))
        XCTAssertEqual(titles(bottom2, in: tracks, context: played), ["Alpha 2", "Gamma 1"])
    }

    /// The limit narrows what matched; it never reaches past the rules.
    func testALimitAppliesToWhatMatched() {
        let tracks = shelves
        let played = plays([3, 9, 1, 7, 5, 0, 2], in: tracks)
        let crate = SmartCrate(name: "Top FLAC", rules: [SmartRule(.format, .equals, .text("FLAC"))],
                               limit: SmartCrate.Limit(count: 2, by: .playCount))
        XCTAssertEqual(titles(crate, in: tracks, context: played), ["Alpha 1", "Beta 3"])

        let roomy = SmartCrate(name: "Roomy", rules: [SmartRule(.format, .equals, .text("FLAC"))],
                               limit: SmartCrate.Limit(count: 50, by: .playCount))
        XCTAssertEqual(titles(roomy, in: tracks, context: played), ["Alpha 1", "Alpha 2", "Beta 3"])
    }

    /// A track with no value sorts last whichever way the limit runs.
    func testAbsentValuesComeLastInEitherDirection() {
        let tracks = shelves
        // Rating mirrors the count here, and a rating of zero is absent.
        let rated = plays([3, nil, 1, nil, 5, 0, 2], in: tracks)
        let all = SmartRule(.artist, .equals, .text("Band"))

        let best = SmartCrate(name: "Best", rules: [all], limit: SmartCrate.Limit(count: 4, by: .rating))
        XCTAssertEqual(titles(best, in: tracks, context: rated), ["Alpha 1", "Alpha 2", "Beta 3", "Gamma 2"])

        let worst = SmartCrate(name: "Worst", rules: [all],
                               limit: SmartCrate.Limit(count: 5, by: .rating, descending: false))
        // The four rated ones, then the first unrated by path: /m/b/01.mp3.
        XCTAssertEqual(titles(worst, in: tracks, context: rated), ["Alpha 1", "Beta 1", "Alpha 2", "Beta 3", "Gamma 2"])
    }

    /// Equal values fall back to the file path, so the same library gives the
    /// same crate every time.
    func testTiesAreBrokenByFilePath() {
        let tracks = shelves
        let all = SmartRule(.artist, .equals, .text("Band"))
        let crate = SmartCrate(name: "Any Two", rules: [all], limit: SmartCrate.Limit(count: 2, by: .playCount))
        XCTAssertEqual(titles(crate, in: tracks), ["Alpha 1", "Alpha 2"])
        XCTAssertEqual(titles(crate, in: tracks.reversed()), ["Alpha 2", "Alpha 1"], "same two, in the input's order")
    }

    func testALimitCanOrderByADate() {
        let tracks = shelves
        let dated = context([
            (tracks[0], stats(added: Self.now.addingTimeInterval(-50))),
            (tracks[1], stats(added: Self.now.addingTimeInterval(-10))),
            (tracks[5], stats(added: Self.now.addingTimeInterval(-30))),
        ])
        let all = SmartRule(.artist, .equals, .text("Band"))
        let newest = SmartCrate(name: "Newest", rules: [all], limit: SmartCrate.Limit(count: 2, by: .dateAdded))
        XCTAssertEqual(titles(newest, in: tracks, context: dated), ["Beta 1", "Gamma 1"])
        let oldest = SmartCrate(name: "Oldest", rules: [all],
                                limit: SmartCrate.Limit(count: 1, by: .dateAdded, descending: false))
        XCTAssertEqual(titles(oldest, in: tracks, context: dated), ["Alpha 1"])
    }

    /// A limit by a field with no order (a hand-edited file) is ignored.
    func testALimitByATextFieldIsIgnored() {
        let crate = SmartCrate(name: "Odd", rules: [SmartRule(.artist, .equals, .text("Band"))],
                               limit: SmartCrate.Limit(count: 1, by: .title))
        XCTAssertEqual(titles(crate, in: shelves).count, 7)
    }

    /// In album scope the limit counts albums, ordered by the album's own
    /// reading of the field, and each kept album still brings all its tracks.
    func testAnAlbumLimitCountsAlbums() {
        let tracks = shelves
        let all = SmartRule(.artist, .equals, .text("Band"))

        // Average bitrate: Alpha 900, Beta 513.3, Gamma 160.
        let best = albumCrate(all, limit: SmartCrate.Limit(count: 2, by: .bitrate))
        XCTAssertEqual(titles(best, in: tracks), ["Alpha 1", "Beta 1", "Alpha 2", "Beta 2", "Beta 3"])
        XCTAssertEqual(SmartCrateEvaluator.summary(of: best, in: tracks, context: RuleContext()),
                       SmartCrateSummary(tracks: 5, albums: 2))

        let worst = albumCrate(all, limit: SmartCrate.Limit(count: 1, by: .bitrate, descending: false))
        XCTAssertEqual(titles(worst, in: tracks), ["Gamma 1", "Gamma 2"])

        // No plays anywhere: every album ties at zero, and the first track's
        // path decides. /m/a comes first.
        let tied = albumCrate(all, limit: SmartCrate.Limit(count: 1, by: .playCount))
        XCTAssertEqual(titles(tied, in: tracks), ["Alpha 1", "Alpha 2"])

        // Only Beta has a rating at all, so it leads in either direction.
        let rated = context([(tracks[3], stats(rating: 2))])
        for descending in [true, false] {
            let crate = albumCrate(all, limit: SmartCrate.Limit(count: 1, by: .rating, descending: descending))
            XCTAssertEqual(titles(crate, in: tracks, context: rated), ["Beta 1", "Beta 2", "Beta 3"])
        }
    }

    // MARK: - Coverage

    func testCoverageFromAnIndexAndFromAGroupingAgree() {
        let tracks = shelves
        let fromIndex = RuleContext.coveredTrackIDs(in: LibraryIndex.build(from: tracks))
        let fromTracks = RuleContext.coveredTrackIDs(in: tracks, albums: SmartCrateAlbums(tracks: tracks))
        XCTAssertEqual(fromIndex, fromTracks)
        XCTAssertEqual(fromTracks, [tracks[0].track.id, tracks[2].track.id])
    }
}
#endif
