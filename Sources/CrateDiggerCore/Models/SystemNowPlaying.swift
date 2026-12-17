import Foundation

/// What the app tells macOS is playing (`MPNowPlayingInfoCenter`), decided
/// here so the rule can be tested; the app only turns it into the system's
/// dictionary.
///
/// This decides more than what Control Center shows. macOS sends the media
/// keys (F7–F9, AirPods, Control Center's own buttons) only to an app it
/// believes is playing, which it reads from `rate`. An app it sees as paused
/// never gets them: the Play key launches Music instead and Next/Previous are
/// dropped. A radio stream used to publish nothing at all, leaving the paused
/// library track under it as the only thing macOS knew about, so the keys
/// were dead for as long as a stream played.
public struct SystemNowPlaying: Equatable, Sendable {
    public enum Artwork: Equatable, Sendable {
        /// A library cover, by its `ArtworkService` hash.
        case library(hash: String)
        /// A stream's thumbnail, fetched from its URL.
        case remote(URL)
    }

    public var title: String
    public var artist: String
    public var album: String?
    /// nil when there is no length to scrub: a live stream, or a video whose
    /// length has not arrived yet.
    public var duration: Double?
    /// nil exactly when `duration` is.
    public var elapsed: Double?
    /// 1 while playing, else 0. This is what macOS reads as "is playing".
    public var rate: Double
    public var isLiveStream: Bool
    public var artwork: Artwork?

    /// - Parameters:
    ///   - stream: the stream on the air, or nil when none is. While one plays
    ///     the library track it paused is still loaded underneath it, so the
    ///     stream is checked first.
    ///   - track: the loaded library track.
    ///   - state: the shared transport state (the stream's while one is on).
    public static func resolve(
        stream: StreamSource?,
        track: AudioTrack?,
        state: PlaybackState,
        currentTime: Double,
        duration: Double
    ) -> SystemNowPlaying? {
        let rate: Double = state == .playing ? 1 : 0
        if let stream {
            let length = stream.isLive || duration <= 0 ? nil : duration
            return SystemNowPlaying(
                title: stream.title,
                artist: stream.channel,
                album: nil,
                duration: length,
                elapsed: length == nil ? nil : currentTime,
                rate: rate,
                isLiveStream: stream.isLive,
                artwork: stream.thumbnailURL.flatMap(URL.init(string:)).map(Artwork.remote)
            )
        }
        guard let track else { return nil }
        return SystemNowPlaying(
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: duration,
            elapsed: currentTime,
            rate: rate,
            isLiveStream: false,
            artwork: track.artworkHash.map { .library(hash: $0) }
        )
    }
}
