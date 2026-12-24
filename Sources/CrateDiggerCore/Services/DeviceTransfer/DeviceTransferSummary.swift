import Foundation

/// The line a device transfer ends with, shared by every path that writes to
/// a device: "120 files copied · 14 already there · 6 albums finished".
/// Tracks are counted for what was copied, already there or failed; albums
/// for what the review decided. Parts that are zero are left out.
public struct DeviceTransferSummary {
    public static func statusLine(
        copied: Int,
        alreadyThere: Int,
        gapAlbums: Int,
        replaced: Int,
        keptBoth: Int,
        leftAlone: Int,
        failed: Int,
        notSent: Int = 0
    ) -> String {
        var parts: [String] = []
        if copied > 0 { parts.append("\(copied) \(copied == 1 ? "file" : "files") copied") }
        if alreadyThere > 0 { parts.append("\(alreadyThere) already there") }
        if gapAlbums > 0 { parts.append("\(albums(gapAlbums)) finished") }
        if replaced > 0 { parts.append("\(albums(replaced)) replaced") }
        if keptBoth > 0 { parts.append("\(albums(keptBoth)) kept beside the old copy") }
        if leftAlone > 0 { parts.append("\(albums(leftAlone)) left alone") }
        if failed > 0 { parts.append("\(failed) failed") }
        if notSent > 0 { parts.append("\(notSent) not sent") }
        return parts.isEmpty ? "Nothing to send" : parts.joined(separator: " · ")
    }

    /// The line for a plan once it ran. An album only counts as finished,
    /// replaced or kept when none of its copies failed; its failures are in
    /// the failed count instead. A Replace whose old files a cancel kept is
    /// not counted as replaced. Copies a cancel stopped before they began are
    /// "not sent", not failures.
    public static func statusLine(for plan: DeviceTransferFilePlan, outcome: DeviceTransferExecutor.Outcome) -> String {
        let failedAlbums = Set(outcome.failed.map(\.copy.album))
        let notSent = notSentCount(outcome)
        func unfinishedAlbumCount(of kind: DeviceTransferFilePlan.Copy.Kind, also extra: Set<DeviceAlbumIdentity> = []) -> Int {
            Set(plan.copies.filter { $0.kind == kind }.map(\.album)).intersection(failedAlbums.union(extra)).count
        }
        return statusLine(
            copied: outcome.written.count,
            alreadyThere: plan.skippedPresent,
            gapAlbums: max(0, plan.gapAlbums - unfinishedAlbumCount(of: .gap)),
            replaced: max(0, plan.replacedAlbums
                - unfinishedAlbumCount(of: .replacement, also: Set(outcome.deletionsSkipped))),
            keptBoth: max(0, plan.keptBothAlbums - unfinishedAlbumCount(of: .keptBoth)),
            leftAlone: plan.leftAlone,
            failed: failedCount(for: plan, outcome: outcome) - notSent,
            notSent: notSent
        )
    }

    /// Copies that failed, tracks the plan left out (copy protected, or no
    /// destination), and old files a Replace could not remove.
    public static func failedCount(for plan: DeviceTransferFilePlan, outcome: DeviceTransferExecutor.Outcome) -> Int {
        outcome.failed.count + plan.unplanned.count + outcome.failedDeletions.count
    }

    /// Copies a cancel stopped before they began; `failedCount` holds them too.
    public static func notSentCount(_ outcome: DeviceTransferExecutor.Outcome) -> Int {
        outcome.failed.filter { $0.reason == DeviceTransferExecutor.cancelledReason }.count
    }

    private static func albums(_ count: Int) -> String {
        "\(count) \(count == 1 ? "album" : "albums")"
    }
}
