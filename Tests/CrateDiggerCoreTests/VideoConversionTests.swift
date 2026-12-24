import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import CrateDiggerCore

/// Real conversions with a real ffmpeg, each finished file held against the
/// player's rules. They skip where ffmpeg is missing. To use the bundled one:
/// `CRATEDIGGER_FFMPEG_PATH=.../ffmpeg CRATEDIGGER_FFPROBE_PATH=.../ffprobe`.
/// `CRATEDIGGER_VIDEO_KEEP=<folder>` keeps a copy of every finished file.
final class VideoConversionTests: XCTestCase {
    private var folder: URL!
    private var ffmpeg: URL!
    private var ffprobe: URL!
    private var converter: VideoConverter!

    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        func tool(_ tool: ExternalTool) throws -> URL {
            if let path = environment[tool.environmentOverrideKey] { return URL(fileURLWithPath: path) }
            guard let found = ExternalToolLocator().resolveOptional(tool)?.url else {
                throw XCTSkip("\(tool.executableName) is not installed")
            }
            return found
        }
        ffmpeg = try tool(.ffmpeg)
        ffprobe = try tool(.ffprobe)
        converter = VideoConverter(ffmpeg: ffmpeg, ffprobe: ffprobe)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    // MARK: Helpers

    private static let picture = ["-f", "lavfi", "-i", "testsrc2=s=1280x720:r=30:d=2"]
    private static let tone = ["-f", "lavfi", "-i", "sine=440:d=2"]
    private static let x264 = ["-c:v", "libx264", "-preset", "ultrafast"]
    /// What the player takes as it is.
    private static let ready = ["-c:v", "libx264", "-profile:v", "baseline", "-level:v", "3.0", "-refs", "1", "-bf", "0",
                                "-pix_fmt", "yuv420p"]

    /// Makes a source with ffmpeg; skips when this ffmpeg lacks what it takes.
    @discardableResult
    private func make(_ name: String, _ arguments: [String]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let output = try ProcessCommandRunner().run(
            executableURL: ffmpeg, arguments: ["-nostdin", "-v", "error", "-y"] + arguments + [url.path])
        guard output.terminationStatus == 0 else { throw XCTSkip("this ffmpeg cannot make \(name): \(output.standardError)") }
        return url
    }

    private struct Converted {
        let url: URL
        let info: VideoSourceInfo
        let plan: VideoConversionPlan
        var size: [Int] { [info.picture!.width, info.picture!.height] }
    }

    /// Converts and checks, as the job runner does.
    private func convert(_ source: URL, size: VideoSize = .small, audio: Int? = nil, subtitles: Int? = nil,
                         details: VideoDetails = VideoDetails(kind: .movie, title: "Test", year: 2001)) async throws -> Converted {
        let info = try await converter.probe(source)
        let plan = try await converter.plan(info, choices: VideoChoices(details: details, size: size,
                                                                        audioIndex: audio, subtitleIndex: subtitles))
        let output = folder.appendingPathComponent("out-\(UUID().uuidString).m4v")
        try await converter.convert(plan, to: output)
        if let keep = ProcessInfo.processInfo.environment["CRATEDIGGER_VIDEO_KEEP"] {
            let name = source.deletingPathExtension().lastPathComponent + "-\(size)-\(output.lastPathComponent)"
            try FileManager.default.copyItem(at: output, to: URL(fileURLWithPath: keep).appendingPathComponent(name))
        }
        try await converter.check(output, source: info)
        return Converted(url: output, info: try await converter.probe(output), plan: plan)
    }

