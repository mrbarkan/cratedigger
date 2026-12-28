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

    /// The one of `names`, the library's lists of its kind, that it stands for:
    /// the one spelled the same, else one that differs only in letter case.
    public func match(among names: [String]) -> String? {
        names.first { $0 == name } ?? names.first { Self.fold($0) == Self.fold(name) }
    }

    /// Two names that are the same list. The disk holds one crate file for both.
    static func fold(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }

    /// `list` after the library renamed one of its lists. Without this the
    /// old name is no longer found and its file stays on the device as it is.
    /// `names`: the library's lists of that kind, before or after the rename.
    public static func renaming(_ list: [KeptPlaylist], _ kind: Kind, from: String, to: String,
                                among names: [String] = []) -> [KeptPlaylist] {
        list.map { tick in
            // It may be spelled in another case, and stands for this list only
            // when no other is closer to it.
            tick.kind == kind && tick.match(among: names + [from]) == from ? KeptPlaylist(kind: kind, name: to) : tick
        }
    }
}
