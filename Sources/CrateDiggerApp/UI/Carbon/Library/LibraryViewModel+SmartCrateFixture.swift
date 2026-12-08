#if DEBUG
import AppKit
import CrateDiggerCore
import Foundation

/// `CRATEDIGGER_SMART_CRATES=1` (or `=edit`): a made-up library whose albums
/// differ in format, bitrate, sample rate and bit depth, with plays and
/// ratings, seeded into the scratch crates folder with three smart crates:
/// "Hi-Res" (tracks, by quality), "Most Played Albums" (albums, with a limit)
/// and "Polka" (matches nothing). The first is selected; `edit` also opens
/// the editor on it. No file is read or played, and nothing goes on the
/// network.
///
/// `edit:<name>` opens the editor on that crate instead of the first.
///
/// Refused on the same terms as the artist page fixture: unless
/// `CRATEDIGGER_CRATES_DIR` points the library at a scratch folder outside
/// `/Volumes` and `CFFIXED_USER_HOME` at a scratch home. And refused from a
/// process that would write the real preferences: `CFFIXED_USER_HOME` does
/// not move UserDefaults on this macOS, so the fixture runs only from a
/// renamed copy of the debug binary, whose preferences are its own.
@MainActor
extension LibraryViewModel {
    func debugSeedSmartCrates(_ request: String) async {
        guard !Self.debugWritesRealPreferences else {
            NSLog("[smart-crates] refusing: this process writes CrateDigger's real preferences. Run a renamed copy of the debug binary (cp CrateDiggerApp CrateDiggerSmartDemo) and launch that.")
            return
        }
        guard let folder = Self.debugCratesDirectory else {
            NSLog("[smart-crates] refusing: CRATEDIGGER_CRATES_DIR is not set, so the fixture would go into the real library")
            return
        }
        let path = folder.resolvingSymlinksInPath().path
        guard path != "/Volumes", !path.hasPrefix("/Volumes/"),
              ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            NSLog("[smart-crates] refusing: CRATEDIGGER_CRATES_DIR must be outside /Volumes and CFFIXED_USER_HOME must be set")
            return
        }

        let fixture = SmartCrateFixture(root: folder.appendingPathComponent("FixtureMusic", isDirectory: true))
        saveCrateTracks(fixture.tracks, name: Self.personalCrateName)
        saveCrateTracks(fixture.vinyl, name: "Vinyl")
        let listening = currentListeningStore()
        for (loaded, entry) in fixture.listening {
            let key = ListeningStore.key(for: loaded.track.fileURL)
            listening.backfill(paths: [key], dateAdded: entry.added)
            for play in 0..<entry.plays {
                listening.recordPlay(path: key, at: entry.lastPlayed.addingTimeInterval(Double(-play) * 86_400))
            }
            if entry.rating > 0 { listening.setRating(entry.rating, path: key) }
        }
        persistListeningStore()

        let store = SmartCrateStore(directory: folder)
        do {
            for crate in SmartCrateFixture.crates { try store.save(crate) }
        } catch {
            NSLog("[smart-crates] fixture crates not saved: %@", error.localizedDescription)
        }
        refreshAvailableCrates()
        guard let first = smartCrates.first else { return }
        selectSource(.smartCrate(name: first.name))
        NSLog("[smart-crates] seeded %d tracks and %d smart crates; showing %@",
              fixture.tracks.count, smartCrates.count, first.name)

        if request == "edit" || request.hasPrefix("edit:") {
            let wanted = request.hasPrefix("edit:") ? String(request.dropFirst("edit:".count)) : first.name
            try? await Task.sleep(for: .seconds(1))
            editSmartCrate(named: wanted)
        }
    }

    /// Whether this process's UserDefaults are the ones the owner's app (or
    /// a plain `swift build` run of it) reads: the debug binary under its own
    /// name, or anything carrying the shipping bundle identifier.
    static var debugWritesRealPreferences: Bool {
        ProcessInfo.processInfo.processName == "CrateDiggerApp"
            || Bundle.main.bundleIdentifier == "com.cratedigger.app"
    }
}

private struct SmartCrateFixture {
    struct Listening {
        var plays: Int
        var lastPlayed: Date
        var added: Date
        var rating: Int
    }

    struct Pressing {
        var artist: String
        var album: String
        var year: Int
        var genre: String
        var format: String
        var kbps: Int
        var rate: Int
        var depth: Int?
        var titles: [String]
    }

    static let crates: [SmartCrate] = [
        SmartCrate(name: "Hi-Res", rules: [SmartRule(.quality, .equals, .text(AudioQuality.hiRes.rawValue))]),
        SmartCrate(name: "Most Played Albums", rules: [SmartRule(.playCount, .isAtLeast, .number(1))],
                   scope: .albums, limit: SmartCrate.Limit(count: 3, by: .playCount)),
        SmartCrate(name: "Polka", match: .all, rules: [
            SmartRule(.genre, .contains, .text("polka")),
            SmartRule(.lastPlayed, .inLastDays, .days(30)),
        ]),
    ]

    let tracks: [LoadedTrack]
    let vinyl: [LoadedTrack]
    let listening: [(LoadedTrack, Listening)]

