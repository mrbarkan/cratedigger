import AppKit
@testable import CrateDiggerApp
import CrateDiggerCore
import SwiftUI
import XCTest

/// The firmware sheet: every stage of it lays out in both looks, and Return and
/// Escape press what is safe. Nothing is installed: there is no library behind it.
@MainActor
final class FirmwareSheetTests: XCTestCase {
    private var iPod: URL!

    override func setUp() async throws {
        iPod = FileManager.default.temporaryDirectory.appendingPathComponent("FirmwareSheet-\(UUID().uuidString)")
        for (folder, day) in [(".rockbox", "261113"), (".rockbox-cd-podbox-20261010", "261010")] {
            let url = iPod.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("image".utf8).write(to: url.appendingPathComponent("rockbox.ipod"))
            try Data("Target: ipodvideo\nVersion: abc-\(day)\n".utf8).write(to: url.appendingPathComponent("rockbox-info.txt"))
        }
        try FileManager.default.createDirectory(at: iPod.appendingPathComponent(".rockbox-cd-new"),
                                                withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: iPod) }

    private func sheet(_ action: FirmwareAction) throws -> FirmwareSheetModel {
        let state = FirmwareState(
            installs: FirmwareInstallFinder.installs(volumeRoot: iPod),
            situation: .decide(try FirmwareSituation.look(volumeRoot: iPod), record: nil))
        XCTAssertEqual(state.installs.count, 2)
        return FirmwareSheetModel(library: nil, profileID: UUID(), deviceName: "IPOD", state: state, action: action)
    }

    private func offer() throws -> FirmwareOffer {
        let source = try XCTUnwrap(FirmwareCatalogue.source(id: "podbox"))
        let json = #"{"name":"Latest","tag_name":"latest","body":"- One\n- Two","assets":[{"name":"\#(source.assetNames["ipodvideo"]![0])","browser_download_url":"https://github.com/a/b.zip","size":5,"digest":"sha256:\#(String(repeating: "ab", count: 32))","updated_at":"2026-12-23T10:00:00Z"}]}"#
        let release = try FirmwareRelease.parse(Data(json.utf8), source: source, target: "ipodvideo")
        try FileManager.default.createDirectory(at: iPod.appendingPathComponent(".rockbox/themes"), withIntermediateDirectories: true)
        try Data().write(to: iPod.appendingPathComponent(".rockbox/themes/Jive.cfg"))
        try Data("a: b\n".utf8).write(to: iPod.appendingPathComponent(".rockbox/config.cfg"))
        let preview = try FirmwareUpdatePreview.read(folder: iPod.appendingPathComponent(".rockbox"), buildDay: "2026-11-13",
                                                     receipt: nil, source: source, brings: ["rockbox.ipod"])
        XCTAssertFalse(preview.changedDefaults.isEmpty)
        return FirmwareOffer(source: source, release: release, parkedAs: nil, preview: preview)
    }

    private func flow(_ job: FirmwareJob, _ change: (inout FirmwareRunFlow) -> Void) -> FirmwareRunFlow {
        var flow = FirmwareRunFlow()
        flow.start(job)
        change(&flow)
        return flow
    }

