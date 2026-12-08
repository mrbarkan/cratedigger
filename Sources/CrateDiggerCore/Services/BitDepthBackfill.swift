import AVFoundation
import Foundation

/// Filling in the bit depth of tracks scanned before a scan recorded one.
///
/// Such a track has `bitDepth == nil` for good: nothing re-probes a file that
/// has not changed. Until it is filled in, a 24-bit 44.1 kHz album reads as
/// plain Lossless and "Bit Depth is at least 24" misses it. This is the part
/// that can be decided without the app: which tracks to ask about, how to ask
/// one file, and what an answer may change.
public enum BitDepthBackfill {

    /// The files worth probing, in library order, each once: local files of
    /// tracks that should have a depth and have none (`AudioQuality.wantsBitDepth`:
    /// lossless, not DSD), leaving out the paths in `tried`, which already
    /// failed or gave no depth this session.
    public static func candidates(in tracks: [LoadedTrack], excluding tried: Set<String> = []) -> [URL] {
        var seen = tried
        var files: [URL] = []
        for loaded in tracks where loaded.track.fileURL.isFileURL && AudioQuality.wantsBitDepth(loaded.track) {
            guard seen.insert(TrackStore.key(for: loaded.track.fileURL)).inserted else { continue }
            files.append(loaded.track.fileURL)
        }
        return files
    }

    /// Record the depths found, by store path. Only `bitDepth` changes, on the
    /// track as the store holds it now: nothing else about the track is read
    /// from the file, so an edit made while the probe ran is kept. A track
    /// that has a depth by now, or is gone, is left alone. In memory only;
    /// the caller saves the store once. Returns how many tracks changed.
    @discardableResult
    public static func apply(_ depths: [String: Int], to store: TrackStore) -> Int {
        var changed = 0
        for (path, depth) in depths where depth > 0 {
            guard let loaded = store.track(path: path), loaded.track.bitDepth == nil else { continue }
            var track = loaded.track
            track.bitDepth = depth
            store.upsert(LoadedTrack(track: track, metadata: loaded.metadata, recordMarkers: loaded.recordMarkers))
            changed += 1
        }
        return changed
    }
}

/// One file's bit depth, read the way a scan reads it: ffprobe when there is
/// one, AVFoundation's format description when there is not or the probe
/// failed. Nothing else about the file is read.
public struct BitDepthProbe: Sendable {
    private let ffprobe: MetadataProbeService?

    public init(ffprobe: MetadataProbeService?) {
        self.ffprobe = ffprobe
    }

    /// Nil when the file has no depth to give or could not be read.
    public func bitDepth(of url: URL) async -> Int? {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        if let ffprobe {
            // An answer of "no depth" is an answer. Only a probe that failed
            // leaves the question to AVFoundation, as in a scan.
            do { return try ffprobe.bitDepth(of: url) } catch {}
        }
        return await LibraryScanService.avFoundationBitDepth(of: AVURLAsset(url: url))
    }
}
