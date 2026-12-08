#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// The on-disk shape of a smart crate, and the field and operator table the
/// editor's menus are built from.
final class SmartCrateModelTests: XCTestCase {

    private func json(_ crate: SmartCrate) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(crate), as: UTF8.self)
    }

    private func decode(_ json: String) throws -> SmartCrate {
        try JSONDecoder().decode(SmartCrate.self, from: Data(json.utf8))
    }

    // MARK: - Coding

    func testRoundTripsThroughJSON() throws {
        let crate = SmartCrate(name: "Never Played FLAC", match: .any, rules: [
            SmartRule(.format, .equals, .text("FLAC")),
            SmartRule(.playCount, .isAtMost, .number(0)),
            SmartRule(.lastPlayed, .isEmpty),
            SmartRule(.dateAdded, .inLastDays, .days(30)),
            SmartRule(.dateAdded, .isBefore, .date(Date(timeIntervalSince1970: 1_000_000))),
        ], scope: .albums, limit: SmartCrate.Limit(count: 50, by: .playCount, descending: false))

        let data = try JSONEncoder().encode(crate)
        XCTAssertEqual(try JSONDecoder().decode(SmartCrate.self, from: data), crate)
    }

    /// The file is meant to be readable and shareable, so the value encodes as
    /// a single-key object naming its type rather than a bare string.
    func testValueEncodesAsATaggedObject() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let text = String(decoding: try encoder.encode(RuleValue.text("FLAC")), as: UTF8.self)
        XCTAssertEqual(text, #"{"text":"FLAC"}"#)
        let none = String(decoding: try encoder.encode(RuleValue.blank), as: UTF8.self)
        XCTAssertEqual(none, #"{"none":true}"#)
        XCTAssertEqual(try JSONDecoder().decode(RuleValue.self, from: Data(none.utf8)), .blank)
    }

    func testAValueOfAnUnknownShapeIsAnErrorNotABlank() {
        XCTAssertThrowsError(try JSONDecoder().decode(RuleValue.self, from: Data(#"{"range":[1,2]}"#.utf8)))
    }

    /// A track crate with no limit writes neither key, so the common file is
    /// name, match and rules.
    func testScopeAndLimitAreWrittenOnlyWhenTheySaySomething() throws {
        let plain = SmartCrate(name: "Jazz", rules: [SmartRule(.genre, .equals, .text("Jazz"))])
        XCTAssertEqual(try json(plain),
                       #"{"match":"all","name":"Jazz","rules":[{"field":"genre","op":"is","value":{"text":"Jazz"}}]}"#)

        var albums = plain
        albums.scope = .albums
        albums.limit = SmartCrate.Limit(count: 10, by: .bitrate)
        let text = try json(albums)
        XCTAssertTrue(text.contains(#""scope":"albums""#))
        XCTAssertTrue(text.contains(#""limit":{"by":"bitrate","count":10,"descending":true}"#))
    }

    func testAFileWithNoScopeAndNoLimitIsATrackCrate() throws {
        let crate = try decode(#"{"name":"Jazz","match":"any","rules":[{"field":"genre","op":"is","value":{"text":"Jazz"}}]}"#)
        XCTAssertEqual(crate.scope, .tracks)
        XCTAssertNil(crate.limit)
        XCTAssertEqual(crate.match, .any)
        XCTAssertEqual(crate.rules, [SmartRule(.genre, .equals, .text("Jazz"))])
    }

    /// An operator that needs no value writes none, and a hand-written rule
    /// may leave it out.
    func testAValuelessRuleOmitsItsValue() throws {
        let crate = SmartCrate(name: "Unrated", rules: [SmartRule(.rating, .isEmpty)])
        XCTAssertEqual(try json(crate), #"{"match":"all","name":"Unrated","rules":[{"field":"rating","op":"isEmpty"}]}"#)
        XCTAssertEqual(try decode(try json(crate)), crate)
    }

    /// A field or operator this build does not know fails the decode, so the
    /// store skips the file instead of loading a crate with a rule missing.
    func testAnUnknownFieldOrOperatorFailsTheDecode() {
        XCTAssertThrowsError(try decode(#"{"name":"X","rules":[{"field":"mood","op":"is","value":{"text":"sad"}}]}"#))
        XCTAssertThrowsError(try decode(#"{"name":"X","rules":[{"field":"genre","op":"soundsLike","value":{"text":"Jazz"}}]}"#))
        XCTAssertThrowsError(try decode(#"{"name":"X","rules":[],"limit":{"count":5,"by":"mood"}}"#))
    }

    func testLimitCountIsNeverBelowOne() throws {
        XCTAssertEqual(SmartCrate.Limit(count: 0, by: .playCount).count, 1)
        var limit = SmartCrate.Limit(count: 5, by: .playCount)
        limit.count = -3
        XCTAssertEqual(limit.count, 1)
        let decoded = try decode(#"{"name":"X","rules":[],"limit":{"count":-2,"by":"playCount"}}"#)
        XCTAssertEqual(decoded.limit, SmartCrate.Limit(count: 1, by: .playCount, descending: true))
    }

    // MARK: - The table the editor reads

    func testEveryFieldDeclaresAKindAndATitle() {
        for field in RuleField.allCases {
            XCTAssertFalse(field.title.isEmpty, "\(field) has no title for the editor")
            XCTAssertFalse(field.kind.operators.isEmpty, "\(field.kind) offers no operators")
        }
        XCTAssertEqual(Set(RuleField.allCases.map(\.title)).count, RuleField.allCases.count)
    }

    func testOperatorTable() {
        XCTAssertEqual(RuleFieldKind.text.operators, [
            .contains, .doesNotContain, .equals, .notEquals,
            .beginsWith, .endsWith, .isEmpty, .isNotEmpty,
        ])
        XCTAssertEqual(RuleFieldKind.number.operators, [
            .equals, .notEquals, .isAtLeast, .isAtMost, .isEmpty, .isNotEmpty,
        ])
        XCTAssertEqual(RuleFieldKind.date.operators, [
            .inLastDays, .notInLastDays, .isBefore, .isAfter, .isEmpty, .isNotEmpty,
        ])
        XCTAssertEqual(RuleFieldKind.choice.operators, [.equals, .notEquals])
        XCTAssertEqual(RuleFieldKind.flag.operators, [.isTrue, .isFalse])
    }

    func testFieldsSitInTheirKinds() {
        XCTAssertEqual(RuleField.title.kind, .text)
        XCTAssertEqual(RuleField.year.kind, .number)
        XCTAssertEqual(RuleField.rating.kind, .number)
        XCTAssertEqual(RuleField.bitDepth.kind, .number)
        XCTAssertEqual(RuleField.discNumber.kind, .number)
        XCTAssertEqual(RuleField.lastPlayed.kind, .date)
        XCTAssertEqual(RuleField.format.kind, .choice)
        XCTAssertEqual(RuleField.quality.kind, .choice)
        XCTAssertEqual(RuleField.hasArtwork.kind, .flag)
    }

    /// No sentence punctuation made of dashes in anything a person reads.
    func testTitlesCarryNoDashes() {
        let strings = RuleField.allCases.map(\.title) + RuleField.allCases.compactMap(\.unit)
            + RuleOperator.allCases.map(\.title) + RuleOperator.allCases.compactMap(\.unit)
            + MatchMode.allCases.map(\.title) + SmartCrate.Scope.allCases.map(\.title)
            + RuleFieldKind.allCases.flatMap { [$0.limitOrderTitle(descending: true), $0.limitOrderTitle(descending: false)] }
        for string in strings {
            XCTAssertNil(string.rangeOfCharacter(from: CharacterSet(charactersIn: "-–—")), string)
        }
    }

    func testValueKindFollowsTheFieldAndOperator() {
        XCTAssertEqual(RuleField.genre.valueKind(for: .contains), .text)
        XCTAssertEqual(RuleField.genre.valueKind(for: .isEmpty), RuleValueKind.none)
        XCTAssertEqual(RuleField.bitrate.valueKind(for: .isAtLeast), .number)
        XCTAssertEqual(RuleField.lastPlayed.valueKind(for: .inLastDays), .days)
        XCTAssertEqual(RuleField.lastPlayed.valueKind(for: .isBefore), .date)
        XCTAssertEqual(RuleField.quality.valueKind(for: .equals), .choice)
        XCTAssertEqual(RuleField.hasArtwork.valueKind(for: .isTrue), RuleValueKind.none)
    }

    func testUnitsNameWhatTheValueIsStoredIn() {
        XCTAssertEqual(RuleField.bitrate.unit, "kbps")
        XCTAssertEqual(RuleField.sampleRate.unit, "Hz")
        XCTAssertEqual(RuleField.duration.unit, "seconds")
        XCTAssertEqual(RuleField.rating.unit, "stars")
        XCTAssertNil(RuleField.year.unit)
        XCTAssertEqual(RuleOperator.inLastDays.unit, "days")
        XCTAssertEqual(RuleField.rating.valueRange, 1...5)
    }

    func testQualityOffersEveryTierAndFormatLeavesItToTheLibrary() {
        XCTAssertEqual(RuleField.quality.fixedChoices?.map(\.value), AudioQuality.allCases.map(\.rawValue))
        XCTAssertEqual(RuleField.quality.fixedChoices?.first?.title, "Hi-Res Lossless")
        XCTAssertNil(RuleField.format.fixedChoices)
        XCTAssertNil(RuleField.genre.fixedChoices)
    }

    func testOnlyNumberAndDateFieldsCanOrderALimit() {
        XCTAssertTrue(RuleField.limitFields.contains(.playCount))
        XCTAssertTrue(RuleField.limitFields.contains(.dateAdded))
        XCTAssertFalse(RuleField.limitFields.contains(.title))
        XCTAssertFalse(RuleField.limitFields.contains(.quality))
        XCTAssertTrue(SmartCrate.Limit(count: 5, by: .bitrate).isValid)
        XCTAssertFalse(SmartCrate.Limit(count: 5, by: .genre).isValid)
        XCTAssertEqual(RuleFieldKind.date.limitOrderTitle(descending: true), "most recent first")
        XCTAssertEqual(RuleFieldKind.number.limitOrderTitle(descending: false), "lowest first")
    }

    func testAStarterRuleIsTheFieldsFirstOperatorWithItsDefault() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(SmartRule.starter(for: .genre), SmartRule(.genre, .contains, .text("")))
        XCTAssertEqual(SmartRule.starter(for: .rating), SmartRule(.rating, .equals, .number(1)))
        XCTAssertEqual(SmartRule.starter(for: .lastPlayed), SmartRule(.lastPlayed, .inLastDays, .days(30)))
        XCTAssertEqual(SmartRule.starter(for: .quality), SmartRule(.quality, .equals, .text("hiRes")))
        XCTAssertEqual(SmartRule.starter(for: .hasArtwork), SmartRule(.hasArtwork, .isTrue))
        XCTAssertEqual(RuleField.dateAdded.defaultValue(for: .isBefore, now: now), .date(now))
    }

    func testARuleIsValidOnlyWithTheShapeItsOperatorNeeds() {
        XCTAssertTrue(SmartRule(.genre, .contains, .text("Jazz")).isValid)
        XCTAssertFalse(SmartRule(.genre, .contains, .text("  ")).isValid)
        XCTAssertFalse(SmartRule(.genre, .contains, .number(4)).isValid)
        XCTAssertFalse(SmartRule(.genre, .isAtLeast, .text("Jazz")).isValid, "not a text operator")
        XCTAssertTrue(SmartRule(.rating, .isEmpty).isValid)
        XCTAssertTrue(SmartRule(.lastPlayed, .inLastDays, .days(7)).isValid)
        XCTAssertFalse(SmartRule(.lastPlayed, .inLastDays, .date(Date())).isValid)
        XCTAssertTrue(SmartRule(.hasArtwork, .isFalse).isValid)
    }

    func testEmptyCrateHasSaneDefaults() {
        let crate = SmartCrate(name: "New Crate")
        XCTAssertEqual(crate.match, .all)
        XCTAssertEqual(crate.scope, .tracks)
        XCTAssertNil(crate.limit)
        XCTAssertTrue(crate.rules.isEmpty)
        XCTAssertEqual(crate.id, "New Crate")
    }

    // MARK: - Duration text

    func testDurationReadsSecondsAndClockText() {
        XCTAssertEqual(RuleDuration.seconds(from: "270"), 270)
        XCTAssertEqual(RuleDuration.seconds(from: " 4:30 "), 270)
        XCTAssertEqual(RuleDuration.seconds(from: "1:02:03"), 3723)
        XCTAssertNil(RuleDuration.seconds(from: "four"))
        XCTAssertNil(RuleDuration.seconds(from: "4:"))
        XCTAssertNil(RuleDuration.seconds(from: "1:2:3:4"))
        XCTAssertNil(RuleDuration.seconds(from: "-5"))
        XCTAssertEqual(RuleDuration.text(forSeconds: 270), "4:30")
        XCTAssertEqual(RuleDuration.text(forSeconds: 3723), "1:02:03")
        XCTAssertEqual(RuleDuration.text(forSeconds: 5), "0:05")
    }
}
#endif
