import CrateDiggerCore
import Foundation

/// Native playback engine: resolves a YouTube stream to a playable URL with
/// yt-dlp (off the main actor), then plays it through a `PlaybackService`
/// (AVPlayer). Full hardware integration — real transport, output-device
/// routing, and accurate codec/buffer because the audio flows through AVPlayer.
@MainActor
final class YtDlpStreamEngine: RadioPlaybackEngine {

    var onStateChange: ((RadioEngineState) -> Void)?
    var onTimeChange: ((Double, Double) -> Void)?

    private let resolver: StreamResolver
    private let player: PlaybackServiceProtocol
    private var resolveTask: Task<Void, Never>?
    private var volume: Double = 0.8
    /// The stream currently loaded, and whether it has already burned its one
    /// re-resolve. Both are reset by `play` and cleared by `stop`.
    private var currentStream: StreamSource?
    private var hasReresolved = false

    init(resolver: StreamResolver, player: PlaybackServiceProtocol = PlaybackService()) {
        self.resolver = resolver
        self.player = player
        wirePlayer()
    }

    private func wirePlayer() {
        player.onStateChange = { [weak self] state in
            Task { @MainActor in self?.map(state) }
        }
        player.onTimeChange = { [weak self] current, duration in
            Task { @MainActor in self?.onTimeChange?(current, duration) }
        }
        player.onError = { [weak self] message in
            Task { @MainActor in self?.handlePlaybackFailure(message) }
        }
    }

    /// googlevideo intermittently 403s a URL that resolved cleanly moments
    /// earlier. A fresh URL clears it where retrying the same one does not
    /// (`ChunkedStreamLoader` already retries at the request level), so trade
    /// one more yt-dlp run for the stream instead of showing the FIX panel.
    /// Once per `play` — a second failure is real and must surface.
    private func handlePlaybackFailure(_ message: String) {
        guard let stream = currentStream, !hasReresolved else {
            onStateChange?(.failed(message))
            return
        }
        hasReresolved = true
        resolveAndLoad(stream)
    }

    func play(_ stream: StreamSource) {
        currentStream = stream
        hasReresolved = false
        resolveAndLoad(stream)
    }

    private func resolveAndLoad(_ stream: StreamSource) {
        onStateChange?(.loading)
        resolveTask?.cancel()
        let resolver = self.resolver
        resolveTask = Task { [weak self] in
            do {
                // Off the cooperative pool, not just off the current task:
                // `resolve` blocks a thread outright for the length of a yt-dlp
                // run, and Task.detached would still park a pool thread.
                let resolved = try await BlockingWork.run { try resolver.resolve(stream) }
                if Task.isCancelled { return }
                await MainActor.run {
                    guard let self else { return }
                    let item = PlaybackQueueItem(
                        // Progressive YouTube audio is throttled ~500x on the
                        // open-ended range request AVPlayer would issue, so it
                        // goes through the chunking loader. HLS passes straight
                        // through — see ChunkedStreamLoader.
                        url: ChunkedStreamLoader.wrapIfProgressive(resolved.playbackURL),
                        title: stream.title,
                        artist: stream.channel,
                        album: "YouTube",
                        durationSeconds: resolved.durationSeconds ?? 0
                    )
                    self.player.load(queue: [item], startIndex: 0, autoPlay: true)
                    self.player.setVolume(self.volume)
                }
            } catch {
                if Task.isCancelled { return }
                await MainActor.run { self?.onStateChange?(.failed(Self.describe(error))) }
            }
        }
    }

    func pause()  { player.pause() }
    func resume() { player.play() }

    func stop() {
        resolveTask?.cancel()
        resolveTask = nil
        // Forget the stream, or a late failure callback would re-resolve and
        // start playing something the user has already stopped.
        currentStream = nil
        player.load(queue: [], startIndex: 0, autoPlay: false)
        onStateChange?(.idle)
    }

    func setVolume(_ volume: Double) {
        self.volume = max(0, min(volume, 1))
        player.setVolume(self.volume)
    }

    func seek(toSeconds seconds: Double) { player.seek(toSeconds: seconds) }
    func setOutputDeviceUID(_ uid: String?) { player.setOutputDeviceUID(uid) }

    private func map(_ state: PlaybackState) {
        switch state {
        case .idle:    onStateChange?(.idle)
        case .loading: onStateChange?(.loading)
        case .playing: onStateChange?(.playing)
        case .paused:  onStateChange?(.paused)
        case .ended:   onStateChange?(.idle)
        // The player reports `onError` first, and `handlePlaybackFailure`
        // decides whether the user hears of it or the stream is re-resolved.
        case .failed: break
        }
    }

    private static func describe(_ error: Error) -> String {
        guard let e = error as? StreamResolverError else { return error.localizedDescription }
        switch e {
        case .emptyOutput:               return "yt-dlp returned no playable stream."
        case .badURL:                    return "yt-dlp returned an unreadable URL."
        case .toolMissing:               return "yt-dlp isn't installed, and this stream has no offline copy."
        case .commandFailed(_, let err):
            // yt-dlp puts warnings before the real failure, so report the ERROR
            // line rather than whatever came out first.
            let lines = err.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let reason = lines.first(where: { $0.contains("ERROR:") }) ?? lines.first ?? "yt-dlp failed."
            // A dead video or a timeout says what is wrong by itself; anything
            // else is usually YouTube having changed under an ageing yt-dlp.
            let speaksForItself = ["not available", "Private video", "removed", "processing this video", "timed out"]
                .contains { reason.contains($0) }
            return speaksForItself ? reason : reason + "  (yt-dlp may be out of date — Radio ▸ Check YouTube Streaming)"
        }
    }
}
