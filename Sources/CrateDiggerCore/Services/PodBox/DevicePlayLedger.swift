import CryptoKit
import Foundation

/// The plays and skips one import added, kept so it can be taken back.
public struct DevicePlayBatch: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable {
        /// `DevicePlayLedger.key(for:)`.
        public let key: String
        /// `ListeningStore.key(for:)`; follows the file when it moves.
        public internal(set) var libraryPath: String
        /// nil when the player's clock was not set.
        public let date: Date?
        /// The `playsByMonth` bucket the play went into.
        public let month: String?
        public let isPlay: Bool
        /// The track's `lastPlayed` before this play.
        public let previousLastPlayed: Date?
    }

    public let importedAt: Date
    /// In the order they were counted.
    public internal(set) var items: [Item]

    public var playCount: Int { items.filter(\.isPlay).count }
    public var skipCount: Int { items.count - playCount }
}

public enum DevicePlayLedgerError: LocalizedError, Equatable {
    /// The file is there and does not read. Importing anyway would count
    /// again every play it lists.
    case unreadable(path: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            return "CrateDigger can't read its list of the plays already imported, at \(path), so it has not "
                + "imported any: they could be counted twice. Restore that file from a backup, or update "
                + "CrateDigger if a newer version wrote it."
        }
    }
}

/// Which plays have already been brought back from the owner's players, saved
/// as `library.cddeviceplays` beside `library.cdplays`: the two describe one
/// history and have to travel together (`LibraryIndexFiles`).
///
/// A play is known by its whole log line, whichever player and whichever file
/// it was read from. The volume is not part of it on purpose: a new disk or
/// card in the same iPod, with the old files copied over, has a new UUID and
/// the same log, and must not count everything again. Two different plays
/// cannot share a line, which holds the second and two millisecond figures.
///
/// A value, read when an import, an undo or a repoint starts and saved when
/// it ends. Do not keep one: the next to save would undo the other's change.
public struct DevicePlayLedger: Sendable {
    public static let fileExtension = "cddeviceplays"
    /// Imports kept for undo, per volume.
    static let keptBatches = 5
    private static let version = 1

    private struct Device: Codable {
        var imported: Set<String> = []
        /// Oldest first.
        var batches: [DevicePlayBatch] = []

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            imported = Set(try container.decode([String].self, forKey: .imported))
            batches = try container.decode([DevicePlayBatch].self, forKey: .batches)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            // Sorted, so an unchanged ledger is the same bytes.
            try container.encode(imported.sorted(), forKey: .imported)
            try container.encode(batches, forKey: .batches)
        }

        enum CodingKeys: String, CodingKey { case imported, batches }
    }

    private struct File: Codable {
        let version: Int
        let devices: [String: Device]
    }

    public let fileURL: URL
    /// The file is there and could not be read: nothing may be imported.
    public let isUnreadable: Bool
    private var devices: [String: Device] = [:]

    public init(indexDirectory: URL, fileManager: FileManager = .default) {
        fileURL = indexDirectory.appendingPathComponent("library.\(Self.fileExtension)")
        guard fileManager.fileExists(atPath: fileURL.path) else {
            isUnreadable = false
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: fileURL), let file = try? decoder.decode(File.self, from: data),
              file.version <= Self.version
        else {
            isUnreadable = true
            return
        }
        isUnreadable = false
        devices = file.devices
    }

    /// The line's identity: half a SHA-256 of its text, enough to never meet
    /// another and a fifth of the size of the line.
    public static func key(for entry: PlayLogEntry) -> String {
        SHA256.hash(data: Data(entry.text.utf8)).prefix(16).hexString
    }

    /// Whether this play was imported, from any player.
    public func contains(_ key: String) -> Bool {
        devices.values.contains { $0.imported.contains(key) }
    }

    /// The import Undo would take back.
    public func lastBatch(volumeUUID: String) -> DevicePlayBatch? {
        devices[volumeUUID.uppercased()]?.batches.last
    }

    public mutating func record(batch: DevicePlayBatch, volumeUUID: String) {
        var device = devices[volumeUUID.uppercased()] ?? Device()
        device.imported.formUnion(batch.items.map(\.key))
        device.batches = Array((device.batches + [batch]).suffix(Self.keptBatches))
        devices[volumeUUID.uppercased()] = device
    }

    /// Forgets the last import, so its plays read as new again.
    public mutating func removeLastBatch(volumeUUID: String) -> DevicePlayBatch? {
        guard var device = devices[volumeUUID.uppercased()], let batch = device.batches.popLast() else { return nil }
        device.imported.subtract(batch.items.map(\.key))
        devices[volumeUUID.uppercased()] = device
        return batch
    }

    /// Follows files that moved, so an undo finds the tracks it counted.
    /// `moves` maps old `ListeningStore.key` paths to new ones. Returns
    /// whether anything changed and needs saving.
    public mutating func repoint(_ moves: [String: String]) -> Bool {
        var changed = false
        for (volume, var device) in devices {
            for batch in device.batches.indices {
                for item in device.batches[batch].items.indices {
                    let old = device.batches[batch].items[item].libraryPath
                    guard let new = moves[old], new != old else { continue }
                    device.batches[batch].items[item].libraryPath = new
                    changed = true
                }
            }
            devices[volume] = device
        }
        return changed
    }

    public func save() throws {
        if isUnreadable { throw DevicePlayLedgerError.unreadable(path: fileURL.path) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(File(version: Self.version, devices: devices))
        try data.write(to: fileURL, options: .atomic)
    }
}