    init(root: URL) {
        let albums: [Pressing] = [
            Pressing(artist: "Massive Attack", album: "Mezzanine", year: 1998, genre: "Trip Hop", format: "FLAC",
                     kbps: 2_850, rate: 96_000, depth: 24,
                     titles: ["Angel", "Risingson", "Teardrop", "Inertia Creeps", "Exchange", "Dissolved Girl",
                              "Man Next Door", "Black Milk", "Mezzanine", "Group Four"]),
            Pressing(artist: "Massive Attack", album: "Blue Lines", year: 1991, genre: "Trip Hop", format: "FLAC",
                     kbps: 912, rate: 44_100, depth: 16,
                     titles: ["Safe from Harm", "One Love", "Blue Lines", "Be Thankful for What You've Got",
                              "Five Man Army", "Unfinished Sympathy", "Daydreaming", "Lately", "Hymn of the Big Wheel"]),
            Pressing(artist: "Björk", album: "Homogenic", year: 1997, genre: "Art Pop", format: "ALAC",
                     kbps: 4_608, rate: 192_000, depth: 24,
                     titles: ["Hunter", "Jóga", "Unravel", "Bachelorette", "All Neon Like", "5 Years", "Immature",
                              "Alarm Call", "Pluto", "All Is Full of Love"]),
            Pressing(artist: "Björk", album: "Debut", year: 1993, genre: "Art Pop", format: "AAC",
                     kbps: 256, rate: 44_100, depth: nil,
                     titles: ["Human Behaviour", "Crying", "Venus as a Boy", "There's More to Life Than This",
                              "Like Someone in Love", "Big Time Sensuality", "One Day", "Aeroplane", "Come to Me",
                              "Violently Happy", "The Anchor Song"]),
            Pressing(artist: "Air", album: "Moon Safari", year: 1998, genre: "Electronic", format: "MP3",
                     kbps: 320, rate: 44_100, depth: nil,
                     titles: ["La Femme d'Argent", "Sexy Boy", "All I Need", "Kelly Watch the Stars", "Talisman",
                              "Remember", "You Make It Easy", "Ce matin-là", "New Star in the Sky",
                              "Le Voyage de Pénélope"]),
            Pressing(artist: "Portishead", album: "Dummy", year: 1994, genre: "Trip Hop", format: "MP3",
                     kbps: 192, rate: 44_100, depth: nil,
                     titles: ["Mysterons", "Sour Times", "Strangers", "It Could Be Sweet", "Wandering Star",
                              "It's a Fire", "Numb", "Roads", "Pedestal", "Biscuit", "Glory Box"]),
            Pressing(artist: "Boards of Canada", album: "Geogaddi", year: 2002, genre: "Electronic", format: "MP3",
                     kbps: 128, rate: 44_100, depth: nil,
                     titles: ["Ready Lets Go", "Music Is Math", "Beware the Friendly Stranger", "Gyroscope",
                              "Dandelion", "Sunshine Recorder", "In the Annexe", "Julie and Candy"]),
            Pressing(artist: "Nina Simone", album: "Pastel Blues", year: 1965, genre: "Jazz", format: "DSF",
                     kbps: 5_645, rate: 2_822_400, depth: 1,
                     titles: ["Be My Husband", "Nobody Knows You When You're Down and Out", "End of the Line",
                              "Trouble in Mind", "Tell Me More and More and Then Some", "Chilly Winds Don't Blow",
                              "Ain't No Use", "Strange Fruit", "Sinnerman"]),
        ]
        let now = Date()
        var tracks: [LoadedTrack] = []
        var vinyl: [LoadedTrack] = []
        var listening: [(LoadedTrack, Listening)] = []
        for (albumIndex, album) in albums.enumerated() {
            let folder = root.appendingPathComponent(album.artist).appendingPathComponent("\(album.year) \(album.album)")
            let ext = ["ALAC": "m4a", "AAC": "m4a"][album.format] ?? album.format.lowercased()
            for (offset, title) in album.titles.enumerated() {
                let number = offset + 1
                let url = folder.appendingPathComponent(String(format: "%02d %@.%@", number, title, ext))
                let seconds = Double(170 + (number * 37 + albumIndex * 53) % 260)
                let loaded = LoadedTrack(
                    track: AudioTrack(fileURL: url, title: title, artist: album.artist, album: album.album,
                                      durationSeconds: seconds, formatName: album.format, bitrateKbps: album.kbps,
                                      sampleRateHz: album.rate, bitDepth: album.depth, year: album.year,
                                      trackNumber: number),
                    metadata: ConversionMetadata(title: title, artist: album.artist, albumArtist: album.artist,
                                                 album: album.album, trackNumber: number, year: album.year,
                                                 genre: album.genre))
                tracks.append(loaded)
                if album.format == "FLAC" { vinyl.append(loaded) }
                // Geogaddi is never played, so "not played" rules have something to find.
                let plays = album.album == "Geogaddi" ? 0 : (number * 5 + albumIndex * 7) % (4 + albumIndex * 3)
                let added = Calendar.current.date(byAdding: .month, value: -(50 - albumIndex * 6), to: now) ?? now
                listening.append((loaded, Listening(
                    plays: plays,
                    lastPlayed: now.addingTimeInterval(Double(-(number + albumIndex * 9)) * 86_400),
                    added: added,
                    rating: plays > 6 ? 5 : (plays > 3 ? 4 : 0))))
            }
        }
        self.tracks = tracks
        self.vinyl = vinyl
        self.listening = listening
    }
}
#endif
