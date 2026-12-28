import XCTest
@testable import CrateDiggerCore

final class DeviceKeepChoicesTests: XCTestCase {
    private let jazz = KeptPlaylist(kind: .crate, name: "Jazz")

    private func choices(_ rules: DeviceKeepRules = DeviceKeepRules(), artists: [String]? = ["Air", "Björk"],
                         filter: String = "", onlyTicked: Bool = false, songs: [DeviceKeepSource: Int] = [:],
                         isLibraryConnected: Bool = true) -> DeviceKeepChoices {
        DeviceKeepChoices(playlists: ["Party"], crates: ["Jazz", "Vinyl"], smartCrates: ["Unplayed"],
                          artists: artists, rules: rules, filter: filter, onlyTicked: onlyTicked, songs: songs,
                          isLibraryConnected: isLibraryConnected)
    }

    private func tickedNames(_ choices: DeviceKeepChoices) -> [String] {
        choices.groups.flatMap(\.rows).filter(\.isTicked).map(\.source.name)
    }

    func testEverythingThatCanBeTickedInItsGroup() {
        XCTAssertEqual(choices().groups.map(\.title), ["Playlists", "Crates", "Smart crates", "Artists"])
        XCTAssertEqual(choices().groups[1].sources.map(\.name), ["Jazz", "Vinyl"])
    }

    func testTheFilterIgnoresCaseAndAccentsAndDropsEmptyGroups() {
        let found = choices(filter: " bjo ")
        XCTAssertEqual(found.groups.map(\.title), ["Artists"])
        XCTAssertEqual(found.groups[0].sources, [.artist("Björk")])
        XCTAssertEqual(choices(filter: "zzz").groups, [])
    }

    func testATickThatIsGoneStaysToBeUnticked() {
        let gone = KeptPlaylist(kind: .crate, name: "Sold")
        let rules = DeviceKeepRules(lists: [KeptPlaylist(kind: .crate, name: "jazz"), gone], artists: ["Air", "Nobody"])
        XCTAssertEqual(choices(rules).groups.first?.title, "Not in the library")
        XCTAssertEqual(choices(rules).groups.first?.sources, [.list(gone), .artist("Nobody")])
        XCTAssertEqual(choices(rules, artists: nil).groups.first?.sources, [.list(gone)],
                       "the artists are not read yet, so none is missing")
    }

    func testTickingAndUnticking() {
        var preferences = PodBoxPreferences()
        for source in [DeviceKeepSource.list(jazz), .artist("Air")] {
            XCTAssertFalse(preferences.keeps(source))
            preferences.setKeeps(source, true)
            preferences.setKeeps(source, true)
            XCTAssertTrue(preferences.keeps(source))
        }
        XCTAssertEqual(preferences.keepRules, DeviceKeepRules(lists: [jazz], artists: ["Air"]))
        preferences.setKeeps(.list(jazz), false)
        preferences.setKeeps(.artist("Air"), false)
        XCTAssertTrue(preferences.keepRules.isEmpty)
    }

    // MARK: Rows

    func testRowsSayWhatIsTickedAndHowManySongs() {
        let rules = DeviceKeepRules(lists: [jazz], artists: ["Björk"])
        let found = choices(rules, songs: [.list(jazz): 40, .artist("Air"): 0])
        XCTAssertEqual(tickedNames(found), ["Jazz", "Björk"])
        XCTAssertEqual(found.tickedCount, 2)
        XCTAssertEqual(found.groups[1].rows.map(\.songs), [40, nil])
        XCTAssertEqual(found.groups[3].rows.map(\.songs), [0, nil])
        XCTAssertNil(found.emptyLine)
    }

    func testOnlyTheTickedOnes() {
        let rules = DeviceKeepRules(lists: [jazz], artists: ["Björk", "Nobody"])
        let found = choices(rules, onlyTicked: true)
        XCTAssertEqual(found.groups.map(\.title), ["Not in the library", "Crates", "Artists"])
        XCTAssertEqual(found.groups.flatMap(\.sources).map(\.name), ["Nobody", "Jazz", "Björk"])
        let filtered = choices(rules, filter: "jazz", onlyTicked: true)
        XCTAssertEqual(filtered.groups.flatMap(\.sources), [.list(jazz)])
        XCTAssertEqual(filtered.tickedCount, 3, "the count is of all ticks")
    }

