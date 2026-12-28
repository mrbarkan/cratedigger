import Foundation

/// What CrateDigger knows of the music on a device without reading it, for the
/// question before its music folder becomes another one. Paths and folders
/// start at the top of its disk.
public struct KnownDeviceMusic: Equatable, Sendable {
    /// The songs last seen on it; nil when there is no telling now which.
    public let songs: [String]?
    /// Its songs were read once, so there can be some.
    public let wasRead: Bool
    /// Those that its records say CrateDigger sent.
    public let sent: [String]

    public init(songs: [String]?, wasRead: Bool, sent: [String]) {
        self.songs = songs
        self.wasRead = wasRead
        self.sent = sent
    }

    /// Asked when the new folder leaves songs behind: Sync looks for music only
    /// in the music folder, so it takes them for missing. nil when every song
    /// known is in the new one too.
    public func question(from old: String, to new: String, deviceName: String) -> DeviceSetupChange.Question? {
        let oldKey = Self.key(old), newKey = Self.key(new)
        guard oldKey != newKey else { return nil }
        func isLeftBehind(_ path: String) -> Bool {
            let key = Self.key(path)
            return Self.isInside(key, oldKey) && !Self.isInside(key, newKey)
        }
        let count = songs?.filter(isLeftBehind).count ?? 0
        let mayHoldSome = songs == nil && wasRead && !Self.isInside(oldKey, newKey)
        guard count > 0 || mayHoldSome || sent.contains(where: isLeftBehind) else { return nil }

        let place = old.isEmpty ? "outside it" : "in \(old)"
        let stay = switch count {
        case 0: "The songs \(place) stay where they are"
        case 1: "The song \(place) stays where it is"
        default: "The \(count.formatted(.number.locale(Locale(identifier: "en_US")))) songs \(place) stay where they are"
        }
        return .init(title: "Change the music folder of \(deviceName)?",
                     message: "Sync looks only in the new folder. \(stay), and what you ticked is copied again, "
                        + "unless the new folder has it.",
                     key: "Change Folder")
    }

    private static func key(_ path: String) -> String { DeviceWritePolicy.key(forRelativePath: path) }

    /// The top of the disk holds everything.
    private static func isInside(_ key: String, _ folder: String) -> Bool {
        folder.isEmpty || key == folder || key.hasPrefix(folder + "/")
    }
}
