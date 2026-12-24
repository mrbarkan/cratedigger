import Foundation

/// Where converted videos go.
public enum VideoTarget: Sendable {
    /// A folder on the Mac; the three shelf folders are made inside it.
    case folder(URL)
    /// A player, through its door, whose policy must enable `DeviceFileRole.forVideos`.
    case device(DeviceTransferDoor, playerPathPrefix: String?)

    var root: URL {
        switch self {
        case .folder(let url): return url
        case .device(let door, _): return door.volumeRoot
        }
    }

    public func destination(for details: VideoDetails) throws -> VideoDestination {
        guard case .device(_, let prefix) = self else { return try VideoDestination(for: details) }
        return try VideoDestination(for: details, playerPathPrefix: prefix)
    }

    /// Why converted videos can't go into `folder`; nil when they can.
    public static func folderProblem(_ folder: URL) -> String? {
        if VideoJobRunner.isOnPlayer(folder) { return VideoError.folderIsOnIPod.errorDescription }
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            return "CrateDigger can't write to \(folder.lastPathComponent). Choose another folder."
        }
        return nil
    }

    /// What is at a video's place now, for the sheet: ours may be replaced
    /// when the owner ticks it, anything else on a player stays. In a Mac
    /// folder no journal says who made a file, so whatever is there is the
    /// owner's to replace, by way of the Trash.
    public func ownership(of destination: VideoDestination) throws -> DeviceFileOwnership {
        let url = root.appendingPathComponent(destination.videoPath)
        switch self {
        case .folder: return FileManager.default.fileExists(atPath: url.path) ? .ours : .absent
        case .device(let door, _): return try door.ownership(at: url)
        }
    }
}

/// One video to convert, as the sheet hands it over.
public struct VideoJob: Identifiable, Sendable {
    public let id: UUID
    public var source: VideoSourceInfo
    public var choices: VideoChoices
    /// The owner ticked it: a video of ours already there is replaced.
    public var replacesExisting: Bool

    public init(id: UUID = UUID(), source: VideoSourceInfo, choices: VideoChoices, replacesExisting: Bool = false) {
        self.id = id
        self.source = source
        self.choices = choices
        self.replacesExisting = replacesExisting
    }
}

public enum VideoJobOutcome: Equatable, Sendable {
    case written(bytes: Int64, withPoster: Bool)
    /// Ours was there and replacing it was not ticked.
    case skipped
    /// A file CrateDigger did not put there, or a changed one: left as it is.
    case leftAlone
}

public enum VideoJobStage: Equatable, Sendable {
    case preparing
    /// 0 to 1.
    case converting(Double)
    case checking
    case copying
}

/// Takes one video all the way: room, convert on the Mac, check, deliver,
/// poster, clean up. The caller runs jobs one after another; cancelling the
/// task stops ffmpeg and leaves nothing half done. A copy onto a player that
/// has begun is finished first, so nothing there is cut short.
public struct VideoJobRunner: Sendable {
    /// Kept free on the Mac's disk while converting.
    static let macMargin: Int64 = 500 * 1024 * 1024

    private let converter: VideoConverter
    private let stagingRoot: URL
    private let freeSpace: @Sendable (URL) -> Int64?

    /// `stagingRoot` is a folder on the Mac; each job works in one of its own inside it.
    public init(converter: VideoConverter, stagingRoot: URL,
                freeSpace: @escaping @Sendable (URL) -> Int64? = { $0.volumeFreeBytesNearby }) {
        self.converter = converter
        self.stagingRoot = stagingRoot
        self.freeSpace = freeSpace
    }

