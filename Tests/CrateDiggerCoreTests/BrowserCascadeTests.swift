#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// Column k shows facet k's values among the tracks surviving columns 0..<k.
/// That sentence is the whole browser; these pin it.
final class BrowserCascadeTests: XCTestCase {

    // MARK: - Fixture

    private static func make(_ title: String, artist: String, album: String, genre: String?,
                             year: Int, format: String = "FLAC", number: Int = 1) -> LoadedTrack {
        LoadedTrack(
            track: AudioTrack(fileURL: URL(fileURLWithPath: "/Music/\(artist)/\(album)/\(title).flac"),
                              title: title, artist: artist, album: album, formatName: format, year: year,
                              trackNumber: number),
            metadata: ConversionMetadata(genre: genre)
        )
    }

    private lazy var soWhat = Self.make("So What", artist: "Miles Davis", album: "Kind of Blue", genre: "Jazz", year: 1959)
    private lazy var blueInGreen = Self.make("Blue in Green", artist: "Miles Davis", album: "Kind of Blue", genre: "Jazz", year: 1959, number: 2)
    private lazy var pharaoh = Self.make("Pharaoh's Dance", artist: "Miles Davis", album: "Bitches Brew", genre: "Jazz", year: 1970, format: "MP3")
    private lazy var human = Self.make("Human Behaviour", artist: "Björk", album: "Debut", genre: "Pop", year: 1993)
    private lazy var venus = Self.make("Venus as a Boy", artist: "Björk", album: "Debut", genre: "Electronic", year: 1993, number: 2)
    private lazy var kindOfBlue = Album(id: "miles::kob", artistID: "miles", artistName: "Miles Davis", title: "Kind of Blue",
                                        year: 1959, artworkHash: nil, tracks: [soWhat, blueInGreen])
    private lazy var bitchesBrew = Album(id: "miles::bb", artistID: "miles", artistName: "Miles Davis", title: "Bitches Brew",
                                         year: 1970, artworkHash: nil, tracks: [pharaoh])
    private lazy var debut = Album(id: "bjork::debut", artistID: "bjork", artistName: "Björk", title: "Debut",
                                   year: 1993, artworkHash: nil, tracks: [human, venus])
    private lazy var miles = Artist(id: "miles", name: "Miles Davis", albums: [kindOfBlue, bitchesBrew])
    private lazy var bjork = Artist(id: "bjork", name: "Björk", albums: [debut])
    private lazy var index = LibraryIndex(artists: [miles, bjork],
                                          allTracks: [soWhat, blueInGreen, pharaoh, human, venus],
                                          albumCount: 3, totalSizeBytes: 0)

    private var context: FacetContext { FacetContext(index: index) }

    private func columns(_ view: BrowserView,
                         anchors: [String?] = [],
                         multi: BrowserSelection.MultiSelection? = nil,
                         sorts: BrowserSorts = .defaults) -> [ColumnContent] {
        BrowserCascade.columns(view: view, in: index,
                               selection: BrowserSelection(anchors: anchors, multiSelection: multi),
                               sorts: sorts, context: context)
    }

    private func titles(_ content: ColumnContent) -> [String] {
        switch content {
        case .artists(let a): return a.map(\.name)
        case .albums(let a):  return a.map(\.title)
        case .tracks(let t):  return t.map(\.track.title)
        case .values(let v):  return v.map(\.title)
        }
    }

    // MARK: - Population

    func testColumnZeroIsTheWholeIndex() {
        let cols = columns(.classic)
        XCTAssertEqual(cols.count, 3)
        XCTAssertEqual(titles(cols[0]), ["Björk", "Miles Davis"], "artist sort, by name")
    }

    func testAColumnWithNothingSelectedPassesEverythingThrough() {
        let cols = columns(.classic)
        XCTAssertEqual(titles(cols[1]).sorted(), ["Bitches Brew", "Debut", "Kind of Blue"])
        XCTAssertEqual(cols[2].count, 5)
    }

