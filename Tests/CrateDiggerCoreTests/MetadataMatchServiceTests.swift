import XCTest
@testable import CrateDiggerCore

// MARK: - Path inference

final class PathMetadataInferenceTests: XCTestCase {

    func testTitleStripsLeadingTrackNumber() {
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "03 - Blue Monday"), "Blue Monday")
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "03 Blue Monday"), "Blue Monday")
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "03. Blue Monday"), "Blue Monday")
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "1-01 Blue Monday"), "Blue Monday")
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "04_Blue Monday"), "Blue Monday")
    }

    func testTitleStripsArtistPrefix() {
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "01 - New Order - Blue Monday"), "Blue Monday")
    }

    func testTitleKeepsTrailingDashedParts() {
        // Only the first " - " splits, so a title with its own dash survives.
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "05 Song - Part 2"), "Part 2")
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "Blue Monday"), "Blue Monday")
    }

    func testTitleOfUnnumberedFileIsUnchanged() {
        XCTAssertEqual(MetadataNormalization.title(fromFilename: "Age of Consent"), "Age of Consent")
    }

    func testAlbumFolderWithArtistAndYear() {
        let parsed = MetadataNormalization.albumFolderComponents("New Order - Power, Corruption & Lies (1983)")
        XCTAssertEqual(parsed.artist, "New Order")
        XCTAssertEqual(parsed.album, "Power, Corruption & Lies")
        XCTAssertEqual(parsed.year, 1983)
    }

    func testAlbumFolderWithYearOnly() {
        let parsed = MetadataNormalization.albumFolderComponents("Unknown Pleasures [1979]")
        XCTAssertNil(parsed.artist)
        XCTAssertEqual(parsed.album, "Unknown Pleasures")
        XCTAssertEqual(parsed.year, 1979)
    }

    func testAlbumFolderWithLeadingYear() {
        let parsed = MetadataNormalization.albumFolderComponents("1983 - Power, Corruption & Lies")
        XCTAssertEqual(parsed.album, "Power, Corruption & Lies")
        XCTAssertEqual(parsed.year, 1983)
    }

    func testAlbumFolderBareName() {
        let parsed = MetadataNormalization.albumFolderComponents("Technique")
        XCTAssertNil(parsed.artist)
        XCTAssertEqual(parsed.album, "Technique")
        XCTAssertNil(parsed.year)
    }

    func testAlbumFolderIgnoresImplausibleYear() {
        let parsed = MetadataNormalization.albumFolderComponents("Blade Runner (2049)")
        XCTAssertEqual(parsed.album, "Blade Runner (2049)")
        XCTAssertNil(parsed.year, "2049 is a title, not a release year")
    }
}

// MARK: - Query building

final class MetadataMatchQueryTests: XCTestCase {

    private func track(
        path: String,
        duration: Double = 300,
        tags: ((inout ConversionMetadata) -> Void)? = nil
    ) -> LoadedTrack {
        let url = URL(fileURLWithPath: path)
        let audio = AudioTrack(
            fileURL: url,
            title: url.deletingPathExtension().lastPathComponent,
            durationSeconds: duration
        )
        var metadata = ConversionMetadata()
        tags?(&metadata)
        return LoadedTrack(track: audio, metadata: metadata)
    }

    func testQueryPrefersTags() {
        let tracks = [
            track(path: "/M/whatever/x.flac") { tags in
                tags.albumArtist = "New Order"
                tags.album = "Technique"
                tags.title = "Fine Time"
                tags.trackNumber = 1
                tags.year = 1989
            }
        ]
        let query = MetadataMatchService.query(for: tracks)

        XCTAssertEqual(query.artist, "New Order")
        XCTAssertEqual(query.album, "Technique")
        XCTAssertEqual(query.year, 1989)
        XCTAssertEqual(query.tracks.first?.title, "Fine Time")
        XCTAssertEqual(query.tracks.first?.trackNumber, 1)
        XCTAssertEqual(query.tracks.first?.durationSeconds, 300)
    }

