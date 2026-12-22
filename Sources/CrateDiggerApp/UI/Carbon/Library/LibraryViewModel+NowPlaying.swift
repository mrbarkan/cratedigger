import AppKit
import MediaPlayer
import CrateDiggerCore

/// Bridges playback to macOS system media: hardware media keys (F7/F8/F9),
/// AirPods gestures, Control Center, and the lock-screen "Now Playing" widget.
/// Also feeds CrateDigger's own Now Playing widget from the same moments; the
/// widget's side is `LibraryViewModel+Widget`.
///
/// `MPRemoteCommandCenter` captures the transport commands and forwards them to
/// the same `togglePlayPause()` / `next()` / `previous()` the on-screen buttons
/// use; `MPNowPlayingInfoCenter` publishes the metadata those surfaces display.
/// macOS routes the hardware media keys to whichever app registered remote
/// commands and has non-nil now-playing info with a playing rate — no private
/// API and no entitlement required.
///
/// Registered once at launch (`configureNowPlaying()`), then kept in sync from
/// the playback callbacks in `wirePlaybackBindings()`.
@MainActor
extension LibraryViewModel {
    /// Register the transport command handlers. Called once during init.
    func configureNowPlaying() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playbackState != .playing else { return }
                // Play means play: a toggle would hold a track still loading.
                if !self.isStreamActive, self.playbackState == .loading {
                    self.playback.play()
                } else {
                    self.togglePlayPause()
                }
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playbackState == .playing else { return }
                self.togglePlayPause()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }

        // Commands we don't implement stay disabled so the system doesn't show
        // dead scrubbers/skip controls. (Position scrubbing is a possible follow-up.)
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false
    }

    /// Push the full now-playing metadata (title/artist/album/artwork/duration)
    /// for whatever is on the air: a stream when one is, else the library
    /// track. `SystemNowPlaying` decides it. Cheap enough to call on every
    /// track and play/pause change — library art comes from the same
    /// NSCache-backed thumbnail path the mini-player uses, a stream's
    /// thumbnail is fetched once and kept.
    func refreshNowPlayingInfo() {
        // After the anchor below moves: the widget's playhead is the anchor.
        defer { publishWidgetFeed() }
        let center = MPNowPlayingInfoCenter.default()
        guard let item = SystemNowPlaying.resolve(
            stream: isStreamActive ? selectedStream : nil,
            track: nowPlayingTrack?.track,
            state: playbackState,
            currentTime: playbackCurrentTime,
            duration: playbackDuration
        ) else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            nowPlayingElapsedAnchor = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPNowPlayingInfoPropertyPlaybackRate: item.rate,
            MPNowPlayingInfoPropertyIsLiveStream: item.isLiveStream,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let album = item.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let duration = item.duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let elapsed = item.elapsed { info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed }
        if let image = nowPlayingImage(for: item.artwork) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        center.nowPlayingInfo = info
        // macOS cannot read an app's state from an audio session the way iOS
        // does; this is the property it documents for it.
        center.playbackState = item.rate > 0 ? .playing : .paused
        nowPlayingElapsedAnchor = item.elapsed.map { ($0, Date(), item.rate) }
    }

    /// The picture for the system's Now Playing, or nil while a stream's
    /// thumbnail is still on its way (it publishes again when it lands).
    private func nowPlayingImage(for artwork: SystemNowPlaying.Artwork?) -> NSImage? {
        switch artwork {
        case .library(let hash):
            return artworkService.generateThumbnail(artworkHash: hash, size: CGSize(width: 480, height: 480))
        case .remote(let url):
            if let cached = nowPlayingStreamArtwork, cached.url == url { return cached.image }
            fetchNowPlayingStreamArtwork(url)
            return nil
        case nil:
            return nil
        }
    }

    private func fetchNowPlayingStreamArtwork(_ url: URL) {
        guard nowPlayingStreamArtworkFetch != url else { return }
        nowPlayingStreamArtworkFetch = url
        Task { [weak self] in
            // The shared URL cache usually holds it already, from the radio list.
            let request = URLRequest(url: url, timeoutInterval: 10)
            let image: NSImage? = await {
                guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
                return NSImage(data: data)
            }()
            guard let self, self.nowPlayingStreamArtworkFetch == url else { return }
            self.nowPlayingStreamArtworkFetch = nil
            guard let image else { return }
            self.nowPlayingStreamArtwork = (url, image)
            // Only if that stream is still the one on the air.
            if self.isStreamActive, self.selectedStream?.thumbnailURL == url.absoluteString {
                self.refreshNowPlayingInfo()
            }
        }
    }

    /// Keep the system scrubber honest without per-tick IPC: macOS extrapolates
    /// elapsed time from the last pushed (elapsed, rate) on its own, so this
    /// only re-pushes when actual playback has diverged from that extrapolation
    /// (a seek/jump from any path — scrub dial, ±8s, record-divider, radio VOD).
    /// During normal playback the guard never trips and no push happens.
    func updateNowPlayingElapsed() {
        // A live stream has no playhead to show; its rate moves with its state.
        if isStreamActive, selectedStream?.isLive != false { return }
        let rate = playbackState == .playing ? 1.0 : 0.0
        if let anchor = nowPlayingElapsedAnchor, rate == anchor.rate {
            let extrapolated = anchor.elapsed + anchor.rate * Date().timeIntervalSince(anchor.wall)
            if abs(playbackCurrentTime - extrapolated) < 1.0 { return }
        }

        let center = MPNowPlayingInfoCenter.default()
        guard var info = center.nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = playbackCurrentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        center.nowPlayingInfo = info
        nowPlayingElapsedAnchor = (playbackCurrentTime, Date(), rate)
        publishWidgetFeed()
    }
}
