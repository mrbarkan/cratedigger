import XCTest
@testable import CrateDiggerCore

/// The library assistant's Settings switch (2.4) writes the key the old
/// Terminal-only switch used, so a beta tester who turned it on with
/// `defaults write` finds it still on, and the switch and Terminal agree.
final class AssistantPreferenceTests: XCTestCase {

    func testOffByDefault() {
        let store = PreferencesStore(defaults: makeScratchDefaults())
        XCTAssertFalse(store.assistantEnabled)
    }

    func testReadsTheTerminalSwitch() {
        let defaults = makeScratchDefaults()
        defaults.set(true, forKey: "cratedigger.labs.llm")
        XCTAssertTrue(PreferencesStore(defaults: defaults).assistantEnabled)
    }

    func testSwitchWritesTheSameKey() {
        let defaults = makeScratchDefaults()
        let store = PreferencesStore(defaults: defaults)

        store.assistantEnabled = true
        XCTAssertTrue(defaults.bool(forKey: "cratedigger.labs.llm"))

        store.assistantEnabled = false
        XCTAssertFalse(defaults.bool(forKey: "cratedigger.labs.llm"))
        XCTAssertFalse(store.assistantEnabled)
    }
}
