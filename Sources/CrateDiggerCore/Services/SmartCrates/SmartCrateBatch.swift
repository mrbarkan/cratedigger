import Foundation

/// Every smart crate of a library evaluated in one go, sharing what is
/// expensive: the album grouping and the cover lookup are built once per
/// library and handed to each crate.
///
/// Pure and `Sendable` throughout, so the app runs it off the main actor.
public enum SmartCrateBatch {

    /// What depends on the track list alone. Kept by the caller for as long as
    /// the library does not change, and passed back in.
    public struct Grouping: Sendable {
        public let albums: SmartCrateAlbums
        public let coveredTrackIDs: Set<UUID>

        public init(tracks: [LoadedTrack]) {
            albums = SmartCrateAlbums(tracks: tracks)
            coveredTrackIDs = RuleContext.coveredTrackIDs(in: tracks, albums: albums)
        }

        public func describes(_ tracks: [LoadedTrack]) -> Bool {
            albums.describes(tracks)
        }
    }

    public struct Result: Sendable {
        /// By crate name.
        public let memberships: [String: SmartCrateMembership]
        /// The grouping used, for the caller to keep.
        public let grouping: Grouping
    }

    /// `grouping` is reused when it is for `tracks` and built otherwise.
    public static func evaluate(_ crates: [SmartCrate],
                                in tracks: [LoadedTrack],
                                statsByPath: [String: ListeningStats],
                                grouping: Grouping? = nil,
                                now: Date = Date(),
                                calendar: Calendar = .current) -> Result {
        let grouping = grouping.flatMap { $0.describes(tracks) ? $0 : nil } ?? Grouping(tracks: tracks)
        let context = RuleContext(statsByPath: statsByPath, coveredTrackIDs: grouping.coveredTrackIDs,
                                  now: now, calendar: calendar)
        var memberships: [String: SmartCrateMembership] = [:]
        for crate in crates {
            memberships[crate.name] = SmartCrateEvaluator.membership(of: crate, in: tracks, context: context,
                                                                     albums: grouping.albums)
        }
        return Result(memberships: memberships, grouping: grouping)
    }
}