    func testWhyThereAreNoRows() {
        XCTAssertEqual(choices(filter: "zzz").emptyLine, "Nothing matches “zzz”.")
        XCTAssertEqual(choices(onlyTicked: true).emptyLine, "Nothing is ticked yet.")
        let none = DeviceKeepChoices(playlists: [], crates: [], smartCrates: [], artists: [], rules: DeviceKeepRules())
        XCTAssertEqual(none.emptyLine, "No crates, playlists or artists yet.")
        let reading = DeviceKeepChoices(playlists: [], crates: [], smartCrates: [], artists: nil, rules: DeviceKeepRules())
        XCTAssertEqual(reading.emptyLine, "Your artists are still being read.")
    }

    /// One kind each, so neither stands for the other.
    func testTwoListsWithTheSameName() {
        let party = KeptPlaylist(kind: .crate, name: "Party")
        let found = DeviceKeepChoices(playlists: ["Party"], crates: ["Party"], smartCrates: [], artists: ["Party"],
                                      rules: DeviceKeepRules(lists: [party]))
        XCTAssertEqual(found.groups.map { $0.rows.map(\.isTicked) }, [[false], [true], [false]])
        XCTAssertEqual(Set(found.groups.flatMap(\.rows).map(\.id)).count, 3)
    }

    /// A crate renamed from "jazz" to "Jazz" is the same crate to a sync, so
    /// its row is ticked and can be unticked.
    func testATickSavedInOtherLetterCase() throws {
        var preferences = PodBoxPreferences()
        preferences.keptPlaylists = [KeptPlaylist(kind: .crate, name: "jazz")]
        let found = choices(preferences.keepRules)
        XCTAssertEqual(found.groups.map(\.title).first, "Playlists", "it is not missing")
        XCTAssertEqual(tickedNames(found), ["Jazz"])
        let row = try XCTUnwrap(found.groups[1].rows.first)
        preferences.setKeeps(row, true)
        XCTAssertEqual(preferences.keptPlaylists.map(\.name), ["jazz"], "ticked already")
        preferences.setKeeps(row, false)
        XCTAssertTrue(preferences.keepRules.isEmpty)
    }

    func testTwoCratesThatDifferOnlyInCase() throws {
        let upper = KeptPlaylist(kind: .crate, name: "Jazz"), lower = KeptPlaylist(kind: .crate, name: "jazz")
        func rows(_ rules: DeviceKeepRules) -> [DeviceKeepChoices.Row] {
            DeviceKeepChoices(playlists: [], crates: ["Jazz", "jazz"], smartCrates: [], artists: [], rules: rules).groups[0].rows
        }
        XCTAssertEqual(rows(DeviceKeepRules(lists: [lower])).map(\.isTicked), [false, true])
        XCTAssertEqual(rows(DeviceKeepRules(lists: [upper, lower])).map(\.ticks), [[.list(upper)], [.list(lower)]])
        var preferences = PodBoxPreferences()
        preferences.keptPlaylists = [upper, lower]
        preferences.setKeeps(rows(preferences.keepRules)[0], false)
        XCTAssertEqual(preferences.keptPlaylists, [lower])
        preferences.setKeeps(rows(preferences.keepRules)[0], true)
        XCTAssertEqual(preferences.keptPlaylists, [lower, upper])
    }

    func testWhileTheArtistsAreReadTickedOnesShowAsArtists() {
        let found = choices(DeviceKeepRules(artists: ["Nobody"]), artists: nil)
        XCTAssertEqual(found.groups.last?.title, "Artists")
        XCTAssertEqual(tickedNames(found), ["Nobody"])
        XCTAssertEqual(found.tickedCount, 1)
    }

    func testWithTheLibraryAwayNothingIsCalledGone() {
        let gone = KeptPlaylist(kind: .crate, name: "Sold")
        let away = choices(DeviceKeepRules(lists: [gone]), isLibraryConnected: false)
        XCTAssertEqual(away.groups.first?.title, "Not found while your library is away")
        XCTAssertEqual(away.groups.first?.rows.first?.ticks, [.list(gone)], "it can be unticked")
    }

    // MARK: Columns

    func testTheKindsStandInTwoColumns() {
        func titles(_ choices: DeviceKeepChoices) -> [[String]] { choices.columns.map { $0.map(\.title) } }
        XCTAssertEqual(titles(choices()), [["Playlists"], ["Crates", "Smart crates"]])
        XCTAssertEqual(choices().wide.map(\.title), ["Artists"], "under them, over the full width")
        let rules = DeviceKeepRules(artists: ["Nobody"])
        XCTAssertEqual(titles(choices(rules)), [["Not in the library", "Playlists"], ["Crates", "Smart crates"]],
                       "what is gone comes first, whatever it was")
        XCTAssertEqual(titles(choices(filter: "zzz")), [[], []])
        XCTAssertEqual(choices(filter: "zzz").wide, [])
    }

