import Foundation

/// The two sizes the owner chooses between. The picture is fitted into the
/// box in its own shape and never padded: the player centres it on black.
public enum VideoSize: String, CaseIterable, Codable, Sendable {
    /// The iPod's own screen.
    case small
    /// For TV out.
    case large

    public var box: (width: Int, height: Int) { self == .small ? (320, 240) : (640, 480) }

    /// Kilobits a second. The cap and its buffer also keep every single
    /// picture under what the iPod Classic can take in (256 KB).
    var maximumPictureRate: Int { self == .small ? 900 : 2500 }
    var soundRate: Int { self == .small ? 128 : 160 }
}

/// What PodBox plays, from its `video_format.c`, `video_playback.c` and
/// decoders. CrateDigger keeps to the part every model shares.
public enum PodBoxVideoRules {
    static let maximumWidth = 640
    static let maximumHeight = 480
    /// H.264 level 3.0.
    static let maximumLevel = 30
    static let maximumFrameRate = 30
    /// The player's index tables.
    static let maximumFrames = 400_000
    static let maximumSoundFrames = 600_000
    static let samplesPerSoundFrame = 1024
    static let soundRates = [48_000, 44_100, 32_000]
    /// The iPod Classic's buffer for one compressed picture.
    static let maximumPictureBytes = 256 * 1024
    /// FAT32's limit for one file, which is also the player's.
    public static let maximumFileBytes: Int64 = 4 * 1024 * 1024 * 1024 - 1

    static let tooLarge = "Its picture is larger than 640 by 480"

    /// Why the picture cannot be used as it is, as far as ffprobe can tell;
    /// nil sends it on to `H264HeaderCheck`. Anything unknown is a problem:
    /// converting is always right, copying only when proven.
    static func pictureProblem(_ picture: VideoPictureTrack, formatName: String) -> String? {
        guard picture.codec == "h264", picture.profile == "Baseline" || picture.profile == "Constrained Baseline"
        else { return "Its picture is not H.264 Baseline" }
        guard isMP4(formatName) || formatName.contains("matroska") else { return "It is not an MP4 or MKV file" }
        // "avc3" and friends keep their headers among the pictures.
        guard picture.unitLengthSize == 4, !isMP4(formatName) || picture.codecTag == "avc1"
        else { return "Its H.264 stream is packed in a way the player does not read" }
        guard let level = picture.level, level <= maximumLevel else { return "Its H.264 level is above 3.0" }
        guard picture.width <= maximumWidth, picture.height <= maximumHeight else { return tooLarge }
        guard picture.width >= 16, picture.height >= 16, picture.width % 2 == 0, picture.height % 2 == 0
        else { return "Its picture has an odd size" }
        guard picture.pixelFormat == "yuv420p" else { return "Its colours are stored in a way the player does not read" }
        guard !picture.isInterlaced else { return "Its picture is interlaced" }
        guard picture.rotation == 0 else { return "Its picture is stored turned" }
        guard abs(picture.pixelAspect - 1) < 0.001 else { return "Its pixels are not square" }
        guard let rate = picture.frameRate, rate.isAtMost(maximumFrameRate)
        else { return "It has more than 30 frames a second" }
        guard picture.frameCount.map({ $0 <= maximumFrames }) ?? true else { return "It is too long" }
        return nil
    }

    /// Why the sound cannot be used as it is; nil when it can.
    static func soundProblem(_ track: VideoAudioTrack, durationSeconds: Double?) -> String? {
        guard track.codec == "aac", track.profile == "LC" else { return "Its sound is not AAC" }
        guard track.channels == 1 || track.channels == 2 else { return "Its sound is not stereo" }
        guard let rate = track.sampleRate, soundRates.contains(rate)
        else { return "Its sound has a sample rate the player does not play" }
        guard let durationSeconds, soundFrames(seconds: durationSeconds, rate: rate) <= maximumSoundFrames
        else { return "Its sound is too long" }
        return nil
    }

    static func soundFrames(seconds: Double, rate: Int) -> Int {
        Int((seconds * Double(rate) / Double(samplesPerSoundFrame)).rounded(.up))
    }

    /// Why a finished file will not play, before its headers are looked at.
    static func fileProblem(_ info: VideoSourceInfo, largestPicture: Int?) -> String? {
        guard isMP4(info.formatName) else { return "It is not an MP4 file" }
        guard let picture = info.picture else { return "It has no picture" }
        if let problem = pictureProblem(picture, formatName: info.formatName) { return problem }
        guard let largestPicture, largestPicture <= maximumPictureBytes else { return "Some of its pictures are too large" }
        guard info.audio.count <= 1 else { return "It has more than one sound track" }
        if let track = info.audio.first,
           let problem = soundProblem(track, durationSeconds: info.durationSeconds) { return problem }
        guard let bytes = info.bytes, bytes <= maximumFileBytes else { return "It is larger than 4 GB" }
        return nil
    }

    private static func isMP4(_ formatName: String) -> Bool { formatName.split(separator: ",").contains("mp4") }
}