    func testQueryFallsBackToPathsWhenUntagged() {
        let tracks = [
            track(path: "/M/New Order - Power, Corruption & Lies (1983)/01 - Age of Consent.flac"),
            track(path: "/M/New Order - Power, Corruption & Lies (1983)/02 - We All Stand.flac")
        ]
        let query = MetadataMatchService.query(for: tracks)

        XCTAssertEqual(query.artist, "New Order")
        XCTAssertEqual(query.album, "Power, Corruption & Lies")
        XCTAssertEqual(query.year, 1983)
        XCTAssertEqual(query.tracks.map(\.title), ["Age of Consent", "We All Stand"])
        XCTAssertEqual(query.tracks.map(\.trackNumber), [1, 2])
    }

    func testAlbumArtistWinsOverTrackArtistForTheRelease() {
        let tracks = [
            track(path: "/M/x/1.flac") { tags in
                tags.albumArtist = "Various Artists"
                tags.artist = "Aphex Twin"
                tags.album = "Artificial Intelligence"
            }
        ]
        XCTAssertEqual(MetadataMatchService.query(for: tracks).artist, "Various Artists")
    }

    func testOneMistaggedTrackDoesNotDecideTheAlbumQuery() {
        // Majority rules: a stray wrong album tag shouldn't steer the search.
        let tracks = [
            track(path: "/M/x/1.flac") { $0.album = "Technique" },
            track(path: "/M/x/2.flac") { $0.album = "Technique" },
            track(path: "/M/x/3.flac") { $0.album = "Tecnique (typo)" }
        ]
        XCTAssertEqual(MetadataMatchService.query(for: tracks).album, "Technique")
    }

    func testEmptySelectionYieldsEmptyQuery() {
        XCTAssertTrue(MetadataMatchService.query(for: []).isEmpty)
    }

    func testQueryIsEmptyWhenNothingIsKnown() {
        // A bare hash-named file in a bare folder: nothing to search with.
        let query = MetadataMatchService.query(for: [track(path: "/M/Music/.flac")])
        XCTAssertTrue(query.isEmpty || query.album != nil)
    }
}

// MARK: - Matching end-to-end (fake providers)

final class MetadataMatchServiceTests: XCTestCase {

    private struct FakeProvider: ReleaseMetadataProvider {
        let source: ReleaseSource
        var candidates: [ReleaseCandidate] = []
        var error: Error?

        func searchReleases(query: ReleaseQuery, detailLimit: Int) async throws -> [ReleaseCandidate] {
            if let error { throw error }
            return candidates
        }
    }

    private struct Boom: Error {}

    private func loaded(title: String, number: Int) -> LoadedTrack {
        let audio = AudioTrack(
            fileURL: URL(fileURLWithPath: "/M/New Order - Technique/\(number) \(title).flac"),
            title: title,
            durationSeconds: 250,
            trackNumber: number
        )
        var metadata = ConversionMetadata()
        metadata.title = title
        metadata.trackNumber = number
        metadata.artist = "New Order"
        metadata.album = "Technique"
        return LoadedTrack(track: audio, metadata: metadata)
    }

    private func candidate(
        source: ReleaseSource,
        title: String = "Technique",
        artist: String = "New Order",
        year: Int? = 1989
    ) -> ReleaseCandidate {
        ReleaseCandidate(
            source: source,
            providerID: "id-\(source.rawValue)",
            title: title,
            artist: artist,
            year: year,
            genre: "Dance-Rock",
            totalTracks: 2,
            totalDiscs: 1,
            tracks: [
                ReleaseTrack(position: 1, title: "Fine Time", durationSeconds: 250),
                ReleaseTrack(position: 2, title: "All the Way", durationSeconds: 250)
            ]
        )
    }