    /// Both columns end at about the same height, whatever there is much of.
    func testTheColumnsAreAboutAsTall() {
        func titles(_ playlists: Int, _ crates: Int, _ smart: Int) -> [[String]] {
            func names(_ count: Int) -> [String] { (0..<count).map { "\($0)" } }
            return DeviceKeepChoices(playlists: names(playlists), crates: names(crates), smartCrates: names(smart), artists: [],
                                     rules: DeviceKeepRules()).columns.map { $0.map(\.title) }
        }
        XCTAssertEqual(titles(40, 3, 3), [["Playlists"], ["Crates", "Smart crates"]])
        XCTAssertEqual(titles(3, 3, 40), [["Playlists", "Crates"], ["Smart crates"]])
    }

    func testTheOnlyKindHasTheFullWidth() {
        for (filter, title) in [("bjo", "Artists"), ("party", "Playlists"), ("jazz", "Crates")] {
            let found = choices(filter: filter)
            XCTAssertEqual(found.columns, [[], []])
            XCTAssertEqual(found.wide.map(\.title), [title])
        }
    }

    /// Down, then across, a block at a time.
    func testAWideGroupReadsDownThenAcrossInBlocks() throws {
        func blocks(_ count: Int) throws -> [[[String]]] {
            let artists = (0..<count).map { "\($0)" }
            let found = DeviceKeepChoices(playlists: [], crates: [], smartCrates: [], artists: artists, rules: DeviceKeepRules())
            return try XCTUnwrap(found.wide.first).blocks.map { [$0.left, $0.right].map { $0.map(\.source.name) } }
        }
        XCTAssertEqual(try blocks(1), [[["0"], []]])
        XCTAssertEqual(try blocks(5), [[["0", "1", "2"], ["3", "4"]]])
        let many = try blocks(50)
        XCTAssertEqual(many.count, 3)
        XCTAssertEqual(many[0][0], (0..<12).map(String.init))
        XCTAssertEqual(many[0][1], (12..<24).map(String.init))
        XCTAssertEqual(many[2], [["48"], ["49"]])
    }

    func testNothingTickedMatches() {
        let rules = DeviceKeepRules(lists: [jazz])
        let hidden = choices(rules, filter: "vinyl", onlyTicked: true)
        XCTAssertEqual(hidden.emptyLine, "Nothing ticked matches “vinyl”.")
        XCTAssertTrue(hidden.canShowAll)
        XCTAssertFalse(choices(rules, filter: "zzz", onlyTicked: true).canShowAll, "there would be none either")
        XCTAssertTrue(choices(onlyTicked: true).canShowAll)
        XCTAssertFalse(choices(filter: "zzz").canShowAll)
        XCTAssertFalse(choices(rules, onlyTicked: true).canShowAll, "some are shown")
    }

    /// Else half the room stays empty.
    func testOneKindOfListHasTheFullWidthToo() {
        let left = DeviceKeepChoices(playlists: ["Party"], crates: ["Jazz"], smartCrates: [], artists: [], rules: DeviceKeepRules())
        XCTAssertEqual(left.columns.map { $0.map(\.title) }, [["Playlists"], ["Crates"]])
        let right = DeviceKeepChoices(playlists: [], crates: [], smartCrates: ["Unplayed"], artists: ["Air"], rules: DeviceKeepRules())
        XCTAssertEqual(right.columns, [[], []])
        XCTAssertEqual(right.wide.map(\.title), ["Smart crates", "Artists"], "neither leaves half the width empty")
    }

    /// Typed in the filter, the list is made again at each key.
    func testALargeLibraryIsQuick() {
        let artists = (0..<2_000).map { "Artist \($0)" }, crates = (0..<300).map { "Crate \($0)" }
        let rules = DeviceKeepRules(lists: crates.prefix(100).map { KeptPlaylist(kind: .crate, name: $0) },
                                    artists: Array(artists.prefix(500)))
        let start = Date()
        for filter in ["", "a", "ar", "art", "arti"] {
            _ = DeviceKeepChoices(playlists: [], crates: crates, smartCrates: [], artists: artists, rules: rules, filter: filter)
        }
        let each = Date().timeIntervalSince(start) / 5
        print("DeviceKeepChoices of 2,300 rows: \(Int(each * 1000)) ms")
        XCTAssertLessThan(each, 0.25, "generous, as this is a debug build")
    }
}
