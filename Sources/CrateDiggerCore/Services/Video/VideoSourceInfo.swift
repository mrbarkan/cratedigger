import Foundation

/// A frame rate as ffprobe gives it ("30000/1001"), kept exact: the player
/// refuses a file a hair above 30 frames a second.
public struct VideoFrameRate: Equatable, Sendable {
    public let numerator: Int
    public let denominator: Int

    public init(_ numerator: Int, _ denominator: Int = 1) {
        self.numerator = numerator
        self.denominator = denominator
    }

    /// nil for "0/0" and anything else that is not a rate.
    init?(_ text: String?) {
        let parts = (text ?? "").split(separator: "/").compactMap { Int($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        self.init(parts[0], parts[1])
    }

    public var value: Double { Double(numerator) / Double(denominator) }
    /// As an ffmpeg option takes it.
    var argument: String { denominator == 1 ? "\(numerator)" : "\(numerator)/\(denominator)" }

    func isAtMost(_ framesPerSecond: Int) -> Bool { numerator <= framesPerSecond * denominator }
}

/// The picture of a video file, as ffprobe describes it.
public struct VideoPictureTrack: Equatable, Sendable {
    /// Place in the whole file, which is what ffmpeg's `-map 0:N` takes.
    public var index: Int
    public var codec: String
    public var profile: String?
    public var level: Int?
    /// As stored, before rotation and pixel shape.
    public var width: Int
    public var height: Int
    /// Width of a pixel over its height; 1 for square ones.
    public var pixelAspect: Double = 1
    /// Clockwise turn a player must apply: 0, 90, 180 or 270.
    public var rotation: Int = 0
    public var frameRate: VideoFrameRate?
    public var pixelFormat: String?
    public var isInterlaced = false
    public var colorSpace: String?
    public var colorTransfer: String?
    /// The MP4 sample entry ("avc1"); "drmi" is a protected iTunes purchase.
    public var codecTag: String?
    /// Bytes of the length before each H.264 unit, 4 in every ordinary MP4.
    public var unitLengthSize: Int?
    public var frameCount: Int?

    /// The picture's size as it is meant to be seen.
    public var displaySize: (width: Double, height: Double) {
        let shaped = (width: Double(width) * pixelAspect, height: Double(height))
        return rotation == 90 || rotation == 270 ? (shaped.height, shaped.width) : shaped
    }

    /// iPhone and streaming HDR, washed out unless its tones are mapped down.
    var isHDR: Bool { colorTransfer == "smpte2084" || colorTransfer == "arib-std-b67" }
}

public struct VideoAudioTrack: Equatable, Sendable, Identifiable {
    public var index: Int
    public var codec: String
    public var profile: String?
    public var channels: Int
    public var sampleRate: Int?
    public var language: String?
    public var title: String?
    public var isDefault = false

    public init(index: Int, codec: String, profile: String? = nil, channels: Int, sampleRate: Int? = nil,
                language: String? = nil, title: String? = nil, isDefault: Bool = false) {
        self.index = index
        self.codec = codec
        self.profile = profile
        self.channels = channels
        self.sampleRate = sampleRate
        self.language = language
        self.title = title
        self.isDefault = isDefault
    }

    public var id: Int { index }

    /// "English · 5.1 · AC3", for a picker.
    public var label: String {
        let layout: String
        switch channels {
        case 1: layout = "Mono"
        case 2: layout = "Stereo"
        case 6: layout = "5.1"
        case 8: layout = "7.1"
        default: layout = "\(channels) channels"
        }
        return ([VideoLanguage.name(language) ?? "Unknown language", title, layout, codec.uppercased()] as [String?])
            .compactMap { $0 }.joined(separator: " · ")
    }
}

public struct VideoSubtitleTrack: Equatable, Sendable, Identifiable {
    public var index: Int
    /// Place among the subtitle tracks alone, which is how ffmpeg's
    /// `subtitles` filter counts.
    public var position: Int
    public var codec: String
    public var language: String?
    public var title: String?
    public var isDefault = false
    public var isForced = false

    public init(index: Int, position: Int, codec: String, language: String? = nil, title: String? = nil,
                isDefault: Bool = false, isForced: Bool = false) {
        self.index = index
        self.position = position
        self.codec = codec
        self.language = language
        self.title = title
        self.isDefault = isDefault
        self.isForced = isForced
    }

    public var id: Int { index }

    /// Pictures of text (Blu-ray, DVD) are laid over; text is drawn.
    public var isPicture: Bool { ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub"].contains(codec) }
    /// These bring their own fonts and places, which are kept.
    var isStyled: Bool { codec == "ass" || codec == "ssa" }

    public var label: String {
        [VideoLanguage.name(language) ?? "Unknown language", title, isForced ? "forced" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// Language tags come as "eng", "en" or "en-US"; compared as one.
enum VideoLanguage {
    /// Matroska and ffmpeg use the older three-letter codes for these, which
    /// `Locale` does not know as the same language.
    private static let olderCodes = [
        "alb": "sq", "arm": "hy", "baq": "eu", "bur": "my", "chi": "zh", "cze": "cs", "dut": "nl", "fre": "fr",
        "geo": "ka", "ger": "de", "gre": "el", "ice": "is", "mac": "mk", "mao": "mi", "may": "ms", "per": "fa",
        "rum": "ro", "slo": "sk", "tib": "bo", "wel": "cy",
    ]

    static func code(_ tag: String?) -> String? {
        guard let tag, !tag.isEmpty, tag != "und" else { return nil }
        if let code = olderCodes[tag.lowercased()] { return code }
        let language = Locale.Language(identifier: tag).languageCode
        return language?.identifier(.alpha2) ?? language?.identifier ?? tag.lowercased()
    }

    static func name(_ tag: String?) -> String? {
        code(tag).flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0) }
    }
}

/// What a video file holds: everything the plan, the guess and the sheet need.
public struct VideoSourceInfo: Equatable, Sendable {
    public var url: URL
    /// ffprobe's container names, comma separated ("mov,mp4,m4a,...").
    public var formatName: String = ""
    public var durationSeconds: Double?
    /// The first time stamp in the file; not zero in a recording that keeps
    /// its broadcast's clock.
    var startSeconds: Double = 0
    public var bytes: Int64?
    /// The file's own tags, names in lower case.
    public var tags: [String: String] = [:]
    public var picture: VideoPictureTrack?
    public var audio: [VideoAudioTrack] = []
    public var subtitles: [VideoSubtitleTrack] = []
    /// The cover inside the file, by place in the whole file.
    public var coverIndex: Int?

    /// What the file picker and a drop take. ffmpeg decides the rest.
    public static let fileExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "webm", "avi", "mpg", "mpeg", "m2v", "ts", "m2ts", "mts", "vob",
        "wmv", "asf", "flv", "3gp", "3g2", "ogv", "divx",
    ]

    public init(url: URL) { self.url = url }

    /// The track in `language`; else the file's default; else the first.
    /// Among several in one language the default, then the first, wins.
    public func audioTrack(preferring language: String?) -> VideoAudioTrack? {
        let wanted = VideoLanguage.code(language)
        let matching = wanted == nil ? [] : audio.filter { VideoLanguage.code($0.language) == wanted }
        let candidates = matching.isEmpty ? audio : matching
        return candidates.first { $0.isDefault } ?? candidates.first
    }

    /// The subtitles in `language`; ones for a few foreign lines only
    /// ("forced") when there are no others. nil when it has none.
    public func subtitleTrack(in language: String) -> VideoSubtitleTrack? {
        let matching = subtitles.filter { VideoLanguage.code($0.language) == VideoLanguage.code(language) }
        return matching.first { !$0.isForced } ?? matching.first
    }
}

/// A language some video of a list has, for setting all of them at once.
public struct VideoLanguageChoice: Equatable, Sendable, Identifiable {
    /// What `audioTrack(preferring:)` and `subtitleTrack(in:)` take.
    public let code: String
    public let name: String
    public var id: String { code }

    public static func audio(in videos: [VideoSourceInfo]) -> [VideoLanguageChoice] {
        choices(videos.flatMap { $0.audio.map(\.language) })
    }

    public static func subtitles(in videos: [VideoSourceInfo]) -> [VideoLanguageChoice] {
        choices(videos.flatMap { $0.subtitles.map(\.language) })
    }

    private static func choices(_ tags: [String?]) -> [VideoLanguageChoice] {
        Set(tags.compactMap { VideoLanguage.code($0) })
            .map { VideoLanguageChoice(code: $0, name: VideoLanguage.name($0) ?? $0) }
            .sorted { $0.name < $1.name }
    }
}

extension VideoSourceInfo {
    static func probeArguments(for url: URL) -> [String] {
        ["-v", "error", "-show_format", "-show_streams", "-of", "json", url.path]
    }

    private var isMatroska: Bool { formatName.contains("matroska") }

    /// The length the file claims may be far from what plays, and would have
    /// it refused or squeezed for nothing: an MKV counts a late start into it,
    /// and a joined recording the jump in its clock.
    var mayOverstateLength: Bool {
        if isMatroska { return startSeconds > 1 }
        let isStream = formatName == "mpegts" || formatName == "mpeg"
        return isStream && (durationSeconds ?? 0) * 30 > Double(PodBoxVideoRules.maximumFrames)
    }

    /// Seconds of picture in the file, from its pictures' times in file order,
    /// a late start and jumps in the clock left out as ffmpeg leaves them out.
    /// nil when they end well before the file says it does: it was cut short.
    func playedSeconds(pictureTimes: [Double]) -> Double? {
        guard let declared = durationSeconds, var clock = pictureTimes.first else { return nil }
        var played = 0.0, latest = clock
        for time in pictureTimes {
            let step = time - clock
            // Pictures are stored a little out of order, so small steps back are none.
            if abs(step) > 10 { clock = time } else if step > 0 { played += step; clock = time }
            latest = max(latest, time)
        }
        let end = isMatroska ? declared : startSeconds + declared
        return end - latest <= max(1, played * 0.1) ? played : nil
    }

    /// Reads the output of `probeArguments`.
    init(url: URL, probeOutput: Data) throws {
        let payload = try JSONDecoder().decode(Payload.self, from: probeOutput)
        self.init(url: url)
        formatName = payload.format?.format_name ?? ""
        durationSeconds = payload.format?.duration.flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        startSeconds = payload.format?.start_time.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 0
        bytes = payload.format?.size.flatMap { Int64($0) }
        tags = Self.lowercasingKeys(payload.format?.tags)

        for stream in payload.streams ?? [] {
            let tags = Self.lowercasingKeys(stream.tags)
            let isDefault = stream.disposition?["default"] == 1
            switch stream.codec_type {
            case "video" where stream.disposition?["attached_pic"] == 1:
                coverIndex = coverIndex ?? stream.index
            case "video" where picture == nil:
                picture = Self.picture(stream)
            case "audio":
                audio.append(VideoAudioTrack(
                    index: stream.index, codec: stream.codec_name ?? "unknown", profile: stream.profile,
                    channels: stream.channels ?? 0, sampleRate: stream.sample_rate.flatMap { Int($0) },
                    language: tags["language"], title: tags["title"], isDefault: isDefault))
            case "subtitle":
                subtitles.append(VideoSubtitleTrack(
                    index: stream.index, position: subtitles.count, codec: stream.codec_name ?? "unknown",
                    language: tags["language"], title: tags["title"], isDefault: isDefault,
                    isForced: stream.disposition?["forced"] == 1))
            default:
                break
            }
        }
    }

    private static func picture(_ stream: Payload.Stream) -> VideoPictureTrack? {
        guard let width = stream.width, let height = stream.height, width > 0, height > 0 else { return nil }
        var picture = VideoPictureTrack(index: stream.index, codec: stream.codec_name ?? "unknown",
                                        profile: stream.profile, level: stream.level, width: width, height: height)
        let aspect = (stream.sample_aspect_ratio ?? "").split(separator: ":").compactMap { Double($0) }
        if aspect.count == 2, aspect[0] > 0, aspect[1] > 0 { picture.pixelAspect = aspect[0] / aspect[1] }
        // ffprobe's angle is counter-clockwise, and may be negative.
        if let angle = stream.side_data_list?.compactMap(\.rotation).first {
            picture.rotation = ((-Int(angle.rounded()) % 360) + 360) % 360
        }
        picture.frameRate = VideoFrameRate(stream.avg_frame_rate) ?? VideoFrameRate(stream.r_frame_rate)
        picture.pixelFormat = stream.pix_fmt
        picture.isInterlaced = ["tt", "bb", "tb", "bt"].contains(stream.field_order ?? "")
        picture.colorSpace = stream.color_space
        picture.colorTransfer = stream.color_transfer
        picture.codecTag = stream.codec_tag_string
        picture.unitLengthSize = stream.nal_length_size.flatMap { Int($0) }
        picture.frameCount = stream.nb_frames.flatMap { Int($0) }
        return picture
    }

    private static func lowercasingKeys(_ tags: [String: String]?) -> [String: String] {
        Dictionary((tags ?? [:]).map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    /// ffprobe's own names, so no key table is needed.
    private struct Payload: Decodable {
        struct SideData: Decodable { let rotation: Double? }
        struct Stream: Decodable {
            let index: Int
            let codec_type, codec_name, codec_tag_string, profile, pix_fmt, field_order: String?
            let sample_aspect_ratio, avg_frame_rate, r_frame_rate, color_space, color_transfer: String?
            let nal_length_size, nb_frames, sample_rate: String?
            let level, width, height, channels: Int?
            let tags: [String: String]?
            let disposition: [String: Int]?
            let side_data_list: [SideData]?
        }
        struct Format: Decodable {
            let format_name, duration, start_time, size: String?
            let tags: [String: String]?
        }
        let streams: [Stream]?
        let format: Format?
    }
}
