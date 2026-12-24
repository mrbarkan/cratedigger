import Foundation

/// The rows of "Keep on this iPod": everything that can be ticked, in groups,
/// narrowed by what is typed in the filter.
public struct DeviceKeepChoices: Equatable, Sendable {
    public struct Group: Equatable, Sendable, Identifiable {
        public let title: String
        public let sources: [DeviceKeepSource]
        public var id: String { title }
    }

    public let groups: [Group]

    /// `artists` nil: they are still being read, so a ticked one is not said
    /// to be missing.
    public init(playlists: [String], crates: [String], smartCrates: [String], artists: [String]?,
                rules: DeviceKeepRules, filter: String = "") {
        func lists(_ kind: KeptPlaylist.Kind, _ names: [String]) -> [DeviceKeepSource] {
            names.map { .list(KeptPlaylist(kind: kind, name: $0)) }
        }
        let known = [
            Group(title: "Playlists", sources: lists(.playlist, playlists)),
            Group(title: "Crates", sources: lists(.crate, crates)),
            Group(title: "Smart crates", sources: lists(.smartCrate, smartCrates)),
            Group(title: "Artists", sources: (artists ?? []).map(DeviceKeepSource.artist)),
        ]
        // By the same key the sync's memory uses, so a crate whose name only
        // changed its case is not called missing.
        let keys = Set(known.flatMap(\.sources).map(\.memoryKey))
        let gone = rules.sources.filter { source in
            if case .artist = source, artists == nil { return false }
            return !keys.contains(source.memoryKey)
        }
        let wanted = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        // Still ticked, so they come first and can be unticked.
        groups = ([Group(title: "Not in the library", sources: gone)] + known).compactMap { group in
            let sources = wanted.isEmpty ? group.sources
                : group.sources.filter { $0.name.localizedStandardContains(wanted) }
            return sources.isEmpty ? nil : Group(title: group.title, sources: sources)
        }
    }
}

public extension PodBoxPreferences {
    func keeps(_ source: DeviceKeepSource) -> Bool {
        switch source {
        case .list(let list): return keptPlaylists.contains(list)
        case .artist(let name): return keptArtists.contains(name)
        }
    }

    mutating func setKeeps(_ source: DeviceKeepSource, _ isKept: Bool) {
        switch source {
        case .list(let list):
            keptPlaylists.removeAll { $0 == list }
            if isKept { keptPlaylists.append(list) }
        case .artist(let name):
            keptArtists.removeAll { $0 == name }
            if isKept { keptArtists.append(name) }
        }
    }
}