    /// Every stage the sheet draws.
    private func samples() throws -> [(String, FirmwareSheetModel)] {
        let parked = ".rockbox-cd-podbox-20261010"
        var all = try [FirmwareAction.goBack(parked), .switchTo(parked), .remove([parked]), .putBackACopy, .finish]
            .map { ("\($0)", try sheet($0)) }
        func add(_ name: String, _ job: FirmwareJob, _ change: (inout FirmwareRunFlow) -> Void) throws {
            let sheet = try sheet(.update)
            sheet.debugShow(flow(job, change), job: job)
            all.append((name, sheet))
        }
        let update = try sheet(.update)
        update.debugShow(FirmwareRunFlow(), offer: try offer())
        all.append(("update", update))
        try add("running", .update) { $0.show(.backingUp, 0.4) }
        try add("stopping", .update) { $0.show(.checkingDisk, nil); $0.stop(.owner) }
        try add("no answer", .update) { $0.show(.preparing, 0.4); $0.noAnswer() }
        try add("question", .switchTo(parked)) {
            $0.end(.failure(FirmwareInstallError.unproven(parked)), on: "IPOD", before: nil)
        }
        try add("done", .update) {
            $0.end(.success(.installed(FirmwareRunReport(
                parkedAs: parked, liveTitle: "PodBox", liveBuild: "build of 23 Dec 2026", notes: ["A note."],
                wasWithoutLive: false, removable: [parked]))), on: "IPOD", before: "PodBox of 13 Nov 2026")
        }
        try add("failed", .update) { $0.end(.failure(CancellationError()), on: "IPOD", before: nil) }
        return all
    }

    private func host(_ sheet: FirmwareSheetModel, theme: CarbonTheme, onClose: @escaping () -> Void = {}) -> NSWindow {
        let host = NSHostingView(rootView: FirmwareSheetView(sheet: sheet, maxContentHeight: 420, onClose: onClose)
            .environment(\.carbon, theme))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0 ..< 4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return window
    }

    func testEveryStageLaysOutWithinItsWidth() throws {
        for (name, sheet) in try samples() {
            for (look, theme) in [("light", CarbonTheme.linen), ("dark", CarbonTheme.carbon)] {
                let window = host(sheet, theme: theme)
                defer { window.close() }
                let view = try XCTUnwrap(window.contentView)
                view.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
                XCTAssertEqual(view.fittingSize.width, FirmwareSheetView.sheetWidth, name)
                XCTAssertGreaterThan(view.fittingSize.height, 120, name)
                // `CRATEDIGGER_SNAPSHOTS=<folder>` keeps the pictures.
                if let folder = ProcessInfo.processInfo.environment["CRATEDIGGER_SNAPSHOTS"],
                   let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: picture)
                    let file = "firmware-\(name.prefix(12))-\(look).png".replacingOccurrences(of: "/", with: "-")
                    try picture.representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: folder).appendingPathComponent(file))
                }
            }
        }
    }

    private func press(_ character: String, code: UInt16, in window: NSWindow) throws -> Bool {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: character,
            charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
        let isTaken = window.performKeyEquivalent(with: event)
        for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return isTaken
    }

    /// Both keys mean the answer that changes nothing.
    func testReturnAndEscapeAreSafeInAQuestion() throws {
        for (character, code) in [("\r", UInt16(36)), ("\u{1b}", 53)] {
            let sheet = try XCTUnwrap(try samples().first { $0.0 == "question" }?.1)
            let window = host(sheet, theme: .linen)
            defer { window.close() }
            XCTAssertTrue(try press(character, code: code, in: window))
            XCTAssertEqual(sheet.flow.stage, .asking)
        }
    }

    func testNoKeyStopsOrClosesARun() throws {
        let sheet = try XCTUnwrap(try samples().first { $0.0 == "running" }?.1)
        var isClosed = false
        let window = host(sheet, theme: .linen) { isClosed = true }
        defer { window.close() }
        _ = try press("\u{1b}", code: 53, in: window)
        _ = try press("\r", code: 36, in: window)
        XCTAssertFalse(isClosed)
        XCTAssertTrue(sheet.flow.isRunning)
        XCTAssertNil(sheet.flow.stopReason)
    }

    /// Nothing can be started before the owner can see what it does.
    func testTheStartButtonWaits() throws {
        XCTAssertFalse(try sheet(.update).canStart, "no release was read yet")
        XCTAssertFalse(try sheet(.putBackACopy).canStart, "no copy is chosen")
        XCTAssertFalse(try sheet(.finish).canStart)
        XCTAssertTrue(try sheet(.goBack(".rockbox-cd-podbox-20261010")).canStart)
    }
}
