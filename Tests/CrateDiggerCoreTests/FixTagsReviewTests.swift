#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// The decisions behind the FIX TAGS review: what is offered as a file's value,
/// what a batch writes, what APPLY ALL leaves out and what a run says about the
/// albums it has nothing to show for.
final class FixTagsReviewTests: XCTestCase {

    private func track(
        _ name: String = "01 Song",
        ext: String = "flac",
        metadata: ConversionMetadata = ConversionMetadata(),
        id: UUID = UUID(),
        folder: String = "/M/A - B"
    ) -> LoadedTrack {
        LoadedTrack(
            track: AudioTrack(
                id: id,
                fileURL: URL(fileURLWithPath: "\(folder)/\(name).\(ext)"),
                title: metadata.title ?? name,
                artist: metadata.artist ?? "",
                album: metadata.album ?? "",
                year: metadata.year,
                trackNumber: metadata.trackNumber
            ),
            metadata: metadata
        )
    }

    private func release(
        title: String = "B",
        changes: [MetadataRepairField] = [],
        current: ConversionMetadata = ConversionMetadata(),
        audio: AudioEvidence? = nil,
        tracks: [ReleaseTrack] = [ReleaseTrack(position: 1, title: "Song")],
        score: Double = 0.914
    ) -> ReleaseMatch {
        ReleaseMatch(
            candidate: ReleaseCandidate(source: .musicBrainz, providerID: title, title: title,
                                        artist: "A", tracks: tracks),
            score: score,
            trackProposals: [TrackTagProposal(
                trackID: UUID(), trackTitle: "Song",
                current: current, proposed: ConversionMetadata(),
                changedFields: changes, isPaired: true
            )],
            knewArtist: true,
            knewAlbum: true,
            audio: audio
        )
    }

    // MARK: - APPLY ALL

    func testFieldsUntickedHereAreLeftOutOfLaterAlbums() {
        var choices = MatchFieldChoices()
        choices.review(release(changes: [.year, .genre, .album]), checked: [.album])
        XCTAssertEqual(choices.fields(for: release(changes: [.year, .album, .title])), [.album, .title])
    }

    func testAFieldTickedAgainIsNoLongerRefused() {
        var choices = MatchFieldChoices()
        choices.review(release(changes: [.year, .genre]), checked: [])
        choices.review(release(changes: [.year]), checked: [.year])
        XCTAssertEqual(choices.fields(for: release(changes: [.year, .genre])), [.year],
                       "genre was not shown again, so the earlier answer stands")
    }

    // MARK: - Year and genre the files already have

    /// A reissue's year must not replace the original's unless asked.
    func testAYearOrGenreTheFilesHaveStartsUnticked() {
        let had = ConversionMetadata(year: 1973, genre: "Rock")
        let match = release(changes: [.year, .genre, .album], current: had)
        XCTAssertEqual(MatchFieldChoices().fields(for: match), [.album])
        XCTAssertEqual(match.fieldsKeptByDefault, [.year, .genre])
    }

    func testAMissingYearOrGenreStartsTicked() {
        let match = release(changes: [.year, .genre], current: ConversionMetadata(genre: " "))
        XCTAssertEqual(MatchFieldChoices().fields(for: match), [.year, .genre])
    }

    func testTickingTheYearCarriesToLaterAlbums() {
        let had = ConversionMetadata(year: 1973, genre: "Rock")
        var choices = MatchFieldChoices()
        choices.review(release(changes: [.year, .genre], current: had), checked: [.year])
        XCTAssertEqual(choices.fields(for: release(changes: [.year, .genre], current: had)), [.year])
    }

    /// Leaving a box as it was found says nothing about albums with no year.
    func testAYearLeftUntickedIsStillFilledWhereItIsMissing() {
        var choices = MatchFieldChoices()
        choices.review(release(changes: [.year, .album], current: ConversionMetadata(year: 1973)), checked: [.album])
        XCTAssertEqual(choices.fields(for: release(changes: [.year])), [.year])
    }

    func testConfidenceTextCountsTracksForAnAudioMatch() {
        let heard = release(audio: AudioEvidence(agreeingFiles: 1, recognisedFiles: 1, albumFiles: 12), score: 1)
        XCTAssertEqual(heard.confidenceText, "1 OF 12 TRACKS")
        XCTAssertEqual(release().confidenceText, "91% MATCH")
        XCTAssertEqual(release(tracks: []).confidenceText, "91% MATCH · TRACK LIST NOT CHECKED")
    }

