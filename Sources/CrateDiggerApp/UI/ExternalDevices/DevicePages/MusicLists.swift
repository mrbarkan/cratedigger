import Combine
import CrateDiggerCore
import Foundation

/// The lists and artists of the library with how many songs each has, for the
/// ticks of the Music page.
struct MusicLists: Equatable {
    struct Artist: Equatable, Sendable {
        let name: String
        let songs: Int
    }

    private let playlists, crates, smartCrates: [String]
    /// nil while they are being read.
    var artists: [Artist]? {
        didSet { countArtists() }
    }
    private let listSongs: [DeviceKeepSource: Int]
    private var songs: [DeviceKeepSource: Int] = [:]
    private let isLibraryConnected: Bool

    init(playlists: [Playlist] = [], crates: [String] = [], crateCounts: [String: Int] = [:], smartCrates: [String] = [],
         smartCounts: [String: Int] = [:], artists: [Artist]? = nil, isLibraryConnected: Bool = true) {
        self.playlists = playlists.map(\.name)
        self.crates = crates
        self.smartCrates = smartCrates
        self.artists = artists
        self.isLibraryConnected = isLibraryConnected
        var songs: [DeviceKeepSource: Int] = [:]
        for playlist in playlists { songs[.list(KeptPlaylist(kind: .playlist, name: playlist.name))] = playlist.trackURLs.count }
        for crate in crates { songs[.list(KeptPlaylist(kind: .crate, name: crate))] = crateCounts[crate] }
        for crate in smartCrates { songs[.list(KeptPlaylist(kind: .smartCrate, name: crate))] = smartCounts[crate] }
        listSongs = songs
        countArtists()
    }

    func choices(_ rules: DeviceKeepRules, filter: String, onlyTicked: Bool) -> DeviceKeepChoices {
        DeviceKeepChoices(playlists: playlists, crates: crates, smartCrates: smartCrates, artists: artists?.map(\.name),
                          rules: rules, filter: filter, onlyTicked: onlyTicked, songs: songs,
                          isLibraryConnected: isLibraryConnected)
    }

    private mutating func countArtists() {
        songs = listSongs
        for artist in artists ?? [] { songs[.artist(artist.name)] = artist.songs }
    }
}

/// Apart from `DevicePagesModel`, so that a change in the library draws only
/// the ticks again.
@MainActor
final class MusicListsModel: ObservableObject {
    @Published private(set) var lists = MusicLists()
    /// Counts up when the library may have other artists.
    @Published private(set) var libraryVersion = 0

    func show(_ next: MusicLists) {
        var next = next
        next.artists = lists.artists
        guard next != lists else { return }
        lists = next
        libraryVersion += 1
    }

    func show(artists: [MusicLists.Artist]) {
        if lists.artists != artists { lists.artists = artists }
    }
}
