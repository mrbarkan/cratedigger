import XCTest
@testable import CrateDiggerCore

final class DeviceKeepChoicesTests: XCTestCase {
    private let jazz = KeptPlaylist(kind: .crate, name: "Jazz")

    private func choices(_ rules: DeviceKeepRules = DeviceKeepRules(), artists: [String]? = ["Air", "Björk"],
                         filter: String = "") -> DeviceKeepChoices {
        DeviceKeepChoices(playlists: ["Party"], crates: ["Jazz", "Vinyl"], smartCrates: ["Unplayed"],
                          artists: artists, rules: rules, filter: filter)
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
}
