import Foundation

/// Runs ffprobe and ffmpeg for videos: looks at a source, converts it by its
/// plan with progress, stops when its task is cancelled, and checks the
/// finished file against the player's rules.
public struct VideoConverter: @unchecked Sendable {
    // @unchecked: `CommandRunning` is not Sendable, but its runners hold no
    // changing state, and a test's fake is used from one task.
    private let ffmpeg: URL
    private let ffprobe: URL
    private let commands: CommandRunning
    private let streaming: StreamingCommandRunning

    public init(ffmpeg: URL, ffprobe: URL, commands: CommandRunning = ProcessCommandRunner(timeoutSeconds: 600),
                streaming: StreamingCommandRunning = ProcessStreamingCommandRunner()) {
        self.ffmpeg = ffmpeg
        self.ffprobe = ffprobe
        self.commands = commands
        self.streaming = streaming
    }

    // MARK: - Looking

    /// What `url` holds. Throws `VideoError` for a file that cannot become a video.
    public func probe(_ url: URL) async throws -> VideoSourceInfo {
        var info = try await inspect(url)
        guard let picture = info.picture else { throw VideoError.noPicture }
        guard picture.codecTag != "drmi" else { throw VideoError.copyProtected }
        if info.mayOverstateLength, let played = try await playedSeconds(info), played > 0 {
            info.durationSeconds = played
        }
        return info
    }

    /// The plan for a source: its picture is copied only when every header
    /// looked at passes the player's rules, and never when not `mayCopy`.
    public func plan(_ source: VideoSourceInfo, choices: VideoChoices, mayCopy: Bool = true) async throws -> VideoConversionPlan {
        let filters = try await availableFilters()
        let proven = mayCopy && choices.subtitleIndex == nil ? await pictureProblem(source) == nil : false
        return try VideoConversionPlan(source: source, choices: choices, pictureIsProven: proven, filters: filters)
    }

    /// Why the source's picture has to be converted; nil when it can be copied.
    func pictureProblem(_ source: VideoSourceInfo) async -> String? {
        guard let picture = source.picture else { return "It has no picture" }
        if let problem = PodBoxVideoRules.pictureProblem(picture, formatName: source.formatName) { return problem }
        do {
            guard try await largestPicture(source.url, stream: picture.index) <= PodBoxVideoRules.maximumPictureBytes
            else { return "Some of its pictures are too large" }
            return try await headerProblem(source)
        } catch {
            return "Its H.264 headers could not be read"
        }
    }

    // MARK: - Converting

    /// Writes the plan's file at `output`, on the Mac. `onProgress` gets the
    /// part done, 0 to 1. Cancelling the task stops ffmpeg; whatever way it
    /// ends but well, nothing is left at `output`.
    public func convert(_ plan: VideoConversionPlan, to output: URL,
                        onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        do {
            let run = ConversionRun(seconds: plan.source.durationSeconds, onProgress: onProgress)
            let status = try await stream(plan.arguments(output: output), run: run)
            try Task.checkCancellation()
            if run.isTooLarge { throw VideoError.tooLarge }
            guard status == 0 else { throw Self.failure(run.errors, tool: ffmpeg) }
            onProgress(1)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    /// Throws unless the player will play the file at `url`, made from
    /// `source`, start to end.
    public func check(_ url: URL, source: VideoSourceInfo) async throws {
        let info = try await inspect(url)
        let largest = info.picture == nil ? nil : try? await largestPicture(url, stream: info.picture!.index)
        if let problem = PodBoxVideoRules.fileProblem(info, largestPicture: largest) {
            throw VideoError.failedCheck(problem)
        }
        if let problem = try await headerProblem(info) { throw VideoError.failedCheck(problem) }
        let made = info.durationSeconds ?? 0
        if let expected = source.durationSeconds, expected > 1, made < expected * 0.9 {
            // The source may only claim to be longer. Counting reads all of it, so not before.
            guard let played = try await playedSeconds(source), made >= played * 0.9 else { throw VideoError.stoppedEarly }
        }
    }

    /// The picture inside the file (its cover) as PNG, written to `output`.
    func extractCover(_ index: Int, of url: URL, to output: URL) async throws {
        let arguments = ["-hide_banner", "-nostdin", "-y", "-v", "error", "-i", url.path, "-map", "0:\(index)",
                         "-frames:v", "1", "-c:v", "png", "-update", "1", "-f", "image2", output.path]
        let result = try await run(ffmpeg, arguments)
        guard result.terminationStatus == 0 else { throw VideoError.conversionFailed(result.standardError) }
    }

    // MARK: - Tools

    private func run(_ tool: URL, _ arguments: [String]) async throws -> CommandOutput {
        try Task.checkCancellation()
        let output = try await BlockingWork.run { try commands.run(executableURL: tool, arguments: arguments) }
        try Task.checkCancellation()
        return output
    }

    private func inspect(_ url: URL) async throws -> VideoSourceInfo {
        let output = try await run(ffprobe, VideoSourceInfo.probeArguments(for: url))
        guard output.terminationStatus == 0,
              let info = try? VideoSourceInfo(url: url, probeOutput: Data(output.standardOutput.utf8))
        else { throw VideoError.unreadable }
        return info
    }

    private func availableFilters() async throws -> Set<String> {
        let output = try await run(ffmpeg, ["-hide_banner", "-filters"])
        // " .S. scale   V->V   Scale the input..."
        return Set(output.standardOutput.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ", maxSplits: 3)
            return words.count == 4 && words[2].contains("->") ? String(words[1]) : nil
        })
    }

    private func largestPicture(_ url: URL, stream: Int) async throws -> Int {
        let output = try await run(ffprobe, ["-v", "error", "-select_streams", "\(stream)",
                                             "-show_entries", "packet=size", "-of", "csv=p=0", url.path])
        let sizes = output.standardOutput.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard output.terminationStatus == 0, let largest = sizes.max() else { throw VideoError.unreadable }
        return largest
    }

    /// See `VideoSourceInfo.playedSeconds(pictureTimes:)`. Reads the whole file.
    private func playedSeconds(_ source: VideoSourceInfo) async throws -> Double? {
        guard let picture = source.picture else { return nil }
        let output = try await run(ffprobe, ["-v", "error", "-select_streams", "\(picture.index)",
                                             "-show_entries", "packet=pts_time,dts_time", "-of", "csv=p=0", source.url.path])
        guard output.terminationStatus == 0 else { return nil }
        let times = output.standardOutput.split(whereSeparator: \.isNewline).compactMap { line in
            line.split(separator: ",").lazy.compactMap { Double($0) }.first // "N/A" for a time it does not have
        }
        return source.playedSeconds(pictureTimes: times)
    }

    /// The headers at the start and at three places further in. The parameter
    /// sets hold for the whole file; the slices are what the sample is for.
    private func headerProblem(_ info: VideoSourceInfo) async throws -> String? {
        guard let picture = info.picture else { return "It has no picture" }
        let seconds = info.durationSeconds ?? 0
        let starts = [0] + (seconds > 60 ? [0.25, 0.5, 0.75].map { $0 * seconds } : [])
        for start in starts {
            let output = try await run(ffmpeg, H264HeaderCheck.arguments(for: info.url, stream: picture.index,
                                                                         start: start, frames: 300))
            guard output.terminationStatus == 0 else { return "Its H.264 headers could not be read" }
            if let problem = H264HeaderCheck.problem(inTrace: output.standardError) { return problem }
        }
        return nil
    }

    /// Runs ffmpeg to its end and gives its exit status. Cancelling stops it,
    /// and this returns only once it has really gone.
    private func stream(_ arguments: [String], run: ConversionRun) async throws -> Int32 {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    let handle = try streaming.start(
                        executableURL: ffmpeg, arguments: arguments,
                        onLine: { run.read($0) },
                        completion: { status, _ in
                            run.finished()
                            continuation.resume(returning: status)
                        })
                    run.started(handle)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            run.stop()
        }
    }

