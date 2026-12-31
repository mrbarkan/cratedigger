import XCTest
@testable import CrateDiggerCore

/// The firmwares the Firmware page names: a few words each, and a page.
final class FirmwareGuideTests: XCTestCase {
    func testTheFourFirmwares() {
        XCTAssertEqual(FirmwareGuide.entries.map(\.id), ["podbox", "rockpod", "rockwheel", "rockbox"])
        for source in FirmwareCatalogue.sources {
            let entry = FirmwareGuide.entry(id: source.id)
            XCTAssertEqual(entry?.name, source.name)
            XCTAssertEqual(entry?.homepage, source.homepage)
        }
        XCTAssertEqual(FirmwareGuide.entry(id: "rockbox")?.homepage, FirmwareTryList.rockboxPage)
        XCTAssertNil(FirmwareGuide.entry(id: "other"))
    }

    func testEachIsSaidInAFewWords() {
        XCTAssertEqual(Set(FirmwareGuide.entries.map(\.wish)).count, 4)
        for entry in FirmwareGuide.entries { XCTAssertLessThanOrEqual(entry.wish.count, 40, entry.wish) }
    }

    /// As the site has them, with the slash it would send the browser on to.
    func testThePagesOnQuitanda() {
        XCTAssertEqual(FirmwareGuide.entries.map { Quitanda.page(ofFirmware: $0.id).absoluteString },
                       ["https://quitanda.mrbarkan.com/firmware/podbox/", "https://quitanda.mrbarkan.com/firmware/rockpod/",
                        "https://quitanda.mrbarkan.com/firmware/rockwheel/", "https://quitanda.mrbarkan.com/firmware/rockbox/"])
    }
}
