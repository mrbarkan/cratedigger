#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// Smart crates live beside the membership lists in the crates index folder,
/// one small JSON file each.
final class SmartCrateStoreTests: XCTestCase {

    private func crate(_ name: String) -> SmartCrate {
        SmartCrate(name: name, match: .all, rules: [SmartRule(.genre, .equals, .text("Jazz"))])
    }

    private func withStore(_ body: (SmartCrateStore, URL) throws -> Void) throws {
        try withTemporaryDirectory(prefix: "smart-crates") { directory in
            try body(SmartCrateStore(directory: directory), directory)
        }
    }

    private func write(_ text: String, as name: String, in directory: URL) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent(name))
    }

    func testSaveAndLoadRoundTrip() throws {
        try withStore { store, _ in
            let full = SmartCrate(name: "Recent Albums", match: .any, rules: [
                SmartRule(.dateAdded, .isAfter, .date(Date(timeIntervalSince1970: 1_700_000_000))),
                SmartRule(.rating, .isEmpty),
            ], scope: .albums, limit: SmartCrate.Limit(count: 20, by: .dateAdded))
            try store.save(full)
            XCTAssertEqual(store.load(name: "Recent Albums"), full)
            XCTAssertEqual(store.url(for: "Recent Albums").lastPathComponent, "Recent Albums.cdsmart")
        }
    }

    func testListIsAlphabeticalAndIgnoresOtherFiles() throws {
        try withStore { store, directory in
            try store.save(crate("Zulu"))
            try store.save(crate("alpha"))
            try write("[]", as: "Ordinary.cdcrate", in: directory)
            try write("{}", as: "library.cdtracks", in: directory)

            let listing = store.list()
            XCTAssertEqual(listing.crates.map(\.name), ["alpha", "Zulu"])
            XCTAssertTrue(listing.unreadable.isEmpty)
            XCTAssertEqual(store.all(), listing.crates)
        }
    }

    func testAMissingFolderListsNothing() {
        let store = SmartCrateStore(directory: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)"))
        XCTAssertEqual(store.list(), SmartCrateStore.Listing(crates: [], unreadable: []))
        XCTAssertNil(store.load(name: "Jazz"))
    }

    func testDeleteRemovesTheFileAndIsSafeWhenMissing() throws {
        try withStore { store, _ in
            try store.save(crate("Jazz"))
            try store.delete(name: "Jazz")
            XCTAssertNil(store.load(name: "Jazz"))
            XCTAssertNoThrow(try store.delete(name: "Jazz"))
        }
    }

    /// A corrupt or hand-broken file is skipped and reported, not fatal: one
    /// bad crate must not cost the other nine.
    func testACorruptFileIsSkippedAndReported() throws {
        try withStore { store, directory in
            try store.save(crate("Good"))
            try write("not json", as: "Broken.cdsmart", in: directory)

            let listing = store.list()
            XCTAssertEqual(listing.crates.map(\.name), ["Good"])
            XCTAssertEqual(listing.unreadable.map(\.lastPathComponent), ["Broken.cdsmart"])
            XCTAssertNil(store.load(name: "Broken"))
        }
    }

    /// A crate from a newer build, with a field or operator this one does not
    /// know, is not loaded with the rule dropped: it is skipped whole, its
    /// file is left byte for byte, and its name stays taken so a new crate
    /// cannot be saved over it.
    func testAFileFromANewerBuildIsLeftAloneAndItsNameStaysTaken() throws {
        try withStore { store, directory in
            let newer = #"{"match":"all","name":"Moody","rules":[{"field":"mood","op":"is","value":{"text":"sad"}}]}"#
            try write(newer, as: "Moody.cdsmart", in: directory)
            try store.save(crate("Jazz"))

            let listing = store.list()
            XCTAssertEqual(listing.crates.map(\.name), ["Jazz"])
            XCTAssertEqual(listing.unreadable.map(\.lastPathComponent), ["Moody.cdsmart"])
            XCTAssertEqual(listing.takenNames.sorted(), ["Jazz", "Moody"])
            XCTAssertFalse(SmartCrateNameValidator.validate("moody", crates: [], smartCrates: listing.takenNames).isValid)
            XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("Moody.cdsmart"), encoding: .utf8), newer)
        }
    }

    /// The file is meant to be read and shared, so it is pretty-printed with
    /// sorted keys, the same contract an authored theme gets.
    func testTheFileIsHumanReadable() throws {
        try withStore { store, _ in
            let example = SmartCrate(name: "Best Sounding Albums", match: .all, rules: [
                SmartRule(.quality, .equals, .text(AudioQuality.hiRes.rawValue)),
                SmartRule(.rating, .isNotEmpty),
            ], scope: .albums, limit: SmartCrate.Limit(count: 25, by: .bitrate))
            try store.save(example)
            let text = try String(contentsOf: store.url(for: example.name), encoding: .utf8)
            XCTAssertEqual(text, """
            {
              "limit" : {
                "by" : "bitrate",
                "count" : 25,
                "descending" : true
              },
              "match" : "all",
              "name" : "Best Sounding Albums",
              "rules" : [
                {
                  "field" : "quality",
                  "op" : "is",
                  "value" : {
                    "text" : "hiRes"
                  }
                },
                {
                  "field" : "rating",
                  "op" : "isNotEmpty"
                }
              ],
              "scope" : "albums"
            }
            """)
        }
    }

    func testDatesAreWrittenAsISO8601() throws {
        try withStore { store, _ in
            try store.save(SmartCrate(name: "Old", rules: [
                SmartRule(.dateAdded, .isBefore, .date(Date(timeIntervalSince1970: 1_700_000_000))),
            ]))
            let text = try String(contentsOf: store.url(for: "Old"), encoding: .utf8)
            XCTAssertTrue(text.contains("\"date\" : \"2023-11-14T22:13:20Z\""), text)
        }
    }

    func testMissingDirectoryIsCreatedOnSave() throws {
        try withStore { _, directory in
            let nested = SmartCrateStore(directory: directory.appendingPathComponent("Deeper", isDirectory: true))
            try nested.save(crate("Jazz"))
            XCTAssertEqual(nested.load(name: "Jazz")?.name, "Jazz")
        }
    }

    /// A file renamed in Finder is the crate its new name says it is, so a
    /// later save lands on that same file instead of making a second one.
    func testTheFileNameWinsOverTheNameInside() throws {
        try withStore { store, directory in
            try store.save(crate("Jazz"))
            try FileManager.default.moveItem(at: store.url(for: "Jazz"), to: store.url(for: "Late Night"))

            XCTAssertEqual(store.all().map(\.name), ["Late Night"])
            try store.save(try XCTUnwrap(store.load(name: "Late Night")))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["Late Night.cdsmart"])
        }
    }

    func testRenameMovesTheFileAndRewritesTheName() throws {
        try withStore { store, directory in
            try store.save(crate("Jazz"))
            try store.rename(from: "Jazz", to: "Late Night")

            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["Late Night.cdsmart"])
            XCTAssertEqual(store.load(name: "Late Night"), crate("Late Night"))
            let text = try String(contentsOf: store.url(for: "Late Night"), encoding: .utf8)
            XCTAssertTrue(text.contains("\"name\" : \"Late Night\""))
        }
    }

    func testRenameChangesCaseAlone() throws {
        try withStore { store, directory in
            try store.save(crate("jazz"))
            try store.rename(from: "jazz", to: "Jazz")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["Jazz.cdsmart"])
            XCTAssertEqual(store.all().map(\.name), ["Jazz"])
        }
    }

    /// A new crate never replaces a file that turned up since its name was
    /// checked; an edit of an existing crate still saves over its own file.
    func testANewCrateRefusesANameAlreadyOnDisk() throws {
        try withStore { store, _ in
            var theirs = crate("Shared")
            theirs.match = .any
            try store.save(theirs, asNew: true)
            XCTAssertThrowsError(try store.save(crate("Shared"), asNew: true)) { error in
                XCTAssertEqual(error as? SmartCrateStore.StoreError, .nameTaken("Shared"))
            }
            XCTAssertEqual(store.load(name: "Shared")?.match, .any, "the file there is untouched")
            XCTAssertNoThrow(try store.save(crate("Shared")))
            XCTAssertEqual(store.load(name: "Shared")?.match, .all)
        }
    }

    func testRenameRefusesATakenNameAndAMissingCrate() throws {
        try withStore { store, _ in
            try store.save(crate("Jazz"))
            try store.save(SmartCrate(name: "Rock", rules: [SmartRule(.genre, .equals, .text("Rock"))]))

            XCTAssertThrowsError(try store.rename(from: "Jazz", to: "Rock")) { error in
                XCTAssertEqual(error as? SmartCrateStore.StoreError, .nameTaken("Rock"))
            }
            XCTAssertEqual(store.load(name: "Jazz"), crate("Jazz"))
            XCTAssertEqual(store.load(name: "Rock")?.rules, [SmartRule(.genre, .equals, .text("Rock"))])
            XCTAssertThrowsError(try store.rename(from: "Nope", to: "Other"))
        }
    }
}
#endif
