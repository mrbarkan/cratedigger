import Foundation

/// What syncs have copied to one device for its ticks. Only a file listed here
/// may ever be removed by a sync, so everything that can go wrong with this
/// (lost, damaged, out of date) means fewer removals, never more.
public struct DeviceKeepMemory: Codable, Equatable, Sendable {
    public struct Covered: Codable, Equatable, Sendable {
        /// The library track the ticks wanted it for (`ListeningStore.key(for:)`);
        /// follows the file when it moves.
        public internal(set) var libraryPath: String
        /// The journal session that wrote the file. A file written there
        /// since is another file, which the ticks have not covered yet.
        public let sentIn: UUID

        public init(libraryPath: String, sentIn: UUID) {
            self.libraryPath = libraryPath
            self.sentIn = sentIn
        }
    }

    /// By device key (`DeviceWritePolicy.key(forRelativePath:)`).
    public var covered: [String: Covered]
    /// How many tracks each ticked source had, by `DeviceKeepSource.memoryKey`.
    var sources: [String: Int]

    public init(covered: [String: Covered] = [:]) {
        self.covered = covered
        sources = [:]
    }

    /// Follows library files that moved. All at once, so a swap reads right.
    mutating func repoint(_ moves: [String: String]) -> Bool {
        var changed = false
        for (key, file) in covered {
            guard let new = moves[file.libraryPath], new != file.libraryPath else { continue }
            covered[key]?.libraryPath = new
            changed = true
        }
        return changed
    }

    /// Lets go of files the owner has sent by hand: by the library track
    /// they were copied for, or by the file itself.
    mutating func release(libraryPaths: Set<String>, keys: Set<String>) -> Bool {
        let kept = covered.filter { !keys.contains($0.key) && !libraryPaths.contains($0.value.libraryPath) }
        defer { covered = kept }
        return kept.count != covered.count
    }

    /// Follows a list the library renamed, so one that is emptied afterwards
    /// is still known to have had tracks.
    mutating func follow(_ old: DeviceKeepSource, renamedTo new: DeviceKeepSource) -> Bool {
        guard old.memoryKey != new.memoryKey, let count = sources.removeValue(forKey: old.memoryKey) else { return false }
        sources[new.memoryKey] = max(count, sources[new.memoryKey] ?? 0)
        return true
    }
}

public enum DeviceKeepMemoryError: LocalizedError, Equatable {
    case newerVersion

    public var errorDescription: String? {
        "A newer version of CrateDigger keeps this device in sync, so this one did not change what it remembers. "
            + "Update CrateDigger to go on."
    }
}

/// `DeviceKeepMemory` on disk, one file for each volume of each profile:
/// `<AppSupport>/CrateDigger/DeviceKeep/<profileID>/<volumeUUID>.json`, beside
/// the device's journal and never on the device.
public struct DeviceKeepMemoryStore {
    public enum Reading: Equatable, Sendable {
        /// Empty when nothing was ever saved.
        case memory(DeviceKeepMemory)
        /// There, and not readable. The next save starts it afresh.
        case damaged
        /// Written by a newer version. Never saved over.
        case newer
    }

    private struct Header: Decodable {
        let version: Int
    }

    private struct File: Codable {
        let version: Int
        let volumeUUID: String
        let memory: DeviceKeepMemory
    }

    private static let version = 1
    /// Files move on one queue while a sync saves on another.
    private static let lock = NSLock()

    private let directory: URL
    private let fileManager: FileManager

    public init(directory: URL? = nil, fileManager: FileManager = .default) {
        self.directory = directory ?? DeviceWriteJournal.defaultDirectory
            .deletingLastPathComponent().appendingPathComponent("DeviceKeep", isDirectory: true)
        self.fileManager = fileManager
    }

    public func read(profileID: UUID, volumeUUID: String) -> Reading {
        read(url(profileID, volumeUUID), volumeUUID: volumeUUID)
    }

