import Foundation

public struct CommandOutput: Sendable {
    public let terminationStatus: Int32
    public let standardOutput: String
    public let standardError: String

    public init(terminationStatus: Int32, standardOutput: String, standardError: String) {
        self.terminationStatus = terminationStatus
        self.standardOutput = standardOutput
        self.standardError = standardError
    }
}

public protocol CommandRunning {
    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput
}

public struct ProcessCommandRunner: CommandRunning {
    /// Kill the spawned tool after this many seconds (nil = wait forever).
    /// Probe-style callers set this so one wedged binary can't hang a whole
    /// scan; conversion keeps nil — ffmpeg legitimately runs for minutes.
    private let timeoutSeconds: TimeInterval?

    public init(timeoutSeconds: TimeInterval? = nil) {
        self.timeoutSeconds = timeoutSeconds
    }

    /// Standard CLI tool directories. GUI apps launch with a minimal PATH
    /// (often just /usr/bin:/bin), so spawned tools like yt-dlp can't find their
    /// own dependencies — e.g. the `deno`/`node` JS runtime yt-dlp needs to run
    /// YouTube's player JS and unlock HLS formats (without it, only DASH URLs are
    /// returned, which AVPlayer can't stream). We prepend these so subprocesses
    /// see a normal developer PATH.
    public static let standardToolDirectories = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    /// Merge `basePATH` with `additionalDirectories`, de-duplicated, base entries first.
    public static func augmentedPATH(
        _ basePATH: String?,
        additionalDirectories: [String] = standardToolDirectories
    ) -> String {
        let baseDirs = basePATH?.split(separator: ":").map(String.init) ?? []
        var seen = Set<String>()
        var merged: [String] = []
        for dir in baseDirs + additionalDirectories where !dir.isEmpty {
            if seen.insert(dir).inserted { merged.append(dir) }
        }
        return merged.joined(separator: ":")
    }

    public func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        // `Process` runs fileSystemRepresentation over the launch path AND every
        // argument. On an embedded NUL that RAISES an Objective-C exception
        // rather than returning an error — and Swift cannot catch those, so it
        // aborts the entire app. Tag values reach here verbatim (ID3v2 uses NUL
        // as a multi-value separator, and online release lookups can carry one),
        // so refuse the launch with a real Swift error instead of dying.
        if let offending = ([executableURL.path] + arguments).first(where: { $0.utf8.contains(0) }) {
            throw ConversionServiceError.unrepresentableArgument(offending)
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        // Ensure spawned tools see a normal PATH (GUI apps inherit a stripped one).
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = ProcessCommandRunner.augmentedPATH(environment["PATH"])
        process.environment = environment

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading

        let group = DispatchGroup()
        let dataLock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stdoutHandle.readDataToEndOfFile()
            dataLock.lock()
            stdoutData = data
            dataLock.unlock()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stderrHandle.readDataToEndOfFile()
            dataLock.lock()
            stderrData = data
            dataLock.unlock()
            group.leave()
        }

        try process.run()
        if let timeoutSeconds {
            // ponytail: SIGTERM only — enough for ffprobe/ffmpeg; a process
            // stuck in uninterruptible I/O (dead network volume) can't be
            // killed by any signal anyway.
            let killer = DispatchWorkItem {
                if process.isRunning { process.terminate() }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + timeoutSeconds, execute: killer
            )
            process.waitUntilExit()
            killer.cancel()
        } else {
            process.waitUntilExit()
        }
        group.wait()

        return CommandOutput(
            terminationStatus: process.terminationStatus,
            standardOutput: String(data: stdoutData, encoding: .utf8) ?? "",
            standardError: String(data: stderrData, encoding: .utf8) ?? ""
        )
    }
}

public enum ConversionServiceError: Error {
    case presetNotFound(String)
    case ffmpegExecutableMissing(URL)
    /// A command-line argument the OS cannot turn into a file system
    /// representation (in practice: an embedded NUL from a malformed tag).
    case unrepresentableArgument(String)
}

