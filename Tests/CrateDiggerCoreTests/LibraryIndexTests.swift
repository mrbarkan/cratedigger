#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

final class LibraryIndexTests: XCTestCase {

    private func loaded(album: String, format: String, title: String = "One More Time",
                        artist: String = "Daft Punk", year: Int = 2001) -> LoadedTrack {
        let url = URL(fileURLWithPath: "/tmp/\(album)/\(title).\(format)")
        let t = AudioTrack(fileURL: url, title: title, artist: artist, album: album,
                           formatName: format, bitrateKbps: 900, sampleRateHz: 44100, year: year)
        return LoadedTrack(track: t, metadata: ConversionMetadata())
    }

    func testCaseDifferingAlbumTitlesGetDistinctAlbumIDs() {
        // Two pressings tagged "Riot on…" vs "Riot On…" in different folders are
        // distinct albums, but the lowercased id derivation used to collide —
        // and duplicate ids render as ghost blank rows in SwiftUI ForEach.
        let a = loaded(album: "Riot on an Empty Street", format: "aac")
        let b = loaded(album: "Riot On An Empty Street", format: "flac")
        let index = LibraryIndex.build(from: [a, b])

        let ids = index.allAlbums.map(\.id)
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(Set(ids).count, 2, "album ids must be unique: \(ids)")
    }

    func testGroupedCaseDifferingVersionsGetDistinctIDs() {
        let planner = OutputPathPlanner()
        let a = loaded(album: "Riot on an Empty Street", format: "aac")
        let b = loaded(album: "Riot On An Empty Street", format: "flac")
        let group = AlbumGroup(id: "g1", name: "Riot On An Empty Street", artistID: "daft punk",
                               originalYear: 2004, primaryKey: planner.albumFolderKey(for: a),
                               members: [VersionMember(key: planner.albumFolderKey(for: a), editionLabel: nil),
                                         VersionMember(key: planner.albumFolderKey(for: b), editionLabel: nil)])
        let index = LibraryIndex.build(from: [a, b], groups: [group])

        let release = index.allAlbums.first
        XCTAssertEqual(release?.versions?.count, 2)
        let versionIDs = release?.versions?.map(\.id) ?? []
        XCTAssertEqual(Set(versionIDs).count, 2, "version ids must be unique: \(versionIDs)")
    }

    func testFoldsGroupedVersionsIntoOneRelease() {
        let planner = OutputPathPlanner()
        let us = loaded(album: "Discovery", format: "flac")
        let jp = loaded(album: "Discovery (JP)", format: "flac")
        let kUS = planner.albumFolderKey(for: us)
        let kJP = planner.albumFolderKey(for: jp)
        let group = AlbumGroup(id: "g1", name: "Discovery", artistID: "daft punk",
                               originalYear: 1999, primaryKey: kUS,
                               members: [VersionMember(key: kUS, editionLabel: "US"),
                                         VersionMember(key: kJP, editionLabel: "JP")])
        let index = LibraryIndex.build(from: [us, jp], groups: [group])

        let albums = index.allAlbums
        XCTAssertEqual(albums.count, 1)
        let release = albums[0]
        XCTAssertTrue(release.isVersionGroup)
        XCTAssertEqual(release.title, "Discovery")
        XCTAssertEqual(release.originalYear, 1999)
        XCTAssertEqual(release.versions?.count, 2)
        XCTAssertEqual(release.versions?.compactMap(\.editionLabel).sorted(), ["JP", "US"])
        XCTAssertEqual(index.allTracks.count, 2)
    }

    func testBoxSetFoldsAllDiscTracksIntoOneRelease() {
        let planner = OutputPathPlanner()
        let d1 = loaded(album: "Box Disc 1", format: "flac", title: "D1T1")
        let d2 = loaded(album: "Box Disc 2", format: "flac", title: "D2T1")
        let k1 = planner.albumFolderKey(for: d1)
        let k2 = planner.albumFolderKey(for: d2)
        let group = AlbumGroup(id: "b1", kind: .boxSet, name: "The Box", artistID: "daft punk",
                               primaryKey: k1,
                               members: [VersionMember(key: k1), VersionMember(key: k2)])
        let index = LibraryIndex.build(from: [d1, d2], groups: [group])

        let albums = index.allAlbums
        XCTAssertEqual(albums.count, 1)
        let release = albums[0]
        XCTAssertEqual(release.groupKind, .boxSet)
        XCTAssertEqual(release.title, "The Box")
        XCTAssertEqual(release.tracks.count, 2)      // ALL discs, not just the primary
        XCTAssertEqual(release.versions?.count, 2)   // still expandable to discs
        XCTAssertEqual(release.artistName, "Daft Punk")
    }

