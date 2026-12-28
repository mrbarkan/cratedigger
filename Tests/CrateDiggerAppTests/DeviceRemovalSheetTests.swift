import AppKit
@testable import CrateDiggerApp
@testable import CrateDiggerCore
import SwiftUI
import XCTest

/// The window that asks before a SYNC deletes anything: one answer, and no
/// key that gives the destructive one. Nothing here touches a file.
@MainActor
final class DeviceRemovalSheetTests: XCTestCase {
    static func summary(albums: Int) -> DeviceKeepSummary {
        let names = [("Beach House", "Bloom", 10), ("Boards of Canada", "Music Has the Right to Children", 17),
                     ("Portishead", "Dummy", 11), ("Godspeed You! Black Emperor", "Lift Your Skinny Fists Like Antennas to Heaven", 4)]
        var tracks: [LoadedTrack] = []
        for index in 0 ..< albums {
            let (artist, album, count) = names[index % names.count]
            let title = index < names.count ? album : "\(album) \(index)"
            for number in 1 ... count {
                tracks.append(LoadedTrack(
                    track: AudioTrack(fileURL: URL(fileURLWithPath: "/nowhere/\(title)/\(number).m4a"), title: "T\(number)",
                                      artist: artist, album: title, trackNumber: number),
                    metadata: ConversionMetadata(title: "T\(number)", artist: artist, album: title, trackNumber: number)))
            }
        }
        return DeviceKeepSummary(removing: tracks.map { ($0, 8_200_000) }, among: tracks)
    }

    private func request(_ answers: @escaping (DeviceRemovalRequest.Choice) -> Void) -> DeviceRemovalRequest {
        DeviceRemovalRequest(deviceName: "IPOD", isIPod: true, summary: Self.summary(albums: 3), heldBack: 0, onChoice: answers)
    }

    func testOnlyTheFirstAnswerCounts() {
        var answers: [DeviceRemovalRequest.Choice] = []
        let request = request { answers.append($0) }
        request.decide(.cancel)
        request.decide(.removeAndSync)
        XCTAssertEqual(answers, [.cancel])
    }

    func testClosingWithoutAnAnswerIsCancel() {
        var answers: [DeviceRemovalRequest.Choice] = []
        let controller = DeviceRemovalSheetController(request: request { answers.append($0) }, maxListHeight: 300)
        controller.viewDidDisappear()
        XCTAssertEqual(answers, [.cancel])
    }

    func testNoKeyRemovesAnythingAndEscapeCancels() throws {
        var choices: [DeviceRemovalRequest.Choice] = []
        let window = window(for: DeviceRemovalSheetView(request: request { _ in }, maxListHeight: 300) { choices.append($0) })
        defer { window.close() }

        let tab = ("\t", UInt16(48)), space = (" ", UInt16(49))
        let presses: [(String, UInt16)] = [("\r", 36), ("\u{3}", 76), space]
        for modifiers: NSEvent.ModifierFlags in [[], .command, .shift, .option, .control] {
            for press in presses { try send(press, modifiers, to: window) }
        }
        XCTAssertFalse(choices.contains(.removeAndSync))
        // Round the whole window by Tab, pressing Space at every stop.
        for _ in 0 ..< 8 {
            try send(tab, [], to: window)
            try send(space, [], to: window)
            try send(("\r", 36), [], to: window)
        }
        XCTAssertFalse(choices.contains(.removeAndSync))

        choices = []
        try send(("\u{1b}", 53), [], to: window)
        XCTAssertEqual(choices, [.cancel])
    }

    func testALongListScrollsInsteadOfGrowing() {
        let request = DeviceRemovalRequest(deviceName: "IPOD", isIPod: true, summary: Self.summary(albums: 200), heldBack: 0) { _ in }
        let window = window(for: DeviceRemovalSheetView(request: request, maxListHeight: 300) { _ in })
        defer { window.close() }
        let size = window.contentView?.fittingSize ?? .zero
        XCTAssertEqual(size.width, 620)
        XCTAssertLessThan(size.height, 620)
    }

    private func window(for view: some View) -> NSWindow {
        let host = NSHostingView(rootView: view.environment(\.carbon, .linen))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = KeyableWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        settle()
        return window
    }

    /// As NSApp hands a key to a window: key equivalents first, then keyDown.
    private func send(_ key: (String, UInt16), _ modifiers: NSEvent.ModifierFlags, to window: NSWindow) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key.0, charactersIgnoringModifiers: key.0,
                isARepeat: false, keyCode: key.1))
            if type == .keyDown, window.performKeyEquivalent(with: event) { continue }
            window.sendEvent(event)
        }
        settle()
    }

    private func settle() {
        for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private final class KeyableWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }
}