    /// Written whole or not at all. Throws `.newerVersion` rather than
    /// replace the file of a newer build.
    public func save(_ memory: DeviceKeepMemory, profileID: UUID, volumeUUID: String) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let url = url(profileID, volumeUUID)
        let saved = read(url, volumeUUID: volumeUUID)
        if saved == .newer { throw DeviceKeepMemoryError.newerVersion }
        if saved == .memory(memory) { return }
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(memory, volumeUUID: volumeUUID, to: url)
    }

    /// Follows library files to their new paths on every device, connected or
    /// not: `ListeningStore.key` paths, old to new. A file that cannot be
    /// rewritten keeps paths that name no track, and nothing it lists is removed.
    public func repoint(_ moves: [String: String]) {
        update(in: profileFolders()) { $0.repoint(moves) }
    }

    /// Follows a renamed list on the devices of one profile.
    public func follow(_ old: DeviceKeepSource, renamedTo new: DeviceKeepSource, profileID: UUID) {
        update(in: [folder(profileID)]) { $0.follow(old, renamedTo: new) }
    }

    /// The owner sent these tracks by hand, or asked to and they were already
    /// there: no sync removes them from that profile's devices any more.
    /// `keys` are device keys of the files that stand for them there.
    public func release(libraryPaths: Set<String>, keys: Set<String>, profileID: UUID) {
        update(in: [folder(profileID)]) { $0.release(libraryPaths: libraryPaths, keys: keys) }
    }

    /// The same for tracks the owner is sending, from their review.
    public func release(_ tracks: [LoadedTrack], comparedIn review: DeviceTransferReview, profileID: UUID) {
        let paths = Set(tracks.map { ListeningStore.key(for: $0.track.fileURL) })
        guard !paths.isEmpty else { return }
        let there = review.albums.flatMap(\.paired).filter { paths.contains(ListeningStore.key(for: $0.sent.track.fileURL)) }
        let keys = there.compactMap { pair in
            review.mountedRoot.flatMap { DeviceMusicListing.relativePath(of: pair.device.track.fileURL, under: $0) }
                .map(DeviceWritePolicy.key(forRelativePath:))
        }
        release(libraryPaths: paths, keys: Set(keys), profileID: profileID)
    }

    // MARK: - Private

    private func update(in folders: [URL], _ change: (inout DeviceKeepMemory) -> Bool) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        for folder in folders {
            for name in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".json") {
                let url = folder.appendingPathComponent(name)
                let volume = String(name.dropLast(".json".count))
                guard case .memory(var memory) = read(url, volumeUUID: volume), change(&memory) else { continue }
                do {
                    try write(memory, volumeUUID: volume, to: url)
                } catch {
                    AppLog.library.error("What a device keeps could not follow a change in the library: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func read(_ url: URL, volumeUUID: String) -> Reading {
        guard fileManager.fileExists(atPath: url.path) else { return .memory(DeviceKeepMemory()) }
        let decoder = JSONDecoder()
        guard let data = try? Data(contentsOf: url), let header = try? decoder.decode(Header.self, from: data)
        else { return .damaged }
        guard header.version <= Self.version else { return .newer }
        guard let file = try? decoder.decode(File.self, from: data),
              Self.fileName(file.volumeUUID) == Self.fileName(volumeUUID)
        else { return .damaged }
        return .memory(file.memory)
    }

    private func write(_ memory: DeviceKeepMemory, volumeUUID: String, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(File(version: Self.version, volumeUUID: volumeUUID, memory: memory))
        try data.write(to: url, options: .atomic)
    }

    private func profileFolders() -> [URL] {
        ((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { UUID(uuidString: $0) != nil }
            .map { directory.appendingPathComponent($0, isDirectory: true) }
    }

    private func folder(_ profileID: UUID) -> URL {
        directory.appendingPathComponent(profileID.uuidString, isDirectory: true)
    }

    private func url(_ profileID: UUID, _ volumeUUID: String) -> URL {
        folder(profileID).appendingPathComponent(Self.fileName(volumeUUID) + ".json")
    }

    private static func fileName(_ volumeUUID: String) -> String {
        String(volumeUUID.uppercased().map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }
}
