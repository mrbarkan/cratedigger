import Foundation

/// A playable URL for a stream, resolved by yt-dlp. For live, this is typically
/// an HLS (`.m3u8`) manifest; for VOD, an m4a/AAC progressive URL (both of which
/// AVPlayer can decode — unlike YouTube's default WebM/Opus).
public struct ResolvedStream: Sendable, Equatable {
    public let playbackURL: URL
    public let isLive: Bool
    public let durationSeconds: Double?

    public init(playbackURL: URL, isLive: Bool, durationSeconds: Double? = nil) {
        self.playbackURL = playbackURL
        self.isLive = isLive
        self.durationSeconds = durationSeconds
    }
}

public enum StreamResolverError: Error, Equatable {
    case emptyOutput
    case commandFailed(Int32, String)
    case badURL(String)
    /// No yt-dlp and no offline copy to fall back to.
    case toolMissing
}

/// Resolves a `StreamSource` to a playable URL by invoking yt-dlp. The argument
/// vector and format selection are pure (and unit-tested with a fake
/// `CommandRunning`); only `resolve` actually spawns the process.
///
/// `@unchecked Sendable`: the only non-Sendable member is the injected
/// `CommandRunning`; in production that's `ProcessCommandRunner` (a stateless
/// value type, safe to use from a background task). This lets `resolve` run
/// off the main actor.
public struct StreamResolver: @unchecked Sendable {
    private let ytdlpURL: URL?
    private let runner: CommandRunning

    /// The default runner gives yt-dlp a time limit: a wedged one (throttled
    /// network, captcha wall) would otherwise leave the radio loading forever.
    public init(ytdlpURL: URL?, runner: CommandRunning = ProcessCommandRunner(timeoutSeconds: 45)) {
        self.ytdlpURL = ytdlpURL
        self.runner = runner
    }

    /// The yt-dlp argument vector for this stream.
    ///
    /// AVPlayer can't play YouTube's default DASH `https` audio: those URLs are
    /// extracted via the `ANDROID_VR` client and return **HTTP 403** to AVPlayer's
    /// streaming requests (curl with a plain range request happens to pass, but
    /// AVFoundation's request pattern doesn't). HLS (`m3u8`) formats play fine.
    /// So we prefer, in order:
    ///   1. audio-only HLS (best, but needs a PO token — usually absent),
    ///   2. a small (≤480p) muxed HLS rendition — we only use its audio,
    ///   3. any muxed HLS,
    ///   4. m4a/AAC DASH as a last resort (may 403, but better than nothing),
    ///   5. best.
    /// This works for VOD, live (already HLS), and playlists.
    public static let formatSelector =
        "bestaudio[protocol^=m3u8]/best[protocol^=m3u8][height<=480]/best[protocol^=m3u8]/ba[ext=m4a]/bestaudio[acodec^=mp4a]/best"

    public func arguments(for stream: StreamSource) -> [String] {
        // "--" ends option parsing so a stored URL can never be read as a flag.
        switch stream.kind {
        case .live, .video, .mix:
            return ["-g", "-f", Self.formatSelector, "--no-playlist", "--", stream.url]
        case .playlist:
            return ["-g", "-f", Self.formatSelector, "--yes-playlist", "--playlist-items", "1", "--", stream.url]
        }
    }

    public func resolve(_ stream: StreamSource) throws -> ResolvedStream {
        // An offline copy plays with no network and no yt-dlp.
        if stream.isDownloaded(), let path = stream.downloadedPath {
            return ResolvedStream(playbackURL: URL(fileURLWithPath: path), isLive: false,
                                  durationSeconds: stream.durationSeconds)
        }
        guard let ytdlpURL else { throw StreamResolverError.toolMissing }
        let output = try runner.run(executableURL: ytdlpURL, arguments: arguments(for: stream))
        // yt-dlp never exits with 15 itself: that is the runner's time limit
        // ending it with SIGTERM.
        guard output.terminationStatus != SIGTERM else {
            throw StreamResolverError.commandFailed(
                SIGTERM, "ERROR: yt-dlp timed out without an answer. Check the network connection and try again.")
        }
        guard output.terminationStatus == 0 else {
            throw StreamResolverError.commandFailed(output.terminationStatus, output.standardError)
        }
        let firstURL = output.standardOutput
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty })
        guard let line = firstURL else { throw StreamResolverError.emptyOutput }
        guard let url = URL(string: line) else { throw StreamResolverError.badURL(line) }
        return ResolvedStream(playbackURL: url, isLive: stream.isLive, durationSeconds: stream.durationSeconds)
    }
}
