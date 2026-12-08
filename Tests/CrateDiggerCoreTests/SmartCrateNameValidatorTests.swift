#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// A smart crate shares the sidebar with ordinary crates, so its name may not
/// be either kind's, however the case and accents are typed.
final class SmartCrateNameValidatorTests: XCTestCase {

    private func validate(_ name: String, current: String? = nil) -> CrateNameValidation {
        SmartCrateNameValidator.validate(name, crates: ["Personal Crate", "Björk"],
                                         smartCrates: ["Never Played", "Café"], currentName: current)
    }

    func testAFreeNameIsTrimmedAndAccepted() {
        XCTAssertEqual(validate("  Hi-Res  "), .ok("Hi-Res"))
    }

    func testTheNameFollowsTheCrateNameRules() {
        XCTAssertFalse(validate("   ").isValid)
        XCTAssertFalse(validate("a/b").isValid)
        XCTAssertFalse(validate("a:b").isValid)
        XCTAssertFalse(validate(".hidden").isValid)
    }

    func testAnOrdinaryCratesNameIsTaken() {
        XCTAssertEqual(validate("personal crate"), .invalid(reason: "A crate named “personal crate” already exists."))
        XCTAssertFalse(validate("BJORK").isValid, "accents are folded away")
    }

    func testAnotherSmartCratesNameIsTaken() {
        XCTAssertEqual(validate("NEVER PLAYED"), .invalid(reason: "A smart crate named “NEVER PLAYED” already exists."))
        XCTAssertFalse(validate("cafe").isValid)
    }

    /// Renaming a crate to its own name, or changing only its case or
    /// accents, is not a collision with itself.
    func testARenameMayKeepItsOwnName() {
        XCTAssertEqual(validate("Never Played", current: "Never Played"), .ok("Never Played"))
        XCTAssertEqual(validate("never played", current: "Never Played"), .ok("never played"))
        XCTAssertEqual(validate("Cafe", current: "Café"), .ok("Cafe"))
        XCTAssertFalse(validate("Café", current: "Never Played").isValid)
        XCTAssertFalse(validate("Personal Crate", current: "Never Played").isValid)
    }

    func testCollidesFoldsCaseAndAccents() {
        XCTAssertTrue(SmartCrateNameValidator.collides("  jazz ", with: ["Rock", "JAZZ"]))
        XCTAssertTrue(SmartCrateNameValidator.collides("Bjork", with: ["Björk"]))
        XCTAssertFalse(SmartCrateNameValidator.collides("Jazz", with: ["Jazz 2"]))
        XCTAssertFalse(SmartCrateNameValidator.collides("Jazz", with: []))
    }

    /// A smart crate keeps its own name through an edit even when an ordinary
    /// crate has taken it since. Any other crate's name is still refused.
    func testItsOwnNameStaysUsableWhenACrateHasTakenIt() {
        XCTAssertEqual(SmartCrateNameValidator.validate("Jazz", crates: ["Jazz", "Rock"], smartCrates: ["Jazz"],
                                                        currentName: "Jazz"), .ok("Jazz"))
        XCTAssertEqual(SmartCrateNameValidator.validate(" jazz ", crates: ["Jazz"], smartCrates: ["Jazz"],
                                                        currentName: "Jazz"), .ok("jazz"))
        XCTAssertFalse(SmartCrateNameValidator.validate("Rock", crates: ["Jazz", "Rock"], smartCrates: ["Jazz"],
                                                        currentName: "Jazz").isValid)
        XCTAssertFalse(SmartCrateNameValidator.validate("Jazz", crates: ["Jazz"], smartCrates: []).isValid,
                       "a new smart crate gets no exemption")
    }
}
#endif