extension ConversionServiceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .presetNotFound(let id):
            return "The conversion preset '\(id)' could not be found."
        case .ffmpegExecutableMissing(let url):
            return "ffmpeg was not found at \(url.path)."
        case .unrepresentableArgument(let argument):
            let shown = argument.replacingOccurrences(of: "\u{0}", with: "\\0")
            return "A tag value contains a character the system can't pass to ffmpeg: “\(shown)”."
        }
    }
}

public struct PreparedConversionCommand: Sendable {
    public let executableURL: URL
    public let arguments: [String]
    public let warning: String?
    public let temporaryFiles: [URL]

    public init(executableURL: URL, arguments: [String], warning: String?, temporaryFiles: [URL]) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.warning = warning
        self.temporaryFiles = temporaryFiles
    }
}

public extension OutputFormat {
    /// Whether ffmpeg can put a cover picture in this format's file. The WAV,
    /// Ogg and Opus muxers refuse a picture stream and fail the whole job.
    var carriesPicture: Bool {
        switch self {
        case .wav, .ogg, .opus: return false
        case .mp3, .aac, .alac, .flac, .aiff: return true
        }
    }
}

public extension ConversionPreset {
    /// This preset with the art mode its container can actually take: what
    /// ffmpeg is given, and what a record of the written file must assume.
    var asWritten: ConversionPreset {
        guard !outputFormat.carriesPicture else { return self }
        return ConversionPreset(
            id: id,
            name: name,
            outputFormat: outputFormat,
            bitrateKbps: bitrateKbps,
            sampleRateHz: sampleRateHz,
            channels: channels,
            constantBitrate: constantBitrate,
            deviceProfile: deviceProfile,
            tagMode: tagMode,
            artworkMode: .none,
            artworkMaxDimension: artworkMaxDimension,
            bitDepth: bitDepth,
            flacCompressionLevel: flacCompressionLevel
        )
    }
}

private struct CommandInputSection: Sendable {
    let arguments: [String]
    let outputMappingArguments: [String]
    let hasVideoMapping: Bool
    let warning: String?
    let temporaryFiles: [URL]
}

public final class ConversionService {
    public private(set) var queue: [QueuedConversion] = []

    private let presetsByID: [String: ConversionPreset]
    private let ffmpegExecutableURL: URL
    private let artworkPreparer: ArtworkPreparing
    private let commandRunner: CommandRunning
    private let fileManager: FileManager
    public let resolvedTool: ResolvedExternalTool

    public let maxParallelWorkers: Int

    private let cancellationLock = NSLock()
    private var _isCancelled = false

    /// Set by `cancel()` and consumed at the start of each job dispatch.
    /// Once true, every still-pending job is reported as failed with the
    /// message "Cancelled" instead of being handed to ffmpeg.
    public var isCancelled: Bool {
        cancellationLock.lock()
        defer { cancellationLock.unlock() }
        return _isCancelled
    }

    /// Sentinel log message for jobs that never ran because the user
    /// cancelled the batch. `ConversionExecutionResult.wasCancelled` keys
    /// off this value.
    public static let cancelledLogMessage = "Cancelled"

    /// Marks every remaining queued job as cancelled. The job currently
    /// being run by ffmpeg keeps running to completion; the queue worker
    /// observes the flag between dispatches. A future revision should kill
    /// the in-flight Process; V1 settles for halting dispatch.
    public func cancel() {
        cancellationLock.lock()
        _isCancelled = true
        cancellationLock.unlock()
    }

    private static let canonicalMetadataKeySet: Set<String> = [
        "title",
        "artist",
        "albumartist",
        "album",
        "compilation",
        "tracknumber",
        "track",
        "trck",
        "tracktotal",
        "totaltracks",
        "discnumber",
        "disc",
        "disk",
        "tpos",
        "disctotal",
        "totaldiscs",
        "date",
        "year",
        "originalyear",
        "genre",
        "comment",
        "description"
    ]

