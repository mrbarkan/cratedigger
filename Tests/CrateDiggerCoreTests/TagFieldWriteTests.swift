#if canImport(XCTest)
import XCTest
@testable import CrateDiggerCore

final class TagFieldWriteTests: XCTestCase {
    /// What the library holds for an untagged "03 Song.flac": the scan took
    /// the title and the track number from the file name.
    private let stored = ConversionMetadata(title: "03 Song", artist: "Old Artist", trackNumber: 3,
                                            year: 1997, genre: "Rock", comment: "note",
                                            customTagPairs: [MetadataTagPair(key: "mood", value: "calm")])

    private func write(_ fields: Set<MetadataRepairField>, file: ConversionMetadata = ConversionMetadata(),
                       adopting change: (inout ConversionMetadata) -> Void) -> TagFieldWrite {
        var reviewed = stored
        change(&reviewed)
        return TagFieldWrite(fields: fields, reviewed: reviewed, stored: stored, fileTags: file)
    }

    func testOnlyTheChosenFieldIsWritten() {
        let result = write([.genre]) { $0.genre = "Jazz" }
        XCTAssertEqual(result.file, ConversionMetadata(genre: "Jazz"))
        XCTAssertEqual(result.library.genre, "Jazz")
        XCTAssertEqual(result.library.title, "03 Song")
    }

    /// The writer leaves a nil year alone, so the file keeps its full date.
    func testTheYearIsWrittenOnlyWhenChosen() {
        XCTAssertNil(write([.title]) { $0.title = "Song" }.file.year)
        XCTAssertEqual(write([.year]) { $0.year = 1998 }.file.year, 1998)
    }

    func testAClearedTextFieldIsStillWrittenEmpty() {
        XCTAssertEqual(write([.genre]) { $0.genre = "" }.file.genre, "")
    }

    func testANumberTakesItsTotalFromTheFile() {
        let file = ConversionMetadata(trackNumber: 1, trackTotal: 12, discNumber: 1, discTotal: 2)
        let result = write([.trackNumber], file: file) { $0.trackNumber = 5 }
        XCTAssertEqual(result.file, ConversionMetadata(trackNumber: 5, trackTotal: 12))
    }

    func testATotalTakesItsNumberFromTheFileNotTheLibrary() {
        let file = ConversionMetadata(trackNumber: 4, discNumber: 2)
        let result = write([.trackTotal, .discTotal], file: file) {
            $0.trackTotal = 10
            $0.discTotal = 2
        }
        XCTAssertEqual(result.file, ConversionMetadata(trackNumber: 4, trackTotal: 10, discNumber: 2, discTotal: 2))
        XCTAssertEqual(result.library.trackTotal, 10)
    }

    /// "03 Song.flac" with no tags: the review shows track 3 already in place
    /// and offers only the total, so 3 is what goes in the file beside it.
    func testATotalTakesTheReviewedNumberWhenTheFileHasNone() {
        let result = write([.trackTotal]) { $0.trackTotal = 10 }
        XCTAssertEqual(result.file, ConversionMetadata(trackNumber: 3, trackTotal: 10))
        XCTAssertEqual(result.library.trackTotal, 10)
    }

    func testATotalWithNoNumberIsNeitherWrittenNorStored() {
        let result = write([.discTotal]) { $0.discTotal = 2 }
        XCTAssertEqual(result.file, ConversionMetadata())
        XCTAssertNil(result.library.discTotal)
    }

    func testAPairChosenTogetherNeedsNothingFromTheFile() {
        let result = write([.discNumber, .discTotal]) {
            $0.discNumber = 1
            $0.discTotal = 2
        }
        XCTAssertEqual(result.file, ConversionMetadata(discNumber: 1, discTotal: 2))
        XCTAssertEqual(result.library.discTotal, 2)
    }

    func testFileTagsGuessNothingAndReadStreamTagsToo() {
        let probed = ProbedMetadata(
            formatTags: ["title": "T"],
            streams: [ProbedStreamMetadata(index: 0, codecType: "audio", tags: ["TRACKNUMBER": "4/9"], dispositions: [:])])
        let tags = ConversionMetadata.fileTags(of: probed)
        XCTAssertEqual(tags.trackNumber, 4)
        XCTAssertEqual(tags.trackTotal, 9)
        XCTAssertNil(tags.discNumber)
        XCTAssertNil(ConversionMetadata.fileTags(of: ProbedMetadata(formatTags: [:], streams: [])).trackNumber)
    }

    func testEveryAssistantTagNameIsAField() {
        let fields = AssistantTagValues.fieldNames.compactMap(MetadataRepairField.init(assistantName:))
        XCTAssertEqual(Set(fields), Set(MetadataRepairField.allCases))
        XCTAssertNil(MetadataRepairField(assistantName: "comment"))
    }
}
#endif
