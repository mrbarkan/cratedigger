import AppKit
@testable import CrateDiggerApp
@testable import CrateDiggerCore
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

    private func sheet(_ action: FirmwareAction,
                       readOffer: ((FirmwareRelease?) async throws -> FirmwareOffer)? = nil) throws -> FirmwareSheetModel {
        let state = FirmwareState(
            installs: FirmwareInstallFinder.installs(volumeRoot: iPod),
            situation: .decide(try FirmwareSituation.look(volumeRoot: iPod), record: nil))
        XCTAssertEqual(state.installs.count, 2)
        return FirmwareSheetModel(library: nil, profileID: UUID(), deviceName: "IPOD", state: state, action: action,
                                  readOffer: readOffer)
    }

    private func offer(parkedAs parked: String? = nil) throws -> FirmwareOffer {
        let source = try XCTUnwrap(FirmwareCatalogue.source(id: "podbox"))
        let json = #"{"name":"Latest","tag_name":"latest","body":"- One\n- Two","assets":[{"name":"\#(source.assetNames["ipodvideo"]![0])","browser_download_url":"https://github.com/a/b.zip","size":5,"digest":"sha256:\#(String(repeating: "ab", count: 32))","updated_at":"2026-12-23T10:00:00Z"}]}"#
        let release = try FirmwareRelease.parse(Data(json.utf8), source: source, target: "ipodvideo")
        try FileManager.default.createDirectory(at: iPod.appendingPathComponent(".rockbox/themes"), withIntermediateDirectories: true)
        try Data().write(to: iPod.appendingPathComponent(".rockbox/themes/Jive.cfg"))
        try Data("a: b\n".utf8).write(to: iPod.appendingPathComponent(".rockbox/config.cfg"))
        let preview = try FirmwareUpdatePreview.read(folder: iPod.appendingPathComponent(".rockbox"), buildDay: "2026-11-13",
                                                     receipt: nil, source: source, brings: ["rockbox.ipod"])
        XCTAssertFalse(preview.changedDefaults.isEmpty)
        return FirmwareOffer(source: source, release: release, parkedAs: parked, preview: preview)
    }

    private func withThemes(_ offer: FirmwareOffer) throws -> FirmwareOffer {
        var offer = offer
        let own = try XCTUnwrap(offer.preview).ownThemes
        offer.themes = own.filter { $0 != "Jive" }.map { name in
            (name, FirmwareAsset(name: name + ".zip", url: offer.release.assetURL, size: 5, sha256: nil, fileDate: Date()))
        }
        offer.themesFromElsewhere = ["Jive"]
        return offer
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
        // One of them longer than the sheet is wide, and one from elsewhere.
        let themed = try sheet(.update)
        for name in ["MODERN_PODBOX_GLASS_COLLECTION_DARK_AND_A_LONG_NAME", "MODERN_LIGHT"] {
            try Data().write(to: iPod.appendingPathComponent(".rockbox/themes/\(name).cfg"))
        }
        themed.debugShow(FirmwareRunFlow(), offer: try withThemes(try offer()))
        all.append(("themes", themed))
        try add("put back", .putBack("x")) { $0.show(.switching, nil) }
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

    private let parked = ".rockbox-cd-podbox-20261010"

    /// Remove and what has ended: Return presses what does no harm.
    func testReturnClosesWhatIsSafeToClose() throws {
        let remove = try sheet(.remove([parked]))
        let failed = try XCTUnwrap(try samples().first { $0.0 == "failed" }?.1)
        let removed = try sheet(.remove([parked]))
        removed.debugShow(flow(.remove(parked)) { $0.end(.success(.removed([])), on: "IPOD", before: nil) },
                          job: .remove(parked))
        for (name, sheet) in [("remove", remove), ("failed", failed), ("removed", removed)] {
            var isClosed = false
            let window = host(sheet, theme: .linen) { isClosed = true }
            defer { window.close() }
            _ = try press("\r", code: 36, in: window)
            XCTAssertTrue(isClosed, name)
        }
    }

    // MARK: The model

    /// The second press of a double click arrives when the first has started
    /// the run. The sheet used to close over it.
    func testASecondPressLeavesTheRunAlone() throws {
        let sheet = try sheet(.switchTo(parked))
        sheet.debugShow(flow(.switchTo(parked, acceptsUnproven: true)) { $0.show(.preparing, nil) })
        let controller = FirmwareSheetController(sheet: sheet, maxContentHeight: 300)
        var isClosed = false
        controller.onClose = { isClosed = true }
        sheet.controller = controller
        sheet.answer(goesOn: true)
        sheet.answer(goesOn: false)
        sheet.tryAgain()
        XCTAssertFalse(isClosed)
        XCTAssertTrue(sheet.flow.isRunning)

        let unfinished = try self.sheet(.finish)
        unfinished.debugShow(flow(.removeUnfinished) { $0.show(.preparing, nil) })
        unfinished.press(FirmwareFinishStep(title: "", text: "", press: .open(.putBackACopy)))
        XCTAssertEqual(unfinished.action, .finish)
        XCTAssertTrue(unfinished.flow.isRunning)
    }

    /// Put Back a Copy leaves two installs of one build. Their rows were the
    /// same one to the list, so both buttons started the first.
    func testEachRowOfTheUnfinishedSheetIsItsOwn() throws {
        try FileManager.default.removeItem(at: iPod.appendingPathComponent(".rockbox"))
        try FileManager.default.copyItem(at: iPod.appendingPathComponent(parked),
                                         to: iPod.appendingPathComponent(parked + "-2"))
        let steps = try sheet(.finish).steps
        XCTAssertEqual(Set(steps.map(\.id)).count, steps.count)
        let switches = steps.filter { step in
            if case .run(.switchTo) = step.press { return true }
            return false
        }
        XCTAssertEqual(switches.count, 2)
        XCTAssertEqual(Set(switches.map(\.title)).count, 2, "they can be told apart")
    }

    func testNoToAQuestionOfTheUnfinishedSheetReturnsToItsChoices() throws {
        let sheet = try sheet(.finish)
        sheet.debugShow(flow(.switchTo(parked)) {
            $0.end(.failure(FirmwareInstallError.unproven(self.parked)), on: "IPOD", before: nil)
        })
        let controller = FirmwareSheetController(sheet: sheet, maxContentHeight: 300)
        var isClosed = false
        controller.onClose = { isClosed = true }
        sheet.controller = controller
        sheet.answer(goesOn: false)
        XCTAssertFalse(isClosed)
        XCTAssertEqual(sheet.flow.stage, .asking)
        XCTAssertEqual(sheet.action, .finish)
    }

    /// A row that stopped half way: the folders that are gone are not asked
    /// about again.
    func testTryAgainAsksOnlyAboutWhatIsLeft() throws {
        let gone = ".rockbox-cd-podbox-20260901"
        let sheet = try sheet(.remove([gone, parked]))
        var flow = FirmwareRunFlow()
        flow.start(.remove(gone, then: [parked]))
        flow.start(try XCTUnwrap(flow.end(.success(.removed([])), on: "IPOD", before: nil)))
        flow.end(.failure(CancellationError()), on: "IPOD", before: nil)
        sheet.debugShow(flow)
        sheet.tryAgain()
        XCTAssertEqual(sheet.action, .remove([parked]))
    }

    private func wait(for sheet: FirmwareSheetModel) async {
        for _ in 0 ..< 200 where sheet.loading == .reading { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Installing it anew would leave its settings and plays behind.
    func testAReleaseThatIsOnTheIPodAlreadyBecomesASwitch() async throws {
        let there = try offer(parkedAs: parked)
        let sheet = try sheet(.update) { _ in there }
        sheet.load()
        XCTAssertEqual(sheet.loading, .reading)
        XCTAssertFalse(sheet.canStart)
        await wait(for: sheet)
        XCTAssertEqual(sheet.action, .switchTo(parked))
        XCTAssertNotNil(sheet.notice)
        XCTAssertNil(sheet.offer)
        XCTAssertTrue(sheet.canStart)
    }

    /// The release that was found instead is the one that is asked about next.
    func testAnotherReleaseIsAskedAboutAnew() async throws {
        let first = try offer()
        var known: [FirmwareRelease?] = []
        let sheet = try sheet(.update) { release in
            await MainActor.run { known.append(release) }
            return first
        }
        sheet.debugShow(flow(.update) { $0.show(.downloading, nil) }, job: .update, offer: first)
        XCTAssertNil(sheet.ended(.failure(FirmwareReleaseChanged(release: first.release)), before: nil))
        XCTAssertEqual(sheet.loading, .reading)
        XCTAssertFalse(sheet.canStart, "nothing is started before the new one is read")
        XCTAssertNotNil(sheet.notice)
        await wait(for: sheet)
        XCTAssertEqual(known, [first.release])
        XCTAssertEqual(sheet.flow.stage, .asking)
        XCTAssertTrue(sheet.canStart)
    }

    func testAReleaseThatCannotBeReadIsSaidAndNotStarted() async throws {
        let sheet = try sheet(.update) { _ in throw URLError(.notConnectedToInternet) }
        sheet.load()
        await wait(for: sheet)
        guard case .failed = sheet.loading else { return XCTFail("\(sheet.loading)") }
        XCTAssertFalse(sheet.canStart)
    }

    // MARK: An iPod that went and came back

    private func look() throws -> FirmwareState {
        FirmwareState(installs: FirmwareInstallFinder.installs(volumeRoot: iPod),
                      situation: .decide(try FirmwareSituation.look(volumeRoot: iPod), record: nil))
    }

    private func failed(_ error: Error) throws -> FirmwareSheetModel {
        let sheet = try sheet(.update)
        sheet.debugShow(flow(.update) { $0.show(.preparing, 0.4) }, job: .update)
        XCTAssertNil(sheet.ended(.failure(error), before: nil))
        return sheet
    }

    /// "Connect it again and CrateDigger shows what can be done": it did, in
    /// the main window, while this sheet kept asking for the iPod.
    func testASheetWhoseIPodIsBackShowsWhatIsLeftToDo() throws {
        let sheet = try failed(FirmwareVolumeError.gone)
        sheet.looked(nil)
        guard case .failed = sheet.flow.stage else { return XCTFail("\(sheet.flow.stage)") }
        sheet.looked(try look())
        XCTAssertEqual(sheet.action, .finish)
        XCTAssertEqual(sheet.flow.stage, .asking)
        XCTAssertEqual(sheet.notice, "IPOD is connected again.")
        XCTAssertFalse(sheet.canStart, "nothing starts by itself")
    }

    func testASheetWhoseIPodIsBackAndWellSaysSo() throws {
        try FileManager.default.removeItem(at: iPod.appendingPathComponent(".rockbox-cd-new"))
        let sheet = try failed(FirmwareVolumeError.gone)
        // A look that failed knows nothing.
        sheet.looked(FirmwareState(installs: [], situation: nil))
        guard case .failed(let text) = sheet.flow.stage else { return XCTFail("\(sheet.flow.stage)") }
        XCTAssertFalse(text.contains("again. Its"), text)
        sheet.looked(try look())
        guard case .failed(let after) = sheet.flow.stage else { return XCTFail("\(sheet.flow.stage)") }
        XCTAssertTrue(after.hasPrefix("IPOD is connected again. Its firmware is in place"), after)
    }

    /// The reason of any other failure stays to be read.
    func testAnotherReasonOutlivesThePullOfTheCable() throws {
        let sheet = try failed(URLError(.notConnectedToInternet))
        let before = sheet.flow.stage
        sheet.looked(nil)
        sheet.looked(try look())
        XCTAssertEqual(sheet.flow.stage, before)
        XCTAssertEqual(sheet.action, .update)
    }

    /// Try Again while it was away had nothing to read.
    func testWhatCouldNotBeAskedIsAskedOnceTheIPodIsBack() async throws {
        try FileManager.default.removeItem(at: iPod.appendingPathComponent(".rockbox-cd-new"))
        let found = try offer()
        var isConnected = false
        let sheet = try sheet(.update) { _ in
            guard await MainActor.run(body: { isConnected }) else { throw FirmwareVolumeError.gone }
            return found
        }
        sheet.load()
        await wait(for: sheet)
        sheet.looked(nil)
        isConnected = true
        sheet.looked(try look())
        XCTAssertEqual(sheet.loading, .reading)
        await wait(for: sheet)
        XCTAssertTrue(sheet.canStart)
        // Every later look leaves it alone.
        sheet.looked(try look())
        XCTAssertEqual(sheet.loading, .done)
    }

    /// Preferences is a small window. What an update keeps had a slit of it.
    func testTheSheetIsAsHighAsTheScreenAllows() {
        XCTAssertGreaterThanOrEqual(FirmwareSheetController.maxContentHeight(windowTop: 800, screenBottom: 0), 480)
        XCTAssertEqual(FirmwareSheetController.maxContentHeight(windowTop: 2000, screenBottom: 0), 620)
        XCTAssertEqual(FirmwareSheetController.maxContentHeight(windowTop: 300, screenBottom: 0), 240)
    }

    // MARK: The profile

    func testAnotherIPodInTheSameProfileHasPassedNoChecks() {
        var podBox = PodBoxPreferences()
        podBox.passedChecks.insert(FirmwareActions.m16aCheck)
        var draft = EditableExternalDeviceProfile(profile: ExternalDeviceProfile(
            name: "IPOD", kind: .rockboxIPod, volumeUUID: "1111", podBox: podBox))
        draft.bind(toVolume: "1111")
        XCTAssertEqual(draft.podBox?.passedChecks, [FirmwareActions.m16aCheck], "the same one, chosen again")
        draft.bind(toVolume: "2222")
        XCTAssertEqual(draft.volumeUUID, "2222")
        XCTAssertEqual(draft.podBox?.passedChecks, [])
    }
}