    public init(
        ffmpegExecutableURL: URL? = nil,
        presets: [ConversionPreset] = ConversionPreset.defaultPresets,
        artworkPreparer: ArtworkPreparing = ArtworkService(),
        commandRunner: CommandRunning = ProcessCommandRunner(),
        fileManager: FileManager = .default
    ) throws {
        self.fileManager = fileManager
        self.artworkPreparer = artworkPreparer
        self.commandRunner = commandRunner
        self.maxParallelWorkers = max(1, ProcessInfo.processInfo.activeProcessorCount - 1)

        let locator = ExternalToolLocator(fileManager: fileManager)
        let resolvedTool: ResolvedExternalTool
        do {
            resolvedTool = try locator.resolveRequired(.ffmpeg, explicitOverride: ffmpegExecutableURL)
        } catch {
            throw ConversionServiceError.ffmpegExecutableMissing(ffmpegExecutableURL ?? URL(fileURLWithPath: "ffmpeg"))
        }
        self.resolvedTool = resolvedTool
        self.ffmpegExecutableURL = resolvedTool.url

        self.presetsByID = Dictionary(uniqueKeysWithValues: presets.map { ($0.id, $0) })
    }

    public func enqueue(_ jobs: [ConversionJob], presetID: String, deviceProfile: DeviceProfile? = nil) throws -> [QueuedConversion] {
        guard let preset = presetsByID[presetID] else {
            throw ConversionServiceError.presetNotFound(presetID)
        }

        return enqueue(jobs, preset: preset, deviceProfile: deviceProfile)
    }

    public func enqueue(_ jobs: [ConversionJob], preset: ConversionPreset, deviceProfile: DeviceProfile? = nil) -> [QueuedConversion] {
        let resolvedPreset = Self.withDeviceProfileOverride(preset, overrideDeviceProfile: deviceProfile)

        let queuedItems = jobs.map { job in
            QueuedConversion(job: job, preset: resolvedPreset)
        }

        queue.append(contentsOf: queuedItems)
        return queuedItems
    }

    /// Runs exactly this one job, now, and returns its own result. The queue
    /// is neither read nor changed: for a caller that converts one file at a
    /// time on one service, where `enqueue` + `runQueuedJobs` would re-run
    /// every job queued before it. Honours `cancel()` like a queued job.
    public func runSingle(
        _ job: ConversionJob,
        preset: ConversionPreset,
        deviceProfile: DeviceProfile? = nil
    ) -> ConversionExecutionResult {
        let resolvedPreset = Self.withDeviceProfileOverride(preset, overrideDeviceProfile: deviceProfile)
        return runSingleConversion(QueuedConversion(job: job, preset: resolvedPreset))
    }

    public func runQueuedJobs(maxConcurrentWorkers: Int? = nil) -> [ConversionExecutionResult] {
        runQueuedJobs(maxConcurrentWorkers: maxConcurrentWorkers, onJobFinished: nil)
    }