    /// One frame as RGB bytes.
    private func frame(_ video: URL, at seconds: Double = 0) throws -> (width: Int, height: Int, pixels: [UInt8]) {
        let png = folder.appendingPathComponent("\(UUID().uuidString).png")
        _ = try ProcessCommandRunner().run(executableURL: ffmpeg, arguments: [
            "-nostdin", "-v", "error", "-ss", "\(seconds)", "-i", video.path, "-frames:v", "1", "-update", "1", png.path])
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(png as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (image.width, image.height, pixels)
    }

    /// Bright pixels, by half of the picture.
    private func brightness(_ video: URL, at seconds: Double) throws -> (top: Int, bottom: Int) {
        let image = try frame(video, at: seconds)
        var halves = (top: 0, bottom: 0)
        for y in 0..<image.height {
            for x in 0..<image.width where image.pixels[(y * image.width + x) * 4] > 150 {
                if y < image.height / 2 { halves.top += 1 } else { halves.bottom += 1 }
            }
        }
        return halves
    }

    // MARK: Pictures

    func testWideSixtyFramesInBothSizes() async throws {
        let source = try make("wide60.mp4", ["-f", "lavfi", "-i", "testsrc2=s=1280x720:r=60:d=2"] + Self.tone + Self.x264 + ["-c:a", "aac"])
        let small = try await convert(source)
        XCTAssertEqual(small.size, [320, 180])
        XCTAssertEqual(small.info.picture?.frameRate, VideoFrameRate(30))
        XCTAssertEqual(small.info.picture?.frameCount, 60)
        XCTAssertFalse(small.plan.copiesPicture)
        let large = try await convert(source, size: .large)
        XCTAssertEqual(large.size, [640, 360])
    }

    func testInterlacedFourByThree() async throws {
        let source = try make("tape.mpg", ["-f", "lavfi", "-i", "testsrc2=s=720x480:r=60000/1001:d=2", "-vf",
                                           "interlace,setsar=8/9", "-flags", "+ilme+ildct", "-c:v", "mpeg2video", "-b:v", "5M"])
        let info = try await converter.probe(source)
        XCTAssertEqual(info.picture?.isInterlaced, true)
        let result = try await convert(source, size: .large)
        XCTAssertEqual(result.size, [640, 480])
        XCTAssertEqual(result.info.picture?.isInterlaced, false)
        XCTAssertEqual(result.info.picture?.frameRate, VideoFrameRate(30000, 1001))
        XCTAssertTrue(result.info.audio.isEmpty, "a silent film stays silent")
    }

    func testTurnedPhoneVideo() async throws {
        // Red on the left, blue on the right; turned a quarter it stands on end.
        let flat = try make("flat.mp4", ["-f", "lavfi", "-i", "color=red:s=640x720:r=30:d=1", "-f", "lavfi", "-i",
                                         "color=blue:s=640x720:r=30:d=1", "-filter_complex", "hstack", "-pix_fmt", "yuv420p"] + Self.x264)
        let source = try make("phone.mp4", ["-display_rotation", "-90", "-i", flat.path, "-c", "copy"])
        let info = try await converter.probe(source)
        XCTAssertEqual(info.picture?.rotation, 90)
        let result = try await convert(source)
        XCTAssertEqual(result.size, [136, 240])
        XCTAssertEqual(result.info.picture?.rotation, 0)
        let image = try frame(result.url)
        let top = (20 * image.width + image.width / 2) * 4, bottom = ((image.height - 20) * image.width + image.width / 2) * 4
        XCTAssertGreaterThan(image.pixels[top], 180, "turned clockwise, the left side is on top")
        XCTAssertGreaterThan(image.pixels[bottom + 2], 180)
    }

    func testTenBitHDRKeepsAUsablePicture() async throws {
        let source = try make("hdr.mov", [
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=1", "-vf",
            "format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc", "-c:v", "libx265",
            "-x265-params", "log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc", "-tag:v", "hvc1"])
        let info = try await converter.probe(source)
        XCTAssertEqual(info.picture?.colorTransfer, "arib-std-b67")
        XCTAssertEqual(info.picture?.pixelFormat, "yuv420p10le")
        let result = try await convert(source)
        XCTAssertEqual(result.size, [320, 180])
        XCTAssertEqual(result.info.picture?.pixelFormat, "yuv420p")
        // Without zscale the tones stay as they are: flatter, but it plays.
        if result.plan.mapsTones { XCTAssertNotEqual(result.info.picture?.colorTransfer, "arib-std-b67") }
    }

    func testOddSizesAndVeryWidePictures() async throws {
        for (size, expected) in [("333x251", [318, 240]), ("201x99", [202, 100]), ("1000x20", [320, 16])] {
            let source = try make("odd-\(size).mkv", ["-f", "lavfi", "-i", "testsrc=s=\(size):r=12:d=1", "-c:v", "ffv1"])
            let result = try await convert(source)
            XCTAssertEqual(result.size, expected, size)
        }
    }

    func testABusyPictureStaysWithinThePlayersBuffer() async throws {
        let source = try make("noise.mkv", ["-f", "lavfi", "-i", "testsrc2=s=1280x960:r=30:d=4", "-vf", "noise=alls=100:allf=t",
                                            "-c:v", "mpeg4", "-b:v", "60M"])
        // `convert` runs the check, which reads the size of every picture.
        let result = try await convert(source, size: .large)
        XCTAssertEqual(result.size, [640, 480])
        let rate = Double(try XCTUnwrap(result.info.bytes)) * 8 / 4
        XCTAssertLessThan(rate, 3_000_000)
    }

    /// Broadcast files start at some hour of the day, not at zero.
    func testATransportStreamThatStartsLate() async throws {
        let source = try make("late.ts", Self.picture + Self.tone + Self.x264 + ["-c:a", "ac3", "-output_ts_offset", "3600"])
        let result = try await convert(source)
        XCTAssertEqual(result.info.durationSeconds ?? 0, 2, accuracy: 0.15)
    }

    // MARK: Sources whose container misleads

    /// A job into a Mac folder, as the sheet runs it.
    private func send(_ source: URL, size: VideoSize = .small) async throws -> (outcome: VideoJobOutcome, video: VideoSourceInfo) {
        let shelf = folder.appendingPathComponent("Shelf-\(UUID().uuidString)")
        let runner = VideoJobRunner(converter: converter, stagingRoot: folder.appendingPathComponent("staging"))
        let info = try await converter.probe(source)
        let job = VideoJob(source: info, choices: VideoChoices(details: VideoDetails(kind: .movie, title: "T"), size: size))
        let outcome = try await runner.run(job, to: .folder(shelf))
        return (outcome, try await converter.probe(shelf.appendingPathComponent("Movies/T/T.m4v")))
    }

    /// An MKV keeps its times in whole milliseconds, so 31 copied pictures
    /// come out a hair above 30 a second, which the player refuses.
    func testACopiedPictureThatFailsTheCheckIsConvertedInstead() async throws {
        let source = try make("ready30.mkv", ["-f", "lavfi", "-i", "testsrc2=s=320x180:r=30", "-frames:v", "31"] + Self.ready)
        let info = try await converter.probe(source)
        let plan = try await converter.plan(info, choices: VideoChoices(details: VideoDetails(kind: .movie, title: "T")))
        XCTAssertTrue(plan.copiesPicture, "nothing shows it beforehand")
        let sent = try await send(source)
        XCTAssertEqual(sent.video.picture?.frameRate, VideoFrameRate(30))
        XCTAssertEqual(sent.video.picture?.frameCount, 31)
    }

    /// A recording joined from two, the clock jumping between them.
    func testAJumpInTheClockIsNotALostEnding() async throws {
        let first = try make("one.ts", Self.picture + Self.tone + Self.x264 + ["-c:a", "ac3"])
        let second = try make("two.ts", Self.picture + Self.tone + Self.x264 + ["-c:a", "ac3", "-output_ts_offset", "500"])
        let source = folder.appendingPathComponent("joined.ts")
        try (Data(contentsOf: first) + Data(contentsOf: second)).write(to: source)
        let sent = try await send(source)
        XCTAssertEqual(sent.video.durationSeconds ?? 0, 4, accuracy: 0.3)
    }

    /// An MKV that keeps its broadcast's times counts them into its length.
    func testAnMKVThatStartsLateHasItsOwnLength() async throws {
        let source = try make("late.mkv", Self.picture + Self.tone + Self.x264 + ["-c:a", "ac3", "-output_ts_offset", "40000"])
        let info = try await converter.probe(source)
        XCTAssertEqual(info.durationSeconds ?? 0, 2, accuracy: 0.15, "not eleven hours, which is refused as too long")
        let sent = try await send(source)
        XCTAssertEqual(sent.video.durationSeconds ?? 0, 2, accuracy: 0.15)
    }

    func testAFileCutShortIsStillRefused() async throws {
        let whole = try make("whole.mkv", ["-f", "lavfi", "-i", "testsrc2=s=640x360:r=30:d=20", "-c:v", "mpeg4", "-b:v", "2M"])
        let source = folder.appendingPathComponent("cut.mkv")
        let bytes = try Data(contentsOf: whole)
        try bytes.prefix(bytes.count / 2).write(to: source)
        do {
            _ = try await send(source)
            XCTFail("half a film passed")
        } catch VideoError.stoppedEarly {}
    }

    // MARK: Sound

    func testTheChosenLanguageAndNothingElseIsKept() async throws {
        // Silence in English (the default), a loud tone in French, 5.1.
        let source = try make("two.mkv", Self.picture + [
            "-f", "lavfi", "-i", "anullsrc=cl=stereo:r=44100:d=2", "-f", "lavfi", "-i", "sine=440:d=2:r=48000",
            "-map", "0", "-map", "1", "-map", "2", "-c:a:0", "aac", "-c:a:1", "ac3", "-ac:a:1", "6",
            "-metadata:s:a:0", "language=eng", "-metadata:s:a:1", "language=fre", "-disposition:a:0", "default"] + Self.x264)
        let info = try await converter.probe(source)
        XCTAssertEqual(info.audio.map(\.channels), [2, 6])

        let byDefault = try await convert(source)
        XCTAssertEqual(byDefault.info.audio.count, 1)
        XCTAssertLessThan(try loudness(byDefault.url), -80)

        let french = try await convert(source, audio: info.audioTrack(preferring: "fr")?.index)
        let track = try XCTUnwrap(french.info.audio.first)
        XCTAssertEqual([track.codec, track.profile], ["aac", "LC"])
        XCTAssertEqual([track.channels, track.sampleRate], [2, 48_000])
        XCTAssertGreaterThan(try loudness(french.url), -40)
        XCTAssertEqual(french.info.durationSeconds ?? 0, 2, accuracy: 0.1)
    }

    private func loudness(_ video: URL) throws -> Double {
        let output = try ProcessCommandRunner().run(executableURL: ffmpeg, arguments: [
            "-nostdin", "-i", video.path, "-map", "0:a", "-af", "volumedetect", "-f", "null", "-"])
        let line = try XCTUnwrap(output.standardError.split(separator: "\n").first { $0.contains("mean_volume:") })
        return try XCTUnwrap(line.components(separatedBy: "mean_volume: ").last?.split(separator: " ").first.flatMap { Double($0) })
    }

    // MARK: Subtitles and names

    func testSubtitlesAreDrawnWhateverTheFileIsCalled() async throws {
        let words = folder.appendingPathComponent("words.srt")
        try "1\n00:00:00,000 --> 00:00:01,000\nHello there\n\n".write(to: words, atomically: true, encoding: .utf8)
        let other = folder.appendingPathComponent("other.srt")
        try "1\n00:00:01,000 --> 00:00:02,000\nBonjour\n\n".write(to: other, atomically: true, encoding: .utf8)
        let name = "it's \"a\" [test]: 100%, é; \\ $(x) = 'b'.mkv"
        let source = try make(name, ["-f", "lavfi", "-i", "color=black:s=640x360:r=24:d=2", "-i", words.path, "-i", other.path,
                                     "-map", "0", "-map", "1", "-map", "2", "-c:s", "subrip"] + Self.x264)
        let info = try await converter.probe(source)
        do {
            // The second track, so a wrong count would show the first.
            let result = try await convert(source, subtitles: info.subtitles[1].index)
            XCTAssertLessThan(try brightness(result.url, at: 0.4).bottom, 5)
            let shown = try brightness(result.url, at: 1.4)
            XCTAssertGreaterThan(shown.bottom, 100)
            XCTAssertLessThan(shown.top, 5)
        } catch VideoError.cannotDrawSubtitles {
            throw XCTSkip("this ffmpeg was built without libass")
        }
        let without = try await convert(source)
        XCTAssertLessThan(try brightness(without.url, at: 1.4).bottom, 5)
    }

    func testBlurayPictureSubtitlesAreLaidOver() async throws {
        let sup = folder.appendingPathComponent("words.sup")
        try PGS.box(canvas: (640, 360), at: (220, 300), size: (200, 30)).write(to: sup)
        let source = try make("bluray.mkv", ["-f", "lavfi", "-i", "color=black:s=640x360:r=24:d=3", "-i", sup.path,
                                             "-map", "0", "-map", "1", "-c:s", "copy"] + Self.x264)
        let info = try await converter.probe(source)
        XCTAssertEqual(info.subtitles.first?.isPicture, true)
        let result = try await convert(source, subtitles: info.subtitles[0].index)
        XCTAssertEqual(result.size, [320, 180])
        let shown = try brightness(result.url, at: 0.5)
        XCTAssertGreaterThan(shown.bottom, 1000)
        XCTAssertLessThan(shown.top, 5)
        XCTAssertLessThan(try brightness(result.url, at: 1.5).bottom, 5, "and taken away again")
    }

    // MARK: Copying

    func testAReadyFileIsCopiedAndAnAlmostReadyOneIsNot() async throws {
        let source = try make("ready.mp4", ["-f", "lavfi", "-i", "testsrc2=s=320x180:r=25:d=70", // long enough to be sampled further in
                                          "-f", "lavfi", "-i", "sine=440:d=70"] + Self.ready + ["-c:a", "aac", "-ac", "2", "-metadata", "title=Old", "-metadata", "comment=gone"])
        let copied = try await convert(source, details: VideoDetails(kind: .musicVideo, title: "New: \"é\" = x", artist: "A;B"))
        XCTAssertTrue(copied.plan.copiesPicture)
        XCTAssertEqual(copied.plan.sound, .copy(index: 1))
        XCTAssertEqual(try frame(source).pixels, try frame(copied.url).pixels, "the same picture, bit for bit")
        XCTAssertEqual(copied.info.tags["title"], "New: \"é\" = x")
        XCTAssertEqual(copied.info.tags["artist"], "A;B")
        XCTAssertEqual(copied.info.tags["media_type"], "6")
        XCTAssertNil(copied.info.tags["comment"])

        // ffprobe calls both of these Baseline; only the headers tell.
        for (name, options) in [("two-refs", ["-refs", "3"]), ("many-slices", ["-x264-params", "slices=12"])] {
            let source = try make("\(name).mp4", ["-f", "lavfi", "-i", "testsrc2=s=320x240:r=25:d=2"] + Self.ready + options)
            let info = try await converter.probe(source)
            XCTAssertNil(PodBoxVideoRules.pictureProblem(try XCTUnwrap(info.picture), formatName: info.formatName), name)
            let problem = await converter.pictureProblem(info)
            XCTAssertNotNil(problem, name)
            let result = try await convert(source)
            XCTAssertFalse(result.plan.copiesPicture, name)
        }
    }

    func testTheCheckRefusesWhatThePlayerWould() async throws {
        let high = try make("high.m4v", Self.picture + Self.x264)
        do {
            try await converter.check(high, source: try await converter.probe(high))
            XCTFail("a High profile file passed")
        } catch VideoError.failedCheck(let reason) { XCTAssertFalse(reason.isEmpty) }
        let good = try make("good.m4v", ["-f", "lavfi", "-i", "testsrc2=s=320x180:r=25:d=2"] + Self.ready)
        var source = try await converter.probe(good)
        try await converter.check(good, source: source)
        source.durationSeconds = 60
        do {
            try await converter.check(good, source: source)
            XCTFail("a file cut short passed")
        } catch VideoError.stoppedEarly {}
    }

    func testEpisodeTagsAreWritten() async throws {
        let source = try make("e.mp4", ["-f", "lavfi", "-i", "testsrc2=s=320x180:r=25:d=1"] + Self.x264)
        let result = try await convert(source, details: VideoDetails(kind: .tvShow, title: "Pilot", year: 2004, show: "Lost",
                                                                     season: 1, episode: 2))
        XCTAssertEqual(VideoGuess.details(for: result.info),
                       VideoDetails(kind: .tvShow, title: "Pilot", year: 2004, show: "Lost", season: 1, episode: 2))
    }

    func testFilesThatAreNotVideos() async throws {
        let text = folder.appendingPathComponent("a.mp4")
        try Data("not a video".utf8).write(to: text)
        let sound = try make("song.m4a", Self.tone + ["-c:a", "aac"])
        for (url, expected) in [(text, VideoError.unreadable), (sound, .noPicture)] {
            do { _ = try await converter.probe(url); XCTFail("\(url.lastPathComponent)") } catch {
                XCTAssertEqual(error as? VideoError, expected)
            }
        }
    }

    // MARK: Progress and Cancel

    func testProgressRisesAndCancelStopsFFmpegAndLeavesNothing() async throws {
        let source = try make("long.mkv", ["-f", "lavfi", "-i", "testsrc2=s=640x480:r=30:d=600", "-c:v", "mpeg4"])
        let info = try await converter.probe(source)
        let plan = try await converter.plan(info, choices: VideoChoices(details: VideoDetails(kind: .movie, title: "T"), size: .large))
        let output = folder.appendingPathComponent("\(UUID().uuidString).m4v")
        let seen = Seen()
        let started = expectation(description: "under way")
        started.assertForOverFulfill = false
        let converter = self.converter!
        let task = Task {
            try await converter.convert(plan, to: output) { value in
                seen.add(value)
                if value > 0 { started.fulfill() }
            }
        }
        await fulfillment(of: [started], timeout: 60)
        XCTAssertTrue(try isRunning(output))
        let asked = Date()
        task.cancel()
        do { try await task.value; XCTFail("it finished") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(asked), 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertFalse(try isRunning(output), "ffmpeg is gone, not left behind")
        XCTAssertEqual(seen.values, seen.values.sorted())
        XCTAssertLessThan(seen.values.last ?? 1, 1)
    }

    private func isRunning(_ output: URL) throws -> Bool {
        try ProcessCommandRunner().run(executableURL: URL(fileURLWithPath: "/bin/ps"), arguments: ["-axww", "-o", "args="])
            .standardOutput.contains(output.lastPathComponent)
    }

    func testAFailureSaysWhyAndLeavesNothing() async throws {
        let source = try make("gone.mp4", ["-f", "lavfi", "-i", "testsrc2=s=320x180:r=25:d=1"] + Self.x264)
        let info = try await converter.probe(source)
        let plan = try await converter.plan(info, choices: VideoChoices(details: VideoDetails(kind: .movie, title: "T")))
        try FileManager.default.removeItem(at: source)
        do {
            try await converter.convert(plan, to: folder.appendingPathComponent("x.m4v"))
            XCTFail("it converted a missing file")
        } catch VideoError.conversionFailed(let reason) {
            XCTAssertTrue(reason.contains("No such file"), reason)
        }
    }

    // MARK: Whole jobs

    private func image(_ name: String, size: String = "400x600") throws { try make(name, ["-f", "lavfi", "-i", "color=green:s=\(size)", "-frames:v", "1", "-update", "1"]) }

    func testAWholeJobOntoAPlayer() async throws {
        let source = try make("Heat (1995).mkv", Self.picture + Self.tone + Self.x264)
        try image("poster.png")
        let iPod = try FakeIPod()
        let before = try iPod.manifest()
        let journal = folder.appendingPathComponent("journal")
        let door = DeviceTransferDoor.onTempFolder(iPod.root, musicSubpath: "Music", journalDirectory: journal,
                                                   enabledRoles: DeviceFileRole.forVideos)
        let staging = folder.appendingPathComponent("staging")
        let runner = VideoJobRunner(converter: converter, stagingRoot: staging, freeSpace: { _ in 1 << 40 })
        let info = try await converter.probe(source)
        var job = VideoJob(source: info, choices: VideoChoices(details: VideoGuess.details(for: info)))
        let target = VideoTarget.device(door, playerPathPrefix: "/<HDD0>")
        let stages = Seen()

        let first = try await runner.run(job, to: target) { if case .converting(let done) = $0 { stages.add(done) } }
        let video = iPod.root.appendingPathComponent("Movies/Heat (1995)/Heat (1995).m4v")
        let poster = iPod.root.appendingPathComponent("Movies/Heat (1995)/poster.jpg")
        guard case .written(let bytes, true) = first else { return XCTFail("\(first)") }
        XCTAssertEqual(try Data(contentsOf: video).count, Int(bytes))
        XCTAssertEqual(stages.values.last, 1)
        try await converter.check(video, source: info)
        let source2 = try XCTUnwrap(CGImageSourceCreateWithURL(poster as CFURL, nil))
        XCTAssertEqual(ArtistPictureImage.headerSize(source2), CGSize(width: 400, height: 600), "whole, not cropped")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), [], "staging is cleared")

        // Ours: skipped, or replaced when ticked, with no copy kept on the Mac.
        let skipped = try await runner.run(job, to: target)
        XCTAssertEqual(skipped, .skipped)
        job.replacesExisting = true
        job.choices.size = .large
        guard case .written(let larger, _) = try await runner.run(job, to: target) else { return XCTFail() }
        XCTAssertNotEqual(larger, bytes)
        XCTAssertNil(door.journal.backupFolderIfUsed(sessionID: door.sessionID))

        // Changed by someone else: no longer ours, whatever is ticked.
        try Data("the owner's own".utf8).write(to: video)
        let foreign = try await runner.run(job, to: target)
        XCTAssertEqual(foreign, .leftAlone)
        XCTAssertEqual(try Data(contentsOf: video), Data("the owner's own".utf8))
        try iPod.assertPlayerStateUntouched(since: before)
    }

