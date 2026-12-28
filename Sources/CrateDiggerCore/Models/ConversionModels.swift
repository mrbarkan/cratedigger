import Foundation

public enum DeviceProfile: String, Codable, CaseIterable, Sendable {
    case generic
    case ipodLegacySafe = "ipod_legacy_safe"
}

public enum TagMode: String, Codable, CaseIterable, Sendable {
    case auto
    case id3v23
    case mp4Atoms = "mp4_atoms"
}

public enum ArtworkMode: String, Codable, CaseIterable, Sendable {
    case preserve
    case compatReembed = "compat_reembed"
    case none
}

public enum OutputFormat: String, Codable, CaseIterable, Sendable {
    case mp3
    case aac
    case alac
    case flac
    case wav
    case aiff
    case ogg
    case opus

    public var fileExtension: String {
        switch self {
        case .aac, .alac:
            return "m4a"
        default:
            return rawValue
        }
    }

    /// `ext`, except that an .m4b going into an MP4 file stays an .m4b: it is
    /// the same container, and PodBox lists a book's chapters by that name.
    public static func extensionKeepingBooks(_ ext: String, for source: URL) -> String {
        ext.lowercased() == "m4a" && source.pathExtension.lowercased() == "m4b" ? "m4b" : ext
    }

    public var isLossless: Bool {
        switch self {
        case .alac, .flac, .wav, .aiff:
            return true
        case .mp3, .aac, .ogg, .opus:
            return false
        }
    }
}

public struct ConversionPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let outputFormat: OutputFormat
    public let bitrateKbps: Int?
    public let sampleRateHz: Int?
    public let channels: Int?
    public let constantBitrate: Bool
    public let deviceProfile: DeviceProfile
    public let tagMode: TagMode
    public let artworkMode: ArtworkMode
    public let artworkMaxDimension: Int?
    /// Output bit depth for lossless formats; `nil` keeps the source's (FLAC,
    /// ALAC) or the format's 16-bit default (WAV, AIFF). Ignored when lossy.
    public let bitDepth: Int?
    /// FLAC's 0–8 speed/size dial; `nil` leaves ffmpeg's default (5).
    public let flacCompressionLevel: Int?

    public init(
        id: String,
        name: String,
        outputFormat: OutputFormat,
        bitrateKbps: Int?,
        sampleRateHz: Int?,
        channels: Int?,
        constantBitrate: Bool = false,
        deviceProfile: DeviceProfile = .generic,
        tagMode: TagMode = .auto,
        artworkMode: ArtworkMode = .compatReembed,
        artworkMaxDimension: Int? = nil,
        bitDepth: Int? = nil,
        flacCompressionLevel: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.outputFormat = outputFormat
        self.bitrateKbps = bitrateKbps
        self.sampleRateHz = sampleRateHz
        self.channels = channels
        self.constantBitrate = constantBitrate
        self.deviceProfile = deviceProfile
        self.tagMode = tagMode
        self.artworkMode = artworkMode
        self.artworkMaxDimension = artworkMaxDimension
        self.bitDepth = bitDepth
        self.flacCompressionLevel = flacCompressionLevel
    }

    public var outputExtension: String {
        outputFormat.fileExtension
    }

    /// Everything that shapes the file, so that two files made from one song
    /// are alike when theirs are.
    public var recipe: String {
        func text(_ value: Int?) -> String { value.map(String.init) ?? "" }
        return [outputFormat.rawValue, text(bitrateKbps), text(sampleRateHz), text(channels), constantBitrate ? "constant" : "",
                deviceProfile.rawValue, tagMode.rawValue, artworkMode.rawValue, text(artworkMaxDimension), text(bitDepth),
                text(flacCompressionLevel)].joined(separator: " ")
    }

    public static let genericAAC = ConversionPreset(
        id: "generic_aac_256",
        name: "AAC 256",
        outputFormat: .aac,
        bitrateKbps: 256,
        sampleRateHz: nil,
        channels: nil,
        deviceProfile: .generic,
        tagMode: .auto,
        artworkMode: .compatReembed
    )

    public static let genericFLAC = ConversionPreset(
        id: "generic_flac",
        name: "FLAC",
        outputFormat: .flac,
        bitrateKbps: nil,
        sampleRateHz: nil,
        channels: nil,
        deviceProfile: .generic,
        tagMode: .auto,
        artworkMode: .compatReembed
    )

    public static func ipodAAC(bitrate: Int = 192) -> ConversionPreset {
        ConversionPreset(
            id: "ipod_aac_\(bitrate)",
            name: "iPod AAC \(bitrate)",
            outputFormat: .aac,
            bitrateKbps: bitrate,
            sampleRateHz: 44_100,
            channels: 2,
            constantBitrate: false,
            deviceProfile: .ipodLegacySafe,
            tagMode: .mp4Atoms,
            artworkMode: .compatReembed
        )
    }

    public static func ipodMP3(bitrate: Int = 192) -> ConversionPreset {
        ConversionPreset(
            id: "ipod_mp3_\(bitrate)",
            name: "iPod MP3 \(bitrate) CBR",
            outputFormat: .mp3,
            bitrateKbps: bitrate,
            sampleRateHz: 44_100,
            channels: 2,
            constantBitrate: true,
            deviceProfile: .ipodLegacySafe,
            tagMode: .id3v23,
            artworkMode: .compatReembed
        )
    }

    public static let defaultPresets: [ConversionPreset] = {
        var presets: [ConversionPreset] = [genericAAC, genericFLAC]
        for rate in [128, 160, 192, 256, 320] {
            presets.append(ipodAAC(bitrate: rate))
            presets.append(ipodMP3(bitrate: rate))
        }
        return presets
    }()
}