    func testConflictsForWrittenFieldsAreDropped() {
        let conflicts = [
            MetadataFieldConflict(field: .year, storedValue: "1", probedValue: "2"),
            MetadataFieldConflict(field: .genre, storedValue: "a", probedValue: "b")
        ]
        XCTAssertEqual(conflicts.dropping([.year]).map(\.field), [.genre])
    }

    // MARK: - The local pass

    func testAFileWithNoTitleTagOffersNoTitle() {
        var stored = ConversionMetadata()
        stored.title = "Real Title"
        stored.trackNumber = 4

        let result = MetadataRepairPlanner.repair(
            stored: stored, fileTags: ConversionMetadata(),
            fileName: "01 - Song", hasDuplicateNumber: false
        )

        XCTAssertEqual(result.outcome.conflicts, [], "nothing read from the name is the file's value")
        XCTAssertFalse(result.outcome.didFill)
    }

    func testABlankNumberIsStillFilledFromTheName() {
        let result = MetadataRepairPlanner.repair(
            stored: ConversionMetadata(), fileTags: ConversionMetadata(),
            fileName: "03 - Song", hasDuplicateNumber: false
        )
        XCTAssertEqual(result.outcome.metadata.trackNumber, 3)
        XCTAssertNil(result.outcome.metadata.title)
    }

    func testADuplicatedNumberIsOfferedTheNamesNumber() {
        var stored = ConversionMetadata()
        stored.trackNumber = 11
        var echoed = ConversionMetadata()
        echoed.trackNumber = 11

        for tags in [echoed, ConversionMetadata()] {
            let result = MetadataRepairPlanner.repair(
                stored: stored, fileTags: tags, fileName: "03 - Song", hasDuplicateNumber: true
            )
            XCTAssertEqual(result.outcome.conflicts.map(\.probedValue), ["3"])
            XCTAssertEqual(result.probed.trackNumber, 3)
        }
    }

    func testAScanWithoutFfprobeHasItsNameGuessesTakenOut() {
        var scanned = ConversionMetadata()
        scanned.title = "01 - Song"
        scanned.trackNumber = 1
        scanned.genre = "Rock"

        let tags = scanned.withoutNameGuesses(fileName: "01 - Song")

        XCTAssertNil(tags.title)
        XCTAssertNil(tags.trackNumber)
        XCTAssertEqual(tags.genre, "Rock")
    }

    func testOnlyFieldsStillBlankAreFilled() {
        var current = ConversionMetadata()
        current.genre = "Edited since"
        var repaired = ConversionMetadata()
        repaired.genre = "From the file"
        repaired.year = 1999

        let merged = MetadataRepairPlanner.filling([.genre, .year], from: repaired, intoBlanksOf: current)

        XCTAssertEqual(merged.genre, "Edited since")
        XCTAssertEqual(merged.year, 1999)
    }

    // MARK: - The library record

    func testClearedTextIsNotStoredAndTheTitleFallsBackToTheName() {
        var before = ConversionMetadata()
        before.title = "Old"
        before.artist = "Old Artist"
        before.album = "Old Album"
        var cleared = before
        cleared.title = ""
        cleared.artist = ""
        cleared.albumArtist = ""
        cleared.album = ""

        let updated = track("07 Name", metadata: before).retagged(with: cleared)

        XCTAssertEqual(updated.track.title, "07 Name")
        XCTAssertEqual(updated.track.artist, "")
        XCTAssertEqual(updated.track.album, "")
        XCTAssertNil(updated.metadata.title)
        XCTAssertNil(updated.metadata.artist)
        XCTAssertNil(updated.metadata.albumArtist)
        XCTAssertNil(updated.metadata.album)
    }

    // MARK: - Batch writing

    private func item(
        _ track: LoadedTrack,
        _ fields: Set<MetadataRepairField>,
        _ change: (inout ConversionMetadata) -> Void
    ) -> TagWriteBatch.Item {
        var reviewed = track.metadata
        change(&reviewed)
        return TagWriteBatch.Item(track: track, reviewed: reviewed, fields: fields)
    }

    private struct Unreadable: Error {}