    func testAWholeJobIntoAMacFolder() async throws {
        let source = try make("Lost.S01E02.mkv", Self.picture + Self.x264)
        try image("Lost.S01E02.jpg")
        let shelf = folder.appendingPathComponent("Shelf")
        let runner = VideoJobRunner(converter: converter, stagingRoot: folder.appendingPathComponent("staging"))
        let info = try await converter.probe(source)
        let job = VideoJob(source: info, choices: VideoChoices(details: VideoGuess.details(for: info)))
        let outcome = try await runner.run(job, to: .folder(shelf))
        guard case .written(_, true) = outcome else { return XCTFail("\(outcome)") }
        let files = FileManager.default
        XCTAssertTrue(files.fileExists(atPath: shelf.appendingPathComponent("TV Shows/Lost/Season 1/Lost S01E02.m4v").path))
        XCTAssertTrue(files.fileExists(atPath: shelf.appendingPathComponent("TV Shows/Lost/poster.jpg").path))
        let again = try await runner.run(job, to: .folder(shelf))
        XCTAssertEqual(again, .skipped)
    }

    func testACoverInsideTheFileBecomesThePoster() async throws {
        try image("cover.png", size: "300x450")
        let plain = try make("plain.mp4", ["-f", "lavfi", "-i", "testsrc2=s=320x180:r=25:d=1"] + Self.x264)
        let source = try make("covered.mp4", ["-i", plain.path, "-i", folder.appendingPathComponent("cover.png").path,
                                              "-map", "0", "-map", "1", "-c", "copy", "-disposition:v:1", "attached_pic"])
        let info = try await converter.probe(source)
        XCTAssertEqual(info.picture?.index, 0)
        let found = await VideoPoster.find(for: info, details: VideoDetails(kind: .movie), converter: converter, scratch: folder)
        let poster = try XCTUnwrap(found)
        let image = try XCTUnwrap(CGImageSourceCreateWithData(poster as CFData, nil))
        XCTAssertEqual(ArtistPictureImage.headerSize(image), CGSize(width: 300, height: 450))
        let result = try await convert(source)
        XCTAssertNil(result.info.coverIndex, "the cover is not a second picture track in the finished file")
    }

