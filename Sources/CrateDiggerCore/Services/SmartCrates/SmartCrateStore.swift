import Foundation

/// Smart crates on disk: one `<name>.cdsmart` file per crate, in the crates
/// index folder beside the `.cdcrate` membership lists, so Move Index and the
/// offline library copy carry them (`LibraryIndexFiles`).
///
/// The file carries rules and nothing else. No track data means it is small,
/// it diffs, and it means something on someone else's library, which a
/// membership list does not.
///
/// The file's name is the crate's name. The `name` inside the file is there
/// for a reader; when the two disagree (a file renamed in Finder) the file's
/// name wins, so a save always lands on the file the crate was read from.
public struct SmartCrateStore: Sendable {
    public static let fileExtension = "cdsmart"

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// What a folder holds: the crates that read, and the files that did not.
    public struct Listing: Sendable, Equatable {
        /// By name, ordered as the sidebar orders names.
        public let crates: [SmartCrate]
        /// `.cdsmart` files that could not be read or parsed, including one
        /// written by a newer build with a field this one does not know. They
        /// are left exactly as they are.
        public let unreadable: [URL]

        /// Every name a file here already holds, readable or not. A new smart
        /// crate must avoid all of them, or saving it would overwrite a file
        /// this build could not read.
        public var takenNames: [String] {
            crates.map(\.name) + unreadable.map { $0.deletingPathExtension().lastPathComponent }
        }
    }

    public enum StoreError: Error, Equatable {
        /// The name already belongs to another smart crate file: a rename's
        /// new name, or a new crate's.
        case nameTaken(String)
    }

    public func url(for name: String) -> URL {
        directory.appendingPathComponent("\(name).\(Self.fileExtension)")
    }

    /// Every smart crate in the folder. One file that does not parse is
    /// reported and skipped: a hand-broken crate must not cost the rest.
    public func list() -> Listing {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []

        var crates: [SmartCrate] = []
        var unreadable: [URL] = []
        for url in entries where url.pathExtension.lowercased() == Self.fileExtension {
            if let crate = try? read(url) {
                crates.append(crate)
            } else {
                unreadable.append(url)
            }
        }
        crates.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        unreadable.sort { $0.lastPathComponent < $1.lastPathComponent }
        return Listing(crates: crates, unreadable: unreadable)
    }

    /// The readable crates alone.
    public func all() -> [SmartCrate] {
        list().crates
    }

    /// Nil when there is no such file or it does not parse.
    public func load(name: String) -> SmartCrate? {
        try? read(url(for: name))
    }

    /// Keys sorted and the JSON pretty-printed, so the file stays hand-editable
    /// and diffs cleanly. Written whole to a temporary file and moved into
    /// place.
    ///
    /// `asNew` is for a crate that has no file yet: it throws
    /// `StoreError.nameTaken` when a file of that name is there at save time,
    /// where a plain save would replace it. The list the name was checked
    /// against can be stale, on a folder two Macs share.
    public func save(_ crate: SmartCrate, asNew: Bool = false) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if asNew, FileManager.default.fileExists(atPath: url(for: crate.name).path) {
            throw StoreError.nameTaken(crate.name)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(crate).write(to: url(for: crate.name), options: .atomic)
    }

    /// Safe when there is nothing there: deleting a crate twice is a normal
    /// consequence of an undo and a retry. Removes the file outright; a caller
    /// that wants the Trash moves `url(for:)` there itself.
    public func delete(name: String) throws {
        let target = url(for: name)
        guard FileManager.default.fileExists(atPath: target.path) else { return }
        try FileManager.default.removeItem(at: target)
    }

    /// Moves the crate's file to the new name and rewrites the name inside it.
    /// A change of letter case alone is a rename like any other. Throws
    /// `StoreError.nameTaken` when another smart crate file holds the name,
    /// leaving both files as they were.
    public func rename(from oldName: String, to newName: String) throws {
        guard oldName != newName else { return }
        guard var crate = try? read(url(for: oldName)) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let fileManager = FileManager.default
        let source = url(for: oldName)
        let destination = url(for: newName)
        if oldName.compare(newName, options: .caseInsensitive) == .orderedSame {
            // The same file on a case-insensitive volume: go by way of a
            // name nothing else has, or the move is a no-op.
            let hop = directory.appendingPathComponent(".rename-\(UUID().uuidString).\(Self.fileExtension)")
            try fileManager.moveItem(at: source, to: hop)
            do {
                try fileManager.moveItem(at: hop, to: destination)
            } catch {
                try? fileManager.moveItem(at: hop, to: source)
                throw error
            }
        } else {
            guard !fileManager.fileExists(atPath: destination.path) else {
                throw StoreError.nameTaken(newName)
            }
            try fileManager.moveItem(at: source, to: destination)
        }
        crate.name = newName
        try save(crate)
    }

    private func read(_ url: URL) throws -> SmartCrate {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var crate = try decoder.decode(SmartCrate.self, from: Data(contentsOf: url))
        crate.name = url.deletingPathExtension().lastPathComponent
        return crate
    }
}
