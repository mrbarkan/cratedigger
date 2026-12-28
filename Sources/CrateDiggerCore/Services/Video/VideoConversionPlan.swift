import Foundation

/// What the owner chose for one video.
public struct VideoChoices: Equatable, Sendable {
    public var details: VideoDetails
    public var size: VideoSize
    /// The sound track, by `VideoAudioTrack.index`; nil for the file's default.
    public var audioIndex: Int?
    /// The subtitle track to burn in, by `VideoSubtitleTrack.index`; nil for none.
    public var subtitleIndex: Int?

    public init(details: VideoDetails, size: VideoSize = .small, audioIndex: Int? = nil, subtitleIndex: Int? = nil) {
        self.details = details
        self.size = size
        self.audioIndex = audioIndex
        self.subtitleIndex = subtitleIndex
    }
}

/// How one video becomes a file the player plays: what is copied, what is
/// encoded and with which numbers. Pure; `VideoConverter` runs it.
public struct VideoConversionPlan: Equatable, Sendable {
    enum Picture: Equatable, Sendable {
        case copy
        case encode(width: Int, height: Int, frameRate: VideoFrameRate, kilobits: Int)
    }
    enum Sound: Equatable, Sendable {
        case none
        case copy(index: Int)
        case encode(index: Int, sampleRate: Int, kilobits: Int)
    }

    let source: VideoSourceInfo
    let details: VideoDetails
    let picture: Picture
    let sound: Sound
    let subtitles: VideoSubtitleTrack?
    let size: VideoSize
    /// Set when HDR tones are mapped down to the iPod's screen.
    let mapsTones: Bool

    /// The picture goes over untouched; quick, and nothing is lost.
    public var copiesPicture: Bool { picture == .copy }

    /// About how large the file will be. A quiet picture needs far less than
    /// its cap, so this is the likely size, not the largest.
    public let estimatedBytes: Int64
    /// What a picture that needs its whole cap comes to.
    public let largestBytes: Int64

    /// The filters an ffmpeg may lack that this plan could use.
    static let toneFilters: Set<String> = ["zscale", "tonemap"]

    /// The sizes to expect before any tool has looked at the source, for a list
    /// the owner is still changing. Throws what no conversion could mend.
    public static func sizes(for source: VideoSourceInfo, choices: VideoChoices) throws -> (likely: Int64, largest: Int64) {
        let plan = try VideoConversionPlan(source: source, choices: choices, pictureIsProven: false,
                                           filters: toneFilters.union(["overlay", "subtitles"]))
        return (plan.estimatedBytes, plan.largestBytes)
    }

    /// `pictureIsProven`: every header check passed, so the picture may be
    /// copied. `filters`: what this ffmpeg can do. Throws when no conversion
    /// could give a file the player takes.
    init(source: VideoSourceInfo, choices: VideoChoices, pictureIsProven: Bool, filters: Set<String>) throws {
        guard let track = source.picture else { throw VideoError.noPicture }
        self.source = source
        details = choices.details
        size = choices.size
        subtitles = source.subtitles.first { $0.index == choices.subtitleIndex }
        if let subtitles, !filters.contains(subtitles.isPicture ? "overlay" : "subtitles") {
            throw VideoError.cannotDrawSubtitles
        }
        mapsTones = track.isHDR && filters.isSuperset(of: Self.toneFilters)

        let seconds = source.durationSeconds
        let audio = source.audio.first { $0.index == choices.audioIndex } ?? source.audioTrack(preferring: nil)
        sound = try Self.sound(audio, size: choices.size, seconds: seconds)

        let fits = track.width <= choices.size.box.width && track.height <= choices.size.box.height
        let sourceBytes = source.bytes ?? .max
        if pictureIsProven, fits, subtitles == nil, sourceBytes <= PodBoxVideoRules.maximumFileBytes {
            picture = .copy
            estimatedBytes = sourceBytes
            largestBytes = sourceBytes
            return
        }

        let rate = try Self.frameRate(for: track.frameRate, seconds: seconds)
        let (width, height) = Self.fitted(track.displaySize, in: choices.size.box)
        var kilobits = choices.size.maximumPictureRate
        let soundKilobits = sound.kilobits(copied: 320)
        if let seconds {
            // Room for the file's own tables, then what is left for the picture.
            let total = Double(PodBoxVideoRules.maximumFileBytes) * 0.96 * 8 / 1000 / seconds
            kilobits = min(kilobits, Int(total) - soundKilobits)
            guard kilobits >= 200 else { throw VideoError.tooLarge }
        }
        picture = .encode(width: width, height: height, frameRate: rate, kilobits: kilobits)
        func bytes(_ kilobits: Double) -> Int64 { Int64((seconds ?? 0) * kilobits * 1000 / 8) }
        estimatedBytes = bytes(Double(kilobits) * 0.6 + Double(soundKilobits))
        largestBytes = bytes(Double(kilobits + soundKilobits))
    }

