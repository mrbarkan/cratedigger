import XCTest
@testable import CrateDiggerCore

final class FirmwareDefaultsTests: XCTestCase {
    func testPodBoxsChangedDefaults() throws {
        let source = try XCTUnwrap(FirmwareCatalogue.source(id: "podbox"))
        XCTAssertEqual(source.changedDefaults, FirmwareDefaults.podBox)
        XCTAssertEqual(source.changedDefaults.map { "\($0.setting): \($0.oldValue) before \($0.before)" }, [
            "volume limit: 6 before 2026-12-01",
            "volume adjustment mode: direct before 2026-12-01",
            "dock and car sound: same before 2026-11-29",
        ])
        XCTAssertFalse(source.changedDefaults.contains { $0.sentence.isEmpty })
        XCTAssertEqual(source.themeRepository, "anthonyfletcher/podbox-themes")
    }

    func testTheOthersHaveNone() {
        for source in FirmwareCatalogue.sources where source.id != "podbox" {
            XCTAssertEqual(source.changedDefaults, [], source.id)
            XCTAssertNil(source.themeRepository, source.id)
        }
    }
}
