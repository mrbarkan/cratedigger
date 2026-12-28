import Foundation

/// One line of the Import Plays preview.
public struct DevicePlayRow: Identifiable, Hashable, Sendable {
    /// `DevicePlayLedger.key(for:)`.
    public let id: String
    public let title: String
    /// Artist and album, or the folder of a file nothing was found for.
    public let detail: String
    /// nil when the player's clock was not set.
    public let date: Date?
    /// "0:28 of 4:51".
    public let heard: String
    public let isPlay: Bool

    /// The plays and skips Import would count, newest first.
    public static func counted(in plan: DevicePlayImportPlan) -> [DevicePlayRow] {
        plan.items.reversed().map { item in
            let track = item.track.track
            return DevicePlayRow(id: item.key, title: track.title,
                                 detail: [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "),
                                 date: item.date, heard: heard(item.entry), isPlay: item.isPlay)
        }
    }

    /// Lines left out (`plan.unmatched`, `plan.ambiguous`), newest first, by file.
    public static func leftOut(_ entries: [PlayLogEntry], timeZone: TimeZone = .current,
                               now: Date = Date()) -> [DevicePlayRow] {
        entries.reversed().map { entry in
            let path = entry.path as NSString
            return DevicePlayRow(
                id: DevicePlayLedger.key(for: entry), title: path.lastPathComponent,
                detail: path.deletingLastPathComponent,
                date: PlayerClock.date(localEpoch: entry.timestamp, timeZone: timeZone, now: now), heard: heard(entry),
                isPlay: PlayThreshold.isPlayed(elapsed: Double(entry.elapsedMS) / 1000,
                                               duration: Double(entry.lengthMS) / 1000))
        }
    }

    private static func heard(_ entry: PlayLogEntry) -> String {
        func clock(_ milliseconds: Int) -> String {
            let seconds = milliseconds / 1000
            return seconds < 3600 ? String(format: "%d:%02d", seconds / 60, seconds % 60)
                : String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return "\(clock(entry.elapsedMS)) of \(clock(entry.lengthMS))"
    }
}

/// What the app says about plays on, or from, a player.
public enum DevicePlayText {
    /// "38 plays and 9 skips"; a kind there is none of is left out.
    public static func counts(plays: Int, skips: Int) -> String {
        if plays == 0, skips > 0 { return amount(skips, "skip") }
        return amount(plays, "play") + (skips > 0 ? " and " + amount(skips, "skip") : "")
    }

    /// The preview's first line.
    public static func summary(_ plan: DevicePlayImportPlan) -> String {
        let left = plan.unmatched.count + plan.ambiguous.count
        let first = plan.items.isEmpty ? "Nothing to import"
            : "\(counts(plays: plan.playCount, skips: plan.skipCount)) for \(amount(plan.trackCount, "track"))"
        return first + (left > 0 ? "; \(left) could not be matched." : ".")
    }

    /// What else was in the log, for the preview's foot. Empty when nothing was.
    public static func notes(_ plan: DevicePlayImportPlan) -> [String] {
        var notes: [String] = []
        if plan.alreadyImported > 0 { notes.append("\(plan.alreadyImported) already imported.") }
        if plan.notCounted > 0 {
            notes.append("\(plan.notCounted) neither a play nor a skip: too short, or of unknown length.")
        }
        if plan.items.contains(where: { $0.date == nil }) {
            notes.append("Plays with no date were logged before the iPod's clock was set. They count, but in no month.")
        }
        if plan.malformed > 0 {
            notes.append("\(amount(plan.malformed, "line")) of the play log could not be read.")
        }
        if !plan.unreadFiles.isEmpty {
            notes.append("Not read to the end, because too large: \(plan.unreadFiles.joined(separator: ", ")).")
        }
        return notes
    }

    /// "38 NEW PLAYS", for the DEVICES screen. nil when there are none.
    public static func notice(newPlays: Int) -> String? {
        newPlays > 0 ? amount(newPlays, "new play").uppercased() : nil
    }

    /// The alert after the preview's Import. `moved`: plays left out by
    /// `leavingOutMovedTracks`.
    public static func imported(_ batch: DevicePlayBatch?, from device: String,
                                moved: Int) -> (title: String, message: String) {
        let left = moved == 0 ? "" : " \(amount(moved, "line")) of the play log "
            + (moved == 1 ? "was left out, because its file" : "were left out, because their files")
            + " moved or left your library while the preview was open. Choose Import Plays… again to count "
            + (moved == 1 ? "it." : "them.")
        guard let batch else {
            return moved == 0
                ? ("Plays imported", "These plays were already in your listening history, so nothing changed.")
                : ("No plays were imported", String(left.dropFirst()))
        }
        return ("Plays imported", "Your listening history now has "
            + "\(counts(plays: batch.playCount, skips: batch.skipCount)) from \(device). Undo Last Import… in the device's menu takes them back." + left)
    }

    /// The summary's line after a SYNC brought plays back. nil when it brought none.
    public static func synced(_ batch: DevicePlayBatch?, plan: DevicePlayImportPlan) -> String? {
        guard let batch else { return nil }
        let left = plan.unmatched.count + plan.ambiguous.count
        return "Brought back \(counts(plays: batch.playCount, skips: batch.skipCount))."
            + (left > 0 ? " \(left) could not be matched; Import Plays… lists them." : "")
    }

    static func amount(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }
}
