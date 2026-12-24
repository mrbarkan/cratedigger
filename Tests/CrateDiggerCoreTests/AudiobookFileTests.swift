#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// An .m4b is an .m4a by another name, and has to stay one all the way through.
final class AudiobookFileTests: XCTestCase {
    private final class NoTagsProbe: MetadataProbing {
        func probe(url: URL) throws -> ProbedMetadata {
            ProbedMetadata(formatName: "mov,mp4,m4a", formatBitRateBps: nil, formatTags: [:], streams: [])
        }
    }

    func testScanPicksUpAnM4B() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("m4b-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data().write(to: directory.appendingPathComponent("Book.M4B"))

        let tracks = await LibraryScanService(metadataProbe: NoTagsProbe()).scanFolder(directory)

        XCTAssertEqual(tracks.map(\.track.fileURL.lastPathComponent), ["Book.M4B"])
        XCTAssertTrue(LibraryScanService.knownAudioExtensions.contains("m4b"))
    }

    func testAnM4BMayBeWrittenToADevice() throws {
        XCTAssertNoThrow(try DeviceWritePolicy(musicSubpath: "Music").checkWrite("Music/A/Book.m4b", role: .audio))
    }

    func testAConvertedM4BStaysOneInAnMP4Container() {
        let book = URL(fileURLWithPath: "/Music/Book.M4B")
        XCTAssertEqual(OutputFormat.extensionKeepingBooks("m4a", for: book), "m4b")
        XCTAssertEqual(OutputFormat.extensionKeepingBooks("mp3", for: book), "mp3")
        XCTAssertEqual(OutputFormat.extensionKeepingBooks("m4a", for: URL(fileURLWithPath: "/Music/Song.flac")), "m4a")

        let track = LoadedTrack(
            track: AudioTrack(fileURL: book, title: "Book", artist: "A", album: "B", durationSeconds: 1),
            metadata: ConversionMetadata())
        let planned = OutputPathPlanner().planDestination(
            for: track, preset: .genericAAC, destinationRoot: URL(fileURLWithPath: "/Out", isDirectory: true),
            sourceRoot: nil, folderMode: .flat,
            templateConfig: FolderTemplateConfig(preset: .yearArtistAlbum,
                                                 tokenOrder: TemplatePreset.yearArtistAlbum.defaultTokenOrder))
        XCTAssertEqual(planned.destinationURL.lastPathComponent, "Book.m4b")
    }

