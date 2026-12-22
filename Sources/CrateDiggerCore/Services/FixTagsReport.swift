import Foundation

/// What a FIX TAGS or DEEP SCAN run has to say about the albums it has nothing
/// to show for, and about tracks it could not apply to.
public struct FixTagsReport: Equatable, Sendable {

    /// Why an album has nothing to review.
    public enum Miss: Equatable, Sendable {
        case alreadyCorrect(release: String)
        /// A lookup by name could not be asked or could not finish.
        case unreachable([ReleaseSource])
        case noMatch
        case filesUnreadable
        case audioUnreachable
        case tooFewAgree
        case unknownAudio
        /// AcoustID refused before this album was listened to in full.
        case notListened

        /// Nil when there is something to review.
        public init?(_ result: ReleaseMatchResult) {
            guard result.matches.isEmpty else { return nil }
            if let release = result.alreadyCorrect {
                self = .alreadyCorrect(release: release.candidate.title)
            } else if !result.failedSources.isEmpty {
                self = .unreachable(result.failedSources)
            } else {
                self = .noMatch
            }
        }

        /// Nil when there is something to review.
        public init?(_ result: FingerprintMatchResult) {
            guard result.matches.isEmpty else { return nil }
            if let release = result.alreadyCorrect {
                self = .alreadyCorrect(release: release.candidate.title)
            } else if result.serviceError != nil {
                self = .notListened
            } else if result.unreadableFiles > 0, result.recognisedFiles == 0 {
                self = .filesUnreadable
            } else if result.failedLookups > 0 || result.failedReleases > 0 {
                self = .audioUnreachable
            } else if result.recognisedFiles > 0 {
                self = .tooFewAgree
            } else {
                self = .unknownAudio
            }
        }
    }

    public struct Album: Equatable, Sendable {
        public let label: String
        public let tracks: [LoadedTrack]
        public let miss: Miss
    }

    public private(set) var albums: [Album] = []
    /// Files the local tag check could not read.
    public var unreadableFiles = 0
    /// Reviewed tracks that had left the library by the time of APPLY.
    public var goneTracks = 0
    /// What the tag writes of the same run had to say (failed files, fields a
    /// file type cannot hold).
    public var writeNotes: [String] = []

    public init() {}

    public mutating func add(_ miss: Miss, album: String, tracks: [LoadedTrack]) {
        albums.append(Album(label: album, tracks: tracks, miss: miss))
    }

    public var isEmpty: Bool { albums.isEmpty && goneTracks == 0 && unreadableFiles == 0 && writeNotes.isEmpty }

    /// The albums worth listening to: those no name matched, and those a deep
    /// scan never reached. An album one service could not be asked about counts
    /// when another answered, which also says the connection is up.
    public var deepScanGroups: [[LoadedTrack]] {
        albums.filter { album in
            switch album.miss {
            case .noMatch, .notListened: return true
            case .unreachable(let sources): return !Set(ReleaseSource.allCases.filter { !$0.isAudioMatch }).isSubset(of: sources)
            default: return false
            }
        }.map(\.tracks)
    }

    public var title: String {
        guard let first = albums.first else {
            return goneTracks > 0 ? "Not Everything Was Applied" : "Some Files Couldn't Be Read"
        }
        if albums.allSatisfy({ if case .alreadyCorrect = $0.miss { return true } else { return false } }) {
            return "Tags Already Match"
        }
        guard albums.count == 1 else { return "Some Albums Didn't Match" }
        switch first.miss {
        case .unreachable, .audioUnreachable: return "Lookup Failed"
        case .filesUnreadable: return "Couldn't Read the Files"
        case .notListened: return "Not Listened To"
        default: return "No Match Found"
        }
    }

    public var message: String {
        func labels(_ wanted: (Miss) -> Bool) -> String? {
            let found = albums.filter { wanted($0.miss) }.map(\.label)
            guard !found.isEmpty else { return nil }
            let shown = found.prefix(8).joined(separator: ", ")
            return found.count > 8 ? "\(shown) and \(found.count - 8) more" : shown
        }
        var lines = writeNotes

        if let names = labels({ $0 == .noMatch }) {
            lines.append("No online release matched by name: \(names). Deep Scan identifies them by their audio instead, which is the way through when the tags are blank or wrong.")
        }
        let failedSources = Set(albums.flatMap { album -> [ReleaseSource] in
            if case .unreachable(let sources) = album.miss { return sources } else { return [] }
        })
        if let names = labels({ if case .unreachable = $0 { return true } else { return false } }) {
            let services = ReleaseSource.allCases.filter(failedSources.contains).map(\.label)
                .joined(separator: " and ")
            lines.append("\(services) couldn't be reached for: \(names). Check your connection and try again in a moment.")
        }
        if let names = labels({ $0 == .filesUnreadable }) {
            lines.append("Couldn't read the files of: \(names). Check the drive is connected and try again.")
        }
        if let names = labels({ $0 == .audioUnreachable }) {
            lines.append("Couldn't reach AcoustID or MusicBrainz for: \(names). Try again in a moment.")
        }
        if let names = labels({ $0 == .tooFewAgree }) {
            lines.append("The audio was recognised, but too few files agree on one release: \(names).")
        }
        if let names = labels({ $0 == .unknownAudio }) {
            lines.append("The audio didn't match anything in the AcoustID database: \(names). Unreleased, self-pressed and very obscure recordings often aren't in it.")
        }
        if let names = labels({ $0 == .notListened }) {
            lines.append("Not listened to yet: \(names). Try Deep Scan again later.")
        }
        let correct = albums.compactMap { album -> (label: String, release: String)? in
            if case .alreadyCorrect(let release) = album.miss { return (album.label, release) } else { return nil }
        }
        if correct.count == 1 {
            lines.append("Tags already match \(correct[0].release).")
        } else if let names = labels({ if case .alreadyCorrect = $0 { return true } else { return false } }) {
            lines.append("Tags already match for: \(names).")
        }
        if goneTracks > 0 {
            lines.append(goneTracks == 1
                ? "1 track is no longer in the library, so it wasn't changed. Run FIX TAGS again if you have added it back."
                : "\(goneTracks) tracks are no longer in the library, so they weren't changed. Run FIX TAGS again on any you have added back.")
        }
        if unreadableFiles > 0 {
            lines.append("\(unreadableFiles) file\(unreadableFiles == 1 ? "" : "s") couldn't be read. "
                + "Check the drive is connected and try again.")
        }
        return lines.joined(separator: " ")
    }
}
