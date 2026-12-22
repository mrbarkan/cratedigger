#if canImport(XCTest)
import AppKit
import Foundation
import XCTest
@testable import CrateDiggerCore

final class ConversionServiceTests: XCTestCase {
    private var temporaryDirectory: URL!
    private var fakeFFmpegURL: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateDiggerConversionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        fakeFFmpegURL = temporaryDirectory.appendingPathComponent("ffmpeg")
        let stub = "#!/bin/sh\necho ffmpeg stub\n"
        guard let stubData = stub.data(using: .utf8) else {
            throw NSError(domain: "ConversionServiceTests", code: 10)
        }
        try stubData.write(to: fakeFFmpegURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeFFmpegURL.path)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: temporaryDirectory.path) {
            try FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    func testIPodAACPresetBuildsLegacyFriendlyArguments() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.wav")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let queued = try service.enqueue([ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)], presetID: "ipod_aac_192").first!
        let command = try service.preparedCommand(for: queued)

        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-c:a", value: "aac")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-profile:a", value: "aac_low")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-ar", value: "44100")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-ac", value: "2")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-b:a", value: "192k")))
        XCTAssertFalse(argumentPairs(command.arguments).contains(ArgPair(flag: "-movflags", value: "use_metadata_tags")))
    }


    /// Regression: a CD rip came out with only its album artist.
    ///
    /// `-map_metadata 0` copies tags from the source, which writes nothing when
    /// the source has none — an audio CD's AIFF tracks are untagged. The core
    /// fields have to be written explicitly or an identified album loses its
    /// title, artist, album, year and genre on the way out.
    func testCoreTagsAreWrittenExplicitlyNotLeftToMapMetadata() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let metadata = ConversionMetadata(
            title: "Fat Old Sun",
            artist: "Pink Floyd",
            albumArtist: "Pink Floyd",
            album: "Atom Heart Mother",
            trackNumber: 4,
            trackTotal: 5,
            year: 1970,
            genre: "Progressive Rock",
            comment: "ripped from CD"
        )
        let queued = try service.enqueue(
            [ConversionJob(sourceURL: temporaryDirectory.appendingPathComponent("4 Audio Track.aiff"),
                           destinationURL: temporaryDirectory.appendingPathComponent("out.m4a"),
                           metadata: metadata)],
            presetID: "ipod_aac_192"
        ).first!

        let written = metadataAssignments(in: try service.preparedCommand(for: queued).arguments)
        XCTAssertEqual(written["title"], "Fat Old Sun")
        XCTAssertEqual(written["artist"], "Pink Floyd")
        XCTAssertEqual(written["album"], "Atom Heart Mother")
        XCTAssertEqual(written["genre"], "Progressive Rock")
        XCTAssertEqual(written["comment"], "ripped from CD")
        XCTAssertEqual(written["date"], "1970")
        XCTAssertEqual(written["album_artist"], "Pink Floyd")
        XCTAssertEqual(written["track"], "4/5")
    }

    /// Empty fields must stay unwritten so a normal conversion still inherits
    /// whatever the source file had via `-map_metadata 0`.
    func testBlankFieldsAreNotWrittenOverTheSourcesOwnTags() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let queued = try service.enqueue(
            [ConversionJob(sourceURL: temporaryDirectory.appendingPathComponent("a.flac"),
                           destinationURL: temporaryDirectory.appendingPathComponent("out.m4a"),
                           metadata: ConversionMetadata(title: "Only A Title"))],
            presetID: "ipod_aac_192"
        ).first!

        let written = metadataAssignments(in: try service.preparedCommand(for: queued).arguments)
        XCTAssertEqual(written["title"], "Only A Title")
        for absent in ["artist", "album", "genre", "comment", "date", "year"] {
            XCTAssertNil(written[absent], "\(absent) should be left to the source")
        }
    }

    /// `-metadata key=value` pairs, as a dictionary.
    private func metadataAssignments(in arguments: [String]) -> [String: String] {
        var result: [String: String] = [:]
        for (index, argument) in arguments.enumerated() where argument == "-metadata" {
            guard index + 1 < arguments.count else { continue }
            let assignment = arguments[index + 1]
            guard let split = assignment.firstIndex(of: "=") else { continue }
            result[String(assignment[..<split])] = String(assignment[assignment.index(after: split)...])
        }
        return result
    }

    func testCompatReembedPlacesMapMetadataAfterAllInputs() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let artworkData = try makeImageData()
        let artwork = ArtworkAsset(
            source: .embedded,
            hash: "embedded-artwork",
            dimensions: ArtworkDimensions(width: 500, height: 500),
            data: artworkData
        )

        let metadata = ConversionMetadata(title: "Track", artwork: artwork)
        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: metadata)],
            presetID: "ipod_aac_192"
        ).first!

        let command = try service.preparedCommand(for: queued)

        XCTAssertEqual(countOccurrences(of: "-i", in: command.arguments), 2)
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map", value: "1:v:0")))
        XCTAssertTrue(command.arguments.contains("attached_pic"))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-disposition:v:0", value: "attached_pic")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-metadata:s:v:0", value: "title=Album cover")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-metadata:s:v:0", value: "comment=Cover (front)")))

        let mapMetadataIndex = try XCTUnwrap(command.arguments.firstIndex(of: "-map_metadata"))
        let lastInputPathIndex = try XCTUnwrap(lastInputPathIndex(in: command.arguments))
        XCTAssertGreaterThan(mapMetadataIndex, lastInputPathIndex)
        XCTAssertEqual(command.arguments.last, outputURL.path)
    }

    func testMetadataOnlyPlacesMapMetadataInOutputOptionsSection() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.wav")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let metadata = ConversionMetadata(title: "Track Without Artwork")
        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: metadata)],
            presetID: "ipod_aac_192"
        ).first!

        let command = try service.preparedCommand(for: queued)

        XCTAssertEqual(countOccurrences(of: "-i", in: command.arguments), 1)
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map_metadata", value: "0")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map_metadata:s:a:0", value: "0:s:a:0")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map_chapters", value: "0")))

        let sourceInputIndex = try XCTUnwrap(indexOfPair(flag: "-i", value: sourceURL.path, in: command.arguments))
        let mapMetadataIndex = try XCTUnwrap(command.arguments.firstIndex(of: "-map_metadata"))
        XCTAssertGreaterThan(mapMetadataIndex, sourceInputIndex + 1)
        XCTAssertLessThan(mapMetadataIndex, command.arguments.count - 1)
    }

    func testPreserveModeUsesSourceVideoMapWithoutExtraInput() throws {
        let preservePreset = ConversionPreset(
            id: "test_preserve_artwork",
            name: "Preserve Artwork",
            outputFormat: .aac,
            bitrateKbps: 192,
            sampleRateHz: 44_100,
            channels: 2,
            constantBitrate: false,
            deviceProfile: .generic,
            tagMode: .auto,
            artworkMode: .preserve
        )

        let service = try makeService(
            artworkPreparer: PassThroughArtworkPreparer(),
            presets: ConversionPreset.defaultPresets + [preservePreset]
        )
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out-preserve.m4a")

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)],
            presetID: "test_preserve_artwork"
        ).first!
        let command = try service.preparedCommand(for: queued)

        XCTAssertEqual(countOccurrences(of: "-i", in: command.arguments), 1)
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map", value: "0:v?")))
        XCTAssertFalse(command.arguments.contains("-vn"))

        let mapMetadataIndex = try XCTUnwrap(command.arguments.firstIndex(of: "-map_metadata"))
        let sourceInputIndex = try XCTUnwrap(indexOfPair(flag: "-i", value: sourceURL.path, in: command.arguments))
        XCTAssertGreaterThan(mapMetadataIndex, sourceInputIndex + 1)
    }

    func testIPodMP3PresetForcesID3v23AndCBRFlags() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out.mp3")

        let queued = try service.enqueue([ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)], presetID: "ipod_mp3_192").first!
        let command = try service.preparedCommand(for: queued)

        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-c:a", value: "libmp3lame")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-id3v2_version", value: "3")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-write_id3v1", value: "1")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-write_xing", value: "0")))
    }

    func testCompatArtworkFailureFallsBackToSourceArtworkStreamWithWarning() throws {
        let service = try makeService(artworkPreparer: ThrowingArtworkPreparer())

        let artworkData = try makeImageData()
        let artwork = ArtworkAsset(
            source: .embedded,
            hash: "hash",
            dimensions: ArtworkDimensions(width: 500, height: 500),
            data: artworkData
        )

        let metadata = ConversionMetadata(title: "Track", artwork: artwork)
        let sourceURL = temporaryDirectory.appendingPathComponent("source.wav")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: metadata)],
            presetID: "ipod_aac_192"
        ).first!

        let command = try service.preparedCommand(for: queued)

        XCTAssertNotNil(command.warning)
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map", value: "0:a:0")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map", value: "0:v?")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-c:v", value: "copy")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-disposition:v:0", value: "attached_pic")))
    }

    func testCompatReembedWithoutResolvedArtworkFallsBackToSourceArtworkStream() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out-no-artwork.m4a")

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: nil)],
            presetID: "ipod_aac_192"
        ).first!

        let command = try service.preparedCommand(for: queued)

        XCTAssertEqual(countOccurrences(of: "-i", in: command.arguments), 1)
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map", value: "0:a:0")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-map", value: "0:v?")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-c:v", value: "copy")))
        XCTAssertTrue(argumentPairs(command.arguments).contains(ArgPair(flag: "-disposition:v:0", value: "attached_pic")))
        XCTAssertFalse(command.arguments.contains("-vn"))
    }

    func testMetadataIncludesAlbumArtistAndCompilation() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let metadata = ConversionMetadata(
            title: "Track",
            artist: "Track Artist",
            albumArtist: "Album Artist",
            album: "Album",
            compilation: true
        )

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: metadata)],
            presetID: "ipod_aac_192"
        ).first!
        let command = try service.preparedCommand(for: queued)
        let pairs = argumentPairs(command.arguments)

        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "album_artist=Album Artist")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "albumartist=Album Artist")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "compilation=1")))
    }

    func testMetadataWritesTrackDiscTotalsAndCustomTags() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let metadata = ConversionMetadata(
            albumArtist: "Album Artist",
            trackNumber: 1,
            trackTotal: 9,
            discNumber: 1,
            discTotal: 2,
            customTagPairs: [
                MetadataTagPair(key: "BARCODE", value: "4943674082957"),
                MetadataTagPair(key: "CATALOG", value: "XLCD335J"),
                MetadataTagPair(key: "ARTIST", value: "ShouldNotOverrideCanonical")
            ]
        )

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: metadata)],
            presetID: "ipod_aac_192"
        ).first!
        let command = try service.preparedCommand(for: queued)
        let pairs = argumentPairs(command.arguments)

        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "track=1/9")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "disc=1/2")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "BARCODE=4943674082957")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "CATALOG=XLCD335J")))
        XCTAssertFalse(pairs.contains(ArgPair(flag: "-metadata", value: "ARTIST=ShouldNotOverrideCanonical")))
    }

    func testTrackAndDiscNumbersSurviveWithoutTotals() throws {
        // Real-world rips often tag discnumber=2 with no disctotal. The number
        // must still be written — dropping it collapses every disc to disc 1
        // and multi-disc albums interleave in the browser.
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let metadata = ConversionMetadata(
            trackNumber: 7,
            discNumber: 2
        )

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: metadata)],
            presetID: "ipod_aac_192"
        ).first!
        let command = try service.preparedCommand(for: queued)
        let pairs = argumentPairs(command.arguments)

        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "track=7")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "disc=2")))
    }

    func testCompatArtworkResizeOptionPassesMaxDimensionToArtworkPreparer() throws {
        let artworkData = try makeImageData()
        let artwork = ArtworkAsset(
            source: .embedded,
            hash: "artwork-resize",
            dimensions: ArtworkDimensions(width: 1000, height: 1000),
            data: artworkData
        )
        let metadata = ConversionMetadata(title: "Track", artwork: artwork)

        let resizePreset = ConversionPreset(
            id: "test_resize_artwork",
            name: "Resize Artwork",
            outputFormat: .aac,
            bitrateKbps: 192,
            sampleRateHz: 44_100,
            channels: 2,
            constantBitrate: false,
            deviceProfile: .generic,
            tagMode: .auto,
            artworkMode: .compatReembed,
            artworkMaxDimension: 300
        )

        let recorder = RecordingArtworkPreparer()
        let service = try makeService(
            artworkPreparer: recorder,
            presets: ConversionPreset.defaultPresets + [resizePreset]
        )
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: metadata)],
            presetID: "test_resize_artwork"
        ).first!
        _ = try service.preparedCommand(for: queued)

        XCTAssertEqual(recorder.recordedMaxDimension, 300)
    }

    /// The rule this pins used to be "never write the core tags, let
    /// `-map_metadata 0` carry them" — which loses them entirely when the source
    /// has none, as a CD rip's untagged AIFF does.
    ///
    /// The rule now: write what ConversionMetadata actually holds (it *is* the
    /// app's tag set, and the user may have edited it), and leave anything blank
    /// unwritten so the source's own value still comes through. That keeps the
    /// original concern — partial values must not blank out richer source tags —
    /// without throwing away the populated ones.
    func testPopulatedCoreTagsAreWrittenAndBlanksFallThroughToTheSource() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.flac")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let metadata = ConversionMetadata(
            title: "Track",
            artist: "Track Artist",
            albumArtist: "Album Artist",
            album: "Album",
            compilation: false,
            trackNumber: 1,
            discNumber: 1,
            year: 2008,
            genre: "Electronic",
            comment: "Test Comment"
        )

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL, metadata: metadata)],
            presetID: "ipod_aac_192"
        ).first!
        let command = try service.preparedCommand(for: queued)
        let pairs = argumentPairs(command.arguments)

        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "title=Track")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "artist=Track Artist")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "album=Album")))
        // track/disc ARE written even without totals: the values were parsed
        // FROM the source, so a missing total mirrors the source's own tags —
        // and ffmpeg's map_metadata does not reliably carry DISCNUMBER into
        // the M4A disk atom, so relying on pass-through loses disc identity.
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "track=1")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "disc=1")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "date=2008")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "genre=Electronic")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-metadata", value: "comment=Test Comment")))

        // The other half of the rule, covered by
        // testBlankFieldsAreNotWrittenOverTheSourcesOwnTags: an unset field is
        // never emitted, so `-map_metadata 0` still supplies it.
    }

    func testGenericAACAutoTagModeDoesNotUseMDTAFlag() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.wav")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)],
            preset: .genericAAC
        ).first!
        let command = try service.preparedCommand(for: queued)

        XCTAssertFalse(argumentPairs(command.arguments).contains(ArgPair(flag: "-movflags", value: "use_metadata_tags")))
    }

    func testEnqueueAllowsDeviceProfileOverride() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.wav")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let queued = try service.enqueue(
            [ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)],
            presetID: "ipod_aac_192",
            deviceProfile: .generic
        )

        XCTAssertEqual(queued.first?.preset.deviceProfile, .generic)
    }

    func testRunQueuedJobsProgressCallbackReportsCountsSerial() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let jobs = makeJobs(count: 3)
        _ = service.enqueue(jobs, preset: .ipodAAC(bitrate: 192))

        var callbacks: [(processed: Int, total: Int)] = []
        let results = service.runQueuedJobs(maxConcurrentWorkers: 1) { _, processedCount, totalCount in
            callbacks.append((processedCount, totalCount))
        }

        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(callbacks.count, 3)
        XCTAssertEqual(callbacks.map(\.processed), [1, 2, 3])
        XCTAssertEqual(Set(callbacks.map(\.total)), [3])
    }

    func testRunQueuedJobsProgressCallbackReportsCountsParallel() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let jobs = makeJobs(count: 5)
        _ = service.enqueue(jobs, preset: .ipodAAC(bitrate: 192))

        let callbackLock = NSLock()
        var callbacks: [(processed: Int, total: Int)] = []
        let results = service.runQueuedJobs(maxConcurrentWorkers: 3) { _, processedCount, totalCount in
            callbackLock.lock()
            callbacks.append((processedCount, totalCount))
            callbackLock.unlock()
        }

        XCTAssertEqual(results.count, 5)
        XCTAssertEqual(callbacks.count, 5)
        XCTAssertEqual(Set(callbacks.map(\.processed)), Set(1...5))
        XCTAssertEqual(Set(callbacks.map(\.total)), [5])
    }

    func testGlobalArgumentsIncludeNoStats() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("source.wav")
        let outputURL = temporaryDirectory.appendingPathComponent("out.m4a")

        let queued = try service.enqueue([ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)], presetID: "ipod_aac_192").first!
        let command = try service.preparedCommand(for: queued)

        XCTAssertTrue(command.arguments.contains("-nostats"))
    }

    func testParallelResultsReturnInEnqueueOrderWhenCompletionOrderScrambles() throws {
        let service = try makeService(
            artworkPreparer: PassThroughArtworkPreparer(),
            commandRunner: DelayingSelectiveFailureRunner()
        )
        let jobs = makeJobs(count: 3)
        let queued = service.enqueue(jobs, preset: .ipodAAC(bitrate: 192))

        let results = service.runQueuedJobs(maxConcurrentWorkers: 3)

        // The runner delays out-0 the longest and fails out-1, so completion
        // order scrambles — results must still come back in enqueue order.
        XCTAssertEqual(results.map(\.queuedID), queued.map(\.id))
        XCTAssertEqual(results.map(\.status), [.completed, .failed, .completed])
        XCTAssertTrue(results[1].log.contains("boom out-1"))
        XCTAssertFalse(results[1].wasCancelled)
        // Successful jobs drop their ffmpeg log to keep batch memory flat.
        XCTAssertEqual(results[0].log, "")
    }

    func testRunSingleRunsOnlyThatJobAndReturnsItsOwnResult() throws {
        let runner = RecordingFailingRunner(failing: "source-1")
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer(), commandRunner: runner)
        let jobs = makeJobs(count: 2)

        let first = service.runSingle(jobs[0], preset: .ipodAAC(bitrate: 192))
        let second = service.runSingle(jobs[1], preset: .ipodAAC(bitrate: 192))

        XCTAssertEqual(first.status, .completed)
        XCTAssertEqual(second.status, .failed, "the second job's own failure, not the first job's re-run")
        XCTAssertTrue(second.log.contains("boom source-1"))
        XCTAssertEqual(runner.sources.map { URL(fileURLWithPath: $0).lastPathComponent },
                       ["source-0.wav", "source-1.wav"], "each job runs exactly once")
        XCTAssertTrue(service.queue.isEmpty, "a single run leaves nothing queued")
    }

    func testRunSingleLeavesTheQueueAlone() throws {
        let runner = RecordingFailingRunner(failing: nil)
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer(), commandRunner: runner)
        let jobs = makeJobs(count: 2)
        _ = service.enqueue([jobs[0]], preset: .ipodAAC(bitrate: 192))

        _ = service.runSingle(jobs[1], preset: .ipodAAC(bitrate: 192))

        XCTAssertEqual(runner.sources.map { URL(fileURLWithPath: $0).lastPathComponent }, ["source-1.wav"])
        XCTAssertEqual(service.queue.map(\.job.destinationURL), [jobs[0].destinationURL])
    }

    func testCancelledJobsCarryCancelledOutcomeNotPlainFailure() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let jobs = makeJobs(count: 3)
        _ = service.enqueue(jobs, preset: .ipodAAC(bitrate: 192))

        service.cancel()
        let results = service.runQueuedJobs(maxConcurrentWorkers: 1)

        XCTAssertEqual(results.count, 3)
        for result in results {
            XCTAssertEqual(result.status, .failed)
            XCTAssertTrue(result.wasCancelled)
        }
    }

    func testProcessCommandRunnerCapturesLargeStdoutAndStderrWithoutDeadlock() throws {
        let script = try writeExecutableStub(
            named: "emit-large-output.sh",
            contents: """
            #!/bin/sh
            i=1
            while [ "$i" -le 2500 ]; do
              printf 'stdout-line-%s\\n' "$i"
              printf 'stderr-line-%s\\n' "$i" >&2
              i=$((i + 1))
            done
            """,
            in: temporaryDirectory
        )

        let output = try ProcessCommandRunner().run(executableURL: script, arguments: [])

        XCTAssertEqual(output.terminationStatus, 0)
        XCTAssertTrue(output.standardOutput.contains("stdout-line-2500"))
        XCTAssertTrue(output.standardError.contains("stderr-line-2500"))
    }

    func testTemporaryArtworkFilesAreCleanedUpWhenExecutionFails() throws {
        let tempRoot = temporaryDirectory.appendingPathComponent("conversion-temp", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let trackingFileManager = TrackingFileManager(temporaryDirectory: tempRoot)

        let artwork = ArtworkAsset(
            source: .embedded,
            hash: "cleanup-artwork",
            dimensions: ArtworkDimensions(width: 500, height: 500),
            data: try makeImageData()
        )
        let metadata = ConversionMetadata(title: "Cleanup Track", artwork: artwork)

        let service = try makeService(
            artworkPreparer: PassThroughArtworkPreparer(),
            commandRunner: ThrowingCommandRunner(),
            fileManager: trackingFileManager
        )

        let queued = service.enqueue(
            [ConversionJob(
                sourceURL: temporaryDirectory.appendingPathComponent("source.flac"),
                destinationURL: temporaryDirectory.appendingPathComponent("out.m4a"),
                metadata: metadata
            )],
            preset: .genericAAC
        )

        let results = service.runQueuedJobs(maxConcurrentWorkers: 1)
        XCTAssertEqual(queued.count, 1)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.status, .failed)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: tempRoot.path).isEmpty)
    }

    func testRecordSegmentEmitsSeekAndDuration() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("sideA.aiff")
        let outputURL = temporaryDirectory.appendingPathComponent("01 Track.m4a")

        let job = ConversionJob(sourceURL: sourceURL, destinationURL: outputURL,
                                metadata: ConversionMetadata(title: "Track 01"),
                                startSeconds: 181, endSeconds: 361)
        let queued = try service.enqueue([job], presetID: "ipod_aac_192").first!
        let args = try service.preparedCommand(for: queued).arguments

        // `-ss` (input seek) precedes the source `-i`.
        let ssIndex = try XCTUnwrap(args.firstIndex(of: "-ss"))
        let iIndex = try XCTUnwrap(args.firstIndex(of: "-i"))
        XCTAssertLessThan(ssIndex, iIndex)
        XCTAssertEqual(args[ssIndex + 1], "181.000")

        // `-t` bounds the slice length and stays before the destination path.
        let tIndex = try XCTUnwrap(args.firstIndex(of: "-t"))
        XCTAssertEqual(args[tIndex + 1], "180.000")
        XCTAssertEqual(args.last, outputURL.path)
        XCTAssertLessThan(tIndex, args.count - 1)
    }

    func testWholeFileJobHasNoSeekOrDuration() throws {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer())
        let sourceURL = temporaryDirectory.appendingPathComponent("song.wav")
        let outputURL = temporaryDirectory.appendingPathComponent("song.m4a")

        let queued = try service.enqueue([ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)],
                                         presetID: "ipod_aac_192").first!
        let args = try service.preparedCommand(for: queued).arguments
        XCTAssertFalse(args.contains("-ss"))
        XCTAssertFalse(args.contains("-t"))
    }

    // MARK: - Lossless depth, FLAC level, Opus rate

    private func codecArguments(for preset: ConversionPreset, output: String) throws -> [String] {
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer(), presets: [preset])
        let sourceURL = temporaryDirectory.appendingPathComponent("source.wav")
        let outputURL = temporaryDirectory.appendingPathComponent(output)
        let queued = try service.enqueue([ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)], presetID: preset.id).first!
        return try service.preparedCommand(for: queued).arguments
    }

    func testLosslessNeverSendsABitrate() throws {
        let preset = ConversionPreset(id: "t", name: "t", outputFormat: .flac, bitrateKbps: 320, sampleRateHz: nil, channels: nil)
        let args = try codecArguments(for: preset, output: "out.flac")
        XCTAssertFalse(args.contains("-b:a"))
    }

    func testFLACSourceResolutionLeavesSampleFormatAndRateAlone() throws {
        let preset = ConversionPreset(id: "t", name: "t", outputFormat: .flac, bitrateKbps: nil, sampleRateHz: nil, channels: nil,
                                      flacCompressionLevel: 8)
        let args = try codecArguments(for: preset, output: "out.flac")
        XCTAssertFalse(args.contains("-sample_fmt"))
        XCTAssertFalse(args.contains("-ar"))
        XCTAssertTrue(argumentPairs(args).contains(ArgPair(flag: "-compression_level", value: "8")))
    }

    func testFLAC16BitIsDithered() throws {
        let preset = ConversionPreset(id: "t", name: "t", outputFormat: .flac, bitrateKbps: nil, sampleRateHz: 44_100, channels: nil,
                                      bitDepth: 16)
        let pairs = argumentPairs(try codecArguments(for: preset, output: "out.flac"))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-sample_fmt", value: "s16")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-dither_method", value: "triangular")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-ar", value: "44100")))
    }

    func testFLAC24BitWritesA24BitStream() throws {
        let preset = ConversionPreset(id: "t", name: "t", outputFormat: .flac, bitrateKbps: nil, sampleRateHz: nil, channels: nil,
                                      bitDepth: 24)
        let args = try codecArguments(for: preset, output: "out.flac")
        let pairs = argumentPairs(args)
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-sample_fmt", value: "s32")))
        XCTAssertTrue(pairs.contains(ArgPair(flag: "-bits_per_raw_sample", value: "24")))
        XCTAssertFalse(args.contains("-dither_method"))
    }

    func testALACDepthUsesPlanarSampleFormats() throws {
        let sixteen = ConversionPreset(id: "a16", name: "t", outputFormat: .alac, bitrateKbps: nil, sampleRateHz: nil, channels: nil, bitDepth: 16)
        let twentyFour = ConversionPreset(id: "a24", name: "t", outputFormat: .alac, bitrateKbps: nil, sampleRateHz: nil, channels: nil, bitDepth: 24)
        XCTAssertTrue(argumentPairs(try codecArguments(for: sixteen, output: "a.m4a")).contains(ArgPair(flag: "-sample_fmt", value: "s16p")))
        XCTAssertTrue(argumentPairs(try codecArguments(for: twentyFour, output: "b.m4a")).contains(ArgPair(flag: "-sample_fmt", value: "s32p")))
    }

    func testPCMDepthPicksTheCodec() throws {
        let wav24 = ConversionPreset(id: "w", name: "t", outputFormat: .wav, bitrateKbps: nil, sampleRateHz: nil, channels: nil, bitDepth: 24)
        let aiff16 = ConversionPreset(id: "a", name: "t", outputFormat: .aiff, bitrateKbps: nil, sampleRateHz: nil, channels: nil)
        XCTAssertTrue(argumentPairs(try codecArguments(for: wav24, output: "o.wav")).contains(ArgPair(flag: "-c:a", value: "pcm_s24le")))
        XCTAssertTrue(argumentPairs(try codecArguments(for: aiff16, output: "o.aiff")).contains(ArgPair(flag: "-c:a", value: "pcm_s16be")))
    }

    /// Regression: libopus rejects 44.1 kHz ("Specified sample rate 44100 is
    /// not supported") and the Patch Bay defaulted to it, so Opus failed.
    func testOpusNeverPassesASampleRate() throws {
        let preset = ConversionPreset(id: "t", name: "t", outputFormat: .opus, bitrateKbps: 160, sampleRateHz: 44_100, channels: nil)
        let args = try codecArguments(for: preset, output: "out.opus")
        XCTAssertFalse(args.contains("-ar"))
        XCTAssertTrue(argumentPairs(args).contains(ArgPair(flag: "-b:a", value: "160k")))
    }

    func testLossyIgnoresBitDepth() throws {
        let preset = ConversionPreset(id: "t", name: "t", outputFormat: .aac, bitrateKbps: 256, sampleRateHz: 44_100, channels: nil, bitDepth: 16)
        let args = try codecArguments(for: preset, output: "out.m4a")
        XCTAssertFalse(args.contains("-sample_fmt"))
        XCTAssertFalse(args.contains("-dither_method"))
    }

    // MARK: - Containers that cannot hold a picture

    func testPictureStreamIsNeverMappedForWAVOggOrOpus() throws {
        let artwork = ArtworkAsset(source: .embedded, hash: "cover",
                                   dimensions: ArtworkDimensions(width: 500, height: 500),
                                   data: try makeImageData())
        for format in [OutputFormat.wav, .ogg, .opus] {
            for mode in ArtworkMode.allCases {
                for metadata in [nil, ConversionMetadata(title: "T", artwork: artwork)] {
                    let preset = ConversionPreset(id: "t", name: "t", outputFormat: format, bitrateKbps: nil,
                                                  sampleRateHz: nil, channels: nil, artworkMode: mode)
                    let service = try makeService(artworkPreparer: PassThroughArtworkPreparer(), presets: [preset])
                    let job = ConversionJob(
                        sourceURL: temporaryDirectory.appendingPathComponent("source.flac"),
                        destinationURL: temporaryDirectory.appendingPathComponent("out.\(format.fileExtension)"),
                        metadata: metadata)
                    let queued = try service.enqueue([job], presetID: "t").first!
                    let command = try service.preparedCommand(for: queued)

                    let what = "\(format) \(mode) artwork: \(metadata != nil)"
                    XCTAssertTrue(command.arguments.contains("-vn"), what)
                    XCTAssertFalse(command.arguments.contains("-c:v"), what)
                    XCTAssertFalse(command.arguments.contains("0:v?"), what)
                    XCTAssertTrue(command.temporaryFiles.isEmpty, what)
                }
            }
        }
    }

    func testAsWrittenDropsArtOnlyWhereTheContainerCannotHoldIt() {
        let opus = ConversionPreset(id: "o", name: "t", outputFormat: .opus, bitrateKbps: 160,
                                    sampleRateHz: nil, channels: nil, artworkMode: .preserve)
        XCTAssertEqual(opus.asWritten.artworkMode, ArtworkMode.none)
        XCTAssertEqual(opus.asWritten.bitrateKbps, 160)
        let flac = ConversionPreset(id: "f", name: "t", outputFormat: .flac, bitrateKbps: nil,
                                    sampleRateHz: nil, channels: nil, artworkMode: .preserve)
        XCTAssertEqual(flac.asWritten, flac)
    }

    // MARK: - Writing the destination

    private func folderContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path)
            .filter { $0 != fakeFFmpegURL.lastPathComponent }
            .sorted()
    }

    private func runWriting(status: Int32, source: URL, destination: URL) throws
        -> (result: ConversionExecutionResult, runner: WritingRunner) {
        let runner = WritingRunner(status: status)
        let service = try makeService(artworkPreparer: PassThroughArtworkPreparer(), commandRunner: runner)
        let result = service.runSingle(ConversionJob(sourceURL: source, destinationURL: destination),
                                       preset: .ipodAAC(bitrate: 192))
        return (result, runner)
    }

    func testASuccessfulRunReplacesTheDestinationFromATemporaryFile() throws {
        let destination = temporaryDirectory.appendingPathComponent("out.m4a")
        try Data("old".utf8).write(to: destination)

        let run = try runWriting(status: 0, source: temporaryDirectory.appendingPathComponent("source.wav"),
                                 destination: destination)

        XCTAssertEqual(run.result.status, .completed)
        XCTAssertEqual(try Data(contentsOf: destination), Data("new".utf8))
        XCTAssertEqual(try folderContents(), ["out.m4a"])
        let arguments = try XCTUnwrap(run.runner.runs.first)
        XCTAssertEqual(Array(arguments.suffix(3).dropLast()), ["-f", "ipod"])
        let written = URL(fileURLWithPath: try XCTUnwrap(arguments.last)).lastPathComponent
        XCTAssertTrue(written.hasPrefix(".cratedigger-convert-"), written)
        XCTAssertTrue(written.hasSuffix(".cdtmp"), written)
    }

    func testAFailedRunLeavesTheDestinationAsItWas() throws {
        let destination = temporaryDirectory.appendingPathComponent("out.m4a")
        try Data("old".utf8).write(to: destination)

        let run = try runWriting(status: 1, source: temporaryDirectory.appendingPathComponent("source.wav"),
                                 destination: destination)

        XCTAssertEqual(run.result.status, .failed)
        XCTAssertEqual(try Data(contentsOf: destination), Data("old".utf8))
        XCTAssertEqual(try folderContents(), ["out.m4a"])
    }

    func testAFailedRunLeavesNoFileBehind() throws {
        let run = try runWriting(status: 1, source: temporaryDirectory.appendingPathComponent("source.wav"),
                                 destination: temporaryDirectory.appendingPathComponent("out.m4a"))

        XCTAssertEqual(run.result.status, .failed)
        XCTAssertEqual(try folderContents(), [])
    }

    func testADestinationThatIsTheSourceIsRefused() throws {
        let source = temporaryDirectory.appendingPathComponent("song.m4a")
        try Data("original".utf8).write(to: source)
        let link = temporaryDirectory.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: temporaryDirectory)

        for destination in [source, link.appendingPathComponent("song.m4a")] {
            let run = try runWriting(status: 0, source: source, destination: destination)

            XCTAssertEqual(run.result.status, .failed, destination.path)
            XCTAssertEqual(run.result.log, ConversionService.sameFileLogMessage)
            XCTAssertTrue(run.runner.runs.isEmpty, "ffmpeg is never started")
            XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        }
    }

    private func makeService(
        artworkPreparer: ArtworkPreparing,
        presets: [ConversionPreset] = ConversionPreset.defaultPresets,
        commandRunner: CommandRunning = StubCommandRunner(),
        fileManager: FileManager = .default
    ) throws -> ConversionService {
        try ConversionService(
            ffmpegExecutableURL: fakeFFmpegURL,
            presets: presets,
            artworkPreparer: artworkPreparer,
            commandRunner: commandRunner,
            fileManager: fileManager
        )
    }

    private func argumentPairs(_ args: [String]) -> Set<ArgPair> {
        var pairs: Set<ArgPair> = []
        guard args.count > 1 else {
            return pairs
        }

        for index in 0..<(args.count - 1) where args[index].hasPrefix("-") {
            let next = args[index + 1]
            if !next.hasPrefix("-") {
                pairs.insert(ArgPair(flag: args[index], value: next))
            }
        }

        return pairs
    }

    private func countOccurrences(of token: String, in args: [String]) -> Int {
        args.filter { $0 == token }.count
    }

    private func indexOfPair(flag: String, value: String, in args: [String]) -> Int? {
        guard args.count > 1 else {
            return nil
        }

        for index in 0..<(args.count - 1) {
            if args[index] == flag && args[index + 1] == value {
                return index
            }
        }

        return nil
    }

    private func lastInputPathIndex(in args: [String]) -> Int? {
        guard args.count > 1 else {
            return nil
        }

        var lastPathIndex: Int?
        for index in 0..<(args.count - 1) where args[index] == "-i" {
            lastPathIndex = index + 1
        }

        return lastPathIndex
    }

    private func makeImageData() throws -> Data {
        let image = NSImage(size: NSSize(width: 500, height: 500))
        image.lockFocus()
        NSColor.orange.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 500, height: 500)).fill()
        image.unlockFocus()

        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        else {
            throw NSError(domain: "ConversionServiceTests", code: 2)
        }

        return jpeg
    }

    private func makeJobs(count: Int) -> [ConversionJob] {
        (0..<count).map { index in
            let sourceURL = temporaryDirectory.appendingPathComponent("source-\(index).wav")
            let outputURL = temporaryDirectory.appendingPathComponent("out-\(index).m4a")
            return ConversionJob(sourceURL: sourceURL, destinationURL: outputURL)
        }
    }
}

