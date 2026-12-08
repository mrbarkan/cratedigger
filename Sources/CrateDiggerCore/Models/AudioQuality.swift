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

    /// Whether a scan should have recorded a bit depth for this track and did
    /// not: a lossless, non-DSD track with none. Tracks scanned before the
    /// depth was read are in this state, and a 24-bit 44.1 kHz album among
    /// them reads as plain Lossless until it is filled in.
    public static func wantsBitDepth(_ track: AudioTrack) -> Bool {
        track.bitDepth == nil && family(of: track) == .lossless
    }

    /// The format name the scan recorded decides. A scan with ffprobe records
    /// the codec ("FLAC", "ALAC", "AAC", "PCM_S24LE", "DSD64", "DTS"); without
    /// it, and for a remote track, the name is a container or the extension
    /// ("M4A", "WAV").
    ///
    /// The file extension is asked only when the name is empty or is itself
    /// just a container: a codec this list does not know is unknown, whatever
    /// the file is called, and a DTS stream in a `.wav` is never Lossless.
    private static func family(of track: AudioTrack) -> Family {
        let name = normalized(track.formatName)
        if let family = family(named: name, track: track) { return family }
        guard name.isEmpty || bareContainers.contains(name) else { return .unknown }
        return family(named: normalized(track.fileURL.pathExtension), track: track) ?? .unknown
    }

    private static func normalized(_ name: String?) -> String {
        (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Nil when the name says nothing about lossless or lossy.
    private static func family(named name: String, track: AudioTrack) -> Family? {
        guard !name.isEmpty else { return nil }
        if name.hasPrefix("dsd") || dsdContainers.contains(name) { return .dsd }
        // Before the lossless names: "PCM_MULAW" starts with "pcm" and is lossy.
        if name != "wmalossless",
           lossy.contains(name) || lossyPrefixes.contains(where: name.hasPrefix) { return .lossy }
        if VersionLabel.isLossless(name) || name.hasPrefix("pcm") || otherLossless.contains(name) {
            return .lossless
        }
        if mp4Containers.contains(name) { return mp4Family(of: track) }
        return nil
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
        "mp3", "mp3float", "mp2", "mp1", "aac", "aac_latm", "vorbis", "ogg", "oga", "opus",
        "mpc", "ac3", "eac3", "ac4", "dts", "dca", "atrac1", "atrac3", "atrac3p", "atrac9",
        "speex", "spx", "amr_nb", "amr_wb", "gsm", "gsm_ms", "qcelp", "evrc", "ra_144", "ra_288",
        "cook", "sipr", "nellymoser", "qdm2", "qdmc", "twinvq", "sbc", "aptx", "aptx_hd", "ilbc",
        // Companded telephone PCM: eight bits standing in for thirteen.
        "pcm_mulaw", "pcm_alaw", "pcm_vidc"
    ]

    /// "WMAV2", "WMAPRO", "MUSEPACK7", "MUSEPACK8", "ADPCM_MS", "ADPCM_IMA_WAV",
    /// "G723_1", "G729". "WMALOSSLESS" would match "wma", so it is excepted.
    private static let lossyPrefixes = ["wma", "musepack", "adpcm", "g72"]

    /// Names that say where the audio is kept and not what it is, so the file
    /// extension may still answer. ("WAV", "AIFF" and the MP4 family answer
    /// for themselves above.)
    private static let bareContainers: Set<String> = [
        "matroska", "mka", "mkv", "webm", "asf", "caf", "nut", "w64", "rf64", "3gp", "3g2",
        "mpegts", "avi", "bin"
    ]

    private static let mp4Containers: Set<String> = ["m4a", "m4b", "mp4", "mov"]
}
