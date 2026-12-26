import Foundation

/// One line of what the choices for covers and pictures put on a device.
public struct ArtworkExampleRow: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case folder, song, cover, picture }

    public let id: Int
    public let kind: Kind
    /// How many folders it is in.
    public let depth: Int
    public let name: String
    public let note: String?
}

extension ArtworkExampleRow {
    private struct File {
        let path: [String]
        let kind: Kind
        let note: String
    }

    /// One made-up song, put where the saved layout puts songs.
    static func rows(_ facts: ArtworkPageFacts) -> [ArtworkExampleRow] {
        let song = songPath(facts), folder = Array(song.dropLast())
        var files = [File(path: song, kind: .song, note: coverNote(facts))]
        if facts.settings.writesFolderCoverArt {
            files.append(File(path: folder + [FolderCoverArtWriter.filename], kind: .cover,
                              note: "\(FolderCoverArtWriter.defaultMaxDimension) pixels"))
        }
        if facts.device.hasPodBoxBoards, let picture = picture(facts, albumFolder: folder) { files.append(picture) }

        // Each folder once, before what is in it.
        var rows: [ArtworkExampleRow] = [], shown: Set<[String]> = []
        for file in files {
            for depth in 0..<(file.path.count - 1) where shown.insert(Array(file.path[...depth])).inserted {
                rows.append(ArtworkExampleRow(id: rows.count, kind: .folder, depth: depth, name: file.path[depth], note: nil))
            }
            rows.append(ArtworkExampleRow(id: rows.count, kind: file.kind, depth: file.path.count - 1, name: file.path.last!,
                                          note: file.note))
        }
        return rows
    }

    private static let artist = "Nina Simone"

    /// From the device's root. Planned as a transfer plans it, for a mount
    /// that does not exist; natural names look at no file.
    private static func songPath(_ facts: ArtworkPageFacts) -> [String] {
        let root = URL(fileURLWithPath: "/CrateDigger Example")
        let profile = ExternalDeviceProfile(name: facts.device.deviceName, kind: facts.device.kind,
                                            musicDirectorySubpath: facts.musicFolder, transferSettings: facts.settings)
        // The second one is in another artist's folder: a mirrored layout
        // starts where the folders part.
        let tracks = [track(artist, "Pastel Blues", "Be My Husband", year: 1965), track("Can", "Tago Mago", "Paperhouse", year: 1971)]
        let song = ExternalDeviceTransferPlanner()
            .planTransfers(tracks: tracks, profile: profile, mountedAt: root, naturalNames: true)[0].destinationURL
        return Array(song.pathComponents.dropFirst(root.pathComponents.count))
    }

    private static func track(_ artist: String, _ album: String, _ title: String, year: Int) -> LoadedTrack {
        var metadata = ConversionMetadata(title: title, artist: artist, album: album, trackNumber: 1)
        metadata.albumArtist = artist
        metadata.year = year
        let file = URL(fileURLWithPath: "/Library/\(artist)/\(album)/01 \(title).flac")
        return LoadedTrack(track: AudioTrack(fileURL: file, title: title, artist: artist, album: album, durationSeconds: 200,
                                             trackNumber: 1),
                           metadata: metadata)
    }

    private static func coverNote(_ facts: ArtworkPageFacts) -> String {
        switch facts.modeInEffect {
        case .preserve: return "cover as it was"
        case .compatReembed:
            return "cover inside, " + (facts.settings.artworkMaxDimension.map { "\($0) pixels at most" } ?? "as large as it was")
        case .none: return "no cover inside"
        }
    }

    /// Beside the albums only where their folder is the artist's own, as
    /// `ArtistPicturePlanner` has it.
    private static func picture(_ facts: ArtworkPageFacts, albumFolder: [String]) -> File? {
        let destination = facts.device.preferences.artistPictures, parent = Array(albumFolder.dropLast())
        guard destination != .off else { return nil }
        if destination == .artistFolders, parent.last == artist {
            return File(path: parent + ["folder.jpg"], kind: .picture, note: "the artist's picture")
        }
        return File(path: DeviceArtTree.peopleFolder.split(separator: "/").map(String.init) + [artist + ".jpg"],
                    kind: .picture, note: "one for each artist")
    }
}
