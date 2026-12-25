import Foundation

/// Where artist pictures go on a PodBox iPod: nowhere, the player's central
/// `/Artwork/People` folder, or a `folder.jpg` in each artist's own folder.
public enum ArtistPictureDestination: String, Codable, Sendable {
    case off, artworkFolder, artistFolders
}

/// Per-device PodBox settings, stored on the device's profile. Every member
/// decodes with its default when absent, so a profile saved by an older
/// build, or holding only some of these, reads without losing anything.
///
/// `artistPictures` stays `.off` for every profile until the owner has run
/// check M5 on the real iPod; nothing turns it on by default.
///
/// A key an older build wrote and this one no longer has (`sweepsAppleDouble`,
/// replaced by `appleDoubleCleanup`; `lastSeenFirmware`, never read) is
/// ignored on decode.
public struct PodBoxPreferences: Codable, Hashable, Sendable {
    /// Remove proven macOS `._` twins automatically at the end of every
    /// transfer, in the folders it wrote to. Off until the owner has run
    /// checks M3 and M4 on this device (spec "Manual checks"); the
    /// user-started Clean Up Mac Files is the M4 tool and works either way.
    /// Preventing new twins (data-only copies) is always on.
    public var appleDoubleCleanup: Bool
    public var artistPictures: ArtistPictureDestination
    /// Look up missing pictures online (Deezer) at the end of a transfer.
    /// Off until the owner turns it on: nothing is fetched from the network
    /// without the owner asking for it.
    public var findsArtistPicturesAutomatically: Bool
    /// Manual checks the owner has passed on this iPod ("M5", ...).
    public var passedChecks: Set<String>
    /// The playlists, crates and smart crates the owner wants on this device:
    /// one tick for both the music (`keepRules`) and the playlist, which is
    /// written only once check M7 is in `passedChecks`.
    public var keptPlaylists: [KeptPlaylist]
    /// Artists whose music the owner wants on it, by `Artist.name`.
    public var keptArtists: [String]
    /// Some of what was ticked was written in a way this build cannot read,
    /// or dropped by an older one, and is not in the lists above. No music or
    /// playlist is removed from the device until the owner has looked at the
    /// ticks again, which clears this.
    public var keptListsAreIncomplete: Bool
    /// Import plays as part of every SYNC, without the preview. Off, and
    /// offered only once the owner has seen one import by hand.
    public var importsPlaysOnSync: Bool

    /// What to keep on the device, for `DeviceKeepPlanner`.
    public var keepRules: DeviceKeepRules {
        DeviceKeepRules(lists: keptPlaylists, artists: keptArtists, isIncomplete: keptListsAreIncomplete)
    }

    public init() {
        appleDoubleCleanup = false
        artistPictures = .off
        findsArtistPicturesAutomatically = false
        passedChecks = []
        keptPlaylists = []
        keptArtists = []
        keptListsAreIncomplete = false
        importsPlaysOnSync = false
    }

    enum CodingKeys: String, CodingKey {
        case appleDoubleCleanup, artistPictures, findsArtistPicturesAutomatically, passedChecks, keptPlaylists,
             keptArtists, keptListsAreIncomplete, importsPlaysOnSync
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PodBoxPreferences()
        appleDoubleCleanup = (try? container.decodeIfPresent(Bool.self, forKey: .appleDoubleCleanup))
            .flatMap { $0 } ?? defaults.appleDoubleCleanup
        // A place a newer build added must not take the ticks below with it.
        artistPictures = (try? container.decodeIfPresent(ArtistPictureDestination.self, forKey: .artistPictures))
            .flatMap { $0 } ?? defaults.artistPictures
        findsArtistPicturesAutomatically = try container.decodeIfPresent(
            Bool.self, forKey: .findsArtistPicturesAutomatically) ?? defaults.findsArtistPicturesAutomatically
        passedChecks = try container.decodeIfPresent(Set<String>.self, forKey: .passedChecks) ?? defaults.passedChecks
        // One by one: a kind a newer build added must not lose the others.
        // But a lost one reads as unticked, which removes music, so it is noted.
        let lists = try container.decodeIfPresent([Lossy<KeptPlaylist>].self, forKey: .keptPlaylists) ?? []
        let artists = try container.decodeIfPresent([Lossy<String>].self, forKey: .keptArtists) ?? []
        keptPlaylists = lists.compactMap(\.value)
        keptArtists = artists.compactMap(\.value)
        keptListsAreIncomplete = try container.decodeIfPresent(Bool.self, forKey: .keptListsAreIncomplete) ?? false
            || keptPlaylists.count < lists.count || keptArtists.count < artists.count
            // This build always writes the key. A version from before the ticks
            // saved the profile and dropped them, but kept the checks that
            // could only be passed with something ticked.
            || (!container.contains(.keptPlaylists)
                && !passedChecks.isDisjoint(with: [DevicePlaylistPlanner.m7Check, DeviceKeepPlanner.m15Check]))
        importsPlaysOnSync = try container.decodeIfPresent(Bool.self, forKey: .importsPlaysOnSync)
            ?? defaults.importsPlaysOnSync
    }

    /// An edit still open in Preferences, after the app itself changed what
    /// is saved (a kept list was renamed, an undone import turned
    /// `importsPlaysOnSync` off): `self` is the edit, `opened` what it
    /// started from. Saving the edit then does not undo the app's change.
    public func following(_ saved: PodBoxPreferences, opened: PodBoxPreferences) -> PodBoxPreferences {
        var edit = self
        if saved.importsPlaysOnSync != opened.importsPlaysOnSync { edit.importsPlaysOnSync = saved.importsPlaysOnSync }
        if saved.keptPlaylists != opened.keptPlaylists {
            edit.keptPlaylists.removeAll { opened.keptPlaylists.contains($0) && !saved.keptPlaylists.contains($0) }
            edit.keptPlaylists += saved.keptPlaylists.filter {
                !opened.keptPlaylists.contains($0) && !edit.keptPlaylists.contains($0)
            }
        }
        return edit
    }
}

/// One value of a list, nil when this build cannot read it, so that it does
/// not take the others with it.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
