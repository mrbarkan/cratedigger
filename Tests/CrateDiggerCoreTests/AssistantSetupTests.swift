import AssistantKit
import XCTest

/// Settings shows one next step for the library assistant; these pin which.
final class AssistantSetupTests: XCTestCase {
    private let launched = Date(timeIntervalSince1970: 1_000)

    private func step(
        enabled: Bool = true,
        helperExists: Bool = true,
        isListening: Bool = true,
        listenError: String? = nil,
        claudeDesktopInstalled: Bool = true,
        config: ClaudeDesktopConfig.Status = .installed,
        claudeLaunchedAt: Date? = Date(timeIntervalSince1970: 1_000),
        configWrittenAt: Date? = Date(timeIntervalSince1970: 500)
    ) -> AssistantSetup {
        AssistantSetup.step(enabled: enabled, helperExists: helperExists, isListening: isListening,
                            listenError: listenError, claudeDesktopInstalled: claudeDesktopInstalled,
                            config: config, claudeLaunchedAt: claudeLaunchedAt,
                            configWrittenAt: configWrittenAt)
    }

    func testOffWinsOverEverything() {
        XCTAssertEqual(step(enabled: false, helperExists: false, isListening: false), .off)
    }

    func testMissingHelperComesBeforeTheSocket() {
        XCTAssertEqual(step(helperExists: false, isListening: false), .noHelper)
    }

    func testSocketFailureCarriesItsReason() {
        XCTAssertEqual(step(isListening: false, listenError: "Address in use"), .notListening("Address in use"))
    }

    func testNoClaudeDesktop() {
        XCTAssertEqual(step(claudeDesktopInstalled: false, config: .notInstalled), .noClaudeDesktop)
    }

    func testMissingOrForeignEntryAsksToAdd() {
        XCTAssertEqual(step(config: .notInstalled), .addToClaudeDesktop)
        XCTAssertEqual(step(config: .pointsElsewhere("/old/CrateDiggerMCP")), .addToClaudeDesktop)
    }

    func testClosedClaudeDesktopAsksToOpen() {
        XCTAssertEqual(step(claudeLaunchedAt: nil), .openClaudeDesktop)
    }

    func testEntryWrittenAfterLaunchAsksForRestart() {
        XCTAssertEqual(step(configWrittenAt: launched.addingTimeInterval(30)), .restartClaudeDesktop)
    }

    func testEntryWrittenBeforeLaunchIsReady() {
        XCTAssertEqual(step(configWrittenAt: launched.addingTimeInterval(-30)), .ready)
    }

    func testUnknownWriteTimeCountsAsLoaded() {
        XCTAssertEqual(step(configWrittenAt: nil), .ready)
    }
}