    func testCompilationReunitesUnderVariousArtists() {
        let planner = OutputPathPlanner()
        let a = loaded(album: "CompA", format: "flac", title: "Song A", artist: "Artist A")
        let b = loaded(album: "CompB", format: "flac", title: "Song B", artist: "Artist B")
        let kA = planner.albumFolderKey(for: a)
        let kB = planner.albumFolderKey(for: b)
        let group = AlbumGroup(id: "c1", kind: .compilation, name: "Now That's Music",
                               artistID: "various", primaryKey: kA,
                               members: [VersionMember(key: kA), VersionMember(key: kB)])
        let index = LibraryIndex.build(from: [a, b], groups: [group])

        // Both original artists are consumed; only a Various Artists release remains.
        XCTAssertEqual(index.artists.count, 1)
        XCTAssertEqual(index.artists.first?.name, "Various Artists")
        let albums = index.allAlbums
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].groupKind, .compilation)
        XCTAssertEqual(albums[0].artistName, "Various Artists")
        XCTAssertEqual(albums[0].tracks.count, 2)
    }

    func testGroupKindDefaultsToVersionGroupWhenAbsent() throws {
        // A group persisted before `kind` existed must decode as a version group.
        let planner = OutputPathPlanner()
        let key = planner.albumFolderKey(for: loaded(album: "X", format: "flac"))
        let group = AlbumGroup(id: "g1", name: "X", artistID: "a", primaryKey: key,
                               members: [VersionMember(key: key)])
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(group)) as! [String: Any]
        obj.removeValue(forKey: "kind")
        let data = try JSONSerialization.data(withJSONObject: obj)
        XCTAssertEqual(try JSONDecoder().decode(AlbumGroup.self, from: data).kind, .versionGroup)
    }

    // MARK: Auto-detect

    private func track(url: String, artist: String, album: String, title: String,
                       year: Int = 2020, compilation: Bool? = nil) -> LoadedTrack {
        let t = AudioTrack(fileURL: URL(fileURLWithPath: url), title: title, artist: artist,
                           album: album, formatName: "flac", bitrateKbps: 900,
                           sampleRateHz: 44100, year: year)
        return LoadedTrack(track: t, metadata: ConversionMetadata(compilation: compilation))
    }

    func testCompilationTracksReuniteUnderVariousArtistsByTag() {
        let a = track(url: "/tmp/Comp/1.flac", artist: "Artist A", album: "Now 50", title: "S1", compilation: true)
        let b = track(url: "/tmp/Comp/2.flac", artist: "Artist B", album: "Now 50", title: "S2", compilation: true)
        let index = LibraryIndex.build(from: [a, b])
        XCTAssertEqual(index.artists.count, 1)
        XCTAssertEqual(index.artists.first?.name, "Various Artists")
        XCTAssertEqual(index.allAlbums.count, 1)
        XCTAssertEqual(index.allAlbums[0].tracks.count, 2)
    }

    func testNonCompilationTracksStayPerArtist() {
        let a = track(url: "/tmp/A/1.flac", artist: "Artist A", album: "Now 50", title: "S1")
        let b = track(url: "/tmp/B/2.flac", artist: "Artist B", album: "Now 50", title: "S2")
        let index = LibraryIndex.build(from: [a, b])
        XCTAssertEqual(index.artists.count, 2)   // no compilation tag → not reunited
    }

    func testBoxSetAutoDetectedFromParentFolder() {
        let d1 = track(url: "/tmp/Foo [3-CD Box Set]/Disc 1/a.flac", artist: "The Band", album: "Disc 1", title: "a", year: 2007)
        let d2 = track(url: "/tmp/Foo [3-CD Box Set]/Disc 2/b.flac", artist: "The Band", album: "Disc 2", title: "b", year: 2007)
        let index = LibraryIndex.build(from: [d1, d2])
        let albums = index.allAlbums
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].groupKind, .boxSet)
        XCTAssertEqual(albums[0].title, "Foo")        // "[3-CD Box Set]" stripped
        XCTAssertEqual(albums[0].tracks.count, 2)      // all discs
        XCTAssertEqual(albums[0].versions?.count, 2)   // expandable to discs
    }

    // MARK: Box set order

    /// A box as it is grouped by hand: every volume its own album folder, with
    /// track numbers that restart and no disc tags.
    private func box(_ volumes: [(title: String, label: String?)],
                     tracksEach: Int = 2) -> (index: LibraryIndex, tracks: [LoadedTrack]) {
        let planner = OutputPathPlanner()
        var tracks: [LoadedTrack] = []
        var members: [VersionMember] = []
        for volume in volumes {
            let own = (1...tracksEach).map { number in
                LoadedTrack(track: AudioTrack(fileURL: URL(fileURLWithPath: "/tmp/\(volume.title)/\(number).flac"),
                                              title: "\(volume.label ?? volume.title) #\(number)", artist: "Bojan Gorisek",
                                              album: volume.title, formatName: "flac", year: 1994, trackNumber: number),
                            metadata: ConversionMetadata())
            }
            tracks += own
            members.append(VersionMember(key: planner.albumFolderKey(for: own[0]), editionLabel: volume.label))
        }
        let group = AlbumGroup(id: "satie", kind: .boxSet, name: "Complete Piano Works", artistID: "bojan gorisek",
                               primaryKey: members[0].key, members: members)
        return (LibraryIndex.build(from: tracks, groups: [group]), tracks)
    }

    /// One volume titled with a stray dash was grouped first, and stayed first.
    func testBoxSetVolumesFollowTheirNumbersNotTheOrderTheyWereGroupedIn() {
        let release = box([("Works - Volume 6", "Volume 6"), ("Works Volume 10", "Volume 10"),
                           ("Works Volume 1", "Volume 1"), ("Works Volume 2", "Volume 2")]).index.allAlbums[0]
        XCTAssertEqual(release.versions?.map(\.editionLabel), ["Volume 1", "Volume 2", "Volume 6", "Volume 10"])
        XCTAssertEqual(release.tracks.map(\.track.title).prefix(3), ["Volume 1 #1", "Volume 1 #2", "Volume 2 #1"])
    }

    func testBoxSetReadsTheNumberFromTheTitleWhenALabelHasNone() {
        let release = box([("Works Vol. 2", "Late"), ("Works Vol. 1", nil)]).index.allAlbums[0]
        XCTAssertEqual(release.versions?.map(\.title), ["Works Vol. 1", "Works Vol. 2"])
    }

    func testBoxSetOfUnnumberedAlbumsKeepsTheOrderItWasGroupedIn() {
        let release = box([("Pablo Honey", nil), ("The Bends", nil), ("Amnesiac", nil)]).index.allAlbums[0]
        XCTAssertEqual(release.versions?.map(\.title), ["Pablo Honey", "The Bends", "Amnesiac"])
    }

    func testTheTrackColumnPlaysABoxSetVolumeByVolume() {
        let index = box([("Works Volume 2", "Volume 2"), ("Works Volume 1", "Volume 1")]).index
        let columns = BrowserCascade.columns(view: .classic, in: index,
                                             selection: BrowserSelection(anchors: [nil, "group::satie", nil]),
                                             sorts: .defaults, context: FacetContext(index: index))
        guard case .tracks(let listed) = columns[2] else { return XCTFail("no track column") }
        XCTAssertEqual(listed.map(\.track.title), ["Volume 1 #1", "Volume 1 #2", "Volume 2 #1", "Volume 2 #2"])
    }

    func testBoxSetSectionsAreNamedAfterTheVolumes() {
        let release = box([("Works Volume 1", "Volume 1"), ("Works Volume 2", nil)]).index.allAlbums[0]
        let sections = release.trackSections()
        XCTAssertEqual(release.tracks.map { sections[$0.track.id]?.title },
                       ["Volume 1", "Volume 1", "Works Volume 2", "Works Volume 2"])
        XCTAssertEqual(Set(sections.values.map(\.id)).count, 2)
    }

    func testAnAlbumOnOneDiscHasNoSections() {
        XCTAssertTrue(LibraryIndex.build(from: [loaded(album: "Discovery", format: "flac")])
            .allAlbums[0].trackSections().isEmpty)
    }

    func testPlainParentFolderNotBoxed() {
        let a = track(url: "/tmp/Downloads/Album A/1.flac", artist: "X", album: "Album A", title: "a")
        let b = track(url: "/tmp/Downloads/Album B/1.flac", artist: "X", album: "Album B", title: "b")
        let albums = LibraryIndex.build(from: [a, b]).allAlbums
        XCTAssertEqual(albums.count, 2)
        XCTAssertNil(albums.first?.groupKind)
    }

    func testLooksLikeBoxFolderHeuristic() {
        XCTAssertTrue(LibraryIndex.looksLikeBoxFolder("David Bowie Box (2007) [10-CD Box Set]"))
        XCTAssertTrue(LibraryIndex.looksLikeBoxFolder("Foo 5-Disc Box"))
        XCTAssertTrue(LibraryIndex.looksLikeBoxFolder("The Complete Anthology"))
        XCTAssertFalse(LibraryIndex.looksLikeBoxFolder("Fardosh10123"))
        XCTAssertFalse(LibraryIndex.looksLikeBoxFolder("Random Access Memories"))
    }

    func testDissolvesGroupWithFewerThanTwoLiveMembers() {
        let planner = OutputPathPlanner()
        let us = loaded(album: "Discovery", format: "flac")
        let kUS = planner.albumFolderKey(for: us)
        let ghost = AlbumFolderKey(artistBucket: "Daft Punk", album: "Gone", year: "2001")
        let group = AlbumGroup(id: "g1", name: "Discovery", artistID: "daft punk",
                               originalYear: 1999, primaryKey: kUS,
                               members: [VersionMember(key: kUS), VersionMember(key: ghost)])
        let index = LibraryIndex.build(from: [us], groups: [group])
        XCTAssertEqual(index.allAlbums.count, 1)
        XCTAssertFalse(index.allAlbums[0].isVersionGroup)
    }

    func testReleaseSortsByOriginalYear() {
        let planner = OutputPathPlanner()
        let newer = loaded(album: "Random Access Memories", format: "flac", title: "Giorgio", year: 2013)
        let cd = loaded(album: "Discovery", format: "flac", year: 2001)
        let vinyl = loaded(album: "Discovery (Vinyl)", format: "flac", year: 2016)
        let kCD = planner.albumFolderKey(for: cd)
        let kVinyl = planner.albumFolderKey(for: vinyl)
        let group = AlbumGroup(id: "g1", name: "Discovery", artistID: "daft punk",
                               originalYear: 1999, primaryKey: kCD,
                               members: [VersionMember(key: kCD), VersionMember(key: kVinyl)])
        let index = LibraryIndex.build(from: [newer, cd, vinyl], groups: [group])
        let titles = index.artists[0].albums.map(\.title)
        // Release (originalYear 1999) sorts before RAM (2013).
        XCTAssertEqual(titles, ["Discovery", "Random Access Memories"])
    }

    func testAlbumOrVersionFindsPressing() {
        let planner = OutputPathPlanner()
        let us = loaded(album: "Discovery", format: "flac")
        let jp = loaded(album: "Discovery (JP)", format: "flac")
        let kUS = planner.albumFolderKey(for: us)
        let kJP = planner.albumFolderKey(for: jp)
        let group = AlbumGroup(id: "g1", name: "Discovery", artistID: "daft punk",
                               originalYear: 1999, primaryKey: kUS,
                               members: [VersionMember(key: kUS), VersionMember(key: kJP)])
        let index = LibraryIndex.build(from: [us, jp], groups: [group])
        let release = index.allAlbums[0]
        let pressing = release.versions![0]
        XCTAssertEqual(index.albumOrVersion(id: release.id)?.id, release.id)
        XCTAssertEqual(index.albumOrVersion(id: pressing.id)?.id, pressing.id)
        XCTAssertNil(index.albumOrVersion(id: "nope"))
    }

    func testBuildEmptyReturnsEmpty() {
        let index = LibraryIndex.build(from: [])
        XCTAssertTrue(index.artists.isEmpty)
        XCTAssertEqual(index.albumCount, 0)
        XCTAssertEqual(index.totalSizeBytes, 0)
    }

    func testAllAlbumsFlattensEveryArtist() {
        let tracks: [LoadedTrack] = [
            makeTrack(file: "/m/A/One/01.flac", title: "a1", artist: "Artist A", album: "One", year: 2001, trackNumber: 1),
            makeTrack(file: "/m/A/Two/01.flac", title: "a2", artist: "Artist A", album: "Two", year: 2002, trackNumber: 1),
            makeTrack(file: "/m/B/Three/01.flac", title: "b1", artist: "Artist B", album: "Three", year: 2003, trackNumber: 1)
        ]
        let index = LibraryIndex.build(from: tracks)
        XCTAssertEqual(index.artists.count, 2)
        XCTAssertEqual(index.allAlbums.count, 3)
        XCTAssertEqual(Set(index.allAlbums.map(\.title)), ["One", "Two", "Three"])
    }

    func testGroupsTracksByArtistAndAlbum() {
        let tracks: [LoadedTrack] = [
            makeTrack(file: "/m/A/Loose Pages/02.flac", title: "Cassiopeia Drift", artist: "Maggot Brain Quartet", album: "Loose Pages", year: 1974, trackNumber: 2),
            makeTrack(file: "/m/A/Loose Pages/01.flac", title: "Distant Receiver", artist: "Maggot Brain Quartet", album: "Loose Pages", year: 1974, trackNumber: 1),
            makeTrack(file: "/m/A/Blue Room/01.flac", title: "Window Seat", artist: "Maggot Brain Quartet", album: "Blue Room Sessions", year: 1976, trackNumber: 1),
            makeTrack(file: "/m/B/Atlas/01.flac", title: "Static", artist: "Nova Atlas", album: "Atlas", year: 2020, trackNumber: 1)
        ]

        let index = LibraryIndex.build(from: tracks)

        XCTAssertEqual(index.artists.count, 2)
        XCTAssertEqual(index.albumCount, 3)
        XCTAssertEqual(index.allTracks.count, 4)

        let mbq = try! XCTUnwrap(index.artists.first { $0.name == "Maggot Brain Quartet" })
        XCTAssertEqual(mbq.albums.count, 2)
        XCTAssertEqual(mbq.albums.reduce(0) { $0 + $1.trackCount }, 3)
        // Albums sorted by year asc
        XCTAssertEqual(mbq.albums.map(\.year), [1974, 1976])
        // Tracks within Loose Pages sorted by trackNumber
        let loose = mbq.albums[0]
        XCTAssertEqual(loose.tracks.map(\.track.trackNumber), [1, 2])
    }

    func testArtistsSortedAlphabeticallyUnknownLast() {
        let tracks: [LoadedTrack] = [
            makeTrack(file: "/m/c.flac", title: "C", artist: "", album: "Album C", year: 2010, trackNumber: 1),
            makeTrack(file: "/m/a.flac", title: "A", artist: "Aurelia Vance", album: "Drift", year: 2010, trackNumber: 1),
            makeTrack(file: "/m/b.flac", title: "B", artist: "Hana Yi",       album: "Roots", year: 2018, trackNumber: 1),
            makeTrack(file: "/m/d.flac", title: "D", artist: "kepler",        album: "K-One", year: 2024, trackNumber: 1)
        ]

        let index = LibraryIndex.build(from: tracks)
        let names = index.artists.map(\.name)
        XCTAssertEqual(names, ["Aurelia Vance", "Hana Yi", "kepler", "Unknown Artist"])
    }

    func testVariousArtistsCompilationStaysOneAlbum() {
        let tracks: [LoadedTrack] = [
            makeTrack(file: "/m/va/01.flac", title: "Track 1", artist: "Alpha", albumArtist: "Various Artists", album: "Sunday Morning", year: 2024, trackNumber: 1, compilation: true),
            makeTrack(file: "/m/va/02.flac", title: "Track 2", artist: "Bravo", albumArtist: "Various Artists", album: "Sunday Morning", year: 2024, trackNumber: 2, compilation: true),
            makeTrack(file: "/m/va/03.flac", title: "Track 3", artist: "Charlie", albumArtist: "Various Artists", album: "Sunday Morning", year: 2024, trackNumber: 3, compilation: true)
        ]

        let index = LibraryIndex.build(from: tracks)
        XCTAssertEqual(index.artists.count, 1)
        let va = try! XCTUnwrap(index.artists.first)
        XCTAssertEqual(va.name, "Various Artists")
        XCTAssertEqual(va.albums.count, 1)
        XCTAssertEqual(va.albums[0].tracks.count, 3)
        XCTAssertEqual(va.albums[0].tracks.map(\.track.trackNumber), [1, 2, 3])
    }

    func testEmptyArtistAndAlbumBucketUnderUnknownDefaults() {
        let tracks: [LoadedTrack] = [
            makeTrack(file: "/m/x.flac", title: "Drift", artist: "", album: "", year: nil, trackNumber: nil)
        ]

        let index = LibraryIndex.build(from: tracks)
        XCTAssertEqual(index.artists.count, 1)
        XCTAssertEqual(index.artists[0].name, "Unknown Artist")
        XCTAssertEqual(index.artists[0].albums.count, 1)
        XCTAssertEqual(index.artists[0].albums[0].title, "Unknown Album")
        XCTAssertNil(index.artists[0].albums[0].year)
        // ID is stable and contains both artist and album components
        let albumID = index.artists[0].albums[0].id
        XCTAssertTrue(albumID.contains("unknown"))
    }

    func testDiscThenTrackThenTitleSortWithinAlbum() {
        let tracks: [LoadedTrack] = [
            makeTrack(file: "/m/2-3.flac", title: "Z", artist: "X", album: "Y", year: 2020, trackNumber: 3, discNumber: 2),
            makeTrack(file: "/m/1-1.flac", title: "B", artist: "X", album: "Y", year: 2020, trackNumber: 1, discNumber: 1),
            makeTrack(file: "/m/1-2.flac", title: "A", artist: "X", album: "Y", year: 2020, trackNumber: 2, discNumber: 1),
            makeTrack(file: "/m/2-1.flac", title: "M", artist: "X", album: "Y", year: 2020, trackNumber: 1, discNumber: 2),
            makeTrack(file: "/m/no-num.flac", title: "Aardvark", artist: "X", album: "Y", year: 2020, trackNumber: nil, discNumber: nil)
        ]

        let index = LibraryIndex.build(from: tracks)
        let titles = index.artists[0].albums[0].tracks.map(\.track.title)
        // (disc ?? 1, track ?? .max): no-num lands at disc 1 / track Int.max → end of disc 1
        XCTAssertEqual(titles, ["B", "A", "Aardvark", "M", "Z"])
    }

    func testArtworkHashPromotedFromFirstNonNilTrack() {
        let tracks: [LoadedTrack] = [
            makeTrack(file: "/m/1.flac", title: "T1", artist: "X", album: "Y", year: 2020, trackNumber: 1, artworkHash: nil),
            makeTrack(file: "/m/2.flac", title: "T2", artist: "X", album: "Y", year: 2020, trackNumber: 2, artworkHash: "HASH-2"),
            makeTrack(file: "/m/3.flac", title: "T3", artist: "X", album: "Y", year: 2020, trackNumber: 3, artworkHash: "HASH-3")
        ]

        let index = LibraryIndex.build(from: tracks)
        XCTAssertEqual(index.artists[0].albums[0].artworkHash, "HASH-2")
    }

    func testAlbumIDIsStableAcrossRebuilds() {
        let tracks: [LoadedTrack] = [
            makeTrack(file: "/m/1.flac", title: "Cassiopeia Drift", artist: "Maggot Brain Quartet", album: "Loose Pages", year: 1974, trackNumber: 2),
            makeTrack(file: "/m/2.flac", title: "Distant Receiver", artist: "Maggot Brain Quartet", album: "Loose Pages", year: 1974, trackNumber: 1)
        ]

        let firstID = LibraryIndex.build(from: tracks).artists[0].albums[0].id
        let secondID = LibraryIndex.build(from: Array(tracks.reversed())).artists[0].albums[0].id
        XCTAssertEqual(firstID, secondID)
    }

    func testAlbumBookletScanning() throws {
        let fileManager = FileManager.default
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: nil)
        defer {
            try? fileManager.removeItem(at: tempDir)
        }

        // 1. Initially, no booklet
        XCTAssertNil(AlbumBooklet.scan(in: tempDir))

        // 2. Create a booklet PDF file
        let pdfURL = tempDir.appendingPathComponent("booklet.pdf")
        try "dummy-pdf-content".write(to: pdfURL, atomically: true, encoding: .utf8)

        let bookletPdf = try XCTUnwrap(AlbumBooklet.scan(in: tempDir))
        if case .pdf(let url) = bookletPdf.source {
            XCTAssertEqual(url.lastPathComponent, "booklet.pdf")
        } else {
            XCTFail("Expected PDF source")
        }

        // Remove PDF to test image scanning
        try fileManager.removeItem(at: pdfURL)

        // 3. Create an Artwork folder with sequential images
        let artworkDir = tempDir.appendingPathComponent("Artwork")
        try fileManager.createDirectory(at: artworkDir, withIntermediateDirectories: true, attributes: nil)

        let p1 = artworkDir.appendingPathComponent("page_01.jpg")
        let p2 = artworkDir.appendingPathComponent("page_02.jpg")
        try "img1".write(to: p1, atomically: true, encoding: .utf8)
        try "img2".write(to: p2, atomically: true, encoding: .utf8)

        let bookletImages = try XCTUnwrap(AlbumBooklet.scan(in: tempDir))
        if case .images(let urls) = bookletImages.source {
            XCTAssertEqual(urls.count, 2)
            XCTAssertEqual(urls[0].lastPathComponent, "page_01.jpg")
            XCTAssertEqual(urls[1].lastPathComponent, "page_02.jpg")
        } else {
            XCTFail("Expected image array source")
        }
    }

    func testAlbumBookletCategorizationAndSorting() {
        let urls = [
            URL(fileURLWithPath: "/m/Artwork/cd.jpg"),
            URL(fileURLWithPath: "/m/Artwork/back.jpg"),
            URL(fileURLWithPath: "/m/Artwork/cover.jpg"),
            URL(fileURLWithPath: "/m/Artwork/page_02.jpg"),
            URL(fileURLWithPath: "/m/Artwork/inlay.jpg"),
            URL(fileURLWithPath: "/m/Artwork/page_01.jpg"),
        ]

        let sorted = AlbumBooklet.sortAndCategorizeBookletImages(urls)
        let filenames = sorted.map(\.lastPathComponent)

        // Expected physical order (excluding disc label scans):
        // 1. cover.jpg (front)
        // 2. page_01.jpg, page_02.jpg (generic/liner notes)
        // 3. inlay.jpg (inlay)
        // 4. back.jpg (back cover)
        XCTAssertEqual(filenames, [
            "cover.jpg",
            "page_01.jpg",
            "page_02.jpg",
            "inlay.jpg",
            "back.jpg"
        ])
    }

    func testAltCoverNeverBecomesFrontCover() {
        // "cover_alt.jpg" filename-sorts BEFORE "cover.jpg", so without a
        // separate alt bucket it would win frontCoverURL (the album poster,
        // spinning disc, and gallery all display urls.first as THE cover).
        let manifest = ArtworkManifest(roles: [
            "cover.jpg": .cover,
            "cover_alt.jpg": .altCover,
        ])
        let urls = [
            URL(fileURLWithPath: "/m/cover_alt.jpg"),
            URL(fileURLWithPath: "/m/cover.jpg"),
        ]

        let sorted = AlbumBooklet.sortAndCategorizeBookletImages(urls, manifest: manifest)
        XCTAssertEqual(sorted.map(\.lastPathComponent), ["cover.jpg", "cover_alt.jpg"])

        let booklet = AlbumBooklet(source: .images(sorted))
        XCTAssertEqual(booklet.frontCoverURL?.lastPathComponent, "cover.jpg")
    }

    // MARK: - Same-tag versions split by source folder

    func testSameTagsInDifferentFoldersSplitIntoSeparateAlbums() {
        let tracks = [
            makeTrack(file: "/music/Radiohead/1997 OK Computer/01 Airbag.flac",
                      title: "Airbag", artist: "Radiohead", album: "OK Computer", year: 1997),
            makeTrack(file: "/music/Radiohead/1997 OK Computer/02 Paranoid Android.flac",
                      title: "Paranoid Android", artist: "Radiohead", album: "OK Computer", year: 1997),
            makeTrack(file: "/imports/OK Computer JP Press/01 Airbag.flac",
                      title: "Airbag", artist: "Radiohead", album: "OK Computer", year: 1997),
            makeTrack(file: "/imports/OK Computer JP Press/02 Paranoid Android.flac",
                      title: "Paranoid Android", artist: "Radiohead", album: "OK Computer", year: 1997)
        ]
        let index = LibraryIndex.build(from: tracks)
        let albums = index.artists.flatMap { $0.albums }
        XCTAssertEqual(albums.count, 2, "two same-tagged rips in different folders must render as two albums")
        XCTAssertEqual(albums[0].tracks.count, 2)
        XCTAssertEqual(albums[1].tracks.count, 2)
        XCTAssertNotEqual(albums[0].id, albums[1].id)
    }

    func testDiscSubfoldersStayOneAlbum() {
        let tracks = [
            makeTrack(file: "/music/Miles/1970 Bitches Brew/CD1/01 Pharaoh's Dance.flac",
                      title: "Pharaoh's Dance", artist: "Miles Davis", album: "Bitches Brew",
                      year: 1970, discNumber: 1),
            makeTrack(file: "/music/Miles/1970 Bitches Brew/CD2/01 Spanish Key.flac",
                      title: "Spanish Key", artist: "Miles Davis", album: "Bitches Brew",
                      year: 1970, discNumber: 2),
            makeTrack(file: "/music/Miles/1970 Bitches Brew/Disc 3/01 Bonus.flac",
                      title: "Bonus", artist: "Miles Davis", album: "Bitches Brew",
                      year: 1970, discNumber: 3)
        ]
        let index = LibraryIndex.build(from: tracks)
        let albums = index.artists.flatMap { $0.albums }
        XCTAssertEqual(albums.count, 1, "disc subfolders (CD1/CD2/Disc 3) must not split an album into versions")
        XCTAssertEqual(albums[0].tracks.count, 3)
    }

    func testSameFolderNeverSplits() {
        let tracks = [
            makeTrack(file: "/music/A/Album/01 One.mp3", title: "One", artist: "A", album: "Album", year: 2000),
            makeTrack(file: "/music/A/Album/02 Two.mp3", title: "Two", artist: "A", album: "Album", year: 2000)
        ]
        let index = LibraryIndex.build(from: tracks)
        XCTAssertEqual(index.artists.flatMap { $0.albums }.count, 1)
    }
}

private func makeTrack(
    file: String,
    title: String,
    artist: String = "",
    albumArtist: String? = nil,
    album: String = "",
    year: Int? = nil,
    trackNumber: Int? = nil,
    discNumber: Int? = nil,
    compilation: Bool? = nil,
    artworkHash: String? = nil
) -> LoadedTrack {
    let metadata = ConversionMetadata(
        title: title,
        artist: artist.isEmpty ? nil : artist,
        albumArtist: albumArtist,
        album: album.isEmpty ? nil : album,
        compilation: compilation,
        trackNumber: trackNumber,
        discNumber: discNumber,
        year: year
    )
    let track = AudioTrack(
        fileURL: URL(fileURLWithPath: file),
        title: title,
        artist: artist,
        album: album,
        year: year,
        trackNumber: trackNumber,
        discNumber: discNumber,
        artworkSource: artworkHash == nil ? .none : .embedded,
        artworkHash: artworkHash
    )
    return LoadedTrack(track: track, metadata: metadata)
}
#endif