private struct ArgPair: Hashable {
    let flag: String
    let value: String
}

/// What a successful ffmpeg leaves: a file at its last argument.
private func writeOutput(_ arguments: [String], _ contents: String = "new") throws {
    try Data(contents.utf8).write(to: URL(fileURLWithPath: arguments.last ?? ""))
}

/// The job's source: the path after `-i`.
private func inputPath(_ arguments: [String]) -> String {
    guard let flag = arguments.firstIndex(of: "-i"), flag + 1 < arguments.count else { return "" }
    return arguments[flag + 1]
}

/// Writes a file where it is told to (partial or not), then exits with `status`.
private final class WritingRunner: CommandRunning, @unchecked Sendable {
    private let status: Int32
    private let lock = NSLock()
    private var recorded: [[String]] = []
    var runs: [[String]] { lock.withLock { recorded } }

    init(status: Int32) {
        self.status = status
    }

    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        lock.withLock { recorded.append(arguments) }
        try writeOutput(arguments)
        return CommandOutput(terminationStatus: status, standardOutput: "", standardError: "")
    }
}

private struct StubCommandRunner: CommandRunning {
    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        try writeOutput(arguments)
        return CommandOutput(terminationStatus: 0, standardOutput: "ok", standardError: "")
    }
}

/// Scrambles completion order: the first job sleeps longest, the second
/// sleeps briefly and fails, the rest return immediately.
private struct DelayingSelectiveFailureRunner: CommandRunning {
    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        let source = inputPath(arguments)
        if source.contains("source-0") {
            Thread.sleep(forTimeInterval: 0.3)
        }
        if source.contains("source-1") {
            Thread.sleep(forTimeInterval: 0.15)
            return CommandOutput(terminationStatus: 1, standardOutput: "", standardError: "boom out-1")
        }
        try writeOutput(arguments)
        return CommandOutput(terminationStatus: 0, standardOutput: "", standardError: "ffmpeg noise")
    }
}