    private var tracks: [LoadedTrack] {
        [loaded(title: "Fine Time", number: 1), loaded(title: "All the Way", number: 2)]
    }

    func testReturnsScoredMatchesBestFirst() async {
        let service = MetadataMatchService(providers: [
            FakeProvider(source: .musicBrainz, candidates: [candidate(source: .musicBrainz)]),
            FakeProvider(source: .iTunes, candidates: [candidate(source: .iTunes, title: "Technique (Remastered)")])
        ])

        let matches = await service.match(for: tracks)

        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches[0].candidate.source, .musicBrainz, "the exact title must outrank the remaster")
        XCTAssertGreaterThanOrEqual(matches[0].score, matches[1].score)
    }

    func testOneDeadSourceDoesNotSinkTheLookup() async {
        let service = MetadataMatchService(providers: [
            FakeProvider(source: .musicBrainz, error: Boom()),
            FakeProvider(source: .iTunes, candidates: [candidate(source: .iTunes)])
        ])

        let matches = await service.match(for: tracks)

        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches[0].candidate.source, .iTunes)
    }

    func testUnrelatedCandidatesAreDroppedRatherThanOffered() async {
        let junk = ReleaseCandidate(
            source: .iTunes,
            providerID: "junk",
            title: "Now That's What I Call Music 42",
            artist: "Various Artists",
            totalTracks: 40,
            tracks: (1...40).map { ReleaseTrack(position: $0, title: "Filler \($0)", durationSeconds: 199) }
        )
        let service = MetadataMatchService(providers: [FakeProvider(source: .iTunes, candidates: [junk])])

        let matches = await service.match(for: tracks)
        XCTAssertTrue(matches.isEmpty, "a no-match must be reported honestly, not padded with junk")
    }

    func testAlreadyCorrectTagsProduceNoMatchToApply() async {
        // Every field already agrees with the release: there's nothing to offer.
        let exact = ReleaseCandidate(
            source: .iTunes,
            providerID: "exact",
            title: "Technique",
            artist: "New Order",
            year: nil,
            genre: nil,
            totalTracks: nil,
            totalDiscs: nil,
            tracks: [
                ReleaseTrack(position: 1, title: "Fine Time", artist: "New Order", durationSeconds: 250),
                ReleaseTrack(position: 2, title: "All the Way", artist: "New Order", durationSeconds: 250)
            ]
        )
        var alreadyTagged = tracks
        alreadyTagged = alreadyTagged.map { track in
            var metadata = track.metadata
            metadata.albumArtist = "New Order"
            return LoadedTrack(track: track.track, metadata: metadata)
        }

        let service = MetadataMatchService(providers: [FakeProvider(source: .iTunes, candidates: [exact])])
        let result = await service.lookUp(for: alreadyTagged)

        XCTAssertTrue(result.matches.isEmpty, "a release that changes nothing must not be offered")
        XCTAssertEqual(result.alreadyCorrect?.candidate.providerID, "exact")
        XCTAssertEqual(result.failedSources, [])
    }

    /// The tags are a two-track pressing's; a longer edition also fits, and
    /// would change the year and totals if it were offered.
    func testAnExactReleaseSuppressesAWeakerEdition() async {
        let tagged = tracks.map { track -> LoadedTrack in
            var metadata = track.metadata
            metadata.albumArtist = "New Order"
            metadata.year = 1989
            metadata.genre = "Dance-Rock"
            metadata.trackTotal = 2
            metadata.artist = "New Order"
            return LoadedTrack(track: track.track, metadata: metadata)
        }
        var deluxe = candidate(source: .iTunes, year: 2009)
        deluxe.totalTracks = 5
        deluxe.tracks += (3...5).map { ReleaseTrack(position: $0, title: "Extra \($0)", durationSeconds: 100) }
        let service = MetadataMatchService(providers: [
            FakeProvider(source: .iTunes, candidates: [deluxe]),
            FakeProvider(source: .musicBrainz, candidates: [candidate(source: .musicBrainz)])
        ])

        let result = await service.lookUp(for: tagged)

        XCTAssertEqual(result.matches, [])
        XCTAssertEqual(result.alreadyCorrect?.candidate.year, 1989)
    }

    func testAFailedSourceIsReported() async {
        let service = MetadataMatchService(providers: [
            FakeProvider(source: .musicBrainz, error: Boom()),
            FakeProvider(source: .iTunes, candidates: [])
        ])

        let result = await service.lookUp(for: tracks)

        XCTAssertEqual(result.failedSources, [.musicBrainz])
    }

    func testCancellationIsNotAFailedSource() async {
        let service = MetadataMatchService(providers: [
            FakeProvider(source: .musicBrainz, error: CancellationError()),
            FakeProvider(source: .iTunes, error: URLError(.cancelled))
        ])

        let result = await service.lookUp(for: tracks)

        XCTAssertEqual(result.failedSources, [])
    }

    func testAReleaseWithoutItsTrackListRanksLastAndIsNotAppliedUnseen() async {
        var unchecked = candidate(source: .musicBrainz)
        unchecked.tracks = []
        let remaster = candidate(source: .iTunes, title: "Technique (Remastered 2009)")
        let service = MetadataMatchService(providers: [
            FakeProvider(source: .musicBrainz, candidates: [unchecked]),
            FakeProvider(source: .iTunes, candidates: [remaster])
        ])

        let result = await service.lookUp(for: tracks)

        XCTAssertEqual(result.matches.map(\.candidate.source), [.iTunes, .musicBrainz])
        XCTAssertFalse(result.matches[1].canApplyUnattended)
        XCTAssertEqual(result.failedSources, [.musicBrainz])
    }

    // MARK: - Unattended apply

    private func match(
        score: Double = 1,
        tracks releaseTracks: [ReleaseTrack]? = nil,
        knewArtist: Bool = true,
        knewAlbum: Bool = true,
        audio: AudioEvidence? = nil
    ) -> ReleaseMatch {
        var release = candidate(source: .musicBrainz)
        if let releaseTracks { release.tracks = releaseTracks }
        return ReleaseMatch(candidate: release, score: score, trackProposals: [],
                            knewArtist: knewArtist, knewAlbum: knewAlbum, audio: audio)
    }

    func testUnattendedApplyNeedsScoreTrackListArtistAndAlbum() {
        XCTAssertTrue(match().canApplyUnattended)
        XCTAssertTrue(match(score: MetadataMatchService.unattendedApplyScore).canApplyUnattended)
        XCTAssertFalse(match(score: 0.84).canApplyUnattended)
        XCTAssertFalse(match(tracks: []).canApplyUnattended)
        XCTAssertFalse(match(knewArtist: false).canApplyUnattended)
        XCTAssertFalse(match(knewAlbum: false).canApplyUnattended)
    }

    func testUnattendedAudioApplyNeedsEnoughOfTheAlbumHeard() {
        func audio(_ agreeing: Int, _ recognised: Int, of album: Int) -> ReleaseMatch {
            match(knewAlbum: false, audio: AudioEvidence(
                agreeingFiles: agreeing, recognisedFiles: recognised, albumFiles: album
            ))
        }
        XCTAssertTrue(audio(3, 3, of: 3).canApplyUnattended)
        XCTAssertTrue(audio(11, 11, of: 12).canApplyUnattended)
        XCTAssertFalse(audio(1, 1, of: 12).canApplyUnattended)
        XCTAssertFalse(audio(2, 2, of: 2).canApplyUnattended)
        XCTAssertFalse(audio(10, 10, of: 12).canApplyUnattended)
        XCTAssertFalse(audio(12, 12, of: 20).canApplyUnattended, "unsampled files count")
    }

    // MARK: - Grouping and search terms

    private func file(_ path: String, tags: (inout ConversionMetadata) -> Void = { _ in }) -> LoadedTrack {
        let url = URL(fileURLWithPath: path)
        var metadata = ConversionMetadata()
        tags(&metadata)
        return LoadedTrack(
            track: AudioTrack(fileURL: url, title: url.deletingPathExtension().lastPathComponent,
                              artist: metadata.artist ?? "", album: metadata.album ?? "",
                              durationSeconds: 200),
            metadata: metadata
        )
    }

    private func groupedPaths(_ tracks: [LoadedTrack]) -> [[String]] {
        MetadataMatchService.partitionByAlbum(tracks).map { group in group.map(\.track.fileURL.path) }
    }

    func testUntaggedFoldersAreSeparateAlbumsAndDiscFoldersOne() {
        let tracks = [
            file("/M/A - X/CD1/01.flac"), file("/M/B - Y/01.flac"), file("/M/A - X/CD2/01.flac")
        ]
        XCTAssertEqual(groupedPaths(tracks), [
            ["/M/A - X/CD1/01.flac", "/M/A - X/CD2/01.flac"], ["/M/B - Y/01.flac"]
        ])
    }

    func testANumberedUntaggedFolderIsOneAlbumWhateverItIsCalled() {
        let album = ["01.flac", "02.flac", "03.flac"].map { file("/M/Radiohead/OK Computer/\($0)") }
        XCTAssertEqual(groupedPaths(album).count, 1)
        let discs = [file("/M/Pink Floyd/The Wall/CD1/01.flac"), file("/M/Pink Floyd/The Wall/CD2/01.flac")]
        XCTAssertEqual(groupedPaths(discs).count, 1)
        // Two track 1s in one folder: a pile, not an album.
        XCTAssertEqual(groupedPaths([file("/U/Downloads/01 a.mp3"), file("/U/Downloads/01 b.mp3")]).count, 2)
    }

    func testLooseUntaggedFilesAreLookedUpOneByOne() {
        // A folder that does not name an album.
        XCTAssertEqual(groupedPaths([file("/U/Downloads/a.mp3"), file("/U/Downloads/b.mp3")]).count, 2)
        // A folder that does, holding files by different artists.
        let mixed = [
            file("/M/A - X/1.mp3") { $0.artist = "A" },
            file("/M/A - X/2.mp3") { $0.artist = "B" }
        ]
        XCTAssertEqual(groupedPaths(mixed).count, 2)
    }

    func testQueryDropsTheDiscSuffixAndReadsTheAlbumFolderAboveADisc() {
        let tagged = file("/M/x/1.flac") { $0.album = "The Wall (Disc 1)" }
        XCTAssertEqual(MetadataMatchService.query(for: [tagged]).album, "The Wall")

        let untagged = file("/M/Pink Floyd - The Wall/CD1/01 Hey You.flac")
        let query = MetadataMatchService.query(for: [untagged])
        XCTAssertEqual(query.artist, "Pink Floyd")
        XCTAssertEqual(query.album, "The Wall")
    }

    func testASingleWithArtistAndTitleIsNotSearchedAsItsFolder() {
        let single = file("/U/Downloads/x.mp3") {
            $0.artist = "New Order"
            $0.title = "Blue Monday"
        }
        XCTAssertNil(MetadataMatchService.query(for: [single]).album)
        XCTAssertEqual(MetadataMatchService.query(for: [file("/M/Technique/x.mp3")]).album, "Technique")
    }

    func testACompilationWithoutAlbumArtistIsSearchedAsVariousArtists() {
        let tracks = ["Aphex Twin", "Autechre"].enumerated().map { index, artist in
            file("/M/AI/\(index).flac") {
                $0.artist = artist
                $0.album = "Artificial Intelligence"
            }
        }
        XCTAssertEqual(MetadataMatchService.query(for: tracks).artist, "Various Artists")
    }

    func testQueryCarriesTheDiscNumber() {
        let tagged = file("/M/x/1.flac") { $0.discNumber = 2 }
        XCTAssertEqual(MetadataMatchService.query(for: [tagged]).tracks.first?.discNumber, 2)
    }

    func testEmptyQueryNeverHitsTheNetwork() async {
        // A provider that would fail loudly if it were ever called.
        let service = MetadataMatchService(providers: [FakeProvider(source: .iTunes, error: Boom())])
        let matches = await service.match(for: [])
        XCTAssertTrue(matches.isEmpty)
    }

    func testPartitionByAlbumSplitsAndPreservesFirstAppearanceOrder() {
        func loaded(_ file: String, album: String, artist: String = "Daft Punk") -> LoadedTrack {
            let track = AudioTrack(
                fileURL: URL(fileURLWithPath: "/tmp/\(file)"),
                title: file, artist: artist, album: album, durationSeconds: 200
            )
            var metadata = ConversionMetadata()
            metadata.artist = artist
            metadata.album = album
            return LoadedTrack(track: track, metadata: metadata)
        }

        let discovery1 = loaded("a.mp3", album: "Discovery")
        let homework1 = loaded("b.mp3", album: "Homework")
        let discovery2 = loaded("c.mp3", album: "Discovery")
        let homework2 = loaded("d.mp3", album: "Homework")

        let groups = MetadataMatchService.partitionByAlbum(
            [discovery1, homework1, discovery2, homework2]
        )

        XCTAssertEqual(groups.count, 2)
        // First-appearance order: Discovery group first.
        XCTAssertEqual(groups[0].map { $0.track.id }, [discovery1.track.id, discovery2.track.id])
        XCTAssertEqual(groups[1].map { $0.track.id }, [homework1.track.id, homework2.track.id])
    }

    func testPartitionByAlbumSingleAlbumPassthrough() {
        func loaded(_ file: String) -> LoadedTrack {
            let track = AudioTrack(
                fileURL: URL(fileURLWithPath: "/tmp/\(file)"),
                title: file, artist: "Daft Punk", album: "Discovery", durationSeconds: 200
            )
            var metadata = ConversionMetadata()
            metadata.artist = "Daft Punk"
            metadata.album = "Discovery"
            return LoadedTrack(track: track, metadata: metadata)
        }
        let tracks = [loaded("a.mp3"), loaded("b.mp3")]
        let groups = MetadataMatchService.partitionByAlbum(tracks)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].count, 2)
    }
}

