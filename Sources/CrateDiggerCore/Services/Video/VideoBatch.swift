import Foundation

/// Sorts what was dropped or picked into videos and everything else.
public enum VideoFiles {
    /// A folder of videos (a season) is opened up. One that also holds music
    /// stays whole among the others: it is an album with a bonus video.
    /// Reads folders, so call it off the main actor.
    public static func split(_ urls: [URL]) -> (videos: [URL], others: [URL]) {
        var videos: [URL] = [], others: [URL] = []
        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let found = isFolder ? videosIn(url) : isVideo(url) ? [url] : []
            if found.isEmpty { others.append(url) } else { videos += found }
        }
        return (videos, others)
    }

    /// The Mac's hidden "._" twins carry the video's own extension.
    private static func isVideo(_ url: URL) -> Bool {
        VideoSourceInfo.fileExtensions.contains(url.pathExtension.lowercased()) && !url.lastPathComponent.hasPrefix(".")
    }

    private static func videosIn(_ folder: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var videos: [URL] = []
        for case let file as URL in files ?? .init() {
            if LibraryScanService.knownAudioExtensions.contains(file.pathExtension.lowercased()) { return [] }
            if isVideo(file) { videos.append(file) }
        }
        return videos.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}

/// Where one video of the list would go, and what stands in its way.
public struct VideoPlace: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case free
        /// It has no place yet; the reason, ready to show.
        case blocked(String)
        /// An earlier video of the list goes to the same place.
        case clash
        /// It may be replaced when the owner says so.
        case alreadyThere
        case notOurs
    }

    public let state: State
    /// Relative to the player or the chosen folder; nil when blocked.
    public let path: String?

    public init(state: State, path: String?) {
        self.state = state
        self.path = path
    }

    /// The place of each of `details`, in order. `target` nil: nowhere is
    /// chosen yet, so only the names are judged. Reads the disk.
    public static func places(for details: [VideoDetails], in target: VideoTarget?) -> [VideoPlace] {
        let results = details.map { detail in
            Result { try target?.destination(for: detail) ?? VideoDestination(for: detail) }
        }
        var clashes: Set<Int> = []
        let named = results.indices.filter { (try? results[$0].get()) != nil }
        for clash in VideoDestination.clashes(in: named.compactMap { try? results[$0].get() }) {
            clashes.insert(named[clash])
        }
        return results.indices.map { index in
            do {
                let destination = try results[index].get()
                let state: State
                if clashes.contains(index) {
                    state = .clash
                } else {
                    switch try target?.ownership(of: destination) ?? .absent {
                    case .absent: state = .free
                    case .ours: state = .alreadyThere
                    case .notOurs: state = .notOurs
                    }
                }
                return VideoPlace(state: state, path: destination.videoPath)
            } catch {
                return VideoPlace(state: .blocked(error.localizedDescription), path: nil)
            }
        }
    }

    /// The owner has to change something before the list can start.
    public var needsAnswer: Bool {
        switch state {
        case .blocked, .clash: return true
        case .free, .alreadyThere, .notOurs: return false
        }
    }

    /// Whether a run writes this one. `replacing`: the owner ticked it.
    public func isWritten(replacing: Bool) -> Bool {
        state == .free || (state == .alreadyThere && replacing)
    }
}

/// Whether a whole list fits, before anything runs. The sizes are estimates;
/// `VideoJobRunner` checks again before each file.
public enum VideoRoom {
    /// `sizes`: the likely ones of the videos that will be written; `largest`:
    /// the most any one of them can come to. An unknown amount of free space
    /// (nil) is no problem yet.
    public static func problem(sizes: [Int64], largest: Int64?, freeOnMac: Int64?, freeAtDestination: Int64?,
                               destinationName: String) -> String? {
        guard let largest, !sizes.isEmpty else { return nil }
        let text = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file) }
        let total = sizes.reduce(0, +)
        if let free = freeAtDestination, free < total + DeviceFileExecutor.freeSpaceMargin {
            return "Not enough room on \(destinationName): these videos need about \(text(total)) and \(text(free)) is free. "
                + "Choose Small, take some off the list, or free up space."
        }
        // One at a time, so the largest is what the Mac needs room for.
        let needed = largest + VideoJobRunner.macMargin
        if let free = freeOnMac, free < needed {
            return "Not enough room on this Mac to convert: it takes about \(text(needed)) and \(text(free)) is free. "
                + "Free up some space first."
        }
        return nil
    }
}

/// How a list of videos ended, in words.
public struct VideoReport: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        case finished(VideoJobOutcome)
        /// The reason, ready to show.
        case failed(String)
        /// The run was stopped during or before this one.
        case stopped
    }

    public struct Entry: Equatable, Sendable {
        public let name: String
        public let result: Result

        public init(name: String, result: Result) {
            self.name = name
            self.result = result
        }

        /// What happened to this video.
        public var line: String {
            switch result {
            case .finished(.written(let bytes, _)):
                return "Done, \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))."
            case .finished(.skipped): return "Already there, so it was skipped."
            case .finished(.leftAlone): return "Left alone: a file CrateDigger did not put there has this name."
            case .failed(let reason): return reason
            case .stopped: return "Stopped before it was done."
            }
        }
    }

    public let entries: [Entry]
    public let title: String
    /// "1 video done, 2 failed."
    public let summary: String
    public let outcome: BusyOutcome

    /// `placeName`: the player's name, or nil for a folder on the Mac.
    public init(entries: [Entry], placeName: String?) {
        self.entries = entries
        var written = 0, skipped = 0, leftAlone = 0, failed = 0, stopped = 0
        for entry in entries {
            switch entry.result {
            case .finished(.written): written += 1
            case .finished(.skipped): skipped += 1
            case .finished(.leftAlone): leftAlone += 1
            case .failed: failed += 1
            case .stopped: stopped += 1
            }
        }
        if stopped > 0 {
            title = "Stopped"
        } else if failed > 0 {
            title = written > 0 ? "Finished with problems" : "No video was \(placeName == nil ? "converted" : "sent")"
        } else if written == 0 {
            title = "Nothing new to \(placeName == nil ? "convert" : "send")"
        } else {
            title = placeName.map { "Sent to \($0)" } ?? "Videos converted"
        }
        let counts = [
            written > 0 ? "\(written) video\(written == 1 ? "" : "s") done" : nil,
            skipped > 0 ? "\(skipped) already there" : nil,
            leftAlone > 0 ? "\(leftAlone) left alone" : nil,
            failed > 0 ? "\(failed) failed" : nil,
            stopped > 0 ? "\(stopped) not converted" : nil,
        ]
        summary = counts.compactMap { $0 }.joined(separator: ", ") + "."
        outcome = .conversion(succeeded: written, failed: failed, cancelled: stopped)
    }

    public var wroteAnything: Bool {
        entries.contains { if case .finished(.written) = $0.result { return true } else { return false } }
    }
}
