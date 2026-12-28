import Foundation

/// The rows of "Keep on this iPod": everything that can be ticked, in groups,
/// narrowed by what is typed in the filter.
public struct DeviceKeepChoices: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public let source: DeviceKeepSource
        /// The ticks that stand for it: none, itself, or one saved with other
        /// capital letters. Unticking takes them all away.
        public let ticks: [DeviceKeepSource]
        /// nil when not known.
        public let songs: Int?
        public var id: DeviceKeepSource { source }
        public var isTicked: Bool { !ticks.isEmpty }
    }

    public struct Group: Equatable, Sendable, Identifiable {
        public let title: String
        public let rows: [Row]
        public var id: String { title }
        public var sources: [DeviceKeepSource] { rows.map(\.source) }

        /// Rows in two columns: down the left one, then down the right one.
        public struct Block: Equatable, Sendable, Identifiable {
            public let left, right: [Row]
            public var id: DeviceKeepSource { left[0].id }
        }

        /// `rows` over the full width, a block at a time, so that only those on
        /// screen have to be drawn.
        public var blocks: [Block] {
            stride(from: 0, to: rows.count, by: 2 * Self.blockHeight).map { start in
                let block = rows[start..<min(start + 2 * Self.blockHeight, rows.count)]
                let left = (block.count + 1) / 2
                return Block(left: Array(block.prefix(left)), right: Array(block.dropFirst(left)))
            }
        }

        /// Rows in each column of a block: few enough to be seen together.
        private static let blockHeight = 12
    }

    public let groups: [Group]
    /// The kinds of lists, in order, in two columns of about the same height.
    /// Both are empty when there is only one kind.
    public let columns: [[Group]]
    /// Over the full width, under `columns`: the only kind of list, and the artists.
    public let wide: [Group]
    /// Whatever the filter leaves out counts too.
    public let tickedCount: Int
    /// Why there are no rows. nil when there are.
    public let emptyLine: String?
    /// There would be rows if unticked ones were shown too.
    public let canShowAll: Bool

    /// `artists` nil: they are still being read, so a ticked one is not said
    /// to be missing. `songs`: how many each has, as far as that is known.
    public init(playlists: [String], crates: [String], smartCrates: [String], artists: [String]?,
                rules: DeviceKeepRules, filter: String = "", onlyTicked: Bool = false,
                songs: [DeviceKeepSource: Int] = [:], isLibraryConnected: Bool = true) {
        func lists(_ kind: KeptPlaylist.Kind, _ names: [String]) -> [DeviceKeepSource] {
            names.map { .list(KeptPlaylist(kind: kind, name: $0)) }
        }
        func isArtist(_ source: DeviceKeepSource) -> Bool {
            if case .artist = source { return true }
            return false
        }
        let ticked = rules.sources
        let known: [(title: String, sources: [DeviceKeepSource])] = [
            ("Playlists", lists(.playlist, playlists)),
            ("Crates", lists(.crate, crates)),
            ("Smart crates", lists(.smartCrate, smartCrates)),
            ("Artists", artists?.map(DeviceKeepSource.artist) ?? ticked.filter(isArtist)),
        ]

        // A tick names its row to the letter, or by the key the sync goes by,
        // so a crate whose name only changed its case is not called missing.
        let all = known.flatMap(\.sources)
        let names = Set(all)
        let loose = ticked.filter { !names.contains($0) }
        var ticks = Dictionary(uniqueKeysWithValues: ticked.filter(names.contains).map { ($0, [$0]) })
        var gone: [DeviceKeepSource] = []
        if !loose.isEmpty {
            let rows = Dictionary(all.map { ($0.memoryKey, $0) }, uniquingKeysWith: { first, _ in first })
            for tick in loose {
                if let row = rows[tick.memoryKey] { ticks[row, default: []].append(tick) } else { gone.append(tick) }
            }
        }

        let wanted = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ source: DeviceKeepSource) -> Bool {
            wanted.isEmpty || source.name.localizedStandardContains(wanted)
        }
        func group(_ title: String, _ sources: [DeviceKeepSource], ticks: (DeviceKeepSource) -> [DeviceKeepSource]) -> Group? {
            let rows = sources.compactMap { source -> Row? in
                let row = Row(source: source, ticks: ticks(source), songs: songs[source])
                guard row.isTicked || !onlyTicked, matches(source) else { return nil }
                return row
            }
            return rows.isEmpty ? nil : Group(title: title, rows: rows)
        }
        // Still ticked, so they come first and can be unticked.
        let missing = isLibraryConnected ? "Not in the library" : "Not found while your library is away"
        let kinds = [group(missing, gone) { [$0] }] + known.map { group($0.title, $0.sources) { ticks[$0] ?? [] } }
        groups = kinds.compactMap { $0 }
        let lists = kinds.dropLast().compactMap { $0 }, others = kinds.suffix(1).compactMap { $0 }
        columns = lists.count > 1 ? Self.columns(lists) : [[], []]
        wide = lists.count > 1 ? others : lists + others
        canShowAll = onlyTicked && groups.isEmpty && all.contains { matches($0) }
        tickedCount = gone.count + ticks.count

        if !groups.isEmpty {
            emptyLine = nil
        } else if artists == nil {
            emptyLine = "Your artists are still being read."
        } else if !wanted.isEmpty {
            emptyLine = onlyTicked ? "Nothing ticked matches “\(wanted)”." : "Nothing matches “\(wanted)”."
        } else {
            emptyLine = onlyTicked ? "Nothing is ticked yet." : "No crates, playlists or artists yet."
        }
    }

    private static func columns(_ lists: [Group]) -> [[Group]] {
        // Each kind has a heading too, as high as two rows.
        func height(_ groups: ArraySlice<Group>) -> Int { groups.reduce(0) { $0 + $1.rows.count + 2 } }
        let split = (1..<lists.count).min { one, other in
            func taller(_ split: Int) -> Int { max(height(lists[..<split]), height(lists[split...])) }
            return taller(one) < taller(other)
        } ?? lists.count
        return [Array(lists[..<split]), Array(lists[split...])]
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

    /// As the row's tick is pressed. Nothing else that is ticked changes.
    mutating func setKeeps(_ row: DeviceKeepChoices.Row, _ isKept: Bool) {
        guard isKept != row.isTicked else { return }
        for source in isKept ? [row.source] : row.ticks { setKeeps(source, isKept) }
    }
}
