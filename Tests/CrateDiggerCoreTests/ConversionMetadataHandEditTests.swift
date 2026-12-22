import XCTest
@testable import CrateDiggerCore

final class ConversionMetadataHandEditTests: XCTestCase {

    /// The library's record holds guesses and first values, so what the user
    /// did not touch is not written.
    func testOnlyChangedFieldsGoToTheFile() {
        let original = ConversionMetadata(title: "T", artist: "A", trackNumber: 3, trackTotal: 9, discNumber: 1,
                                          year: 1997, genre: "Folk", comment: "c")
        var edited = original
        edited.title = "New"
        edited.trackTotal = 10
        edited.comment = ""
        XCTAssertEqual(edited.changedFields(since: original),
                       ConversionMetadata(title: "New", trackNumber: 3, trackTotal: 10, comment: ""))
    }

    func testEmptiedTextIsMarkedForTheWriterAndUntouchedStaysNil() {
        let original = ConversionMetadata(title: "T", genre: "House", comment: "rip")
        let edited = ConversionMetadata(title: "T")

        let written = edited.markingClearedText(since: original)

        XCTAssertEqual(written.genre, "")
        XCTAssertEqual(written.comment, "")
        XCTAssertEqual(written.title, "T")
        XCTAssertNil(written.album, "A tag that was never there is left alone")
    }

    func testAlreadyEmptyValueIsNotAClear() {
        let written = ConversionMetadata().markingClearedText(since: ConversionMetadata(artist: ""))
        XCTAssertNil(written.artist)
    }

    func testStoredFormHasNoEmptyStrings() {
        let stored = ConversionMetadata(artist: "", album: "A", genre: "").withoutEmptyText
        XCTAssertNil(stored.artist)
        XCTAssertNil(stored.genre)
        XCTAssertEqual(stored.album, "A")
    }

    func testBatchClearReachesTheWriter() {
        let original = ConversionMetadata(genre: "House")
        let edited = original.applyingBatchEdits([.genre: ""])
        XCTAssertEqual(edited.markingClearedText(since: original).genre, "")
    }

    func testRemovedNumbersKeepTheirValue() {
        let original = ConversionMetadata(trackNumber: 3, discNumber: 1, year: 1999)
        let kept = ConversionMetadata().keepingUnremovableNumbers(of: original)
        XCTAssertEqual(kept.year, 1999)
        XCTAssertEqual(kept.trackNumber, 3)
        XCTAssertEqual(kept.discNumber, 1)
    }

    func testTotalCanBeRemovedOnlyBesideItsNumber() {
        let numbered = ConversionMetadata(trackNumber: 3, trackTotal: 12)
        XCTAssertNil(ConversionMetadata(trackNumber: 3).keepingUnremovableNumbers(of: numbered).trackTotal)

        let totalOnly = ConversionMetadata(discTotal: 2)
        XCTAssertEqual(ConversionMetadata().keepingUnremovableNumbers(of: totalOnly).discTotal, 2)
    }
}