    func testAnAnchorNarrowsTheColumnsToItsRight() {
        let cols = columns(.classic, anchors: ["miles", "miles::kob", nil])
        XCTAssertEqual(titles(cols[1]), ["Kind of Blue", "Bitches Brew"], "album sort, by year")
        XCTAssertEqual(titles(cols[2]), ["So What", "Blue in Green"])
    }

    func testAMultiSelectionNarrowsByEveryMemberOfTheSet() {
        let both = BrowserSelection.MultiSelection(column: 0, ids: ["miles", "bjork"])
        let cols = columns(.classic, anchors: ["miles", nil, nil], multi: both)
        XCTAssertEqual(cols[1].count, 3, "the set wins over the anchor")
    }

    /// An Album row is the index's album, whole, not a rebuilt one.
    func testAnAlbumColumnResolvesToTheIndexObjects() {
        let cols = columns(BrowserView([.genre, .album, .track]), anchors: ["jazz", nil, nil])
        guard case .albums(let albums) = cols[1] else { return XCTFail("expected albums") }
        XCTAssertEqual(albums, [kindOfBlue, bitchesBrew])
        XCTAssertEqual(albums.first?.tracks.count, 2, "whole album, whatever survived inside it")
    }

    // MARK: - Value columns

    func testAValueColumnCountsTracksUnderEachKey() {
        let cols = columns(BrowserView([.genre, .track]))
        guard case .values(let genres) = cols[0] else { return XCTFail("expected values") }
        XCTAssertEqual(genres.map { "\($0.title) \($0.count)" }, ["Electronic 1", "Jazz 3", "Pop 1"], "by title")
    }

    func testAValueColumnCanSortByCount() {
        var sorts = BrowserSorts.defaults
        sorts.value = BrowserSort(field: .count, ascending: false)
        let cols = columns(BrowserView([.genre, .track]), sorts: sorts)
        XCTAssertEqual(titles(cols[0]).first, "Jazz")
    }

    func testValueRowsNarrowTheNextColumn() {
        let cols = columns(BrowserView([.decade, .artist, .track]), anchors: ["1990", nil, nil])
        XCTAssertEqual(titles(cols[1]), ["Björk"])
        XCTAssertEqual(cols[2].count, 2)
    }

    /// `Genre: Pop · Album: Debut · Track` lists only Debut's pop track. That
    /// is what a cascade means, and what makes `Genre · Track` useful.
    func testTheTrackColumnIsNarrowedByEveryColumnToItsLeft() {
        let cols = columns(BrowserView([.genre, .album, .track]), anchors: ["pop", "bjork::debut", nil])
        XCTAssertEqual(titles(cols[2]), ["Human Behaviour"])
    }

    func testABlankFacetGetsANamedRow() {
        let untagged = Self.make("Loose", artist: "Nobody", album: "Nothing", genre: nil, year: 2000)
        let loose = Album(id: "n::n", artistID: "nobody", artistName: "Nobody", title: "Nothing",
                          year: 2000, artworkHash: nil, tracks: [untagged])
        let idx = LibraryIndex(artists: [Artist(id: "nobody", name: "Nobody", albums: [loose])],
                               allTracks: [untagged], albumCount: 1, totalSizeBytes: 0)
        let cols = BrowserCascade.columns(view: BrowserView([.genre, .track]), in: idx,
                                          selection: BrowserSelection(), sorts: .defaults,
                                          context: FacetContext(index: idx))
        XCTAssertEqual(titles(cols[0]), ["No Genre"])
    }

    // MARK: - Version groups