public struct ConversionMetadata: Hashable, Codable, Sendable {
    public var title: String?
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var compilation: Bool?
    public var trackNumber: Int?
    public var trackTotal: Int?
    public var discNumber: Int?
    public var discTotal: Int?
    /// Vinyl side label (A, B, C, …). App-side annotation surfaced on the spinning
    /// record; persisted in the crate, not written into the audio file's tags.
    public var side: String?
    public var year: Int?
    public var genre: String?
    public var comment: String?
    public var customTagPairs: [MetadataTagPair]
    public var artwork: ArtworkAsset?

    public init(
        title: String? = nil,
        artist: String? = nil,
        albumArtist: String? = nil,
        album: String? = nil,
        compilation: Bool? = nil,
        trackNumber: Int? = nil,
        trackTotal: Int? = nil,
        discNumber: Int? = nil,
        discTotal: Int? = nil,
        side: String? = nil,
        year: Int? = nil,
        genre: String? = nil,
        comment: String? = nil,
        customTagPairs: [MetadataTagPair] = [],
        artwork: ArtworkAsset? = nil
    ) {
        self.title = title
        self.artist = artist
        self.albumArtist = albumArtist
        self.album = album
        self.compilation = compilation
        self.trackNumber = trackNumber
        self.trackTotal = trackTotal
        self.discNumber = discNumber
        self.discTotal = discTotal
        self.side = side
        self.year = year
        self.genre = genre
        self.comment = comment
        self.customTagPairs = customTagPairs
        self.artwork = artwork
    }
}

public struct MetadataTagPair: Hashable, Codable, Sendable {
    public let key: String
    public let value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

public struct ConversionJob: Hashable, Sendable {
    public let sourceURL: URL
    public let destinationURL: URL
    public let metadata: ConversionMetadata?
    /// For Record Divider splits: extract only the `[startSeconds, endSeconds)`
    /// slice of the source. Both `nil` (default) = convert the whole file.
    public let startSeconds: Double?
    public let endSeconds: Double?

    public init(sourceURL: URL, destinationURL: URL, metadata: ConversionMetadata? = nil,
                startSeconds: Double? = nil, endSeconds: Double? = nil) {
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.metadata = metadata
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }

    /// Length of the slice in seconds, or `nil` when this job converts the whole
    /// file (no segment, or a degenerate range).
    public var segmentDuration: Double? {
        guard let s = startSeconds, let e = endSeconds, e > s else { return nil }
        return e - s
    }
}

public enum QueueStatus: String, Sendable {
    case queued
    case running
    case completed
    case failed
}

public struct QueuedConversion: Identifiable, Sendable {
    public let id: UUID
    public let job: ConversionJob
    public let preset: ConversionPreset
    public var status: QueueStatus

    public init(id: UUID = UUID(), job: ConversionJob, preset: ConversionPreset, status: QueueStatus = .queued) {
        self.id = id
        self.job = job
        self.preset = preset
        self.status = status
    }
}

public struct ConversionExecutionResult: Sendable {
    public let queuedID: UUID
    public let status: QueueStatus
    public let warning: String?
    public let log: String

    public init(queuedID: UUID, status: QueueStatus, warning: String?, log: String) {
        self.queuedID = queuedID
        self.status = status
        self.warning = warning
        self.log = log
    }
}