    func testNoRoomIsSaidBeforeAnythingIsConverted() async throws {
        let source = try make("Heat.mkv", Self.picture + Self.x264)
        let info = try await converter.probe(source)
        let job = VideoJob(source: info, choices: VideoChoices(details: VideoGuess.details(for: info)))
        let staging = folder.appendingPathComponent("staging"), shelf = folder.appendingPathComponent("Shelf")
        for full in [staging, shelf] {
            let runner = VideoJobRunner(converter: converter, stagingRoot: staging, freeSpace: { $0 == full ? 1000 : 1 << 40 })
            do { _ = try await runner.run(job, to: .folder(shelf)); XCTFail("it ran") } catch {
                switch error as? VideoError {
                case .noSpaceOnMac: XCTAssertEqual(full, staging)
                case .noSpaceAtDestination: XCTAssertEqual(full, shelf)
                default: XCTFail("\(error)")
                }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        }
    }

    func testTheMacNeedsRoomForTheLargestTheVideoCanBe() async throws {
        var info = try await converter.probe(try make("grain.mkv", Self.picture + Self.x264))
        info.durationSeconds = 7200 // 1.5 GB is likely, 2.4 GB possible
        let job = VideoJob(source: info, choices: VideoChoices(details: VideoDetails(kind: .movie, title: "T"), size: .large))
        let staging = folder.appendingPathComponent("staging")
        let runner = VideoJobRunner(converter: converter, stagingRoot: staging,
                                    freeSpace: { $0 == staging ? 2_300_000_000 : 1 << 40 })
        do {
            _ = try await runner.run(job, to: .folder(folder.appendingPathComponent("Shelf")))
            XCTFail("it ran")
        } catch VideoError.noSpaceOnMac {}
    }

    /// The new file is whole and beside the old one before the old one goes.
    func testAReplaceThatFailsKeepsTheOldFile() throws {
        let old = folder.appendingPathComponent("Movies/T/T.m4v")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old)
        XCTAssertThrowsError(try VideoJobRunner.move(folder.appendingPathComponent("missing.m4v"), into: folder,
                                                     at: "Movies/T/T.m4v", replaces: true))
        XCTAssertEqual(try Data(contentsOf: old), Data("old".utf8))
    }