    /// Against the real ffmpeg, where one is installed: both chapter lists
    /// (Nero's `chpl` and the text track) and the media kind are still there
    /// after every way of rewriting the file.
    func testChaptersSurviveEveryRewrite() async throws {
        let locator = ExternalToolLocator()
        guard let ffmpeg = try? locator.resolveRequired(.ffmpeg).url,
              let ffprobe = try? locator.resolveRequired(.ffprobe).url else {
            throw XCTSkip("ffmpeg and ffprobe are not installed")
        }
        try await withTemporaryDirectory(prefix: "AudiobookChapters") { directory in
            let runner = ProcessCommandRunner()
            func run(_ tool: URL, _ arguments: [String]) throws -> String {
                let output = try runner.run(executableURL: tool, arguments: arguments)
                XCTAssertEqual(output.terminationStatus, 0, output.standardError)
                return output.standardOutput
            }
            func check(_ file: URL, _ step: String) throws {
                let chapters = try run(ffprobe, ["-v", "error", "-show_entries", "chapter_tags=title",
                                                 "-of", "csv=p=0", file.path])
                XCTAssertEqual(chapters.split(whereSeparator: \.isNewline).map(String.init), ["One", "Two"], step)
                let data = try Data(contentsOf: file)
                XCTAssertNotNil(data.range(of: Data("chpl".utf8)), step)
                XCTAssertNotNil(data.range(of: Data("chap".utf8)), step)
                let kind = try run(ffprobe, ["-v", "error", "-show_entries", "format_tags=media_type",
                                             "-of", "csv=p=0", file.path])
                XCTAssertEqual(kind.trimmingCharacters(in: .whitespacesAndNewlines), "2", step)
            }

            let list = directory.appendingPathComponent("chapters.txt")
            try (";FFMETADATA1\nmedia_type=2\n"
                 + "[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=500\ntitle=One\n"
                 + "[CHAPTER]\nTIMEBASE=1/1000\nSTART=500\nEND=1000\ntitle=Two\n")
                .write(to: list, atomically: true, encoding: .utf8)
            let book = directory.appendingPathComponent("book.m4b")
            // The tags ahead of the audio, so a longer tag moves every position.
            _ = try run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "sine=duration=1", "-i", list.path,
                                 "-map", "0:a", "-map_metadata", "1", "-map_chapters", "1", "-c:a", "aac",
                                 "-movflags", "+faststart", "-f", "ipod", book.path])
            let cover = directory.appendingPathComponent("cover.jpg")
            _ = try run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "color=red:size=64x64",
                                 "-frames:v", "1", cover.path])
            try check(book, "made")
            let scans = await LibraryScanService().scanFolder(book)
            let scanned = try XCTUnwrap(scans.first)
            XCTAssertGreaterThan(scanned.track.durationSeconds, 0.9)
            XCTAssertTrue(scanned.metadata.customTagPairs.contains(MetadataTagPair(key: "media_type", value: "2")))

            let editor = try MetadataEditorService(ffmpegExecutableURL: ffmpeg)
            try editor.writeMetadata(to: book, metadata: ConversionMetadata(title: "A much longer title"))
            try check(book, "native tags")
            try editor.embedArtwork(to: book, imageURL: cover)
            try check(book, "native cover")
            try editor.stripArtwork(from: book)
            try check(book, "native strip")

            // The ffmpeg fallbacks, which run for a layout the native writer can't read.
            let embedded = directory.appendingPathComponent("embedded.m4b")
            _ = try run(ffmpeg, ["-v", "error", "-i", book.path, "-i", cover.path, "-map", "0:a", "-map", "1:0",
                                 "-c", "copy", "-map_metadata", "0", "-disposition:v", "attached_pic",
                                 "-f", "ipod", embedded.path])
            try check(embedded, "ffmpeg cover")
            let stripped = directory.appendingPathComponent("stripped.m4b")
            _ = try run(ffmpeg, MetadataEditorService.stripArtworkArguments(input: embedded, output: stripped))
            try check(stripped, "ffmpeg strip")

            let service = try ConversionService(ffmpegExecutableURL: ffmpeg)
            let alac = ConversionPreset(id: "alac", name: "ALAC", outputFormat: .alac, bitrateKbps: nil,
                                        sampleRateHz: nil, channels: nil, deviceProfile: .generic,
                                        tagMode: .auto, artworkMode: .compatReembed)
            for preset in [ConversionPreset.ipodAAC(), alac] {
                let output = directory.appendingPathComponent("\(preset.id).m4b")
                let result = service.runSingle(
                    ConversionJob(sourceURL: embedded, destinationURL: output,
                                  metadata: ConversionMetadata(title: "Converted")),
                    preset: preset)
                XCTAssertEqual(result.status, .completed, result.log)
                try check(output, preset.id)
            }

            let mp3 = directory.appendingPathComponent("book.mp3")
            let result = service.runSingle(
                ConversionJob(sourceURL: book, destinationURL: mp3, metadata: scanned.metadata),
                preset: .ipodMP3())
            XCTAssertEqual(result.status, .completed, result.log)
            let kept = try run(ffprobe, ["-v", "error", "-show_chapters", "-show_entries",
                                         "format_tags=MEDIATYPE", "-of", "default=nw=1", mp3.path])
            XCTAssertTrue(kept.contains("TAG:MEDIATYPE=Audiobook"), kept)
            XCTAssertTrue(kept.contains("TAG:title=Two"), kept)
        }
    }
}
#endif
