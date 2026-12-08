import Foundation

/// One row of the sidebar's crate list: an ordinary crate or a smart one.
public enum SidebarCrateEntry: Sendable, Equatable, Hashable, Identifiable {
    case crate(String)
    case smart(String)

    public var name: String {
        switch self {
        case .crate(let name), .smart(let name): return name
        }
    }

    public var isSmart: Bool {
        if case .smart = self { return true }
        return false
    }

    /// The two kinds cannot share a name, but the id says which anyway.
    public var id: String {
        switch self {
        case .crate(let name): return "crate:\(name)"
        case .smart(let name): return "smart:\(name)"
        }
    }
}

/// What the sidebar and the editor say about smart crates: the order of the
/// rows and the wording of a count.
public enum SmartCrateSidebar {

    /// Crates and smart crates as one list.
    ///
    /// Ordinary crates keep the order they are given in, which is the owner's
    /// own (dragged) order, alphabetical until they drag one. Each smart crate
    /// goes in front of the first crate whose name sorts after it, so with
    /// crates in alphabetical order the whole list is alphabetical, and a
    /// dragged order is never disturbed. Names compare case-insensitively.
    public static func entries(crates: [String], smartCrates: [String]) -> [SidebarCrateEntry] {
        let smart = smartCrates.sorted(by: precedes)
        var result: [SidebarCrateEntry] = []
        result.reserveCapacity(crates.count + smart.count)
        var next = 0
        for crate in crates {
            while next < smart.count, precedes(smart[next], crate) {
                result.append(.smart(smart[next]))
                next += 1
            }
            result.append(.crate(crate))
        }
        result.append(contentsOf: smart[next...].map(SidebarCrateEntry.smart))
        return result
    }

    private static func precedes(_ a: String, _ b: String) -> Bool {
        a.localizedCaseInsensitiveCompare(b) == .orderedAscending
    }

    // MARK: - Counts in words

    /// "412 tracks", or "38 albums · 412 tracks" for an album crate.
    public static func readout(_ summary: SmartCrateSummary, scope: SmartCrate.Scope) -> String {
        let tracks = counted(summary.tracks, "track")
        guard scope == .albums, let albums = summary.albums else { return tracks }
        return "\(counted(albums, "album")) · \(tracks)"
    }

    /// The editor's line under the rules: what the crate would hold if saved
    /// now, or why it holds nothing yet. `summary` is the count of
    /// `crate.finished`, nil while it is being worked out.
    public static func editorReadout(for crate: SmartCrate, summary: SmartCrateSummary?) -> String {
        guard !crate.rules.isEmpty else {
            return crate.limit == nil
                ? "Add a rule to start."
                : "Add a rule to start. A limit narrows what the rules match, and matches nothing alone."
        }
        guard canSave(crate) else { return "Finish a rule to see what it matches." }
        guard let summary else { return "Counting…" }
        let unfinished = crate.unfinishedRuleCount
        guard unfinished > 0 else { return readout(summary, scope: crate.scope) }
        return "\(readout(summary, scope: crate.scope)) · \(counted(unfinished, "unfinished rule")) left out"
    }

    private static func counted(_ count: Int, _ noun: String) -> String {
        "\(count.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))) \(noun)\(count == 1 ? "" : "s")"
    }

    // MARK: - Saving

    /// Whether the editor's Save key is live: at least one rule the evaluator
    /// can ask. The name is checked apart (`SmartCrateNameValidator`).
    public static func canSave(_ crate: SmartCrate) -> Bool {
        crate.rules.contains(where: \.isValid)
    }
}
