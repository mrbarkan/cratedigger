import Foundation

/// Sendable because a scan probes files concurrently — one probe per core — and
/// has always shared a single prober across those tasks. A conformer must be a
/// stateless executor: no mutable state observed across `probe` calls.
public protocol MetadataProbing: Sendable {
    func probe(url: URL) throws -> ProbedMetadata
}

public enum MetadataProbeError: Error {
    case executableMissing(URL)
    case commandFailed(String)
    case decodingFailed(String)
}

extension MetadataProbeError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .executableMissing(let url):
            return "ffprobe was not found at \(url.path)."
        case .commandFailed(let message):
            return "ffprobe failed: \(message)"
        case .decodingFailed(let message):
            return "ffprobe output could not be decoded: \(message)"
        }
    }
}

public struct ProbedStreamMetadata: Codable, Hashable, Sendable {
    public let index: Int
    public let codecType: String?
    public let codecName: String?
    public let sampleRateHz: Int?
    /// Bits per sample, nil when the codec has none (every lossy one).
    public let bitDepth: Int?
    public let bitRateBps: Int?
    public let durationSeconds: Double?
    public let tags: [String: String]
    public let dispositions: [String: Int]

    public init(
        index: Int,
        codecType: String?,
        codecName: String? = nil,
        sampleRateHz: Int? = nil,
        bitDepth: Int? = nil,
        bitRateBps: Int? = nil,
        durationSeconds: Double? = nil,
        tags: [String: String],
        dispositions: [String: Int]
    ) {
        self.index = index
        self.codecType = codecType
        self.codecName = codecName
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.bitRateBps = bitRateBps
        self.durationSeconds = durationSeconds
        self.tags = tags
        self.dispositions = dispositions
    }
}

public struct ProbedMetadata: Codable, Hashable, Sendable {
    public let formatName: String?
    public let formatBitRateBps: Int?
    public let formatDurationSeconds: Double?
    public let formatTags: [String: String]
    public let streams: [ProbedStreamMetadata]

    public init(
        formatName: String? = nil,
        formatBitRateBps: Int? = nil,
        formatDurationSeconds: Double? = nil,
        formatTags: [String: String],
        streams: [ProbedStreamMetadata]
    ) {
        self.formatName = formatName
        self.formatBitRateBps = formatBitRateBps
        self.formatDurationSeconds = formatDurationSeconds
        self.formatTags = formatTags
        self.streams = streams
    }

    /// Playable length in seconds, container value first then the audio stream's
    /// own. Used when AVFoundation reports no duration — which it does for a
    /// number of real files (some VBR MP3s without an Xing header, certain
    /// FLAC/AIFF writers) and which is why the track list showed a dash.
    public var resolvedDurationSeconds: Double? {
        for candidate in [formatDurationSeconds, primaryAudioStream?.durationSeconds] {
            if let candidate, candidate.isFinite, candidate > 0 { return candidate }
        }
        return nil
    }

    public var primaryAudioStream: ProbedStreamMetadata? {
        streams.first { $0.codecType == "audio" }
    }
}

/// `@unchecked` only because `commandRunner` is an existential the compiler
/// can't verify; every stored property is a `let`, and running a subprocess
/// keeps no state between calls.
public final class MetadataProbeService: MetadataProbing, @unchecked Sendable {
    private let ffprobeExecutableURL: URL
    private let commandRunner: CommandRunning
    public let resolvedTool: ResolvedExternalTool

    public init(
        ffprobeExecutableURL: URL? = nil,
        // 30s guard: a probe is normally milliseconds, but one wedged ffprobe
        // (exotic file, stalling volume) must not hang an entire library scan.
        // On timeout the probe fails and the scan falls back to AVFoundation
        // metadata for that file.
        commandRunner: CommandRunning = ProcessCommandRunner(timeoutSeconds: 30),
        fileManager: FileManager = .default
    ) throws {
        self.commandRunner = commandRunner
        let locator = ExternalToolLocator(fileManager: fileManager)
        let resolvedTool: ResolvedExternalTool
        do {
            resolvedTool = try locator.resolveRequired(.ffprobe, explicitOverride: ffprobeExecutableURL)
        } catch {
            throw MetadataProbeError.executableMissing(ffprobeExecutableURL ?? URL(fileURLWithPath: "ffprobe"))
        }
        self.resolvedTool = resolvedTool
        self.ffprobeExecutableURL = resolvedTool.url
    }

    /// The arguments that ask ffprobe for the first audio stream's bit depth
    /// and nothing else: no tags, no format block, no cover streams.
    static func bitDepthArguments(for url: URL) -> [String] {
        ["-v", "error", "-select_streams", "a:0",
         "-show_entries", "stream=codec_type,bits_per_raw_sample,bits_per_sample",
         "-of", "json", url.path]
    }

