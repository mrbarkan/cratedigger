import Foundation

public extension LoadedTrack {
    /// This track carrying `tags`, as the library stores it: the fields the
    /// browser reads are taken from them, and an empty string (a cleared tag)
    /// is not kept. A cleared title reads as a rescan would, as the file name.
    func retagged(with tags: ConversionMetadata) -> LoadedTrack {
        var updated = track
        if let title = tags.title {
            updated.title = title.isEmpty ? updated.fileURL.deletingPathExtension().lastPathComponent : title
        }
        if let artist = tags.artist { updated.artist = artist }
        if let album = tags.album { updated.album = album }
        updated.year = tags.year
        updated.trackNumber = tags.trackNumber
        updated.trackTotal = tags.trackTotal
        updated.discNumber = tags.discNumber
        updated.discTotal = tags.discTotal
        return LoadedTrack(track: updated, metadata: tags.withoutEmptyText, recordMarkers: recordMarkers)
    }
}

/// Rewrites a batch of files' tags, one file at a time, until told to stop.
public enum TagWriteBatch {

    public struct Item: Sendable {
        /// The track as the library held it when the write was asked for.
        public let track: LoadedTrack
        /// Its tags with the chosen fields set to their new values.
        public let reviewed: ConversionMetadata
        public let fields: Set<MetadataRepairField>

        public init(track: LoadedTrack, reviewed: ConversionMetadata, fields: Set<MetadataRepairField>) {
            self.track = track
            self.reviewed = reviewed
            self.fields = fields
        }
    }

    /// One file that took its tags.
    public struct Written: Sendable {
        public let track: LoadedTrack
        public let library: ConversionMetadata

        /// This write laid over the library's record as it is now, so a change
        /// made while the files were being written is not put back.
        public func applied(to current: LoadedTrack) -> LoadedTrack {
            let changed = MetadataRepairField.allCases.filter {
                MetadataRepairPlanner.adopt([$0], from: library, into: track.metadata) != track.metadata
            }
            return current.retagged(with: MetadataRepairPlanner.adopt(changed, from: library, into: current.metadata))
        }
    }

    public struct Outcome: Sendable {
        public var written: [Written] = []
        /// One line per file that was not written.
        public var failures: [String] = []
        /// Files whose broken cover had to go for the tags to be saved.
        public var droppedArtwork = 0
        /// Fields some file could not hold, and how many files that was.
        public var unstorableFields: [String] = []
        public var unstorableFiles = 0

        /// What to tell the user, or nil when every file took every field.
        /// `failures` is the write's own plus any from moving the files.
        public func report(failures: [String]) -> (title: String, message: String)? {
            var notes: [String] = []
            if unstorableFiles > 0 {
                notes.append(TagWriteBatch.unstorableNote(unstorableFields, files: unstorableFiles))
            }
            if droppedArtwork == 1 {
                notes.append("One file had a damaged embedded cover that no player could read. Its tags were saved and the broken cover removed. Add artwork again from the ART tab.")
            } else if droppedArtwork > 1 {
                notes.append("\(droppedArtwork) files had damaged embedded covers that no player could read. Their tags were saved and the broken covers removed. Add artwork again from the ART tab.")
            }
            guard !failures.isEmpty else {
                return notes.isEmpty ? nil : ("Tags Saved", notes.joined(separator: "\n\n"))
            }
            var shown = failures.prefix(8).joined(separator: "\n")
            if failures.count > 8 { shown += "\n…and \(failures.count - 8) more" }
            return ("Some Tags Didn't Save", ([shown] + notes).joined(separator: "\n\n"))
        }
    }

    public static func unstorableNote(_ fields: [String], files: Int) -> String {
        "WAV files can't hold \(fields.joined(separator: ", ")), so for \(files) file\(files == 1 ? "" : "s") "
            + "those are only in CrateDigger, not in the file. Any extra ID3 tags a WAV already had were also "
            + "removed. Convert to FLAC or AIFF to keep them in the file."
    }

    /// Set from the main thread to end a batch after the file it is on.
    public final class StopSignal: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false

        public init() {}

        public func stop() {
            lock.lock()
            defer { lock.unlock() }
            stopped = true
        }

        public var isStopped: Bool {
            lock.lock()
            defer { lock.unlock() }
            return stopped
        }
    }

    /// - Parameters:
    ///   - readTags: the tags the file carries now (`ConversionMetadata.fileTags`).
    ///     Asked only when a track or disc number is being written.
    ///   - write: `MetadataEditorService.writeMetadata`.
    public static func run(
        _ items: [Item],
        readTags: (URL) throws -> ConversionMetadata,
        write: (URL, ConversionMetadata) throws -> Bool,
        shouldStop: () -> Bool = { false },
        progress: (Int) -> Void = { _ in }
    ) -> Outcome {
        let pairs: Set<MetadataRepairField> = [.trackNumber, .trackTotal, .discNumber, .discTotal]
        var outcome = Outcome()
        var unstorable = Set<String>()

        for (index, item) in items.enumerated() {
            if shouldStop() { break }
            defer { progress(index + 1) }
            let url = item.track.track.fileURL

            var fileTags = ConversionMetadata()
            if !item.fields.isDisjoint(with: pairs) {
                // Writing without them would drop the number or total the
                // user did not choose.
                do {
                    fileTags = try readTags(url)
                } catch {
                    outcome.failures.append("\(url.lastPathComponent): its current tags couldn't be read, so it was left alone. Check the file can be opened, then try again.")
                    continue
                }
            }
            let tags = TagFieldWrite(fields: item.fields, reviewed: item.reviewed,
                                     stored: item.track.metadata, fileTags: fileTags)
            // Nothing the file can take: the library keeps what it had too.
            guard tags.file != ConversionMetadata() else { continue }

            do {
                if try write(url, tags.file) { outcome.droppedArtwork += 1 }
            } catch {
                outcome.failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                continue
            }
            outcome.written.append(Written(track: item.track, library: tags.library))
            let lost = MetadataEditorService.unstorableFields(of: tags.file, in: url)
            if !lost.isEmpty {
                unstorable.formUnion(lost)
                outcome.unstorableFiles += 1
            }
        }
        outcome.unstorableFields = unstorable.sorted()
        return outcome
    }
}
