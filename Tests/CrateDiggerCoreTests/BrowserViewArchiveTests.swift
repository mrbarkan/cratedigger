#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class BrowserViewArchiveTests: XCTestCase {

    private let saved = Data(#"""
    {"crate:Jazz":{"facets":["genre","track"]},
     "smart:Hi-Res":{"facets":["hologram","album","track"]},
     "localAll":{"facets":["artist","album","track"]},
     "playlist:Odd":"not a view"}
    """#.utf8)

    func testOneUnknownFacetCostsOnlyItsOwnEntry() {
        let views = BrowserViewArchive.views(in: saved)
        XCTAssertEqual(views, [
            "crate:Jazz": BrowserView([.genre, .track]),
            "localAll": BrowserView([.artist, .album, .track]),
        ])
    }

    func testNothingAndRubbishReadAsNoViews() {
        XCTAssertEqual(BrowserViewArchive.views(in: nil), [:])
        XCTAssertEqual(BrowserViewArchive.views(in: Data("[1,2]".utf8)), [:])
        XCTAssertEqual(BrowserViewArchive.views(in: Data("nonsense".utf8)), [:])
    }

    func testWhatThisBuildWroteReadsBack() throws {
        let views = ["a": BrowserView([.quality, .album, .track]), "b": BrowserView([.track])]
        let data = BrowserViewArchive.data(for: views, keepingUnreadableIn: nil)
        XCTAssertEqual(BrowserViewArchive.views(in: data), views)
        // The shape a plain encode gave, so an older build still reads it.
        XCTAssertEqual(try JSONDecoder().decode([String: BrowserView].self, from: XCTUnwrap(data)), views)
    }

    func testAWriteKeepsTheEntriesItCouldNotRead() throws {
        var views = BrowserViewArchive.views(in: saved)
        views["crate:Jazz"] = nil                       // removed on purpose
        views["localAll"] = BrowserView([.album, .track])
        let data = try XCTUnwrap(BrowserViewArchive.data(for: views, keepingUnreadableIn: saved))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["smart:Hi-Res", "localAll", "playlist:Odd"])
        XCTAssertEqual((object["smart:Hi-Res"] as? [String: [String]])?["facets"], ["hologram", "album", "track"])
        XCTAssertEqual(BrowserViewArchive.views(in: data), ["localAll": BrowserView([.album, .track])])
    }

    func testPreferencesReadAndWriteThroughTheArchive() throws {
        let suite = "BrowserViewArchiveTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = PreferencesStore(defaults: defaults)
        prefs.savedBrowserViews = ["localAll": BrowserView([.artist, .track])]
        XCTAssertEqual(prefs.savedBrowserViews, ["localAll": BrowserView([.artist, .track])])
    }
}
#endif