    /// The bit depth of the file's audio, and only that: nil for a codec that
    /// has none. For filling in a track scanned before the depth was read,
    /// where a whole `probe` would read tags nobody will use.
    public func bitDepth(of url: URL) throws -> Int? {
        try run(arguments: Self.bitDepthArguments(for: url)).primaryAudioStream?.bitDepth
    }

    public func probe(url: URL) throws -> ProbedMetadata {
        try run(arguments: ["-v", "error", "-show_format", "-show_streams", "-of", "json", url.path])
    }

    private func run(arguments: [String]) throws -> ProbedMetadata {
        let output = try commandRunner.run(executableURL: ffprobeExecutableURL, arguments: arguments)

        guard output.terminationStatus == 0 else {
            let message = output.standardError.isEmpty ? output.standardOutput : output.standardError
            throw MetadataProbeError.commandFailed(message)
        }

        let payload = output.standardOutput.isEmpty ? output.standardError : output.standardOutput
        guard let data = payload.data(using: .utf8) else {
            throw MetadataProbeError.decodingFailed("ffprobe output was not valid UTF-8.")
        }

        do {
            let decoded = try JSONDecoder().decode(FFprobePayload.self, from: data)
            return ProbedMetadata(
                formatName: decoded.format?.formatName,
                formatBitRateBps: decoded.format?.bitRate.flatMap(Self.parseInt),
                formatDurationSeconds: decoded.format?.duration.flatMap(Self.parseDouble),
                formatTags: decoded.format?.tags ?? [:],
                streams: decoded.streams.map {
                    ProbedStreamMetadata(
                        index: $0.index ?? 0,
                        codecType: $0.codecType,
                        codecName: $0.codecName,
                        sampleRateHz: $0.sampleRate.flatMap(Self.parseInt),
                        bitDepth: Self.bitDepth(raw: $0.bitsPerRawSample?.value, coded: $0.bitsPerSample?.value),
                        bitRateBps: $0.bitRate.flatMap(Self.parseInt),
                        durationSeconds: $0.duration.flatMap(Self.parseDouble),
                        tags: $0.tags ?? [:],
                        dispositions: $0.disposition ?? [:]
                    )
                }
            )
        } catch {
            throw MetadataProbeError.decodingFailed(error.localizedDescription)
        }
    }

    /// ffprobe reports duration as a decimal string of seconds ("245.373062"),
    /// and "N/A" when the container doesn't carry one.
    private static func parseDouble(_ value: String) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let parsed = Double(trimmed), parsed.isFinite, parsed > 0 else {
            return nil
        }
        return parsed
    }

    /// A stream's bit depth: `bits_per_raw_sample` (what FLAC and ALAC
    /// report), else `bits_per_sample` (what PCM reports). Lossy codecs give
    /// 0 or nothing for both, and that is nil here, never 0.
    static func bitDepth(raw: Int?, coded: Int?) -> Int? {
        if let raw, raw > 0 { return raw }
        if let coded, coded > 0 { return coded }
        return nil
    }

    private static func parseInt(_ value: String) -> Int? {
        let digits = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !digits.isEmpty else {
            return nil
        }
        return Int(digits)
    }
}

private struct FFprobePayload: Decodable {
    let streams: [FFprobeStream]
    let format: FFprobeFormat?
}

private struct FFprobeFormat: Decodable {
    let formatName: String?
    let bitRate: String?
    let duration: String?
    let tags: [String: String]?

    private enum CodingKeys: String, CodingKey {
        case formatName = "format_name"
        case bitRate = "bit_rate"
        case duration
        case tags
    }
}

private struct FFprobeStream: Decodable {
    let index: Int?
    let codecType: String?
    let codecName: String?
    let sampleRate: String?
    let bitsPerRawSample: LenientInt?
    let bitsPerSample: LenientInt?
    let bitRate: String?
    let duration: String?
    let tags: [String: String]?
    let disposition: [String: Int]?

    private enum CodingKeys: String, CodingKey {
        case index
        case codecType = "codec_type"
        case codecName = "codec_name"
        case sampleRate = "sample_rate"
        case bitsPerRawSample = "bits_per_raw_sample"
        case bitsPerSample = "bits_per_sample"
        case bitRate = "bit_rate"
        case duration
        case tags
        case disposition
    }
}

/// ffprobe writes `bits_per_sample` as a number and `bits_per_raw_sample` as
/// a string ("24", or "N/A"). Either shape decodes; anything that is not a
/// whole number reads as no value rather than failing the whole probe.
private struct LenientInt: Decodable {
    let value: Int?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) {
            value = number
        } else if let text = try? container.decode(String.self) {
            value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            value = nil
        }
    }
}
