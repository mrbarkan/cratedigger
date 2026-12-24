#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// FairPlay books and songs: told apart by the MP4 sample entry, listed like
/// any track, and refused when converted or sent.
final class CopyProtectionTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CopyProtectionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    // MARK: - Detection

    func testAProtectedSampleEntryIsFoundWhateverTheName() throws {
        for name in ["Book.m4b", "Song.m4a", "Odd name.mp3"] {
            XCTAssertTrue(CopyProtection.isProtected(try file(name, Self.mp4(entries: ["drms"]))), name)
        }
        XCTAssertTrue(CopyProtection.isProtected(try file("cenc.m4a", Self.mp4(entries: ["enca"]))))
    }

    func testAPlainTrackIsNotProtected() throws {
        XCTAssertFalse(CopyProtection.isProtected(try file("plain.m4b", Self.mp4(entries: ["mp4a"]))))
        XCTAssertFalse(CopyProtection.isProtected(try file("alac.m4a", Self.mp4(entries: ["alac"]))))
    }

    /// An audiobook's chapter text track comes first or second; every track counts.
    func testEveryTrackIsRead() throws {
        XCTAssertTrue(CopyProtection.isProtected(try file("chapters.m4b", Self.mp4(entries: ["text", "drms"]))))
    }

    /// iTunes writes `moov` after the audio, and a long book's `mdat` may
    /// carry a 64-bit size.
    func testMoovAfterALargeSizeMdatIsFound() throws {
        let mdat = Self.big(1) + Array("mdat".utf8) + Self.big(0) + Self.big(20) + [1, 2, 3, 4]
        let bytes = Self.ftyp + mdat + Self.moov(entries: ["drms"])
        XCTAssertTrue(CopyProtection.isProtected(try file("late.m4b", bytes)))
    }

    func testAnUnreadableOrOddFileCountsAsNotProtected() throws {
        let protected = Self.mp4(entries: ["drms"])
        let files: [(String, [UInt8])] = [
            ("empty.m4a", []),
            ("cut.m4a", Array(protected.prefix(protected.count - 30))),
            ("noftyp.m4a", Self.moov(entries: ["drms"])),
            ("badsize.m4a", Self.ftyp + Self.big(3) + Array("moov".utf8) + [0, 0, 0, 0]),
            ("huge.m4a", Self.ftyp + Self.big(0xFFFF_FFF0) + Array("moov".utf8) + [0, 0, 0, 0]),
            ("words.m4a", Array("drms is only a word here".utf8)),
        ]
        for (name, bytes) in files {
            XCTAssertFalse(CopyProtection.isProtected(try file(name, bytes)), name)
        }
        XCTAssertFalse(CopyProtection.isProtected(folder))
        XCTAssertFalse(CopyProtection.isProtected(folder.appendingPathComponent("gone.m4a")))
    }

    /// Against a file ffmpeg wrote, its `mp4a` entry renamed as Apple's is.
    func testARealM4BPatchedToDRMSIsFound() throws {
        guard let ffmpeg = try? ExternalToolLocator().resolveRequired(.ffmpeg).url else {
            throw XCTSkip("ffmpeg is not installed")
        }
        let book = folder.appendingPathComponent("book.m4b")
        let output = try ProcessCommandRunner().run(executableURL: ffmpeg, arguments: [
            "-v", "error", "-f", "lavfi", "-i", "sine=duration=1", "-c:a", "aac", "-f", "ipod", book.path,
        ])
        XCTAssertEqual(output.terminationStatus, 0, output.standardError)
        XCTAssertFalse(CopyProtection.isProtected(book))

        var data = try Data(contentsOf: book)
        let entry = try XCTUnwrap(data.range(of: Data("mp4a".utf8), options: .backwards))
        data.replaceSubrange(entry, with: Data("drms".utf8))
        try data.write(to: book)
        XCTAssertTrue(CopyProtection.isProtected(book))
    }

    // MARK: - What is said

    func testMessagesNameTheFile() {
        let url = URL(fileURLWithPath: "/Books/Dune.m4b")
        XCTAssertEqual(CopyProtection.conversionRefusal(url),
                       "\u{201C}Dune.m4b\u{201D} is copy protected, so CrateDigger cannot convert it. "
                       + "Use an unprotected copy.")
        XCTAssertEqual(CopyProtection.sendRefusal(url),
                       "\u{201C}Dune.m4b\u{201D} is copy protected, so it was not sent: "
                       + "the device could not play it. Use an unprotected copy.")
        XCTAssertEqual(CopyProtection.queueRefusal([url]),
                       "\u{201C}Dune.m4b\u{201D} is copy protected, so it was not queued: "
                       + "the device could not play it. Use an unprotected copy.")
        let many = (1...5).map { URL(fileURLWithPath: "/Books/\($0).m4b") }
        XCTAssertEqual(CopyProtection.queueRefusal(many),
                       "\u{201C}1.m4b\u{201D}, \u{201C}2.m4b\u{201D}, \u{201C}3.m4b\u{201D} and 2 more are copy protected, "
                       + "so they were not queued: the device could not play them. Use unprotected copies.")
    }

    func testSplitKeepsOrder() throws {
        let tracks = try [("a.m4a", "mp4a"), ("b.m4a", "drms"), ("c.m4a", "mp4a")].map {
            Self.track(try file($0.0, Self.mp4(entries: [$0.1])))
        }
        let split = CopyProtection.split(tracks)
        XCTAssertEqual(split.open.map(\.track.title), ["a", "c"])
        XCTAssertEqual(split.protected.map(\.track.title), ["b"])
    }

    // MARK: - Conversion

    func testConversionRefusesAProtectedFileAndTheRestGoesOn() throws {
        let locked = try file("locked.m4a", Self.mp4(entries: ["drms"]))
        let open = try file("open.m4a", Self.mp4(entries: ["mp4a"]))
        let runner = OutputWritingRunner()
        let service = try ConversionService(
            ffmpegExecutableURL: URL(fileURLWithPath: "/usr/bin/true"), commandRunner: runner)
        let out = folder.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let kept = out.appendingPathComponent("locked.mp3")
        try Data("earlier".utf8).write(to: kept)
        _ = service.enqueue(
            [ConversionJob(sourceURL: locked, destinationURL: kept),
             ConversionJob(sourceURL: open, destinationURL: out.appendingPathComponent("open.mp3"))],
            preset: .ipodMP3())

        let results = service.runQueuedJobs()

        XCTAssertEqual(results.map(\.status), [.failed, .completed])
        XCTAssertEqual(results.first?.log, CopyProtection.conversionRefusal(locked))
        XCTAssertEqual(runner.count, 1, "ffmpeg never ran for the protected file")
        XCTAssertEqual(try Data(contentsOf: kept), Data("earlier".utf8))
    }

    // MARK: - Sending

    func testSendingRefusesAProtectedFileAndTheRestGoesOn() throws {
        let iPod = try FakeIPod()
        let before = try iPod.manifest()
        let door = DeviceTransferDoor.onTempFolder(
            iPod.root, musicSubpath: "Music", journalDirectory: folder.appendingPathComponent("Journal"))
        let locked = try file("locked.m4b", Self.mp4(entries: ["drms"]))
        let open = try file("open.m4b", Self.mp4(entries: ["mp4a"]))
        let album = DeviceAlbumIdentity(artist: "A", album: "B")
        let copies = [locked, open].map {
            DeviceTransferFilePlan.Copy(
                source: Self.track($0),
                destinationURL: iPod.root.appendingPathComponent("Music/A/B/\($0.lastPathComponent)"),
                overwrites: false, kind: .new, album: album)
        }
        let plan = DeviceTransferFilePlan(
            copies: copies, deletionsByAlbum: [:], coverFolders: [:], skippedPresent: 0,
            leftAlone: 0, replacedAlbums: 0, keptBothAlbums: 0, gapAlbums: 0)

        let outcome = DeviceTransferExecutor(door: door).run(plan, source: { $0.source.track.fileURL })

        XCTAssertEqual(outcome.failed.map(\.reason), [CopyProtection.sendRefusal(locked)])
        XCTAssertEqual(outcome.written.map(\.source.track.fileURL), [open])
        XCTAssertEqual(iPod.allRelativePaths(under: "Music").filter { $0.hasSuffix(".m4b") }.count, 1)
        iPod.assertPlayerStateUntouched(since: before)
    }

    /// Replace with a better copy of the same release: the tracks that can be
    /// sent swap, and the protected one's old playable copy stays.
    func testReplaceKeepsTheOldCopyOfAProtectedTrack() throws {
        let send = try albumSend(oldTitles: ["One", "Two", "Three"], locked: 3)
        let plan = try send.plan(.replace)
        XCTAssertEqual(plan.copies.map(\.source.track.title), ["One", "Two"])
        XCTAssertEqual(plan.heldBack, [send.sent[2].track.fileURL: .copyProtected])
        XCTAssertEqual(plan.replacedAlbums, 1)

        let before = try send.iPod.manifest()
        let outcome = DeviceTransferExecutor(door: send.door).run(plan, source: { $0.source.track.fileURL })

        XCTAssertEqual(send.audio(), ["1 One.m4a", "2 Two.m4a", "3 Three.mp3"])
        XCTAssertTrue(outcome.failed.isEmpty)
        XCTAssertEqual(DeviceTransferSummary.failedCount(for: plan, outcome: outcome), 1)
        XCTAssertTrue(outcome.lines.contains { $0.contains(CopyProtection.sendRefusal(send.sent[2].track.fileURL)) })
        XCTAssertEqual(plan.queueRefusals, [CopyProtection.queueRefusal([send.sent[2].track.fileURL])])
        send.iPod.assertPlayerStateUntouched(since: before)
    }

    /// Replace with another release removes the whole old album, so one
    /// protected track leaves the album as it is.
    func testReplaceWithAnotherReleaseLeavesTheAlbumWhenATrackIsProtected() throws {
        let send = try albumSend(oldTitles: ["Uno", "Dos", "Tres"], locked: 3)
        let plan = try send.plan(.replace)
        let locked = send.sent[2].track.fileURL
        XCTAssertTrue(plan.copies.isEmpty)
        XCTAssertTrue(plan.deletions.isEmpty)
        XCTAssertEqual(plan.replacedAlbums, 0)
        XCTAssertEqual(plan.unplanned.map(\.track.title), ["One", "Two", "Three"], "none goes unsaid")
        XCTAssertEqual(plan.unplannedReason(for: send.sent[0]), CopyProtection.albumRefusal(locked))
        XCTAssertEqual(plan.unplannedReason(for: send.sent[2]), CopyProtection.sendRefusal(locked))
        XCTAssertEqual(plan.queueRefusals, [CopyProtection.queueRefusal([locked]), CopyProtection.albumRefusal(locked)])

        let before = try send.iPod.manifest()
        _ = DeviceTransferExecutor(door: send.door).run(plan, source: { $0.source.track.fileURL })
        XCTAssertEqual(send.audio(), ["1 Uno.mp3", "2 Dos.mp3", "3 Tres.mp3"])
        send.iPod.assertPlayerStateUntouched(since: before)
    }

    func testKeepBothAndGapsLeaveAProtectedTrackOut() throws {
        let both = try albumSend(oldTitles: ["One", "Two", "Three"], locked: 3).plan(.keepBoth)
        XCTAssertEqual(both.copies.map(\.source.track.title), ["One", "Two"])
        XCTAssertEqual(both.keptBothAlbums, 1)
        XCTAssertEqual(both.unplanned.map(\.track.title), ["Three"])

        // The device has track 1 as it would be sent; 2 and 3 are missing.
        let gaps = try albumSend(oldTitles: ["One"], locked: 3, oldFormat: "M4A").plan(nil)
        XCTAssertEqual(gaps.copies.map(\.source.track.title), ["Two"])
        XCTAssertEqual(gaps.unplanned.map(\.track.title), ["Three"])
        XCTAssertEqual(gaps.gapAlbums, 0, "the album is not finished")
    }

    /// Already there, or left alone: nothing would be written, so nothing is refused.
    func testATrackThatNeedsNoWriteIsNotRefused() throws {
        let present = try albumSend(oldTitles: ["One", "Two", "Three"], locked: 3, oldFormat: "M4A").plan(nil)
        XCTAssertTrue(present.unplanned.isEmpty)
        XCTAssertEqual(present.skippedPresent, 3)
        let left = try albumSend(oldTitles: ["One", "Two", "Three"], locked: 3).plan(.leave)
        XCTAssertTrue(left.unplanned.isEmpty)
        XCTAssertEqual(left.leftAlone, 1)
    }

    // MARK: - Fixtures

    /// Tracks One, Two and Three sent to a copy-originals device that holds
    /// the album with `oldTitles`, track number `locked` protected.
    private struct AlbumSend {
        let iPod: FakeIPod
        let door: DeviceTransferDoor
        let sent: [LoadedTrack]
        let old: [LoadedTrack]

        func plan(_ decision: DeviceAlbumDecision?) throws -> DeviceTransferFilePlan {
            var profile = ExternalDeviceProfile.genericStorage(name: "Test")
            profile.transferSettings.mode = .copyOriginals
            let review = DeviceTransferResolver().review(
                sending: sent, catalog: old, profile: profile, mountedAt: iPod.root, leftAlone: [])
            let decisions = Dictionary(uniqueKeysWithValues: review.albums.compactMap { album in
                decision.map { (album.identity, $0) }
            })
            return try DeviceTransferResolver().resolve(
                review, decisions: decisions, profile: profile, mountedAt: iPod.root)
        }

        func audio() -> [String] {
            iPod.allRelativePaths(under: "Music/A/B").map { ($0 as NSString).lastPathComponent }
                .filter { ["mp3", "m4a"].contains(($0 as NSString).pathExtension) }.sorted()
        }
    }

    private func albumSend(oldTitles: [String], locked: Int, oldFormat: String = "MP3") throws -> AlbumSend {
        let iPod = try FakeIPod()
        let sent = try ["One", "Two", "Three"].enumerated().map { index, title in
            let entry = index + 1 == locked ? "drms" : "mp4a"
            return Self.track(try file("\(index + 1) \(title).m4a", Self.mp4(entries: [entry])),
                              title: title, number: index + 1, format: "M4A")
        }
        let old = try oldTitles.enumerated().map { index, title in
            let url = try iPod.addFile("Music/A/B/\(index + 1) \(title).\(oldFormat.lowercased())", Data("old".utf8))
            return Self.track(url, title: title, number: index + 1, format: oldFormat)
        }
        let door = DeviceTransferDoor.onTempFolder(
            iPod.root, musicSubpath: "Music", journalDirectory: folder.appendingPathComponent("Journal"))
        return AlbumSend(iPod: iPod, door: door, sent: sent, old: old)
    }

    private static func track(_ url: URL, title: String, number: Int, format: String) -> LoadedTrack {
        LoadedTrack(
            track: AudioTrack(fileURL: url, title: title, artist: "A", album: "B", formatName: format,
                              bitrateKbps: 256, sampleRateHz: 44_100, trackNumber: number),
            metadata: ConversionMetadata(title: title, artist: "A", album: "B", trackNumber: number))
    }

    private func file(_ name: String, _ bytes: [UInt8]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    private static func track(_ url: URL) -> LoadedTrack {
        let title = url.deletingPathExtension().lastPathComponent
        return LoadedTrack(track: AudioTrack(fileURL: url, title: title, artist: "A", album: "B"),
                           metadata: ConversionMetadata(title: title, artist: "A", album: "B"))
    }

    private static func big(_ value: UInt32) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }
    }

    private static func box(_ type: String, _ body: [UInt8] = []) -> [UInt8] {
        big(UInt32(body.count + 8)) + Array(type.utf8) + body
    }

    private static let ftyp = box("ftyp", Array("M4A ".utf8) + big(0))

    /// One `trak` per sample entry, with only the boxes on the way to it.
    private static func moov(entries: [String]) -> [UInt8] {
        let traks = entries.flatMap { entry -> [UInt8] in
            let stsd = box("stsd", big(0) + big(1) + box(entry, [UInt8](repeating: 0, count: 28)))
            return box("trak", box("tkhd") + box("mdia", box("minf", box("stbl", stsd))))
        }
        return box("moov", box("mvhd") + traks)
    }

    private static func mp4(entries: [String]) -> [UInt8] {
        ftyp + box("mdat", [1, 2, 3, 4]) + moov(entries: entries)
    }
}

/// Stands in for ffmpeg: writes the output file, the last argument.
private final class OutputWritingRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var runs = 0
    var count: Int { lock.withLock { runs } }

    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        lock.withLock { runs += 1 }
        try Data("converted".utf8).write(to: URL(fileURLWithPath: arguments.last!))
        return CommandOutput(terminationStatus: 0, standardOutput: "", standardError: "")
    }
}
#endif