    public func runQueuedJobs(
        maxConcurrentWorkers: Int? = nil,
        onJobFinished: ((ConversionExecutionResult, Int, Int) -> Void)?
    ) -> [ConversionExecutionResult] {
        let workers = max(1, min(maxConcurrentWorkers ?? maxParallelWorkers, maxParallelWorkers))
        guard !queue.isEmpty else {
            return []
        }

        let items = queue
        let totalCount = items.count
        if workers == 1 || items.count == 1 {
            var results: [ConversionExecutionResult] = []
            results.reserveCapacity(items.count)

            for (index, queued) in items.enumerated() {
                let result = runSingleConversion(queued)
                results.append(result)
                onJobFinished?(result, index + 1, totalCount)
            }

            let statuses = Dictionary(uniqueKeysWithValues: results.map { ($0.queuedID, $0.status) })
            queue = queue.map { item in
                var updated = item
                if let status = statuses[item.id] {
                    updated.status = status
                }
                return updated
            }

            return results
        }

        let operationQueue = OperationQueue()
        operationQueue.maxConcurrentOperationCount = workers

        let lock = NSLock()
        var results: [ConversionExecutionResult] = []
        var processedCount = 0

        for queued in items {
            operationQueue.addOperation {
                let result = self.runSingleConversion(queued)

                var callbackCount = 0
                lock.lock()
                results.append(result)
                processedCount += 1
                callbackCount = processedCount
                lock.unlock()

                onJobFinished?(result, callbackCount, totalCount)
            }
        }

        operationQueue.waitUntilAllOperationsAreFinished()

        // Workers append in completion order; put results back in queue order
        // so callers can safely pair result N with the Nth job they enqueued.
        let resultsByID = Dictionary(uniqueKeysWithValues: results.map { ($0.queuedID, $0) })
        let orderedResults = items.compactMap { resultsByID[$0.id] }

        queue = queue.map { item in
            var updated = item
            if let status = resultsByID[item.id]?.status {
                updated.status = status
            }
            return updated
        }

        return orderedResults
    }

    /// The ffmpeg command for this job, its destination the last argument.
    /// Running it goes through `runSingle`/`runQueuedJobs`, which has ffmpeg
    /// write a temporary file beside the destination first.
    public func preparedCommand(for queued: QueuedConversion) throws -> PreparedConversionCommand {
        let globalArguments: [String] = [
            "-hide_banner",
            "-nostats",
            "-nostdin",
            "-y"
        ]

        let inputSection = try buildInputSection(for: queued)
        let outputArguments = buildOutputSection(for: queued, inputSection: inputSection)

        var arguments = globalArguments
        arguments.append(contentsOf: inputSection.arguments)
        arguments.append(contentsOf: outputArguments)
        // Record Divider: limit the output to the marker's slice. `-ss` (input
        // seek) is applied in buildInputSection; `-t` bounds the duration here.
        if let duration = queued.job.segmentDuration {
            arguments.append(contentsOf: ["-t", Self.formatSeconds(duration)])
        }
        arguments.append(queued.job.destinationURL.path)

        return PreparedConversionCommand(
            executableURL: ffmpegExecutableURL,
            arguments: arguments,
            warning: inputSection.warning,
            temporaryFiles: inputSection.temporaryFiles
        )
    }

    /// Format a time in seconds for ffmpeg (`-ss`/`-t`), e.g. `181.250`.
    static func formatSeconds(_ seconds: Double) -> String {
        String(format: "%.3f", max(0, seconds))
    }