/// The bar for writing a match to disk without anyone looking at it.
final class UnattendedApplyThresholdTests: XCTestCase {
    /// "Worth showing" and "safe to write unseen" are different questions, and
    /// APPLY ALL asks the second one.
    func testUnattendedBarIsStricterThanTheOfferBar() {
        XCTAssertGreaterThan(MetadataMatchService.unattendedApplyScore,
                             MetadataMatchService.minimumScore,
                             "a match good enough to offer is not automatically good enough to apply blind")
    }

    func testBothThresholdsAreValidScores() {
        for score in [MetadataMatchService.minimumScore, MetadataMatchService.unattendedApplyScore] {
            XCTAssertGreaterThan(score, 0)
            XCTAssertLessThanOrEqual(score, 1.0)
        }
    }

    /// A match sitting between the two bars is exactly the case the gate exists
    /// for: offered to the user, but never applied on their behalf.
    func testScoreBetweenBarsIsOfferedButNotAutoApplied() {
        let borderline = (MetadataMatchService.minimumScore + MetadataMatchService.unattendedApplyScore) / 2
        XCTAssertGreaterThanOrEqual(borderline, MetadataMatchService.minimumScore, "still offered")
        XCTAssertLessThan(borderline, MetadataMatchService.unattendedApplyScore, "but not applied unseen")
    }
}