    func testOnlyTheChosenFieldsReachTheFile() {
        var stored = ConversionMetadata()
        stored.title = "From the name"
        var writes: [ConversionMetadata] = []

        let outcome = TagWriteBatch.run(
            [item(track(metadata: stored), [.genre]) { $0.genre = "Jazz" }],
            readTags: { _ in throw Unreadable() },
            write: { _, metadata in writes.append(metadata); return false }
        )

        XCTAssertEqual(writes.map(\.genre), ["Jazz"])
        XCTAssertEqual(writes.map(\.title), [nil])
        XCTAssertEqual(outcome.written.count, 1)
        XCTAssertNil(outcome.report(failures: outcome.failures))
    }

    func testABatchStopsAfterTheFileItIsOn() {
        var writes = 0
        let items = (1...3).map { item(track("0\($0)"), [.genre]) { $0.genre = "Jazz" } }

        let outcome = TagWriteBatch.run(
            items,
            readTags: { _ in ConversionMetadata() },
            write: { _, _ in writes += 1; return false },
            shouldStop: { writes >= 1 }
        )

        XCTAssertEqual(writes, 1)
        XCTAssertEqual(outcome.written.count, 1)
    }

    func testAFileWhoseNumbersCannotBeReadIsLeftAlone() {
        var writes = 0

        let outcome = TagWriteBatch.run(
            [item(track("01"), [.trackNumber]) { $0.trackNumber = 1 }],
            readTags: { _ in throw Unreadable() },
            write: { _, _ in writes += 1; return false }
        )

        XCTAssertEqual(writes, 0)
        XCTAssertEqual(outcome.written.count, 0)
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertEqual(outcome.report(failures: outcome.failures)?.title, "Some Tags Didn't Save")
    }

    func testATotalWithNoNumberIsNeitherWrittenNorStored() {
        var writes = 0

        let outcome = TagWriteBatch.run(
            [item(track(), [.discTotal]) { $0.discTotal = 2 }],
            readTags: { _ in ConversionMetadata() },
            write: { _, _ in writes += 1; return false }
        )

        XCTAssertEqual(writes, 0)
        XCTAssertEqual(outcome.written.count, 0)
        XCTAssertEqual(outcome.failures, [])
    }

    func testAWavSaysWhichFieldsItCouldNotHold() {
        let outcome = TagWriteBatch.run(
            [item(track(ext: "wav"), [.albumArtist, .genre]) {
                $0.albumArtist = "Various Artists"
                $0.genre = "Jazz"
            }],
            readTags: { _ in ConversionMetadata() },
            write: { _, _ in false }
        )

        XCTAssertEqual(outcome.unstorableFields, ["Album Artist"])
        XCTAssertEqual(outcome.written.first?.library.albumArtist, "Various Artists")
        XCTAssertEqual(outcome.report(failures: [])?.title, "Tags Saved")
        XCTAssertTrue(outcome.report(failures: [])?.message.contains("WAV files can't hold Album Artist") == true)
    }

    func testAWriteIsLaidOverTheRecordAsItIsNow() {
        var stored = ConversionMetadata()
        stored.title = "Song"
        let original = track(metadata: stored)
        let outcome = TagWriteBatch.run(
            [item(original, [.genre]) { $0.genre = "Jazz" }],
            readTags: { _ in ConversionMetadata() },
            write: { _, _ in false }
        )
        var later = stored
        later.title = "Renamed Meanwhile"

        let updated = outcome.written.first?.applied(to: track(metadata: later, id: original.track.id))

        XCTAssertEqual(updated?.metadata.genre, "Jazz")
        XCTAssertEqual(updated?.metadata.title, "Renamed Meanwhile")
    }

    func testAChangeOfSpacingAloneReachesTheLibrary() {
        var stored = ConversionMetadata()
        stored.genre = "Jazz "
        let original = track(metadata: stored)

        let outcome = TagWriteBatch.run(
            [item(original, [.genre]) { $0.genre = "Jazz" }],
            readTags: { _ in ConversionMetadata() },
            write: { _, _ in false }
        )

        XCTAssertEqual(outcome.written.first?.applied(to: original).metadata.genre, "Jazz")
    }

    // MARK: - What a run has nothing to show for

    func testTextLookupOutcomes() {
        let changing = release(changes: [.year])
        let confirming = release(title: "Right One")

        XCTAssertNil(FixTagsReport.Miss(ReleaseMatchResult(ranked: [changing])))
        XCTAssertEqual(FixTagsReport.Miss(ReleaseMatchResult(ranked: [confirming])),
                       .alreadyCorrect(release: "Right One"))
        XCTAssertEqual(FixTagsReport.Miss(ReleaseMatchResult(ranked: [], failedSources: [.iTunes])),
                       .unreachable([.iTunes]))
        XCTAssertEqual(FixTagsReport.Miss(ReleaseMatchResult(ranked: [])), .noMatch)
    }

