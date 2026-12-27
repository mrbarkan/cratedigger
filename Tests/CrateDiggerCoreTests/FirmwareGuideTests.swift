import XCTest
@testable import CrateDiggerCore

/// The guide to the four firmwares: each thing said has the page it was read
/// from, and is short and plain enough for the page it stands on.
final class FirmwareGuideTests: XCTestCase {
    /// Where the pages of each project are.
    private let homes = [
        "podbox": "https://github.com/anthonyfletcher/podbox",
        "rockpod": "https://github.com/nuxcodes/rockpod",
        "rockwheel": "https://github.com/ssarkisy/RockWheel",
        "rockbox": "https://www.rockbox.org/",
    ]

    private func claims(of entry: FirmwareGuide.Entry) -> [FirmwareGuide.Said] {
        [entry.what, entry.models] + entry.goodAt + entry.goodToKnow
            + FirmwareGuide.compare.compactMap { $0.cells[entry.id] }
    }

    private var allTexts: [String] {
        FirmwareGuide.whatIsAFirmware(canChange: true) + FirmwareGuide.whatIsAFirmware(canChange: false)
            + [FirmwareGuide.applesSoftware.text, FirmwareGuide.applesSoftwareShort.text, FirmwareGuide.notStated]
            + FirmwareGuide.entries.flatMap { [$0.name, $0.wish] + claims(of: $0).map(\.text) }
            + FirmwareGuide.compare.map(\.title)
    }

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

    /// Its servers ask automated visitors to stay away; the others are looked up.
    func testOnlyRockboxHasAReleaseWrittenByHand() throws {
        XCTAssertEqual(FirmwareGuide.entries.filter { $0.handWritten != nil }.map(\.id), ["rockbox"])
        let release = try XCTUnwrap(FirmwareGuide.entry(id: "rockbox")?.handWritten)
        XCTAssertNotNil(FirmwareText.day(ofISO: release.day))
        XCTAssertTrue(release.page.absoluteString.hasPrefix(homes["rockbox"]!))
    }

    func testEachClaimIsFromAPageOfItsProject() throws {
        for entry in FirmwareGuide.entries {
            let home = try XCTUnwrap(homes[entry.id])
            for claim in claims(of: entry) {
                let page = claim.page.absoluteString
                XCTAssertTrue(page == home || page.hasPrefix(home.hasSuffix("/") ? home : home + "/"), "\(claim)")
                XCTAssertNotEqual(claim.page.host, "download.rockbox.org")
            }
        }
        XCTAssertTrue(homes.values.contains { FirmwareGuide.applesSoftware.page.absoluteString.hasPrefix($0) })
        XCTAssertNotNil(FirmwareText.day(ofISO: FirmwareGuide.readOn))
    }

    func testTheComparisonIsAboutTheFour() {
        XCTAssertEqual(FirmwareGuide.compare.count, 12)
        XCTAssertEqual(Set(FirmwareGuide.compare.map(\.id)).count, 12)
        XCTAssertEqual(Set(FirmwareGuide.compare.map(\.title)).count, 12)
        let known = Set(FirmwareGuide.entries.map(\.id))
        for row in FirmwareGuide.compare {
            XCTAssertTrue(Set(row.cells.keys).isSubset(of: known), row.id)
            XCTAssertFalse(row.cells.isEmpty, row.id)
            for id in known { XCTAssertEqual(row.text(for: id), row.cells[id]?.text ?? "Not stated") }
        }
    }

    func testTheTextsArePlain() {
        for text in allTexts {
            XCTAssertFalse(text.isEmpty)
            XCTAssertEqual(text, text.trimmingCharacters(in: .whitespacesAndNewlines))
            for sign in ["http", "www.", ".com", ".org", "*", "_", "`", "[", "]", "#", "|", "<", ">", "\n",
                         "\u{2013}", "\u{2014}", " - ", "--"] {
                XCTAssertFalse(text.contains(sign), "\"\(sign)\" in: \(text)")
            }
        }
    }

    func testTheTextsFitTheirPlace() {
        for canChange in [true, false] {
            let texts = FirmwareGuide.whatIsAFirmware(canChange: canChange)
            XCTAssertEqual(texts.count, 2)
            for text in texts { XCTAssertLessThanOrEqual(text.count, 200, text) }
            XCTAssertEqual(texts.joined().contains("CrateDigger can"), canChange)
        }
        XCTAssertEqual(Set(FirmwareGuide.entries.map(\.wish)).count, 4)
        for entry in FirmwareGuide.entries {
            XCTAssertLessThanOrEqual(entry.wish.count, 40, entry.wish)
            XCTAssertLessThanOrEqual(entry.what.text.count, 140, entry.what.text)
            XCTAssertLessThanOrEqual(entry.models.text.count, 140, entry.models.text)
            for list in [entry.goodAt, entry.goodToKnow] {
                XCTAssertTrue((3...5).contains(list.count), entry.id)
                XCTAssertEqual(Set(list.map(\.text)).count, list.count)
                for claim in list { XCTAssertLessThanOrEqual(claim.text.count, 64, claim.text) }
            }
        }
        for row in FirmwareGuide.compare {
            XCTAssertLessThanOrEqual(row.title.count, 20, row.title)
            for cell in row.cells.values { XCTAssertLessThanOrEqual(cell.text.count, 44, cell.text) }
        }
    }
}