    private func buildInputSection(for queued: QueuedConversion) throws -> CommandInputSection {
        var inputArguments: [String] = []
        // Record Divider: seek to the slice start before the source input. `-ss`
        // as an input option is fast and accurate enough for audio (no keyframes).
        if let start = queued.job.startSeconds {
            inputArguments.append(contentsOf: ["-ss", Self.formatSeconds(start)])
        }
        inputArguments.append(contentsOf: ["-i", queued.job.sourceURL.path])
        var outputMappingArguments: [String] = []
        var warning: String?
        var temporaryFiles: [URL] = []
        var hasVideoMapping = false
        let artworkMode = queued.preset.asWritten.artworkMode

        if let artwork = queued.job.metadata?.artwork {
            switch artworkMode {
            case .none:
                outputMappingArguments.append(contentsOf: ["-map", "0:a:0"])
            case .preserve:
                outputMappingArguments.append(contentsOf: [
                    "-map", "0:a:0",
                    "-map", "0:v?",
                    "-c:v", "copy",
                    "-disposition:v:0", "attached_pic",
                    "-metadata:s:v:0", "title=Album cover",
                    "-metadata:s:v:0", "comment=Cover (front)"
                ])
                hasVideoMapping = true
            case .compatReembed:
                do {
                    let compatibleArtwork = try artworkPreparer.prepareCompatibleArtwork(
                        asset: artwork,
                        profile: queued.preset.deviceProfile,
                        maxDimension: queued.preset.artworkMaxDimension
                    )
                    let artworkTempURL = try writeTemporaryArtwork(compatibleArtwork.data)
                    temporaryFiles.append(artworkTempURL)

                    inputArguments.append(contentsOf: ["-i", artworkTempURL.path])
                    outputMappingArguments.append(contentsOf: [
                        "-map", "0:a:0",
                        "-map", "1:v:0",
                        "-c:v", "mjpeg",
                        "-disposition:v:0", "attached_pic",
                        "-metadata:s:v:0", "title=Album cover",
                        "-metadata:s:v:0", "comment=Cover (front)"
                    ])
                    hasVideoMapping = true
                } catch {
                    warning = "Artwork conversion failed. Falling back to source artwork stream when available: \(error.localizedDescription)"
                    outputMappingArguments.append(contentsOf: [
                        "-map", "0:a:0",
                        "-map", "0:v?",
                        "-c:v", "copy",
                        "-disposition:v:0", "attached_pic",
                        "-metadata:s:v:0", "title=Album cover",
                        "-metadata:s:v:0", "comment=Cover (front)"
                    ])
                    hasVideoMapping = true
                }
            }
        } else {
            switch artworkMode {
            case .preserve:
                outputMappingArguments.append(contentsOf: [
                    "-map", "0:a:0",
                    "-map", "0:v?",
                    "-c:v", "copy",
                    "-disposition:v:0", "attached_pic",
                    "-metadata:s:v:0", "title=Album cover",
                    "-metadata:s:v:0", "comment=Cover (front)"
                ])
                hasVideoMapping = true
            case .compatReembed:
                outputMappingArguments.append(contentsOf: [
                    "-map", "0:a:0",
                    "-map", "0:v?",
                    "-c:v", "copy",
                    "-disposition:v:0", "attached_pic",
                    "-metadata:s:v:0", "title=Album cover",
                    "-metadata:s:v:0", "comment=Cover (front)"
                ])
                hasVideoMapping = true
            case .none:
                outputMappingArguments.append(contentsOf: ["-map", "0:a:0"])
            }
        }

        return CommandInputSection(
            arguments: inputArguments,
            outputMappingArguments: outputMappingArguments,
            hasVideoMapping: hasVideoMapping,
            warning: warning,
            temporaryFiles: temporaryFiles
        )
    }

    private func buildOutputSection(for queued: QueuedConversion, inputSection: CommandInputSection) -> [String] {
        // Keep metadata copy lossless-first: copy global, stream, and chapter metadata from source input 0.
        var outputArguments: [String] = [
            "-map_metadata", "0",
            "-map_metadata:s:a:0", "0:s:a:0",
            "-map_chapters", "0"
        ]
        outputArguments.append(contentsOf: inputSection.outputMappingArguments)

        applyCodecArguments(to: &outputArguments, preset: queued.preset)
        applyTagArguments(to: &outputArguments, preset: queued.preset)
        applyMetadataArguments(to: &outputArguments, metadata: queued.job.metadata)

        if !inputSection.hasVideoMapping {
            outputArguments.append(contentsOf: ["-vn"])
        }

        return outputArguments
    }

