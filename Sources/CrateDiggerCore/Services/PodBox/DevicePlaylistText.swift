import Foundation

/// What the app says about playlists written to, or read from, a player.
public enum DevicePlaylistText {
    /// One line for a session that wrote playlists. nil when it changed
    /// nothing and nothing failed.
    public static func summary(plan: DevicePlaylistPlan, written: Int, removed: Int, failed: Int) -> String? {
        var parts: [String] = []
        if written > 0 { parts.append("\(DevicePlayText.amount(written, "playlist")) written") }
        if removed > 0 { parts.append("\(DevicePlayText.amount(removed, "playlist")) removed") }
        if failed > 0 { parts.append("\(DevicePlayText.amount(failed, "playlist")) failed, and the log says why") }
        guard !parts.isEmpty else { return nil }
        let missing = plan.missing.values.reduce(0, +)
        return parts.joined(separator: ", ") + "."
            + (missing > 0 ? " \(DevicePlayText.amount(missing, "track")) left out, not on the device." : "")
    }

    /// Everything a press of Write Playlists Now has to explain, list by list.
    public static func notes(_ plan: DevicePlaylistPlan) -> [String] {
        func names(_ lists: [KeptPlaylist]) -> String {
            lists.map { "“\($0.name)”" }.sorted().joined(separator: ", ")
        }
        var notes: [String] = []
        if !plan.empty.isEmpty {
            notes.append("None of the tracks in \(names(plan.empty)) are on the device. Send them first.")
        }
        if !plan.notFound.isEmpty {
            notes.append("\(names(plan.notFound)) could not be found in the library, so what is on the device was left as it is.")
        }
        if !plan.changedOnDevice.isEmpty {
            notes.append("Changed on the device since CrateDigger wrote it, so left alone: \(plan.changedOnDevice.joined(separator: ", ")).")
        }
        if !plan.overLimit.isEmpty {
            notes.append("\(names(Array(plan.overLimit.keys))) holds more tracks than the player loads of one playlist, so the last ones will not play.")
        }
        return notes
    }

    /// The alert after Import to Library.
    public static func imported(name: String, found: Int, unmatched: [String]) -> (title: String, message: String) {
        guard found > 0 else {
            return ("Nothing imported", "No track in “\(name)” was found in your library, so no playlist was made. "
                + "If you have sent or removed music outside CrateDigger, rescan the device and try again.")
        }
        guard !unmatched.isEmpty else {
            return ("Playlist imported", "“\(name)” is in your playlists, with \(DevicePlayText.amount(found, "track")).")
        }
        let listed = unmatched.prefix(5).map { "• " + ($0 as NSString).lastPathComponent }
            + (unmatched.count > 5 ? ["• and \(unmatched.count - 5) more"] : [])
        return ("Playlist imported", "“\(name)” is in your playlists, with \(found) of its \(found + unmatched.count) tracks. "
            + "No single track in your library matches:\n" + listed.joined(separator: "\n"))
    }
}