    /// A member pressing can be the selection: the Album column narrows by
    /// containment, so anchoring the member lists that pressing's tracks.
    func testAVersionMemberAnchorNarrowsToThatPressing() {
        let gold = Self.make("So What (Gold)", artist: "Miles Davis", album: "Kind of Blue", genre: "Jazz", year: 1959)
        let goldAlbum = Album(id: "miles::kob::gold", artistID: "miles", artistName: "Miles Davis",
                              title: "Kind of Blue [Gold]", year: 1959, artworkHash: nil, tracks: [gold])
        let release = Album(id: "group::kob", artistID: "miles", artistName: "Miles Davis", title: "Kind of Blue",
                            year: 1959, artworkHash: nil, tracks: kindOfBlue.tracks, versions: [kindOfBlue, goldAlbum])
        let idx = LibraryIndex(artists: [Artist(id: "miles", name: "Miles Davis", albums: [release])],
                               allTracks: kindOfBlue.tracks + [gold], albumCount: 1, totalSizeBytes: 0)
        let cols = BrowserCascade.columns(view: .classic, in: idx,
                                          selection: BrowserSelection(anchors: ["miles", "miles::kob::gold", nil]),
                                          sorts: .defaults, context: FacetContext(index: idx))
        XCTAssertEqual(titles(cols[2]), ["So What (Gold)"])
    }

    // MARK: - Sorting

    func testTheTrackColumnHonoursTheTrackSort() {
        var sorts = BrowserSorts.defaults
        sorts.track = BrowserSort(field: .title, ascending: false)
        let cols = columns(.table, sorts: sorts)
        XCTAssertEqual(titles(cols[0]).first, "Venus as a Boy")
    }

    // MARK: - What the selection means

    private func selected(_ view: BrowserView, anchors: [String?],
                          multi: BrowserSelection.MultiSelection? = nil) -> [String] {
        BrowserCascade.selectedTracks(view: view, in: index,
                                      selection: BrowserSelection(anchors: anchors, multiSelection: multi),
                                      context: context).map(\.track.title)
    }

    func testASingleTrackClickIsThatTrack() {
        XCTAssertEqual(selected(.classic, anchors: ["miles", "miles::kob", soWhat.track.id.uuidString]), ["So What"])
    }

    func testAnAlbumLeafIsTheAlbumsSurvivingTracks() {
        XCTAssertEqual(selected(BrowserView([.artist, .album]), anchors: ["miles", "miles::kob"]),
                       ["So What", "Blue in Green"])
    }

    func testAValueLeafIsItsTracks() {
        XCTAssertEqual(selected(BrowserView([.artist, .genre]), anchors: ["bjork", "pop"]), ["Human Behaviour"])
    }

    func testAMultiSelectionResolvesToTheUnion() {
        let two = BrowserSelection.MultiSelection(column: 2, ids: [soWhat.track.id.uuidString, pharaoh.track.id.uuidString])
        XCTAssertEqual(selected(.classic, anchors: ["miles", nil, nil], multi: two).sorted(),
                       ["Pharaoh's Dance", "So What"])
    }

    /// ⌘A on the Album column selects every album in the source, not just the
    /// anchored artist's. A set is what the user picked, literally, so the
    /// anchors to its left do not narrow it.
    func testASetIsResolvedLiterallyNotThroughTheAnchorsToItsLeft() {
        let allAlbums = BrowserSelection.MultiSelection(column: 1, ids: ["miles::kob", "bjork::debut"])
        XCTAssertEqual(selected(.classic, anchors: ["miles", "miles::kob", soWhat.track.id.uuidString], multi: allAlbums).sorted(),
                       ["Blue in Green", "Human Behaviour", "So What", "Venus as a Boy"])
    }

    // MARK: - The highlighted row

    /// FIX TAGS works on the row highlighted in the focused column, taken as
    /// literally as a set of one: the anchors on either side do not narrow it.
    private func highlighted(_ view: BrowserView, anchors: [String?], focused: Int,
                             multi: BrowserSelection.MultiSelection? = nil) -> [String]? {
        let selection = BrowserSelection(anchors: anchors, multiSelection: multi)
        return selection.pickedRows(focusedColumn: focused).map { picked in
            BrowserCascade.selectedTracks(
                view: view, in: index, selection: BrowserSelection(anchors: anchors, multiSelection: picked),
                context: context).map(\.track.title).sorted()
        }
    }