    private func runSingleConversion(_ queued: QueuedConversion) -> ConversionExecutionResult {
        // Bail out before doing any work if the user already pressed Cancel.
        if isCancelled {
            return ConversionExecutionResult(
                queuedID: queued.id,
                status: .failed,
                warning: nil,
                log: Self.cancelledLogMessage
            )
        }
        let destination = queued.job.destinationURL
        if Self.isSameFile(queued.job.sourceURL, destination) {
            return ConversionExecutionResult(
                queuedID: queued.id,
                status: .failed,
                warning: nil,
                log: Self.sameFileLogMessage
            )
        }
        if CopyProtection.isProtected(queued.job.sourceURL) {
            return ConversionExecutionResult(
                queuedID: queued.id,
                status: .failed,
                warning: nil,
                log: CopyProtection.conversionRefusal(queued.job.sourceURL)
            )
        }
        do {
            let command = try preparedCommand(for: queued)
            defer {
                cleanupTemporaryFiles(command.temporaryFiles)
            }
            try ensureOutputDirectoryExists(for: destination)

            // ffmpeg writes a hidden temporary file beside the destination, so
            // a failed or interrupted run leaves whatever was there untouched.
            let partial = MetadataEditorService.temporaryURL(beside: destination, purpose: "convert")
            defer { try? fileManager.removeItem(at: partial) }
            let arguments = command.arguments.dropLast()
                + MetadataEditorService.outputFormatArguments(for: destination)
                + [partial.path]

            let output = try commandRunner.run(executableURL: command.executableURL, arguments: Array(arguments))
            if output.terminationStatus == 0 {
                try Self.move(partial, onto: destination)
                return ConversionExecutionResult(
                    queuedID: queued.id,
                    status: .completed,
                    warning: command.warning,
                    // Drop the ffmpeg log on success: nothing reads it, and
                    // retaining tens of KB of stderr per job for the whole
                    // batch balloons memory on large libraries.
                    log: ""
                )
            }

            let message = output.standardError.isEmpty ? output.standardOutput : output.standardError
            return ConversionExecutionResult(
                queuedID: queued.id,
                status: .failed,
                warning: command.warning,
                log: message
            )
        } catch {
            return ConversionExecutionResult(
                queuedID: queued.id,
                status: .failed,
                warning: nil,
                log: error.localizedDescription
            )
        }
    }

    static let sameFileLogMessage =
        "The output would replace the source file. Choose another output folder or format."

    /// The same file on disk under any spelling: another letter case on a
    /// case-insensitive volume, or a path through a symlink.
    private static func isSameFile(_ first: URL, _ second: URL) -> Bool {
        func identifier(_ url: URL) -> NSObjectProtocol? {
            try? url.resolvingSymlinksInPath()
                .resourceValues(forKeys: [.fileResourceIdentifierKey])
                .fileResourceIdentifier
        }
        guard let one = identifier(first), let other = identifier(second) else { return false }
        return one.isEqual(other)
    }

