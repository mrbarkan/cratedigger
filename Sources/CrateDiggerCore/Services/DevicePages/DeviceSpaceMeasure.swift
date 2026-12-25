import Foundation

/// How big a device is and how much of it is free: read at once, unlike
/// `DeviceSpaceUse`, which asks the size of every file.
public struct DeviceRoom: Equatable, Sendable {
    public var total, free: Int64

    public init(total: Int64, free: Int64) {
        self.total = total
        self.free = free
    }

    /// nil when the volume does not say, or is gone. Off the main actor: a
    /// device that hangs does not answer.
    public static func read(volumeRoot: URL) -> DeviceRoom? {
        // A URL remembers what it was told, so this one is new.
        let root = URL(fileURLWithPath: volumeRoot.path, isDirectory: true)
        guard let total = (try? root.resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity,
              let free = root.volumeFreeBytes else { return nil }
        return DeviceRoom(total: Int64(total), free: free)
    }
}

/// When a device's space is measured by kind again.
public enum DeviceSpaceMeasure {
    /// `lastFree`: the free space at the last measure, nil when there was none.
    public static func isDue(lastFree: Int64?, freeNow: Int64, isBusy: Bool, isHeld: Bool) -> Bool {
        !isBusy && !isHeld && lastFree != freeNow
    }
}

/// The parts of the space bar, from left to right. They add up to the disk.
public struct DeviceSpaceParts: Equatable, Sendable {
    public enum Kind: Sendable {
        case music, spokenWord, videos, other
        /// Everything in use, before it was measured by kind.
        case used
        /// What came since the last measure.
        case notCounted
        case free

        public var title: String {
            switch self {
            case .music: return "Music"
            case .spokenWord: return "Spoken word"
            case .videos: return "Videos"
            case .other: return "Other"
            case .used: return "Used"
            case .notCounted: return "Not counted yet"
            case .free: return "Free"
            }
        }
    }

    public struct Part: Identifiable, Equatable, Sendable {
        public let kind: Kind
        public let bytes: Int64
        public var id: Kind { kind }
    }

    public let total: Int64
    /// `free` is always there and last.
    public let parts: [Part]

    /// `room`: as it is now, nil when that is not known. `measured`: the last
    /// measure. nil when nothing is known.
    public init?(room: DeviceRoom?, measured: DeviceSpaceUse?) {
        guard let room = room ?? measured.map({ DeviceRoom(total: $0.total, free: $0.free) }), room.total > 0 else { return nil }
        let used = max(0, room.total - room.free)
        var kinds: [Part] = []
        if let measured {
            kinds = [Part(kind: .music, bytes: measured.music), Part(kind: .spokenWord, bytes: measured.spokenWord),
                     Part(kind: .videos, bytes: measured.video), Part(kind: .other, bytes: measured.other)]
        }
        let known = kinds.reduce(0) { $0 + $1.bytes }
        if kinds.isEmpty || known > used {
            // Something went since the measure, and there is no telling what.
            kinds = [Part(kind: .used, bytes: used)]
        } else {
            kinds.append(Part(kind: .notCounted, bytes: used - known))
        }
        total = room.total
        parts = kinds.filter { $0.bytes > 0 } + [Part(kind: .free, bytes: room.free)]
    }
}
