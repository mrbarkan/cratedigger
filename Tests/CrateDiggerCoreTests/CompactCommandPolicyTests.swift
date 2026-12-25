#if canImport(XCTest)
import XCTest
@testable import CrateDiggerCore

final class CompactCommandPolicyTests: XCTestCase {
    func testEverythingIsAvailableInTheFullLayout() {
        for command in PlayerCommand.allCases {
            XCTAssertEqual(CompactCommandPolicy.availability(command, in: .full), .available, "\(command)")
        }
    }

    func testBrowserCommandsExpandFirstInCompact() {
        for command in [PlayerCommand.find, .goToCurrentSong, .selectDisplay] {
            XCTAssertEqual(CompactCommandPolicy.availability(command, in: .compact), .expandsFirst, "\(command)")
        }
    }

    func testSelectionCommandsAreDisabledInCompact() {
        let selection: [PlayerCommand] = [.revealSelection, .convertSelected, .transferToDevice,
                                          .playNextSelection, .playLastSelection, .rate,
                                          .browserKeyboard, .selectAll]
        for command in selection {
            XCTAssertEqual(CompactCommandPolicy.availability(command, in: .compact), .disabled, "\(command)")
        }
    }

    /// Arrows and ⌘A move the browser selection through the key monitor and
    /// the responder chain, not a menu item, so they need the policy too.
    func testBrowserKeyboardAndSelectAllAreDisabledInCompact() {
        XCTAssertEqual(CompactCommandPolicy.availability(.browserKeyboard, in: .compact), .disabled)
        XCTAssertEqual(CompactCommandPolicy.availability(.selectAll, in: .compact), .disabled)
        XCTAssertEqual(CompactCommandPolicy.availability(.browserKeyboard, in: .full), .available)
    }

    /// A sheet from the root needs no browser, so it opens over the deck.
    func testNewSmartCrateWorksInCompact() {
        XCTAssertEqual(CompactCommandPolicy.availability(.newSmartCrate, in: .compact), .available)
    }

    /// A device page hides the browser, so nothing may act on its selection.
    func testEveryCommandForTheLayoutAndTheDevicePage() {
        typealias Row = (full: CommandAvailability, compact: CommandAvailability,
                         page: CommandAvailability, compactPage: CommandAvailability)
        let layoutDecides: Row = (.available, .expandsFirst, .available, .expandsFirst)
        let selection: Row = (.available, .disabled, .disabled, .disabled)
        // No compact screen offers these two, so compact leaves them alone.
        let pageOnly: Row = (.available, .available, .disabled, .disabled)
        let rows: [PlayerCommand: Row] = [
            .find: layoutDecides, .goToCurrentSong: layoutDecides, .selectDisplay: layoutDecides,
            .newSmartCrate: (.available, .available, .available, .available),
            .revealSelection: selection, .convertSelected: selection, .transferToDevice: selection,
            .playNextSelection: selection, .playLastSelection: selection, .rate: selection,
            .browserKeyboard: selection, .selectAll: selection,
            .editTags: pageOnly, .moveToTrash: pageOnly,
        ]
        XCTAssertEqual(Set(rows.keys), Set(PlayerCommand.allCases), "a new command needs a row here")
        for (command, row) in rows {
            let policy = CompactCommandPolicy.self
            XCTAssertEqual(policy.availability(command, in: .full), row.full, "\(command)")
            XCTAssertEqual(policy.availability(command, in: .compact), row.compact, "\(command)")
            XCTAssertEqual(policy.availability(command, in: .full, onDevicePage: true), row.page, "\(command)")
            XCTAssertEqual(policy.availability(command, in: .compact, onDevicePage: true), row.compactPage, "\(command)")
        }
    }
}
#endif
