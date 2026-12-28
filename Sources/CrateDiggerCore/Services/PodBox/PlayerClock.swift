import Foundation

/// The player's idea of the time. It has no time zone: it writes its wall
/// clock as if that were UTC, so "22:25" on its screen is 22:25 UTC in the
/// log wherever it was.
public enum PlayerClock {
    /// No player this app talks to was played before this year; a clock that
    /// says so was never set (a flat battery puts it back to about 2000).
    static let firstYear = 2007
    /// How far ahead of the Mac a player may be and still be believed: a
    /// clock left in a time zone a day ahead, and a little.
    static let allowedLead: TimeInterval = 36 * 3600

    /// The moment the player's clock showed `localEpoch`, read in `timeZone`
    /// with that day's own offset. nil when the clock was not set.
    public static func date(localEpoch: Int, timeZone: TimeZone, now: Date) -> Date? {
        var wall = Calendar(identifier: .gregorian)
        wall.timeZone = .gmt
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone

        let parts = wall.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                        from: Date(timeIntervalSince1970: TimeInterval(localEpoch)))
        guard let year = parts.year, year >= firstYear, let date = local.date(from: parts),
              date <= now.addingTimeInterval(allowedLead)
        else { return nil }
        return date
    }
}