    /// Throws `VideoError`, `DeviceTransferDoorError` or `CancellationError`.
    public func run(_ job: VideoJob, to target: VideoTarget,
                    onStage: @escaping @Sendable (VideoJobStage) -> Void = { _ in }) async throws -> VideoJobOutcome {
        onStage(.preparing)
        if case .folder(let folder) = target, Self.isOnPlayer(folder) { throw VideoError.folderIsOnIPod }
        let destination = try target.destination(for: job.choices.details)
        switch try target.ownership(of: destination) {
        case .absent: break
        case .ours: guard job.replacesExisting else { return .skipped }
        case .notOurs: return .leftAlone
        }

        let plan = try await converter.plan(job.source, choices: job.choices)
        try checkRoom(for: plan.estimatedBytes, target: target)

        let staging = stagingRoot.appendingPathComponent(job.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let converted = staging.appendingPathComponent("video.m4v")
        try await converter.convert(plan, to: converted) { onStage(.converting($0)) }

        onStage(.checking)
        try await converter.check(converted, expectedSeconds: job.source.durationSeconds)
        let poster = await VideoPoster.find(for: job.source, kind: job.choices.details.kind,
                                            converter: converter, scratch: staging)
        try Task.checkCancellation()

        onStage(.copying)
        let bytes = Self.size(of: converted)
        // Copying blocks for as long as the disk takes.
        return try await BlockingWork.run {
            switch target {
            case .folder(let folder):
                try Self.move(converted, into: folder, at: destination.videoPath, replaces: job.replacesExisting)
            case .device(let door, _):
                do {
                    try door.copyVideo(from: converted, to: door.volumeRoot.appendingPathComponent(destination.videoPath),
                                       replacesOurs: job.replacesExisting)
                } catch DeviceTransferDoorError.appeared {
                    return .leftAlone
                } catch DeviceTransferDoorError.noSpace {
                    throw VideoError.noSpaceAtDestination(needed: bytes, available: freeSpace(door.volumeRoot))
                }
            }
            // A poster that cannot be written never fails its video.
            let wrotePoster = poster.map { deliver($0, at: destination.posterPath, to: target, job: job) } ?? false
            return .written(bytes: bytes, withPoster: wrotePoster)
        }
    }

    // MARK: - Private

    private func checkRoom(for bytes: Int64, target: VideoTarget) throws {
        if let free = freeSpace(stagingRoot), free < bytes + Self.macMargin {
            throw VideoError.noSpaceOnMac(needed: bytes, available: free)
        }
        if let free = freeSpace(target.root), free < bytes + DeviceFileExecutor.freeSpaceMargin {
            throw VideoError.noSpaceAtDestination(needed: bytes, available: free)
        }
    }

    /// One poster serves a whole show, so an episode keeps the one there. A
    /// replaced movie or music video brings its poster along.
    private func deliver(_ poster: Data, at path: String, to target: VideoTarget, job: VideoJob) -> Bool {
        let replaces = job.replacesExisting && job.choices.details.kind != .tvShow
        let url = target.root.appendingPathComponent(path)
        switch target {
        case .device(let door, _):
            return (try? door.writeVideoPoster(poster, to: url, replacesOurs: replaces)) ?? false
        case .folder:
            // In a Mac folder an image already there may be the owner's own.
            return (try? poster.write(to: url, options: .withoutOverwriting)) != nil
        }
    }

    /// Into a folder on the Mac; what is replaced goes to the Trash.
    private static func move(_ file: URL, into folder: URL, at path: String, replaces: Bool) throws {
        let destination = folder.appendingPathComponent(path)
        let files = FileManager.default
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if replaces, files.fileExists(atPath: destination.path) {
            try files.trashItem(at: destination, resultingItemURL: nil)
        }
        try files.moveItem(at: file, to: destination)
    }

    /// Whether `folder` is on an iPod or another Rockbox player: those are
    /// written through the door alone. Looks, and writes nothing.
    static func isOnPlayer(_ folder: URL) -> Bool {
        let volume = try? folder.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeURLKey]).volume
        return volume.map(isPlayer) ?? false
    }

    static func isPlayer(_ volumeRoot: URL) -> Bool {
        [".rockbox", "iPod_Control"].contains {
            FileManager.default.fileExists(atPath: volumeRoot.appendingPathComponent($0).path)
        }
    }

    private static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