    // MARK: - Choices

    /// Fitted into the box in its own shape, never larger than it is, sides even.
    static func fitted(_ size: (width: Double, height: Double), in box: (width: Int, height: Int)) -> (Int, Int) {
        let scale = min(1, Double(box.width) / size.width, Double(box.height) / size.height)
        // 16 is the least the players' scalers take.
        func side(_ length: Double, _ limit: Int) -> Int { min(limit, max(16, Int((length * scale / 2).rounded()) * 2)) }
        return (side(size.width, box.width), side(size.height, box.height))
    }

    private static let standardRates = [VideoFrameRate(15), VideoFrameRate(24000, 1001), VideoFrameRate(24),
                                        VideoFrameRate(25), VideoFrameRate(30000, 1001), VideoFrameRate(30)]

    /// The source's own rate when the player takes it, else every second or
    /// fourth picture of it, else 30. A video too long for the player's index
    /// at that rate gets a slower one.
    static func frameRate(for source: VideoFrameRate?, seconds: Double?) throws -> VideoFrameRate {
        var value = source?.value ?? 30
        while value > 30.3 { value /= 2 }
        if (source?.value ?? 30) > 30.3, value < 23 { value = 30 } // 90 would come down to 22.5
        let nearest = standardRates.min { abs($0.value - value) < abs($1.value - value) }!
        let wanted = abs(nearest.value - value) <= value * 0.01
            ? nearest : standardRates.first { $0.value >= value } ?? standardRates.last!
        guard let seconds else { return wanted }
        let allowed = standardRates.last {
            $0.value <= wanted.value && $0.value * seconds < Double(PodBoxVideoRules.maximumFrames) * 0.99
        }
        guard let allowed else { throw VideoError.tooLong }
        return allowed
    }

    private static func sound(_ track: VideoAudioTrack?, size: VideoSize, seconds: Double?) throws -> Sound {
        guard let track else { return .none }
        if PodBoxVideoRules.soundProblem(track, durationSeconds: seconds) == nil { return .copy(index: track.index) }
        // The source's own rate when it is one of the two usual ones; a very
        // long video needs a lower one to fit the player's index.
        let preferred = track.sampleRate == 44_100 ? [44_100, 32_000] : PodBoxVideoRules.soundRates
        let rate = preferred.first { rate in
            guard let seconds else { return true }
            return Double(PodBoxVideoRules.soundFrames(seconds: seconds, rate: rate))
                < Double(PodBoxVideoRules.maximumSoundFrames) * 0.99
        }
        guard let rate else { throw VideoError.tooLong }
        return .encode(index: track.index, sampleRate: rate, kilobits: size.soundRate)
    }

    // MARK: - ffmpeg