    func testTheHighlightedRowIsReadFromTheFocusedColumn() {
        let anchors: [String?] = ["miles", "miles::kob", soWhat.track.id.uuidString]
        XCTAssertEqual(highlighted(.classic, anchors: anchors, focused: 0),
                       ["Blue in Green", "Pharaoh's Dance", "So What"])
        XCTAssertEqual(highlighted(.classic, anchors: anchors, focused: 1), ["Blue in Green", "So What"])
        XCTAssertEqual(highlighted(.classic, anchors: anchors, focused: 2), ["So What"])
    }

    /// "The whole album", though the Genre column holds only half of it.
    func testAHighlightedAlbumIsWholeWhateverIsToItsLeft() {
        let view = BrowserView([.genre, .album, .track])
        XCTAssertEqual(highlighted(view, anchors: ["pop", "bjork::debut", nil], focused: 1),
                       ["Human Behaviour", "Venus as a Boy"])
    }

    func testASetWinsOverTheHighlightedRowAndNothingIsNothing() {
        let set = BrowserSelection.MultiSelection(column: 1, ids: ["bjork::debut"])
        XCTAssertEqual(highlighted(.classic, anchors: ["miles", nil, nil], focused: 0, multi: set),
                       ["Human Behaviour", "Venus as a Boy"])
        XCTAssertNil(highlighted(.classic, anchors: ["miles", nil, nil], focused: 2))
    }

    // MARK: - Quality

    private static func graded(_ title: String, album: String, format: String, kbps: Int? = nil,
                               rate: Int? = nil, depth: Int? = nil) -> LoadedTrack {
        LoadedTrack(
            track: AudioTrack(fileURL: URL(fileURLWithPath: "/Music/Various/\(album)/\(title).bin"),
                              title: title, artist: "Various", album: album, formatName: format,
                              bitrateKbps: kbps, sampleRateHz: rate, bitDepth: depth),
            metadata: ConversionMetadata()
        )
    }

    /// Two albums: one all hi-res, one mixed (a CD-quality FLAC, MP3s at
    /// three bitrates and a file nothing is known about).
    private struct QualityLibrary {
        let studio = BrowserCascadeTests.graded("Studio", album: "Masters", format: "FLAC", rate: 96_000, depth: 24)
        let studio2 = BrowserCascadeTests.graded("Studio 2", album: "Masters", format: "FLAC", rate: 96_000, depth: 24)
        let cd = BrowserCascadeTests.graded("CD", album: "Mixed", format: "FLAC", rate: 44_100, depth: 16)
        let high = BrowserCascadeTests.graded("High", album: "Mixed", format: "MP3", kbps: 320)
        let high2 = BrowserCascadeTests.graded("High 2", album: "Mixed", format: "MP3", kbps: 256)
        let high3 = BrowserCascadeTests.graded("High 3", album: "Mixed", format: "AAC", kbps: 256)
        let standard = BrowserCascadeTests.graded("Standard", album: "Mixed", format: "MP3", kbps: 192)
        let low = BrowserCascadeTests.graded("Low", album: "Mixed", format: "MP3", kbps: 96)
        let mystery = BrowserCascadeTests.graded("Mystery", album: "Mixed", format: "MP3")

        var index: LibraryIndex {
            let masters = Album(id: "va::masters", artistID: "va", artistName: "Various", title: "Masters",
                                year: 2001, artworkHash: nil, tracks: [studio, studio2])
            let mixed = Album(id: "va::mixed", artistID: "va", artistName: "Various", title: "Mixed",
                              year: 2002, artworkHash: nil, tracks: [mystery, low, standard, high, high2, high3, cd])
            return LibraryIndex(artists: [Artist(id: "va", name: "Various", albums: [masters, mixed])],
                                allTracks: masters.tracks + mixed.tracks, albumCount: 2, totalSizeBytes: 0)
        }

        func columns(_ view: BrowserView, anchors: [String?] = [], sorts: BrowserSorts = .defaults) -> [ColumnContent] {
            let index = self.index
            return BrowserCascade.columns(view: view, in: index, selection: BrowserSelection(anchors: anchors),
                                          sorts: sorts, context: FacetContext(index: index))
        }
    }

