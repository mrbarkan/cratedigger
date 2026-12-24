import XCTest
@testable import CrateDiggerCore

final class FirmwareSourceTests: XCTestCase {
    func testTheCatalogueHasThreeSourcesForTheVideoOnly() {
        XCTAssertEqual(FirmwareCatalogue.sources.map(\.id), ["podbox", "rockpod", "rockwheel"])
        for source in FirmwareCatalogue.sources {
            XCTAssertEqual(Array(source.assetNames.keys), ["ipodvideo"], source.id)
            XCTAssertEqual(source.homepage.absoluteString, "https://github.com/\(source.repository)")
            XCTAssertFalse(source.musicNote.isEmpty)
        }
        XCTAssertEqual(FirmwareCatalogue.source(id: "rockwheel")?.name, "RockWheel")
        XCTAssertNil(FirmwareCatalogue.source(id: "other"))
    }

    func testPodBoxPrefersTheZipWithoutTools() {
        XCTAssertEqual(FirmwareCatalogue.source(id: "podbox")?.assetNames["ipodvideo"],
                       ["rockbox-ipodvideo-5g-no-tools.zip", "rockbox-ipodvideo-5g.zip"])
    }
}