    /// The whole command after the tool's name. Progress goes to standard
    /// output as `key=value` lines, errors alone to the other stream.
    func arguments(output: URL) -> [String] {
        guard let track = source.picture else { return [] }
        var arguments = ["-hide_banner", "-nostdin", "-y", "-v", "error",
                         "-progress", "pipe:1", "-nostats", "-stats_period", "0.5", "-i", source.url.path]

        switch picture {
        case .copy:
            arguments += ["-map", "0:\(track.index)", "-c:v", "copy"]
        case let .encode(width, height, rate, kilobits):
            let filters = pictureFilters(track, width: width, height: height, rate: rate)
            if let subtitles, subtitles.isPicture {
                // Laid over whole, so text placed on a film's black bars stays in the picture.
                let graph = "[0:\(track.index)]\(filters.joined(separator: ","))[picture];"
                    + "[0:\(subtitles.index)]scale=\(width):\(height):force_original_aspect_ratio=decrease[text];"
                    + "[picture][text]overlay=(W-w)/2:(H-h)/2:eof_action=pass,format=yuv420p[out]"
                arguments += ["-filter_complex", graph, "-map", "[out]"]
            } else {
                let text = subtitles.map { [textFilter($0, width: width, height: height)] } ?? []
                arguments += ["-map", "0:\(track.index)",
                              "-vf", (filters + text + ["format=yuv420p"]).joined(separator: ",")]
            }
            arguments += ["-c:v", "libx264", "-profile:v", "baseline", "-level:v", "3.0", "-refs", "1", "-bf", "0",
                          "-pix_fmt", "yuv420p", "-crf", "22", "-maxrate", "\(kilobits)k",
                          // Under two seconds' worth: no picture outgrows the iPod Classic's buffer.
                          "-bufsize", "\(min(kilobits * 2, 1900))k",
                          "-g", "\(Int((rate.value * 4).rounded()))"]
        }

        switch sound {
        case .none:
            break
        case .copy(let index):
            arguments += ["-map", "0:\(index)", "-c:a", "copy", "-disposition:a", "default"]
        case let .encode(index, sampleRate, kilobits):
            arguments += ["-map", "0:\(index)", "-c:a", "aac", "-ac", "2", "-ar", "\(sampleRate)", "-b:a", "\(kilobits)k",
                          "-af", "aresample=async=1:first_pts=0", "-disposition:a", "default"]
        }

        // One picture, one sound track, our own tags and nothing else: no
        // chapters, timecode or data tracks for the player to trip over.
        arguments += ["-sn", "-dn", "-map_metadata", "-1", "-map_chapters", "-1", "-write_tmcd", "0"]
        for tag in details.metadata { arguments += ["-metadata", "\(tag.name)=\(tag.value)"] }
        return arguments + ["-movflags", "+faststart", "-f", "ipod", output.path]
    }

    /// Rotation is not here: ffmpeg turns the picture before the first filter.
    private func pictureFilters(_ track: VideoPictureTrack, width: Int, height: Int, rate: VideoFrameRate) -> [String] {
        // Only pictures marked as interlaced are touched, so it is safe on all.
        var filters = ["bwdif=mode=send_frame:deint=interlaced", "fps=\(rate.argument)"]
        if mapsTones, let transfer = track.colorTransfer {
            filters += ["scale=\(width):\(height):flags=lanczos",
                        "zscale=tin=\(transfer):min=bt2020nc:pin=bt2020:rin=tv:t=linear:npl=100", "format=gbrpf32le",
                        "zscale=p=bt709", "tonemap=tonemap=hable:desat=0", "zscale=t=bt709:m=smpte170m:r=tv"]
        } else {
            // The iPod Classic shows every picture as BT.601. An HD source
            // that does not say is BT.709, which ffmpeg would not assume.
            let isUntaggedHD = (track.colorSpace ?? "unknown") == "unknown" && track.height >= 720
                && track.pixelFormat?.hasPrefix("yuv") == true
            filters.append("scale=\(width):\(height):flags=lanczos"
                + (isUntaggedHD ? ":in_color_matrix=bt709" : "") + ":out_color_matrix=bt601:out_range=tv")
        }
        return filters + ["setsar=1"]
    }

    private func textFilter(_ track: VideoSubtitleTrack, width: Int, height: Int) -> String {
        var options = "\(Self.escaped(source.url.path)):si=\(track.position)"
        if !track.isStyled {
            // One size on the iPod's screen whatever the picture's shape. The
            // style counts in 288ths of the picture's height.
            let points = 288 * 0.06 * Double(size.box.height) / Double(height)
            options += ":force_style=" + Self.escaped("Fontsize=\(Int(points.rounded())),MarginV=12")
        }
        return "subtitles=filename=\(options)"
    }

    /// A value inside a filter graph is unwrapped twice: once by the graph
    /// (which ends a filter at `,` and `;`) and once by the filter's options
    /// (which end at `:`).
    static func escaped(_ value: String) -> String {
        func escape(_ text: String, _ special: String) -> String {
            text.reduce(into: "") { result, character in
                // By scalar: a mark can sit on a quote and make one Character of them.
                for scalar in character.unicodeScalars {
                    if special.unicodeScalars.contains(scalar) { result.append("\\") }
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return escape(escape(value, "\\':"), "\\'[],;")
    }
}

private extension VideoConversionPlan.Sound {
    /// `copied` stands in for a copied track, whose rate is not known here.
    func kilobits(copied: Int) -> Int {
        switch self {
        case .none: return 0
        case .copy: return copied
        case .encode(_, _, let kilobits): return kilobits
        }
    }
}