    func testAudioLookupOutcomes() {
        func miss(
            serviceError: AcoustIDError? = nil, recognised: Int = 0, unreadable: Int = 0,
            failedLookups: Int = 0, failedReleases: Int = 0
        ) -> FixTagsReport.Miss? {
            FixTagsReport.Miss(FingerprintMatchResult(
                matches: [], serviceError: serviceError, recognisedFiles: recognised,
                unreadableFiles: unreadable, failedLookups: failedLookups, failedReleases: failedReleases
            ))
        }
        XCTAssertEqual(miss(serviceError: .service(code: 14, message: "slow down")), .notListened)
        XCTAssertEqual(miss(unreadable: 3), .filesUnreadable)
        XCTAssertEqual(miss(failedLookups: 2), .audioUnreachable)
        XCTAssertEqual(miss(recognised: 2, failedReleases: 1), .audioUnreachable)
        XCTAssertEqual(miss(recognised: 2), .tooFewAgree)
        XCTAssertEqual(miss(), .unknownAudio)
    }

    func testOnlyAlbumsWithNoMatchAreOfferedADeepScan() {
        var report = FixTagsReport()
        XCTAssertTrue(report.isEmpty)
        report.add(.alreadyCorrect(release: "B"), album: "B", tracks: [track("1")])
        XCTAssertEqual(report.title, "Tags Already Match")
        XCTAssertEqual(report.message, "Tags already match B.")
        XCTAssertEqual(report.deepScanGroups, [])

        let lost = [track("2")]
        report.add(.noMatch, album: "Lost", tracks: lost)
        let halfAsked = [track("3")]
        report.add(.unreachable([.musicBrainz]), album: "Offline", tracks: halfAsked)
        report.add(.unreachable([.musicBrainz, .iTunes]), album: "Nothing answered", tracks: [track("4")])

        XCTAssertEqual(report.title, "Some Albums Didn't Match")
        XCTAssertEqual(report.deepScanGroups, [lost, halfAsked])
        XCTAssertTrue(report.message.contains("No online release matched by name: Lost."))
        XCTAssertTrue(report.message.contains("MusicBrainz and iTunes couldn't be reached for: Offline, Nothing answered."))
    }

    func testAWritesNotesGoOutWithTheReport() {
        var report = FixTagsReport()
        report.add(.noMatch, album: "Lost", tracks: [track("1")])
        report.writeNotes.append("WAV files can't hold Album Artist.")
        XCTAssertTrue(report.message.hasPrefix("WAV files can't hold Album Artist. No online release"))
    }

    func testAnUnreachableServiceIsNotCalledNoMatch() {
        var report = FixTagsReport()
        report.add(.unreachable([.musicBrainz, .iTunes]), album: "B", tracks: [track()])

        XCTAssertEqual(report.title, "Lookup Failed")
        XCTAssertEqual(
            report.message,
            "MusicBrainz and iTunes couldn't be reached for: B. Check your connection and try again in a moment."
        )
    }

    func testUnreadableFilesAreReportedEvenWhenEveryAlbumMatched() {
        var report = FixTagsReport()
        report.unreadableFiles = 1

        XCTAssertFalse(report.isEmpty)
        XCTAssertEqual(report.title, "Some Files Couldn't Be Read")
        XCTAssertEqual(report.message, "1 file couldn't be read. Check the drive is connected and try again.")
    }

    func testTracksThatLeftTheLibraryAreReported() {
        var report = FixTagsReport()
        report.goneTracks = 2

        XCTAssertFalse(report.isEmpty)
        XCTAssertEqual(report.title, "Not Everything Was Applied")
        XCTAssertEqual(report.message,
                       "2 tracks are no longer in the library, so they weren't changed. "
                       + "Run FIX TAGS again on any you have added back.")
    }

    func testALongListOfAlbumsIsCutShort() {
        var report = FixTagsReport()
        for number in 1...10 {
            report.add(.tooFewAgree, album: "A\(number)", tracks: [])
        }
        XCTAssertTrue(report.message.contains("A8 and 2 more."))
    }
}
#endif
