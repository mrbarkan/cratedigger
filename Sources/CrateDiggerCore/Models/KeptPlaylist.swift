import Foundation

/// One list the owner ticked to have on a device, by what it is and its name
/// (a playlist and a crate may share one).
public struct KeptPlaylist: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case playlist, crate, smartCrate
    }

    public let kind: Kind
    public let name: String

    public init(kind: Kind, name: String) {
        self.kind = kind
        self.name = name
    }

    /// `list` after the library renamed one of its lists. Without this the
    /// old name is no longer found and its file stays on the device as it is.
    public static func renaming(_ list: [KeptPlaylist], _ kind: Kind, from: String, to: String) -> [KeptPlaylist] {
        list.map { $0.kind == kind && $0.name == from ? KeptPlaylist(kind: kind, name: to) : $0 }
    }
}