/// Records every source it is asked to convert, and fails the one whose
/// path contains `failing`.
private final class RecordingFailingRunner: CommandRunning, @unchecked Sendable {
    private let failing: String?
    private let lock = NSLock()
    private var recorded: [String] = []

    init(failing: String?) {
        self.failing = failing
    }

    var sources: [String] {
        lock.withLock { recorded }
    }

    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        let source = inputPath(arguments)
        lock.withLock { recorded.append(source) }
        if let failing, source.contains(failing) {
            return CommandOutput(terminationStatus: 1, standardOutput: "", standardError: "boom \(failing)")
        }
        try writeOutput(arguments)
        return CommandOutput(terminationStatus: 0, standardOutput: "", standardError: "")
    }
}

private struct ThrowingCommandRunner: CommandRunning {
    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        throw NSError(domain: "ConversionServiceTests", code: 77)
    }
}

private struct PassThroughArtworkPreparer: ArtworkPreparing {
    func prepareCompatibleArtwork(asset: ArtworkAsset, profile: DeviceProfile) throws -> ArtworkAsset {
        asset
    }
}

private struct ThrowingArtworkPreparer: ArtworkPreparing {
    func prepareCompatibleArtwork(asset: ArtworkAsset, profile: DeviceProfile) throws -> ArtworkAsset {
        throw NSError(domain: "ConversionServiceTests", code: 3)
    }
}

private final class RecordingArtworkPreparer: ArtworkPreparing {
    var recordedMaxDimension: Int?

    func prepareCompatibleArtwork(asset: ArtworkAsset, profile: DeviceProfile) throws -> ArtworkAsset {
        asset
    }

    func prepareCompatibleArtwork(asset: ArtworkAsset, profile: DeviceProfile, maxDimension: Int?) throws -> ArtworkAsset {
        recordedMaxDimension = maxDimension
        return asset
    }
}

private final class TrackingFileManager: FileManager {
    private let customTemporaryDirectory: URL

    init(temporaryDirectory: URL) {
        self.customTemporaryDirectory = temporaryDirectory
        super.init()
    }

    override var temporaryDirectory: URL {
        customTemporaryDirectory
    }
}
#endif
