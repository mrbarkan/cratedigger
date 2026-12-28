import AppKit
@testable import CrateDiggerApp
import CrateDiggerCore
import SwiftUI
import XCTest

/// The Convert Videos sheet: when it may start, and that every state of it
/// lays out. Nothing is read, converted or written.
@MainActor
final class VideosSheetTests: XCTestCase {
    func testAListWithSomethingToAnswerCannotStart() throws {
        let sheet = VideosSheetModel.debugSample("choosing")
        XCTAssertEqual(sheet.startProblem, "1 video needs a change above.")
        let blocked = try XCTUnwrap(sheet.rows.first { $0.needsAnswer })
        sheet.remove(blocked.id)
        XCTAssertNotEqual(sheet.startProblem, "1 video needs a change above.")
        XCTAssertNotNil(sheet.startProblem, "the places have to be looked at again first")
    }

    func testAnotherKindKeepsWhatWasTyped() throws {
        let sheet = VideosSheetModel.debugSample("choosing")
        let id = try XCTUnwrap(sheet.rows.first).id
        sheet.change(id) { $0.details.title = "My Title" }
        sheet.setKind(.musicVideo, for: id)
        XCTAssertEqual(sheet.rows.first?.details.kind, .musicVideo)
        XCTAssertEqual(sheet.rows.first?.details.title, "My Title")
    }

    func testALateStageNeverReopensAFinishedVideo() throws {
        let sheet = VideosSheetModel.debugSample("running")
        let done = try XCTUnwrap(sheet.rows.first { $0.result != nil })
        sheet.show(.converting(0.9), for: done.id)
        XCTAssertNil(sheet.rows.first { $0.id == done.id }?.stage)
    }

    func testNothingIsAddedOnceItRuns() {
        let sheet = VideosSheetModel.debugSample("running")
        let count = sheet.rows.count
        sheet.add([URL(fileURLWithPath: "/nowhere/new.mp4")])
        XCTAssertEqual(sheet.rows.count, count)
        XCTAssertNotNil(sheet.footer)
    }

    func testEscapeClosesTheFinishedReportAndOnlyHidesARunningOne() throws {
        for (state, expected) in [("finished", VideosSheetController.Decision.close), ("running", .hide)] {
            var decisions: [VideosSheetController.Decision] = []
            let host = NSHostingView(rootView: VideosSheetView(sheet: .debugSample(state), maxListHeight: 420) { decisions.append($0) }
                .environment(\.carbon, CarbonTheme.linen))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            let escape = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53))
            XCTAssertTrue(window.performKeyEquivalent(with: escape), state)
            for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertEqual(decisions, [expected], state)
        }
    }

    func testEveryStateLaysOutWithinItsWidth() throws {
        for state in ["choosing", "running", "finished"] {
            for (name, theme) in [("light", CarbonTheme.linen), ("dark", CarbonTheme.carbon)] {
                let sheet = VideosSheetModel.debugSample(state)
                let host = NSHostingView(rootView: VideosSheetView(sheet: sheet, maxListHeight: 420) { _ in }
                    .environment(\.carbon, theme))
                host.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.contentView = host
                for _ in 0 ..< 6 {
                    host.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                }
                XCTAssertEqual(host.fittingSize.width, 760, state)
                XCTAssertGreaterThan(host.fittingSize.height, 200, state)
            }
        }
    }
}
