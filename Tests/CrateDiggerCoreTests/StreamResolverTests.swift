import XCTest
@testable import CrateDiggerCore

final class YtDlpLocatorTests: XCTestCase {
    func testYtDlpEnvOverrideResolvesAndUsesHyphenName() throws {
        let fm = FileManager.default
        let dir = NSTemporaryDirectory() + UUID().uuidString
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let exe = dir + "/yt-dlp"
        fm.createFile(atPath: exe, contents: Data())
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe)

        let locator = ExternalToolLocator(
            environment: ["CRATEDIGGER_YTDLP_PATH": exe],
            bundle: .main,
            defaultSystemSearchDirectories: []
        )
        XCTAssertEqual(ExternalTool.ytdlp.executableName, "yt-dlp")
        XCTAssertEqual(locator.resolveOptional(.ytdlp)?.url.path, exe)
    }
}

final class StreamResolverTests: XCTestCase {
    final class FakeRunner: CommandRunning {
        var output: CommandOutput
        private(set) var lastArgs: [String] = []
        init(_ o: CommandOutput) { output = o }
        func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
            lastArgs = arguments
            return output
        }
    }

    private let ytdlp = URL(fileURLWithPath: "/bin/yt-dlp")

    private func stream(_ kind: StreamKind) -> StreamSource {
        StreamSource(id: "1", url: "https://youtu.be/x", title: "t", channel: "c",
                     kind: kind, hue: 1, addedAt: Date())
    }

    private func ok(_ stdout: String) -> CommandOutput {
        CommandOutput(terminationStatus: 0, standardOutput: stdout, standardError: "")
    }

    // AVPlayer 403s on YouTube's DASH `https` audio URLs (ANDROID_VR client),
    // so the resolver must prefer HLS (m3u8) formats, which AVPlayer plays.
    func testFormatPrefersHLS() {
        let r = StreamResolver(ytdlpURL: ytdlp, runner: FakeRunner(ok("")))
        for kind in [StreamKind.live, .video, .mix, .playlist] {
            let args = r.arguments(for: stream(kind))
            let format = args[args.firstIndex(of: "-f")! + 1]
            XCTAssertTrue(format.hasPrefix("bestaudio[protocol^=m3u8]"),
                          "format should prefer HLS for \(kind): \(format)")
            XCTAssertTrue(format.contains("ba[ext=m4a]"),
                          "format should keep an m4a fallback for \(kind)")
        }
    }

    func testNonPlaylistUsesNoPlaylist() {
        let r = StreamResolver(ytdlpURL: ytdlp, runner: FakeRunner(ok("")))
        XCTAssertTrue(r.arguments(for: stream(.video)).contains("--no-playlist"))
        XCTAssertTrue(r.arguments(for: stream(.live)).contains("--no-playlist"))
    }

    func testPlaylistArgsTakeFirstItem() {
        let r = StreamResolver(ytdlpURL: ytdlp, runner: FakeRunner(ok("")))
        let args = r.arguments(for: stream(.playlist))
        XCTAssertTrue(args.contains("--yes-playlist"))
        XCTAssertEqual(args[args.firstIndex(of: "--playlist-items").map { $0 + 1 } ?? 0], "1")
    }

    // The URL is user-pasted; "--" must end option parsing right before it so
    // it can never be interpreted as a yt-dlp flag.
    func testArgumentsTerminateOptionsBeforeURL() {
        let r = StreamResolver(ytdlpURL: ytdlp, runner: FakeRunner(ok("")))
        for kind in [StreamKind.live, .video, .mix, .playlist] {
            let args = r.arguments(for: stream(kind))
            XCTAssertEqual(Array(args.suffix(2)), ["--", "https://youtu.be/x"],
                           "argv must end with -- <url> for \(kind)")
        }
    }

    func testResolveReturnsFirstNonEmptyURL() throws {
        let runner = FakeRunner(ok("\nhttps://cdn/audio.m4a\nhttps://cdn/video.mp4\n"))
        let r = StreamResolver(ytdlpURL: ytdlp, runner: runner)
        let resolved = try r.resolve(stream(.video))
        XCTAssertEqual(resolved.playbackURL, URL(string: "https://cdn/audio.m4a"))
        XCTAssertFalse(resolved.isLive)
    }

    func testResolveLiveFlag() throws {
        let r = StreamResolver(ytdlpURL: ytdlp, runner: FakeRunner(ok("https://cdn/live.m3u8\n")))
        XCTAssertTrue(try r.resolve(stream(.live)).isLive)
    }

    func testResolveEmptyThrows() {
        let r = StreamResolver(ytdlpURL: ytdlp, runner: FakeRunner(ok("   \n")))
        XCTAssertThrowsError(try r.resolve(stream(.video))) { error in
            XCTAssertEqual(error as? StreamResolverError, .emptyOutput)
        }
    }

    func testResolveNonZeroThrows() {
        let runner = FakeRunner(CommandOutput(terminationStatus: 1, standardOutput: "", standardError: "ERROR: Video unavailable"))
        let r = StreamResolver(ytdlpURL: ytdlp, runner: runner)
        XCTAssertThrowsError(try r.resolve(stream(.video)))
    }

    /// The runner's time limit ends yt-dlp with SIGTERM and no message.
    func testATimedOutRunSaysSo() {
        let runner = FakeRunner(CommandOutput(terminationStatus: SIGTERM, standardOutput: "", standardError: ""))
        let r = StreamResolver(ytdlpURL: ytdlp, runner: runner)
        XCTAssertThrowsError(try r.resolve(stream(.video))) { error in
            guard case StreamResolverError.commandFailed(_, let detail) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertTrue(detail.contains("timed out"), detail)
        }
    }

    func testADownloadedStreamResolvesToItsFileWithoutRunningYtDlp() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        FileManager.default.createFile(atPath: file.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: file) }
        var s = StreamSource(id: "a", url: "https://youtu.be/a", title: "A", channel: "C", kind: .mix,
                             hue: 0, addedAt: Date(), durationSeconds: 300)
        s.downloadedPath = file.path

        // No yt-dlp at all: offline listening must not need it.
        let resolved = try StreamResolver(ytdlpURL: nil).resolve(s)
        XCTAssertEqual(resolved.playbackURL, file)
        XCTAssertFalse(resolved.isLive)
        XCTAssertEqual(resolved.durationSeconds, 300)
    }

    func testWithoutYtDlpAndWithoutADownloadResolvingFailsClearly() {
        let s = StreamSource(id: "a", url: "https://youtu.be/a", title: "A", channel: "C", kind: .mix, hue: 0, addedAt: Date())
        XCTAssertThrowsError(try StreamResolver(ytdlpURL: nil).resolve(s)) {
            XCTAssertEqual($0 as? StreamResolverError, .toolMissing)
        }
    }
}
