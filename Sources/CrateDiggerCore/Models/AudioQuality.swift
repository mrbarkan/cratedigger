import Foundation

/// How good a track's audio is, in six tiers, best first.
///
/// Decided from what the scan recorded: the format name, the sample rate, the
/// bit depth and the bitrate. It never opens the file.
public enum AudioQuality: String, Codable, CaseIterable, Sendable {
    case hiRes
    case lossless
    case lossyHigh
    case lossyStandard
    case lossyLow
    case unknown

    public var title: String {
        switch self {
        case .hiRes:         return "Hi-Res Lossless"
        case .lossless:      return "Lossless"
        case .lossyHigh:     return "Lossy · High"
        case .lossyStandard: return "Lossy · Standard"
        case .lossyLow:      return "Lossy · Low"
        case .unknown:       return "Unknown Quality"
        }
    }

    /// 0 for the best tier, counting up: the order the cases are declared in.
    public var rank: Int {
        switch self {
        case .hiRes:         return 0
        case .lossless:      return 1
        case .lossyHigh:     return 2
        case .lossyStandard: return 3
        case .lossyLow:      return 4
        case .unknown:       return 5
        }
    }

    public static func of(_ track: AudioTrack) -> AudioQuality {
        switch family(of: track) {
        case .dsd:
            return .hiRes
        case .lossless:
            let highRate = (track.sampleRateHz ?? 0) > 48_000
            let deep = (track.bitDepth ?? 0) > 16
            return highRate || deep ? .hiRes : .lossless
        case .lossy:
            guard let kbps = track.bitrateKbps, kbps > 0 else { return .unknown }
            if kbps >= 256 { return .lossyHigh }
            if kbps >= 160 { return .lossyStandard }
            return .lossyLow
        case .unknown:
            return .unknown
        }
    }

    // MARK: - Lossless or lossy

    private enum Family {
        case dsd, lossless, lossy, unknown
    }

    /// The format name the scan recorded decides, and the file extension is
    /// asked only when that name says nothing. A scan with ffprobe records the
    /// codec ("FLAC", "ALAC", "AAC", "PCM_S24LE", "DSD64"); without it, and
    /// for a remote track, the name is a container or the extension ("M4A").
    private static func family(of track: AudioTrack) -> Family {
        let names = [track.formatName ?? "", track.fileURL.pathExtension]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        for name in names where !name.isEmpty {
            if name.hasPrefix("dsd") || dsdContainers.contains(name) { return .dsd }
            if VersionLabel.isLossless(name) || name.hasPrefix("pcm") || otherLossless.contains(name) {
                return .lossless
            }
            if lossy.contains(name) || lossyPrefixes.contains(where: name.hasPrefix) { return .lossy }
            if mp4Containers.contains(name) { return mp4Family(of: track) }
        }
        return .unknown
    }

    /// An MP4 container with no codec named holds AAC or ALAC. AAC has no bit
    /// depth and does not reach 700 kbps in stereo; ALAC has both.
    private static func mp4Family(of track: AudioTrack) -> Family {
        if (track.bitDepth ?? 0) > 0 { return .lossless }
        if (track.bitrateKbps ?? 0) > mp4LosslessFloorKbps { return .lossless }
        return .lossy
    }

    static let mp4LosslessFloorKbps = 700

    private static let dsdContainers: Set<String> = ["dsf", "dff"]

    /// What `VersionLabel.isLossless` does not already name.
    private static let otherLossless: Set<String> = [
        "aif", "aifc", "wave", "wavpack", "wv", "tta", "tak", "shorten", "shn",
        "mlp", "truehd", "wmalossless"
    ]

    private static let lossy: Set<String> = [
        "mp3", "mp2", "mp1", "aac", "aac_latm", "vorbis", "ogg", "oga", "opus",
        "mpc", "ac3", "eac3", "atrac3", "atrac3p", "speex", "spx", "amr_nb", "amr_wb"
    ]

    /// "WMAV2", "WMAPRO", "MUSEPACK7", "MUSEPACK8". "WMALOSSLESS" is caught
    /// above, before this is asked.
    private static let lossyPrefixes = ["wma", "musepack"]

    private static let mp4Containers: Set<String> = ["m4a", "m4b", "mp4", "mov"]
}