    /// What a quit in the middle of a copy leaves is no video, and goes with the next one.
    func testAnUnfinishedCopyIsNeverTakenForAVideo() throws {
        let place = folder.appendingPathComponent("Movies/T")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: place.appendingPathComponent(VideoJobRunner.unfinishedName))
        let details = VideoDetails(kind: .movie, title: "T")
        XCTAssertEqual(VideoPlace.places(for: [details], in: .folder(folder)).map(\.state), [.free])
        let new = folder.appendingPathComponent("new.m4v")
        try Data("whole".utf8).write(to: new)
        try VideoJobRunner.move(new, into: folder, at: "Movies/T/T.m4v", replaces: false)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place.path), ["T.m4v"])
        XCTAssertEqual(try Data(contentsOf: place.appendingPathComponent("T.m4v")), Data("whole".utf8))
    }

    func testAPlayersDiskIsNoMacFolder() throws {
        let iPod = try FakeIPod()
        XCTAssertTrue(VideoJobRunner.isPlayer(iPod.root))
        XCTAssertFalse(VideoJobRunner.isPlayer(folder))
    }

    func testImagesBesideAVideo() throws {
        let show = folder.appendingPathComponent("Lost"), season = show.appendingPathComponent("Season 1")
        try FileManager.default.createDirectory(at: season, withIntermediateDirectories: true)
        func touch(_ url: URL) { FileManager.default.createFile(atPath: url.path, contents: Data()) }
        let episode = season.appendingPathComponent("a.mkv")
        [episode, season.appendingPathComponent("b.mkv"), show.appendingPathComponent("Poster.JPG")].forEach(touch)
        func names(_ kind: VideoKind) -> [String] { VideoPoster.imagesBeside(episode, kind: kind, show: "").map(\.lastPathComponent) }
        XCTAssertEqual(names(.tvShow), ["Poster.JPG"])
        touch(season.appendingPathComponent("cover.jpg"))
        touch(season.appendingPathComponent("a.webp"))
        XCTAssertEqual(names(.tvShow), ["a.webp", "cover.jpg", "Poster.JPG"])
        XCTAssertEqual(names(.movie), ["a.webp"], "cover.jpg may belong to b.mkv")
    }

    /// One poster serves a whole show, so it has to be the show's.
    func testAShowsPosterComesFromAFolderOfItsOwn() throws {
        func images(_ folderName: String, _ files: [String], show: String = "Lost") throws -> [String] {
            let place = folder.appendingPathComponent(folderName)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            for file in files + ["cover.jpg"] {
                FileManager.default.createFile(atPath: place.appendingPathComponent(file).path, contents: Data())
            }
            return VideoPoster.imagesBeside(place.appendingPathComponent(files[0]), kind: .tvShow, show: show)
                .map(\.lastPathComponent)
        }
        XCTAssertEqual(try images("Downloads", ["Lost.S01E02.mkv", "Heat.mkv"]), [])
        XCTAssertEqual(try images("Mixed", ["Lost.S01E02.mkv", "Fargo.S01E02.mkv"]), [])
        XCTAssertEqual(try images("Episodes", ["Lost.S01E02.mkv", "lost.s01e03.720p.mkv"]), ["cover.jpg"])
        XCTAssertEqual(try images("Alone", ["Lost.S01E02.mkv"]), ["cover.jpg"])
        XCTAssertEqual(try images("Season 1", ["a.mkv", "b.mkv"]), ["cover.jpg"])
        XCTAssertEqual(try images("TV Shows/Planet Earth", ["Mountains.mkv", "Caves.mkv"], show: "x"), ["cover.jpg"])
        XCTAssertEqual(try images("planet earth", ["Mountains.mkv", "Caves.mkv"], show: "Planet Earth"), ["cover.jpg"])
    }
}