    /// `rename(2)`: replaces an existing destination in one step.
    private static func move(_ partial: URL, onto destination: URL) throws {
        guard rename(partial.path, destination.path) == 0 else {
            let reason = String(cString: strerror(errno))
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [
                NSLocalizedDescriptionKey:
                    "Couldn't save the converted file (\(reason)). Check the output folder and convert again."
            ])
        }
    }

    private func applyCodecArguments(to arguments: inout [String], preset: ConversionPreset) {
        let format = preset.outputFormat
        let bitDepth = format.isLossless ? preset.bitDepth : nil

        switch format {
        case .mp3:
            arguments.append(contentsOf: ["-c:a", "libmp3lame"])
        case .aac:
            arguments.append(contentsOf: ["-c:a", "aac", "-profile:a", "aac_low"])
        case .alac:
            arguments.append(contentsOf: ["-c:a", "alac"])
            // The ALAC encoder reads its depth off the planar sample format:
            // s32p is written as 24-bit. Without one it follows the source.
            switch bitDepth {
            case 16: arguments.append(contentsOf: ["-sample_fmt", "s16p"])
            case 24: arguments.append(contentsOf: ["-sample_fmt", "s32p"])
            default: break
            }
        case .flac:
            arguments.append(contentsOf: ["-c:a", "flac"])
            switch bitDepth {
            case 16: arguments.append(contentsOf: ["-sample_fmt", "s16"])
            case 24: arguments.append(contentsOf: ["-sample_fmt", "s32", "-bits_per_raw_sample", "24"])
            default: break
            }
            if let level = preset.flacCompressionLevel {
                arguments.append(contentsOf: ["-compression_level", "\(level)"])
            }
        case .wav:
            arguments.append(contentsOf: ["-c:a", bitDepth == 24 ? "pcm_s24le" : "pcm_s16le"])
        case .aiff:
            arguments.append(contentsOf: ["-c:a", bitDepth == 24 ? "pcm_s24be" : "pcm_s16be"])
        case .ogg:
            arguments.append(contentsOf: ["-c:a", "libvorbis"])
        case .opus:
            arguments.append(contentsOf: ["-c:a", "libopus"])
        }

        // Cutting 24-bit audio down to 16 truncates by default; dither turns
        // the quantization error into benign noise instead. swresample only
        // applies it when it actually reduces the sample format, so a 16-bit
        // source passes through untouched.
        if bitDepth == 16 {
            arguments.append(contentsOf: ["-dither_method", "triangular"])
        }

        // A lossless encoder has no bitrate to set; passing one is ignored at
        // best, so it is never sent.
        if format.usesBitrate, let bitrate = preset.bitrateKbps {
            arguments.append(contentsOf: ["-b:a", "\(bitrate)k"])
        }

        if preset.constantBitrate {
            arguments.append(contentsOf: ["-write_xing", "0"])
        }

        // libopus only accepts 48 kHz (and lower speech rates): asking it for
        // 44.1 kHz fails the whole job, so Opus always lets ffmpeg choose.
        if let sampleRateHz = preset.sampleRateHz, format != .opus {
            arguments.append(contentsOf: ["-ar", "\(sampleRateHz)"])
        }

        if let channels = preset.channels {
            arguments.append(contentsOf: ["-ac", "\(channels)"])
        }
    }

    private func applyTagArguments(to arguments: inout [String], preset: ConversionPreset) {
        switch preset.tagMode {
        case .auto:
            // Compatibility-first: leave MP4/M4A muxer defaults so metadata is written using player-friendly atoms.
            break
        case .id3v23:
            arguments.append(contentsOf: ["-id3v2_version", "3", "-write_id3v1", "1"])
        case .mp4Atoms:
            // Compatibility-first: do not force mdta tag writing.
            break
        }
    }

    private func applyMetadataArguments(to arguments: inout [String], metadata: ConversionMetadata?) {
        guard let metadata else {
            return
        }

        var writtenNormalizedKeys: Set<String> = []

        func add(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty else {
                return
            }
            // Same NUL hazard as the tag editor — see
            // MetadataNormalization.sanitizedTagValue.
            let safe = MetadataNormalization.sanitizedTagValue(value)
            arguments.append(contentsOf: ["-metadata", "\(key)=\(safe)"])
            writtenNormalizedKeys.insert(Self.normalizedMetadataKey(key))
        }

        // The core fields have to be written explicitly, not left to
        // `-map_metadata 0`. That flag copies whatever the *source* file has,
        // which is right for a file→file conversion but writes nothing at all
        // when the source carries no tags — a CD rip being the clean example:
        // its AIFF tracks are untagged, so an identified album came out with
        // only `album_artist` (the sole name tag written below) and lost its
        // title, artist, album, year and genre.
        //
        // `add` skips empty values, so a conversion whose ConversionMetadata
        // leaves a field blank still inherits the source's copy of it.
        add("title", metadata.title)
        add("artist", metadata.artist)
        add("album", metadata.album)
        add("genre", metadata.genre)
        add("comment", metadata.comment)
        if let year = metadata.year {
            // Containers disagree on which of these they honour; ffmpeg maps
            // whichever the muxer understands and drops the other.
            add("date", String(year))
            add("year", String(year))
        }

        // Totals are optional garnish — the NUMBER must survive on its own.
        // (Rips commonly tag discnumber with no disctotal; requiring both used
        // to silently drop the disc tag, collapsing multi-disc albums.)
        if let trackNumber = metadata.trackNumber {
            if let trackTotal = metadata.trackTotal, trackTotal > 0 {
                add("track", "\(trackNumber)/\(trackTotal)")
            } else {
                add("track", "\(trackNumber)")
            }
        }

        if let discNumber = metadata.discNumber {
            if let discTotal = metadata.discTotal, discTotal > 0 {
                add("disc", "\(discNumber)/\(discTotal)")
            } else {
                add("disc", "\(discNumber)")
            }
        }

        add("album_artist", metadata.albumArtist)
        add("albumartist", metadata.albumArtist)

        if metadata.compilation == true {
            add("compilation", "1")
        }

        // MP4's media kind (2 is audiobook) means nothing in another format;
        // PodBox reads this name instead. The MP4 muxer ignores it.
        if metadata.customTagPairs.contains(where: { $0.key == "media_type" && $0.value == "2" }) {
            add("MEDIATYPE", "Audiobook")
        }

        for pair in metadata.customTagPairs {
            let trimmedKey = pair.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedValue = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty, !trimmedValue.isEmpty else {
                continue
            }

            let normalizedKey = Self.normalizedMetadataKey(trimmedKey)
            if Self.canonicalMetadataKeySet.contains(normalizedKey) || writtenNormalizedKeys.contains(normalizedKey) {
                continue
            }

            add(trimmedKey, trimmedValue)
        }
    }

    private static func normalizedMetadataKey(_ key: String) -> String {
        key
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    private func ensureOutputDirectoryExists(for outputURL: URL) throws {
        let directory = outputURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    private func cleanupTemporaryFiles(_ urls: [URL]) {
        for url in urls {
            try? fileManager.removeItem(at: url)
        }
    }

    private func writeTemporaryArtwork(_ data: Data) throws -> URL {
        let preferredExtension = Self.imageFileExtension(for: data)
        let tempURL = fileManager.temporaryDirectory
            .appendingPathComponent("cratedigger-artwork-\(UUID().uuidString)")
            .appendingPathExtension(preferredExtension)

        try data.write(to: tempURL, options: .atomic)
        return tempURL
    }

    private static func imageFileExtension(for data: Data) -> String {
        if data.count >= 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF {
            return "jpg"
        }
        if data.count >= 8 &&
            data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47 &&
            data[4] == 0x0D && data[5] == 0x0A && data[6] == 0x1A && data[7] == 0x0A {
            return "png"
        }
        if data.count >= 6 {
            let header = String(data: data.prefix(6), encoding: .ascii)?.lowercased() ?? ""
            if header.hasPrefix("gif87a") || header.hasPrefix("gif89a") {
                return "gif"
            }
        }
        return "jpg"
    }

    private static func withDeviceProfileOverride(
        _ preset: ConversionPreset,
        overrideDeviceProfile: DeviceProfile?
    ) -> ConversionPreset {
        var resolvedPreset = preset
        if let overrideDeviceProfile {
            resolvedPreset = ConversionPreset(
                id: preset.id,
                name: preset.name,
                outputFormat: preset.outputFormat,
                bitrateKbps: preset.bitrateKbps,
                sampleRateHz: preset.sampleRateHz,
                channels: preset.channels,
                constantBitrate: preset.constantBitrate,
                deviceProfile: overrideDeviceProfile,
                tagMode: preset.tagMode,
                artworkMode: preset.artworkMode,
                artworkMaxDimension: preset.artworkMaxDimension,
                bitDepth: preset.bitDepth,
                flacCompressionLevel: preset.flacCompressionLevel
            )
        }

        return resolvedPreset
    }

}

public extension ConversionExecutionResult {
    /// True when this job never ran because the user cancelled the batch.
    /// The service reports these as `.failed`; use this to tell a deliberate
    /// cancel apart from a real conversion failure.
    /// ponytail: keyed off the log sentinel — `QueueStatus` lives in
    /// ConversionModels.swift; promote to a real `.cancelled` case there
    /// when that file is next open for changes.
    var wasCancelled: Bool {
        status == .failed && log == ConversionService.cancelledLogMessage
    }
}
