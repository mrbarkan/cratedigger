#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// The ffmpeg flags that decide whether a tag edit reaches the file at all.
final class MetadataEditorArgumentTests: XCTestCase {
    /// Stands in for ffmpeg: records the arguments and writes the output file.
    private final class RecordingRunner: CommandRunning {
        private(set) var arguments: [String] = []

        func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
            self.arguments = arguments
            try Data("rewritten".utf8).write(to: URL(fileURLWithPath: arguments[arguments.count - 1]))
            return CommandOutput(terminationStatus: 0, standardOutput: "", standardError: "")
        }
    }

    private func writeArguments(fileExtension: String, metadata: ConversionMetadata) throws -> [String] {
        try withTemporaryDirectory(prefix: "MetadataEditorArgumentTests") { directory -> [String] in
            let file = directory.appendingPathComponent("song.\(fileExtension)")
            try Data("audio".utf8).write(to: file)
            let runner = RecordingRunner()
            let editor = try MetadataEditorService(
                ffmpegExecutableURL: URL(fileURLWithPath: "/usr/bin/true"), commandRunner: runner)
            try editor.writeMetadata(to: file, metadata: metadata)
            return runner.arguments
        }
    }

    /// The values following each occurrence of `flag`.
    private func values(of flag: String, in arguments: [String]) -> [String] {
        arguments.indices.dropLast().filter { arguments[$0] == flag }.map { arguments[$0 + 1] }
    }

    func testAIFFAlwaysKeepsItsID3Tags() throws {
        for ext in ["aif", "aiff", "aifc"] {
            XCTAssertEqual(
                MetadataEditorService.outputFormatArguments(for: URL(fileURLWithPath: "/a/b.\(ext)")),
                ["-f", "aiff", "-write_id3v2", "1"])
        }
        let written = try writeArguments(fileExtension: "aiff", metadata: ConversionMetadata(title: "T"))
        XCTAssertEqual(values(of: "-write_id3v2", in: written), ["1"])

        let stripped = MetadataEditorService.stripArtworkArguments(
            input: URL(fileURLWithPath: "/a/b.aiff"), output: URL(fileURLWithPath: "/a/.tmp.cdtmp"))
        XCTAssertEqual(values(of: "-write_id3v2", in: stripped), ["1"])
    }

    func testOggAndOpusTagsAreWrittenOnTheAudioStreamToo() throws {
        for ext in ["ogg", "opus"] {
            let written = try writeArguments(
                fileExtension: ext, metadata: ConversionMetadata(title: "New", artist: ""))
            XCTAssertEqual(values(of: "-metadata:s:a:0", in: written), ["title=New", "artist="], ext)
        }
        let flac = try writeArguments(fileExtension: "flac", metadata: ConversionMetadata(title: "New"))
        XCTAssertEqual(values(of: "-metadata:s:a:0", in: flac), [])
    }

    /// The ADTS muxer writes no ID3 tag unless asked, so a rewrite without
    /// this strips every tag the file had.
    func testAACKeepsItsID3Tags() throws {
        XCTAssertEqual(
            MetadataEditorService.outputFormatArguments(for: URL(fileURLWithPath: "/a/b.aac")),
            ["-f", "adts", "-write_id3v2", "1"])
        let written = try writeArguments(fileExtension: "aac", metadata: ConversionMetadata(title: "T"))
        XCTAssertEqual(values(of: "-write_id3v2", in: written), ["1"])
        XCTAssertEqual(values(of: "-f", in: written), ["adts"])

        let stripped = MetadataEditorService.stripArtworkArguments(
            input: URL(fileURLWithPath: "/a/b.aac"), output: URL(fileURLWithPath: "/a/.tmp.cdtmp"))
        XCTAssertEqual(values(of: "-write_id3v2", in: stripped), ["1"])
    }

    func testAnAACFileCannotTakeACover() throws {
        let runner = RecordingRunner()
        let editor = try MetadataEditorService(
            ffmpegExecutableURL: URL(fileURLWithPath: "/usr/bin/true"), commandRunner: runner)
        XCTAssertThrowsError(try editor.embedArtwork(to: URL(fileURLWithPath: "/a/b.aac"),
                                                     imageURL: URL(fileURLWithPath: "/a/c.jpg"))) { error in
            XCTAssertTrue(error.localizedDescription.contains("M4A"), error.localizedDescription)
        }
        XCTAssertEqual(runner.arguments, [])
    }

    /// Unmarked, a FLAC's picture is written as "Other", and macOS then says
    /// the file has none.
    func testACoverIsMarkedAsTheFrontCover() throws {
        try withTemporaryDirectory(prefix: "MetadataEditorArgumentTests") { directory in
            let file = directory.appendingPathComponent("song.flac")
            try Data("audio".utf8).write(to: file)
            let runner = RecordingRunner()
            try MetadataEditorService(ffmpegExecutableURL: URL(fileURLWithPath: "/usr/bin/true"), commandRunner: runner)
                .embedArtwork(to: file, imageURL: directory.appendingPathComponent("cover.jpg"))
            XCTAssertEqual(values(of: "-metadata:s:v:0", in: runner.arguments),
                           ["title=Album cover", "comment=Cover (front)"])
        }
    }

    func testWAVNamesTheTagsItCannotHold() {
        let metadata = ConversionMetadata(title: "T", albumArtist: "AA", album: "Al", compilation: true,
                                          trackNumber: 1, trackTotal: 9, discNumber: 1, discTotal: 2,
                                          year: 1997, genre: "Jazz", comment: "c")
        XCTAssertEqual(
            MetadataEditorService.unstorableFields(of: metadata, in: URL(fileURLWithPath: "/a/b.WAV")),
            ["Album Artist", "Disc #", "Disc Total", "Compilation"])
        XCTAssertEqual(
            MetadataEditorService.unstorableFields(of: metadata, in: URL(fileURLWithPath: "/a/b.flac")), [])
        // Nothing is lost by a field that is empty or left alone.
        XCTAssertEqual(
            MetadataEditorService.unstorableFields(of: ConversionMetadata(albumArtist: "", compilation: false),
                                                   in: URL(fileURLWithPath: "/a/b.wav")), [])
    }

    /// Stands in for an ffmpeg that refuses every rewrite.
    private final class RefusingRunner: CommandRunning {
        private(set) var runs = 0
        func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
            runs += 1
            return CommandOutput(terminationStatus: 1, standardOutput: "", standardError: "Unsupported codec id")
        }
    }

    /// ffmpeg can't write a cover into Ogg or AAC, so the retry without art
    /// would strip a good one.
    func testAnOggFileIsNeverRetriedWithoutItsCover() throws {
        try withTemporaryDirectory(prefix: "MetadataEditorOggCover") { directory in
            for (ext, runs) in [("ogg", 1), ("opus", 1), ("aac", 1), ("flac", 2)] {
                let file = directory.appendingPathComponent("song.\(ext)")
                try Data("audio".utf8).write(to: file)
                let runner = RefusingRunner()
                let editor = try MetadataEditorService(
                    ffmpegExecutableURL: URL(fileURLWithPath: "/usr/bin/true"), commandRunner: runner)
                XCTAssertThrowsError(try editor.writeMetadata(to: file, metadata: ConversionMetadata(title: "T")))
                XCTAssertEqual(runner.runs, runs, ext)
                XCTAssertEqual(try Data(contentsOf: file), Data("audio".utf8), ext)
            }
        }
    }

    /// Against the real ffmpeg, where one is installed: an AAC file still has
    /// its tags after a write that names one of them.
    func testAACTagsSurviveARealRewrite() throws {
        let locator = ExternalToolLocator()
        guard let ffmpeg = try? locator.resolveRequired(.ffmpeg).url,
              let probe = try? MetadataProbeService() else {
            throw XCTSkip("ffmpeg and ffprobe are not installed")
        }
        try withTemporaryDirectory(prefix: "MetadataEditorAAC") { directory in
            let file = directory.appendingPathComponent("song.aac")
            let made = try ProcessCommandRunner().run(executableURL: ffmpeg, arguments: [
                "-v", "error", "-f", "lavfi", "-i", "sine=duration=0.2", "-c:a", "aac",
                "-metadata", "title=Old", "-metadata", "artist=A", "-metadata", "date=1997-03-14",
                "-f", "adts", "-write_id3v2", "1", file.path])
            XCTAssertEqual(made.terminationStatus, 0, made.standardError)

            try MetadataEditorService(ffmpegExecutableURL: ffmpeg)
                .writeMetadata(to: file, metadata: ConversionMetadata(genre: "Jazz"))

            let tags = try probe.probe(url: file).formatTags
            XCTAssertEqual(tags["title"], "Old")
            XCTAssertEqual(tags["artist"], "A")
            XCTAssertEqual(tags["date"], "1997-03-14")
            XCTAssertEqual(tags["genre"], "Jazz")
        }
    }
}
#endif