    private static func failure(_ errors: [String], tool: URL) -> VideoError {
        if errors.contains(where: { $0.contains("No space left on device") }) {
            return .noSpaceOnMac(needed: nil, available: nil)
        }
        return .conversionFailed(errors.last ?? "")
    }
}

/// One ffmpeg run: reads its progress, and stops it when asked to or when the
/// file outgrows what an iPod's disk holds.
private final class ConversionRun: @unchecked Sendable {
    // @unchecked: ffmpeg's lines, its end and a cancel come on three threads;
    // every access goes through `lock`.
    private let lock = NSLock()
    private let seconds: Double?
    private let onProgress: @Sendable (Double) -> Void
    private var handle: StreamingCommandHandle?
    private var isStopping = false
    private var isFinished = false
    private var tooLarge = false
    private var errorLines: [String] = []

    init(seconds: Double?, onProgress: @escaping @Sendable (Double) -> Void) {
        self.seconds = seconds
        self.onProgress = onProgress
    }

    var errors: [String] { lock.lock(); defer { lock.unlock() }; return errorLines }
    var isTooLarge: Bool { lock.lock(); defer { lock.unlock() }; return tooLarge }

    func started(_ handle: StreamingCommandHandle) {
        lock.lock()
        self.handle = handle
        let stopNow = isStopping
        lock.unlock()
        if stopNow { terminate() } // cancelled while it was starting
    }

    func finished() {
        lock.lock(); defer { lock.unlock() }
        isFinished = true
        handle = nil
    }

    func stop() {
        lock.lock()
        let first = !isStopping
        isStopping = true
        lock.unlock()
        if first { terminate() }
    }

    /// ffmpeg takes one signal as "finish the file", which can take as long as
    /// moving a whole film's index; a few in a row make it leave at once.
    private func terminate() {
        lock.lock()
        let running = isFinished ? nil : handle
        lock.unlock()
        guard let running else { return }
        running.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { self.terminate() }
    }

    func read(_ line: String) {
        let parts = line.split(separator: "=", maxSplits: 1)
        if parts.count == 2, parts[0] == "out_time_us" {
            guard let seconds, let done = Double(parts[1]) else { return }
            onProgress(min(0.99, max(0, done / 1_000_000 / seconds)))
        } else if parts.count == 2, parts[0] == "total_size" {
            guard let bytes = Int64(parts[1]), bytes > PodBoxVideoRules.maximumFileBytes else { return }
            lock.lock(); tooLarge = true; lock.unlock()
            stop()
        } else if !Self.isProgress(parts) {
            lock.lock(); defer { lock.unlock() }
            errorLines.append(line)
            if errorLines.count > 20 { errorLines.removeFirst() }
        }
    }

    /// `-progress` writes names in lower case with no spaces: "speed= 233x".
    private static func isProgress(_ parts: [Substring]) -> Bool {
        parts.count == 2 && parts[0].allSatisfy { $0.isLowercase || $0.isNumber || $0 == "_" }
    }
}