    func testTheQualityColumnListsBestFirstNotAlphabetically() {
        let cols = QualityLibrary().columns(BrowserView([.quality, .track]))
        guard case .values(let tiers) = cols[0] else { return XCTFail("expected values") }
        XCTAssertEqual(tiers.map { "\($0.title) \($0.count)" },
                       ["Hi-Res Lossless 2", "Lossless 1", "Lossy · High 3", "Lossy · Standard 1", "Lossy · Low 1",
                        "Unknown Quality 1"])
        XCTAssertEqual(cols[0].ids, ["hiRes", "lossless", "lossyHigh", "lossyStandard", "lossyLow", "unknown"])
    }

    func testTheQualityColumnDescendingIsWorstFirst() {
        var sorts = BrowserSorts.defaults
        sorts.value = BrowserSort(field: .title, ascending: false)
        XCTAssertEqual(QualityLibrary().columns(BrowserView([.quality, .track]), sorts: sorts)[0].ids,
                       ["unknown", "lossyLow", "lossyStandard", "lossyHigh", "lossless", "hiRes"])
    }

    /// By count still works; tiers with the same count fall back to best first.
    func testTheQualityColumnCanSortByCount() {
        var sorts = BrowserSorts.defaults
        sorts.value = BrowserSort(field: .count, ascending: false)
        XCTAssertEqual(QualityLibrary().columns(BrowserView([.quality, .track]), sorts: sorts)[0].ids,
                       ["lossyHigh", "hiRes", "unknown", "lossyLow", "lossyStandard", "lossless"])
        sorts.value = BrowserSort(field: .count, ascending: true)
        XCTAssertEqual(QualityLibrary().columns(BrowserView([.quality, .track]), sorts: sorts)[0].ids,
                       ["lossless", "lossyStandard", "lossyLow", "unknown", "hiRes", "lossyHigh"])
    }

    func testQualityAlbumTrackShowsOnlyThatTiersTracks() {
        let library = QualityLibrary()
        let view = BrowserView([.quality, .album, .track])

        let high = library.columns(view, anchors: ["lossyHigh", "va::mixed", nil])
        XCTAssertEqual(titles(high[1]), ["Mixed"])
        XCTAssertEqual(titles(high[2]).sorted(), ["High", "High 2", "High 3"])

        let hiRes = library.columns(view, anchors: ["hiRes", nil, nil])
        XCTAssertEqual(titles(hiRes[1]), ["Masters"])
        XCTAssertEqual(titles(hiRes[2]).sorted(), ["Studio", "Studio 2"])
    }

    func testAMixedAlbumAppearsUnderEachTierItHasTracksIn() {
        let library = QualityLibrary()
        let view = BrowserView([.quality, .album, .track])
        for (tier, expected) in [("lossless", ["CD"]), ("lossyHigh", ["High", "High 2", "High 3"]),
                                 ("lossyStandard", ["Standard"]), ("lossyLow", ["Low"]), ("unknown", ["Mystery"])] {
            let cols = library.columns(view, anchors: [tier, "va::mixed", nil])
            XCTAssertEqual(titles(cols[1]), ["Mixed"], tier)
            XCTAssertEqual(titles(cols[2]).sorted(), expected, tier)
        }
        XCTAssertEqual(titles(library.columns(view, anchors: ["hiRes", nil, nil])[1]), ["Masters"],
                       "no hi-res track, so not under Hi-Res")
    }

    func testAQualityLeafIsItsTracks() {
        let library = QualityLibrary()
        let index = library.index
        let picked = BrowserCascade.selectedTracks(view: BrowserView([.album, .quality]), in: index,
                                                   selection: BrowserSelection(anchors: ["va::mixed", "lossyHigh"]),
                                                   context: FacetContext(index: index))
        XCTAssertEqual(picked.map(\.track.title).sorted(), ["High", "High 2", "High 3"])
    }

    // MARK: - Ids

    func testContentIDsFollowDisplayOrder() {
        let cols = columns(.classic, anchors: ["miles", nil, nil])
        XCTAssertEqual(cols[1].ids, ["miles::kob", "miles::bb"])
        XCTAssertEqual(cols[0].ids, ["bjork", "miles"])
    }
}
#endif