/// Values from ffmpeg's thread.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    func add(_ value: Double) { lock.lock(); stored.append(value); lock.unlock() }
    var values: [Double] { lock.lock(); defer { lock.unlock() }; return stored }
}

/// The least Blu-ray subtitle stream there is: one white box, shown for a second.
private enum PGS {
    static func box(canvas: (Int, Int), at place: (Int, Int), size: (Int, Int)) -> Data {
        func word(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 255), UInt8(value & 255)] }
        func segment(_ type: UInt8, seconds: Int, _ body: [UInt8]) -> [UInt8] {
            let time = seconds * 90_000
            return Array("PG".utf8) + word(time >> 16) + word(time) + [0, 0, 0, 0, type] + word(body.count) + body
        }
        func composition(_ number: Int, objects: [UInt8]) -> [UInt8] {
            word(canvas.0) + word(canvas.1) + [0x10] + word(number) + [0x80, 0, 0] + objects
        }
        let window: [UInt8] = [1, 0] + word(place.0) + word(place.1) + word(size.0) + word(size.1)
        let row: [UInt8] = [0, 0x80 | UInt8(size.0 >> 8) | 0x40, UInt8(size.0 & 255), 1, 0, 0]
        let rows = Array(repeating: row, count: size.1).flatMap { $0 }
        let length = rows.count + 4
        let object: [UInt8] = [0, 0, 0, 0xC0, UInt8(length >> 16), UInt8(length >> 8 & 255), UInt8(length & 255)]
            + word(size.0) + word(size.1) + rows
        let bytes = segment(0x16, seconds: 0, composition(0, objects: [1, 0, 0, 0, 0] + word(place.0) + word(place.1)))
            + segment(0x17, seconds: 0, window)
            + segment(0x14, seconds: 0, [0, 0, 1, 235, 128, 128, 255])
            + segment(0x15, seconds: 0, object)
            + segment(0x80, seconds: 0, [])
            + segment(0x16, seconds: 1, composition(1, objects: [0]))
            + segment(0x17, seconds: 1, window)
            + segment(0x80, seconds: 1, [])
        return Data(bytes)
    }
}
