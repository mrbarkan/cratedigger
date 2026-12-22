#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// Tag edits on files built here byte by byte, so what must survive an edit is
/// compared exactly. Every edit goes through `MetadataEditorService`, whose
/// ffmpeg is a stand-in that records being asked.
final class NativeTagWriterTests: XCTestCase {

    // MARK: - Running an edit

    private final class Runner: CommandRunning {
        private(set) var runs = 0
        func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
            runs += 1
            try Data("ffmpeg".utf8).write(to: URL(fileURLWithPath: arguments[arguments.count - 1]))
            return CommandOutput(terminationStatus: 0, standardOutput: "", standardError: "")
        }
    }

    private func edited(
        _ bytes: [UInt8], ext: String = "mp3", ffmpegRuns: Int = 0,
        file: StaticString = #filePath, line: UInt = #line,
        _ edit: (MetadataEditorService, URL) throws -> Void
    ) throws -> [UInt8] {
        try withTemporaryDirectory(prefix: "NativeTagWriter") { directory in
            let url = directory.appendingPathComponent("song.\(ext)")
            try Data(bytes).write(to: url)
            let runner = Runner()
            let editor = try MetadataEditorService(
                ffmpegExecutableURL: URL(fileURLWithPath: "/usr/bin/true"), commandRunner: runner)
            defer {
                XCTAssertEqual(runner.runs, ffmpegRuns, "ffmpeg runs", file: file, line: line)
                let left = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
                XCTAssertEqual(left?.filter { $0.hasPrefix(".cratedigger") }, [], file: file, line: line)
            }
            try edit(editor, url)
            return [UInt8](try Data(contentsOf: url))
        }
    }

    private func writing(_ metadata: ConversionMetadata, to bytes: [UInt8], ext: String = "mp3",
                         file: StaticString = #filePath, line: UInt = #line) throws -> [UInt8] {
        try edited(bytes, ext: ext, file: file, line: line) { try $0.writeMetadata(to: $1, metadata: metadata) }
    }

    // MARK: - ID3 fixtures

    /// Two MPEG frames' worth of bytes, starting with a real frame header.
    private let audio: [UInt8] = [0xFF, 0xFB, 0x90, 0x00] + (0..<900).map { UInt8($0 % 251) }

    private struct Frame: Equatable, CustomStringConvertible {
        var id: String
        var body: [UInt8]
        var flags: [UInt8] = [0, 0]
        var description: String { "\(id)[\(body.count)]" }
    }

    private static func bytes(_ value: Int, _ count: Int) -> [UInt8] {
        (0..<count).map { UInt8((value >> (8 * (count - 1 - $0))) & 0xFF) }
    }
    private static func synchsafe(_ value: Int) -> [UInt8] {
        [21, 14, 7, 0].map { UInt8((value >> $0) & 0x7F) }
    }
    private func text(_ string: String) -> [UInt8] { [0] + Array(string.utf8) }

    private func tag(_ frames: [Frame], version: UInt8 = 3, flags: UInt8 = 0, padding: Int = 20,
                     plainSizes: Bool = false, body transform: ([UInt8]) -> [UInt8] = { $0 }) -> [UInt8] {
        var body: [UInt8] = []
        for frame in frames {
            body += Array(frame.id.utf8)
            switch version {
            case 2: body += Self.bytes(frame.body.count, 3)
            case 4 where !plainSizes: body += Self.synchsafe(frame.body.count) + frame.flags
            default: body += Self.bytes(frame.body.count, 4) + frame.flags
            }
            body += frame.body
        }
        body = transform(body) + [UInt8](repeating: 0, count: padding)
        return Array("ID3".utf8) + [version, 0, flags] + Self.synchsafe(body.count) + body
    }

    /// Reads back what the writer made: a plain tag with no flags on it.
    private func read(_ file: [UInt8], line: UInt = #line) -> (version: UInt8, frames: [Frame], rest: [UInt8]) {
        guard file.count > 10, Array(file[0..<3]) == Array("ID3".utf8) else { return (0, [], file) }
        let version = file[3]
        XCTAssertEqual(file[5], 0, "header flags", line: line)
        let size = file[6..<10].reduce(0) { $0 << 7 | Int($1) }
        var at = 10
        var frames: [Frame] = []
        let idLength = version == 2 ? 3 : 4
        while at < 10 + size, file[at] != 0 {
            let id = String(decoding: file[at..<at + idLength], as: UTF8.self)
            at += idLength
            let sizeBytes = file[at..<at + idLength]
            let length = sizeBytes.reduce(0) { version == 4 ? $0 << 7 | Int($1) : $0 << 8 | Int($1) }
            at += idLength
            var flags: [UInt8] = [0, 0]
            if version > 2 { flags = Array(file[at..<at + 2]); at += 2 }
            frames.append(Frame(id: id, body: Array(file[at..<at + length]), flags: flags))
            at += length
        }
        return (version, frames, Array(file[(10 + size)...]))
    }

    private func value(_ id: String, in frames: [Frame]) -> String? {
        guard let body = frames.first(where: { $0.id == id })?.body, let encoding = body.first else { return nil }
        let data = Data(body.dropFirst())
        return String(data: data, encoding: encoding == 1 ? .utf16 : encoding == 3 ? .utf8 : .isoLatin1)
    }

    /// What Serato, Traktor and players keep in an MP3, and a comment with a name.
    private var others: [Frame] {
        [Frame(id: "GEOB", body: [0] + Array("application/octet-stream\0\0Serato Markers2\0".utf8) + (0...255).map { UInt8($0) }),
         Frame(id: "POPM", body: Array("a@b.c\0".utf8) + [196, 0, 0, 0, 5]),
         Frame(id: "UFID", body: Array("http://musicbrainz.org\0abc-123".utf8)),
         Frame(id: "PRIV", body: Array("TRAKTOR4\0xyz".utf8)),
         Frame(id: "COMM", body: [0] + Array("engiTunNORM\0 0000".utf8)),
         Frame(id: "TXXX", body: text("replaygain_track_gain\0-3 dB")),
         Frame(id: "ZZZ9", body: [1, 2, 3])]
    }

    // MARK: - ID3: what an edit leaves alone

    func testAnEditKeepsEveryOtherFrameAndTheAudio() throws {
        for version in [UInt8(3), 4] {
            let before = [Frame(id: "TIT2", body: text("Song")), Frame(id: "TCON", body: text("Rock"))] + others
            let after = read(try writing(ConversionMetadata(genre: "Jazz"), to: tag(before, version: version) + audio))
            XCTAssertEqual(after.version, version)
            XCTAssertEqual(after.rest, audio)
            XCTAssertEqual(value("TCON", in: after.frames), "Jazz")
            XCTAssertEqual(after.frames.filter { $0.id != "TCON" }, before.filter { $0.id != "TCON" })
        }
    }

    func testAnOldThreeLetterTagStaysOne() throws {
        let before = [Frame(id: "TT2", body: text("Song")),
                      Frame(id: "GEO", body: [0, 9, 9]), Frame(id: "POP", body: Array("x\0".utf8) + [5])]
        let after = read(try writing(ConversionMetadata(artist: "Björk", trackNumber: 3, trackTotal: 9),
                                     to: tag(before, version: 2) + audio))
        XCTAssertEqual(after.version, 2)
        XCTAssertEqual(Array(after.frames.prefix(3)), before)
        XCTAssertEqual(value("TP1", in: after.frames), "Björk")
        XCTAssertEqual(value("TRK", in: after.frames), "3/9")
        XCTAssertEqual(after.rest, audio)
    }

    /// Old iTunes wrote 2.4 frame sizes as plain numbers.
    func testATag24WithPlainSizesIsRead() throws {
        let big = Frame(id: "GEOB", body: [UInt8](repeating: 7, count: 300))
        let bytes = tag([big, Frame(id: "TIT2", body: text("Song"))], version: 4, plainSizes: true)
        let after = read(try writing(ConversionMetadata(title: "New"), to: bytes + audio))
        XCTAssertEqual(after.frames.first, big)
        XCTAssertEqual(value("TIT2", in: after.frames), "New")
    }

    func testAnUnsynchronisedTagIsRead() throws {
        // Every FF is followed by an inserted 00.
        func unsync(_ bytes: [UInt8]) -> [UInt8] { bytes.flatMap { $0 == 0xFF ? [0xFF, 0x00] : [$0] } }
        let frame = Frame(id: "GEOB", body: [0, 0xFF, 0xE0, 0xFF, 0x00, 1])
        let v3 = read(try writing(ConversionMetadata(title: "New"),
                                  to: tag([frame], flags: 0x80, body: unsync) + audio))
        XCTAssertEqual(v3.frames.first, frame)
        XCTAssertEqual(v3.rest, audio)

        // In 2.4 the frames are stored that way one by one, and say so themselves.
        let stored = Frame(id: "GEOB", body: unsync(frame.body))
        let v4 = read(try writing(ConversionMetadata(title: "New"), to: tag([stored], version: 4, flags: 0x80) + audio))
        XCTAssertEqual(v4.frames.first, Frame(id: "GEOB", body: stored.body, flags: [0, 0x02]))
    }

    func testAnExtendedHeaderIsSkipped() throws {
        let extended = Self.bytes(6, 4) + [UInt8](repeating: 0, count: 6)
        let after = read(try writing(ConversionMetadata(title: "New"),
                                     to: tag(others, flags: 0x40, body: { extended + $0 }) + audio))
        XCTAssertEqual(Array(after.frames.dropLast()), others)
    }

    // MARK: - ID3: fields

    func testEveryFieldReachesItsFrame() throws {
        let metadata = ConversionMetadata(title: "Té", artist: "日本", albumArtist: "AA", album: "Al", compilation: true,
                                          trackNumber: 3, trackTotal: 9, discNumber: 1, year: 1997, genre: "Jazz",
                                          comment: "hi")
        for (version, year) in [(UInt8(3), "TYER"), (4, "TDRC")] {
            let frames = read(try writing(metadata, to: tag([Frame(id: "TSSE", body: text("x"))], version: version) + audio)).frames
            XCTAssertEqual(value("TIT2", in: frames), "Té")
            XCTAssertEqual(value("TPE1", in: frames), "日本")
            XCTAssertEqual(value("TPE2", in: frames), "AA")
            XCTAssertEqual(value("TALB", in: frames), "Al")
            XCTAssertEqual(value("TCMP", in: frames), "1")
            XCTAssertEqual(value("TRCK", in: frames), "3/9")
            XCTAssertEqual(value("TPOS", in: frames), "1")
            XCTAssertEqual(value(year, in: frames), "1997")
            XCTAssertEqual(value("TCON", in: frames), "Jazz")
            XCTAssertEqual(frames.filter { $0.id == "COMM" }.count, 1)
        }
    }

    func testAClearedFieldIsRemoved() throws {
        let frames = read(try writing(ConversionMetadata(genre: ""),
                                      to: tag([Frame(id: "TCON", body: text("Rock"))] + others) + audio)).frames
        XCTAssertEqual(frames, others)
    }

    func testTheSameYearKeepsItsFullDate() throws {
        let v3 = [Frame(id: "TYER", body: text("1997")), Frame(id: "TDAT", body: text("1606"))]
        XCTAssertEqual(read(try writing(ConversionMetadata(year: 1997), to: tag(v3) + audio)).frames, v3)
        let v4 = [Frame(id: "TDRC", body: text("1997-06-16"))]
        XCTAssertEqual(read(try writing(ConversionMetadata(year: 1997), to: tag(v4, version: 4) + audio)).frames, v4)
    }

    /// A day and month belong to the year they were written with.
    func testANewYearDropsTheOldDate() throws {
        let v3 = [Frame(id: "TYER", body: text("1997")), Frame(id: "TDAT", body: text("1606")),
                  Frame(id: "TORY", body: text("1973"))]
        let frames = read(try writing(ConversionMetadata(year: 2001), to: tag(v3) + audio)).frames
        XCTAssertEqual(value("TYER", in: frames), "2001")
        XCTAssertEqual(frames.map(\.id).sorted(), ["TORY", "TYER"], "the original year is another field")
    }

    /// Earlier versions left copies in TXXX frames, which would answer for the
    /// old value on the next scan.
    func testAStaleCopyInAFreeTextFrameGoesWithTheField() throws {
        let before = [Frame(id: "TXXX", body: text("albumartist\0Old")), Frame(id: "TXXX", body: text("year\01990")),
                      Frame(id: "TXXX", body: text("MOOD\0calm"))]
        let frames = read(try writing(ConversionMetadata(albumArtist: "New", year: 1997), to: tag(before) + audio)).frames
        XCTAssertEqual(frames.filter { $0.id == "TXXX" }, [before[2]])
    }

    func testACommentReplacesThePlainOneOnly() throws {
        let plain = Frame(id: "COMM", body: [0] + Array("deu\0alt".utf8))
        let frames = read(try writing(ConversionMetadata(comment: "neu"), to: tag([plain] + others) + audio)).frames
        XCTAssertEqual(frames.filter { $0.id == "COMM" },
                       [Frame(id: "COMM", body: [0] + Array("deu\0neu".utf8)), others[4]])
    }

    func testAFileWithNoTagGetsOne() throws {
        let after = read(try writing(ConversionMetadata(title: "New"), to: audio))
        XCTAssertEqual(value("TIT2", in: after.frames), "New")
        XCTAssertEqual(after.rest, audio)
    }

    /// The old 128-byte tag at a file's end.
    private func v1(title: [UInt8] = [], artist: String = "", album: String = "", year: String = "",
                    comment: String = "", track: UInt8 = 0, genre: UInt8 = 255) -> [UInt8] {
        func field(_ bytes: [UInt8], _ length: Int) -> [UInt8] {
            bytes + [UInt8](repeating: 0, count: length - bytes.count)
        }
        return Array("TAG".utf8) + field(title, 30) + field(Array(artist.utf8), 30) + field(Array(album.utf8), 30)
            + field(Array(year.utf8), 4) + field(Array(comment.utf8), 28) + [0, track, genre]
    }

    /// Its values move into the new tag, which would otherwise hide them. It
    /// stays, with the edited fields changed there too.
    func testAnOldTrailingTagMovesIntoTheNewOne() throws {
        let song = Array("Song".utf8)
        let old = v1(title: song, artist: "Artist", album: "Album", year: "1997", comment: "note", track: 7, genre: 17)
        let after = read(try writing(ConversionMetadata(album: "New", genre: "Jazz"), to: audio + old))
        XCTAssertEqual(value("TIT2", in: after.frames), "Song")
        XCTAssertEqual(value("TPE1", in: after.frames), "Artist")
        XCTAssertEqual(value("TALB", in: after.frames), "New")
        XCTAssertEqual(value("TYER", in: after.frames), "1997")
        XCTAssertEqual(value("TRCK", in: after.frames), "7")
        XCTAssertEqual(value("TCON", in: after.frames), "Jazz")
        XCTAssertEqual(after.rest, audio + v1(title: song, artist: "Artist", album: "New", year: "1997",
                                              comment: "note", track: 7))
    }

    /// A tag holding only a cover or cue points hides nothing yet, so what the
    /// app shows for the file comes from the old one.
    func testAnOldTrailingTagIsReadBesideATagWithNoNames() throws {
        let old = v1(title: Array("Song".utf8), artist: "Artist", album: "Album", genre: 17)
        let before = [others[0], Frame(id: "TCON", body: text("Dub"))]
        let bytes = tag(before) + audio + old
        let after = read(try edited(bytes) { try $0.stripArtwork(from: $1) })
        XCTAssertEqual(Array(after.frames.prefix(2)), before, "a field the newer tag has is not replaced")
        XCTAssertEqual(value("TIT2", in: after.frames), "Song")
        XCTAssertEqual(value("TPE1", in: after.frames), "Artist")
        XCTAssertEqual(value("TALB", in: after.frames), "Album")
        XCTAssertEqual(after.rest, audio + old)
    }

    func testAnOldTrailingTagBesideANamedOneIsOnlyKept() throws {
        let old = v1(title: Array("Song".utf8), artist: "Artist")
        let after = read(try writing(ConversionMetadata(year: 2001), to: tag([Frame(id: "TIT2", body: text("T"))]) + audio + old))
        XCTAssertEqual(after.frames.map(\.id), ["TIT2", "TYER"])
        XCTAssertEqual(after.rest, audio + v1(title: Array("Song".utf8), artist: "Artist", year: "2001"))
    }

    func testAnOldTrailingTagInUTF8IsReadAsThat() throws {
        for (stored, expected) in [(Array("Björk".utf8), "Björk"), ([0x42, 0x6A, 0xF6, 0x72, 0x6B], "Björk"),
                                   (Array(("a" + String(repeating: "ö", count: 15)).utf8.prefix(30)),
                                    "a" + String(repeating: "ö", count: 14))] {
            let after = read(try writing(ConversionMetadata(album: "A"), to: audio + v1(title: stored)))
            XCTAssertEqual(value("TIT2", in: after.frames), expected)
        }
    }

    // MARK: - ID3: layouts it does not take on

    func testAFileItCannotReadGoesToFFmpeg() throws {
        let out = try edited(Array("no audio here".utf8), ffmpegRuns: 1) {
            try $0.writeMetadata(to: $1, metadata: ConversionMetadata(title: "T"))
        }
        XCTAssertEqual(out, Array("ffmpeg".utf8))
    }

    /// ffmpeg would drop the cue points, so the file is left as it is.
    func testAnUnreadableTagHoldingCuePointsIsLeftAlone() throws {
        let bytes = tag(others) + tag([Frame(id: "TIT2", body: text("Second"))]) + audio
        let out = try edited(bytes) { editor, url in
            XCTAssertThrowsError(try editor.writeMetadata(to: url, metadata: ConversionMetadata(title: "T"))) {
                XCTAssertTrue($0.localizedDescription.contains("left unchanged"), $0.localizedDescription)
            }
            XCTAssertThrowsError(try editor.stripArtwork(from: url))
        }
        XCTAssertEqual(out, bytes)
    }

    /// ffmpeg would drop an APE tag, with its ReplayGain and MP3Gain's undo data.
    func testAnAPETagIsKept() throws {
        let ape = Array("APETAGEX".utf8) + [UInt8](repeating: 0, count: 24)
        for start in [[], tag(others)] {
            for end in [ape, ape + v1(genre: 255)] {
                let after = read(try writing(ConversionMetadata(genre: "Dub"), to: start + audio + end))
                XCTAssertEqual(after.rest, audio + end)
            }
        }
    }

    func testBytesBetweenTheTagAndTheAudioAreKept() throws {
        for gap in [[UInt8](repeating: 0, count: 5000), Array("junk junk junk".utf8)] {
            let after = read(try writing(ConversionMetadata(title: "T"), to: tag(others) + gap + audio))
            XCTAssertEqual(Array(after.frames.dropLast()), others)
            XCTAssertEqual(after.rest, gap + audio)
        }
    }

    /// iTunes once padded a three-letter name to four.
    func testAPaddedFrameNameIsReadAndReplaced() throws {
        for id in ["TCP ", "TCP\0"] {
            let before = [Frame(id: id, body: text("0"))] + others
            XCTAssertEqual(read(try writing(ConversionMetadata(title: "T"), to: tag(before) + audio)).frames.dropLast(),
                           before[...])
            let frames = read(try writing(ConversionMetadata(compilation: true), to: tag(before) + audio)).frames
            XCTAssertEqual(frames.map(\.id), ["TCMP"] + others.map(\.id))
        }
    }

    /// The caller hands back what a scan read, which is a list's first entry.
    func testAListKeepsItsOtherValuesWhenTheFirstIsWrittenBack() throws {
        let artists = Frame(id: "TPE1", body: text("A\0B"))
        XCTAssertEqual(read(try writing(ConversionMetadata(artist: "A"), to: tag([artists], version: 4) + audio)).frames, [artists])
        let changed = read(try writing(ConversionMetadata(artist: "C"), to: tag([artists], version: 4) + audio)).frames
        XCTAssertEqual(value("TPE1", in: changed), "C")
    }

    /// ffprobe reads the release date and a leftover TYER as the date too.
    func testANewYearLeavesNoOtherDateToAnswer() throws {
        let release = [Frame(id: "TDRC", body: text("1997")), Frame(id: "TDRL", body: text("1995-02-03"))]
        let set = read(try writing(ConversionMetadata(year: 2001), to: tag(release, version: 4) + audio)).frames
        XCTAssertEqual(set.map(\.id), ["TDRC"])
        XCTAssertEqual(value("TDRC", in: set), "2001")
        let stale = [Frame(id: "TDRC", body: text("1997-06-16")), Frame(id: "TYER", body: text("1980")),
                     Frame(id: "TDAT", body: text("0101"))]
        XCTAssertEqual(read(try writing(ConversionMetadata(year: 1997), to: tag(stale, version: 4) + audio)).frames, [stale[0]])
    }

    func testAnotherTagNamedLikeACommentIsKept() throws {
        let old = Frame(id: "TXXX", body: text("Comment-Old\0x"))
        XCTAssertEqual(read(try writing(ConversionMetadata(comment: ""), to: tag([old] + others) + audio)).frames, [old] + others)
    }

    // MARK: - ID3: pictures

    private let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]
    private func picture(_ type: UInt8, _ data: [UInt8]) -> Frame {
        Frame(id: "APIC", body: [0] + Array("image/jpeg\0".utf8) + [type, 0] + data)
    }

    private func embedding(_ image: [UInt8], in bytes: [UInt8], ext: String = "mp3") throws -> [UInt8] {
        try edited(bytes, ext: ext) { editor, url in
            let cover = url.deletingLastPathComponent().appendingPathComponent("cover.jpg")
            try Data(image).write(to: cover)
            try editor.embedArtwork(to: url, imageURL: cover)
        }
    }

    func testANewCoverReplacesTheFrontAndKeepsTheRest() throws {
        let back = picture(4, [9, 9])
        let frames = read(try embedding(jpeg, in: tag([picture(3, [1]), picture(0, [2]), back] + others) + audio)).frames
        XCTAssertEqual(frames.filter { $0.id == "APIC" }, [picture(3, jpeg), back])
        XCTAssertEqual(frames.filter { $0.id != "APIC" }, others)
    }

    func testStrippingArtworkRemovesEveryPictureAndNothingElse() throws {
        let bytes = tag([picture(3, jpeg)] + others + [picture(4, [9])]) + audio
        let after = read(try edited(bytes) { try $0.stripArtwork(from: $1) })
        XCTAssertEqual(after.frames, others)
        XCTAssertEqual(after.rest, audio)
    }

    // MARK: - AIFF

    private func chunk(_ id: String, _ body: [UInt8]) -> [UInt8] {
        Array(id.utf8) + Self.bytes(body.count, 4) + body + (body.count % 2 == 1 ? [0] : [])
    }

    func testAnAIFFKeepsItsOtherChunks() throws {
        let markers = chunk("MARK", [0, 1, 0, 1, 0, 0, 0, 9, 1, 65, 0])
        let sound = chunk("SSND", [UInt8](repeating: 3, count: 101))
        let body = Array("AIFF".utf8) + chunk("COMM", [UInt8](repeating: 1, count: 18))
            + chunk("NAME", Array("Old".utf8)) + chunk("ID3 ", tag(others)) + markers + sound
        let out = try writing(ConversionMetadata(title: "New"), to: chunk("FORM", body), ext: "aiff")
        guard out.count > 12 else { return XCTFail("not an AIFF") }
        XCTAssertEqual(Array(out[4..<8]), Self.bytes(out.count - 8, 4))

        var found: [String: [UInt8]] = [:]
        var at = 12
        while at + 8 <= out.count {
            let size = out[at + 4..<at + 8].reduce(0) { $0 << 8 | Int($1) }
            found[String(decoding: out[at..<at + 4], as: UTF8.self)] = Array(out[at + 8..<at + 8 + size])
            at += 8 + size + size % 2
        }
        XCTAssertEqual(at, out.count)
        XCTAssertEqual(found["MARK"], Array(markers.dropFirst(8).prefix(11)))
        XCTAssertEqual(found["SSND"], [UInt8](repeating: 3, count: 101))
        XCTAssertNil(found["NAME"], "the old title would answer for the new one")
        let frames = read(try XCTUnwrap(found["ID3 "])).frames
        XCTAssertEqual(Array(frames.dropLast()), others)
        XCTAssertEqual(value("TIT2", in: frames), "New")
    }

    /// Writers that miscount are common, and nothing in these is unclear.
    func testAnAIFFWithAWrongTotalOrNoLastPadIsRead() throws {
        let body = Array("AIFF".utf8) + chunk("COMM", [UInt8](repeating: 1, count: 18)) + chunk("ID3 ", tag(others))
            + chunk("SSND", [UInt8](repeating: 3, count: 101))
        for (size, dropped) in [(body.count + 40, 0), (body.count - 5, 0), (body.count, 1)] {
            let file = Array("FORM".utf8) + Self.bytes(size, 4) + body.dropLast(dropped)
            let out = try writing(ConversionMetadata(title: "T"), to: file, ext: "aiff")
            XCTAssertEqual(Array(out[4..<8]), Self.bytes(out.count - 8, 4))
            XCTAssertNotNil(Data(out).range(of: Data(chunk("SSND", [UInt8](repeating: 3, count: 101)))))
            XCTAssertNotNil(Data(out).range(of: Data(others[0].body)))
        }
    }

    func testACutOffAIFFLosesNoCuePoints() throws {
        let sound = chunk("SSND", [UInt8](repeating: 3, count: 100)).dropLast(50)
        for (frames, ffmpegRuns) in [(others, 0), ([Frame(id: "TIT2", body: text("T"))], 1)] {
            let bytes = chunk("FORM", Array("AIFF".utf8) + chunk("COMM", [UInt8](repeating: 1, count: 18))
                              + chunk("ID3 ", tag(frames)) + sound)
            _ = try edited(bytes, ext: "aiff", ffmpegRuns: ffmpegRuns) { editor, url in
                let write = { try editor.writeMetadata(to: url, metadata: ConversionMetadata(title: "T")) }
                if ffmpegRuns == 0 { XCTAssertThrowsError(try write()) } else { _ = try write() }
            }
        }
    }

    /// What `ffmpeg -f aiff -` pipes out: no size, so nowhere to say the tag is.
    func testAnAIFFWithNoSizeIsLeftToFFmpeg() throws {
        let bytes = Array("FORM".utf8) + [0, 0, 0, 0] + Array("AIFF".utf8) + chunk("SSND", [1, 2])
        _ = try edited(bytes, ext: "aiff", ffmpegRuns: 1) {
            try $0.writeMetadata(to: $1, metadata: ConversionMetadata(title: "T"))
        }
    }

    // MARK: - MP4

    private func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        Self.bytes(body.count + 8, 4) + type.unicodeScalars.map { UInt8($0.value) } + body
    }
    private func data(_ value: [UInt8], kind: Int = 1) -> [UInt8] {
        box("data", Self.bytes(kind, 4) + [0, 0, 0, 0] + value)
    }
    private func freeform(_ name: String, _ value: String) -> [UInt8] {
        box("----", box("mean", [0, 0, 0, 0] + Array("com.apple.iTunes".utf8))
            + box("name", [0, 0, 0, 0] + Array(name.utf8)) + data(Array(value.utf8)))
    }
    private let samples: [UInt8] = (0..<64).map { UInt8($0 + 100) }

    /// A file whose two chunk offsets point at the samples' start and middle.
    private func mp4(ilst: [UInt8]?, moovFirst: Bool, wide: Bool = false) -> [UInt8] {
        let ftyp = box("ftyp", Array("M4A \0\0\0\0".utf8))
        func moov(dataAt offset: Int) -> [UInt8] {
            let entries = [offset, offset + 32].flatMap { Self.bytes($0, wide ? 8 : 4) }
            let table = box(wide ? "co64" : "stco", [0, 0, 0, 0] + Self.bytes(2, 4) + entries)
            let trak = box("trak", box("mdia", box("minf", box("stbl", table))))
            let hdlr = box("hdlr", [UInt8](repeating: 0, count: 8) + Array("mdirappl".utf8) + [UInt8](repeating: 0, count: 9))
            let udta = ilst.map { box("udta", box("chpl", [5, 5]) + box("meta", [0, 0, 0, 0] + hdlr + box("ilst", $0) + box("free", [0, 0]))) }
            return box("moov", box("mvhd", [1, 2, 3]) + trak + (udta ?? []))
        }
        let mdat = box("mdat", samples)
        if !moovFirst { return ftyp + mdat + moov(dataAt: ftyp.count + 8) }
        return ftyp + moov(dataAt: ftyp.count + moov(dataAt: 0).count + 8) + mdat
    }

    private func boxes(_ bytes: [UInt8]) -> [(type: String, body: [UInt8])] {
        var result: [(String, [UInt8])] = []
        var at = 0
        while at + 8 <= bytes.count {
            let size = bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            guard size >= 8, at + size <= bytes.count else { XCTFail("broken box at \(at)"); break }
            let type = String(String.UnicodeScalarView(bytes[at + 4..<at + 8].map { Unicode.Scalar($0) }))
            result.append((type, Array(bytes[at + 8..<at + size])))
            at += size
        }
        XCTAssertEqual(at, bytes.count)
        return result
    }
    private func child(_ path: [String], of bytes: [UInt8]) -> [UInt8]? {
        var body = bytes
        for type in path {
            guard let next = boxes(body).first(where: { $0.type == type }) else { return nil }
            body = type == "meta" ? Array(next.body.dropFirst(4)) : next.body
        }
        return body
    }
    private func items(_ file: [UInt8]) throws -> [(type: String, body: [UInt8])] {
        boxes(try XCTUnwrap(child(["moov", "udta", "meta", "ilst"], of: file)))
    }

    /// Every chunk offset must still find its samples.
    private func assertPlayable(_ file: [UInt8], wide: Bool = false, line: UInt = #line) throws {
        let table = try XCTUnwrap(child(["moov", "trak", "mdia", "minf", "stbl", wide ? "co64" : "stco"], of: file))
        let width = wide ? 8 : 4
        for (index, start) in [0, 32].enumerated() {
            let at = 8 + index * width
            let offset = table[at..<at + width].reduce(0) { $0 << 8 | Int($1) }
            XCTAssertEqual(Array(file[offset..<offset + 32]), Array(samples[start..<start + 32]), line: line)
        }
    }

    func testAnM4AEditKeepsOtherItemsAndTheAudioFindable() throws {
        let gapless = freeform("iTunSMPB", " 00000000 00000840"), gain = freeform("replaygain_track_gain", "-3 dB")
        let ilst = box("©nam", data(Array("Song".utf8))) + gapless + box("gnre", data([0, 18], kind: 0)) + gain
        for moovFirst in [true, false] {
            for wide in [true, false] {
                let out = try writing(ConversionMetadata(title: "A much longer title", trackNumber: 3, trackTotal: 9,
                                                         discNumber: 1, genre: "Jazz"),
                                      to: mp4(ilst: ilst, moovFirst: moovFirst, wide: wide), ext: "m4a")
                try assertPlayable(out, wide: wide)
                let items = try items(out)
                XCTAssertEqual(items.map(\.type), ["©nam", "----", "----", "©gen", "trkn", "disk"])
                XCTAssertEqual(items[0].body, data(Array("A much longer title".utf8)))
                XCTAssertEqual(box("----", items[1].body), gapless)
                XCTAssertEqual(box("----", items[2].body), gain)
                XCTAssertEqual(items[4].body, data([0, 0, 0, 3, 0, 9, 0, 0], kind: 0))
                XCTAssertEqual(items[5].body, data([0, 0, 0, 1, 0, 0], kind: 0))
                XCTAssertEqual(child(["moov", "udta", "chpl"], of: out), [5, 5])
                XCTAssertEqual(child(["moov", "udta", "meta", "free"], of: out), [0, 0])
            }
        }
    }

    func testAnM4AWithNoTagsGetsThem() throws {
        let out = try writing(ConversionMetadata(title: "New", compilation: true, year: 1997),
                              to: mp4(ilst: nil, moovFirst: true), ext: "m4a")
        try assertPlayable(out)
        XCTAssertEqual(try items(out).map(\.type), ["©nam", "©day", "cpil"])
    }

    func testAnM4AKeepsAFullDateOfTheSameYearAndDropsAClearedField() throws {
        let day = box("©day", data(Array("1997-06-16T07:00:00Z".utf8)))
        let out = try writing(ConversionMetadata(title: "", year: 1997),
                              to: mp4(ilst: box("©nam", data([65])) + day, moovFirst: false), ext: "m4a")
        XCTAssertEqual(try items(out).map { box($0.type, $0.body) }, [day])
    }

    func testM4APicturesAreReplacedAndStripped() throws {
        let old = box("covr", data([1, 2], kind: 14)), gain = freeform("replaygain_track_gain", "-3 dB")
        let file = mp4(ilst: old + gain, moovFirst: true)
        let embedded = try embedding(jpeg, in: file, ext: "m4a")
        try assertPlayable(embedded)
        XCTAssertEqual(try items(embedded).first { $0.type == "covr" }?.body, data(jpeg, kind: 13))
        let stripped = try edited(embedded, ext: "m4a") { try $0.stripArtwork(from: $1) }
        try assertPlayable(stripped)
        XCTAssertEqual(try items(stripped).map(\.type), ["----"])
    }

    func testABrokenSizeIsRefusedNotTrusted() throws {
        let huge = Self.bytes(1, 4) + Array("free".utf8) + [0x7F] + [UInt8](repeating: 0xFF, count: 7)
        _ = try edited(huge + mp4(ilst: nil, moovFirst: true), ext: "m4a", ffmpegRuns: 1) {
            try $0.writeMetadata(to: $1, metadata: ConversionMetadata(title: "T"))
        }
    }

    func testBytesAfterTheLastBoxAreKept() throws {
        let junk = Array("TAG".utf8) + [UInt8](repeating: 9, count: 125)
        let out = try writing(ConversionMetadata(title: "T"),
                              to: mp4(ilst: freeform("iTunSMPB", "x"), moovFirst: true) + junk, ext: "m4a")
        XCTAssertEqual(Array(out.suffix(128)), junk)
        try assertPlayable(Array(out.dropLast(128)))
    }

    /// `udta` boxes as given, in front of the same track.
    private func mp4(udtas: [[UInt8]], extra: [UInt8] = []) -> [UInt8] {
        let ftyp = box("ftyp", Array("M4A \0\0\0\0".utf8))
        let mdat = box("mdat", samples)
        let at = ftyp.count + 8
        let table = box("stco", [0, 0, 0, 0] + Self.bytes(2, 4) + Self.bytes(at, 4) + Self.bytes(at + 32, 4))
        let trak = box("trak", box("mdia", box("minf", box("stbl", table))))
        return ftyp + mdat + box("moov", trak + udtas.flatMap { box("udta", $0) } + extra)
    }
    private func meta(_ ilsts: [[UInt8]]) -> [UInt8] {
        let hdlr = box("hdlr", [UInt8](repeating: 0, count: 8) + Array("mdirappl".utf8) + [UInt8](repeating: 0, count: 9))
        return box("meta", [0, 0, 0, 0] + hdlr + ilsts.flatMap { box("ilst", $0) })
    }

    func testTagsInASecondUserBoxAreTheOnesEdited() throws {
        let name = box("©nam", data([65]))
        let out = try writing(ConversionMetadata(title: "New"),
                              to: mp4(udtas: [box("chpl", [5, 5]), meta([name])]), ext: "m4a")
        let udtas = boxes(try XCTUnwrap(child(["moov"], of: out))).filter { $0.type == "udta" }
        XCTAssertEqual(udtas.map(\.body), [box("chpl", [5, 5]), meta([box("©nam", data(Array("New".utf8)))])])
    }

    /// QuickTime keeps its own title beside the iTunes tags, and readers take
    /// either.
    func testAQuickTimeCopyOfAnEditedFieldGoes() throws {
        let quickTime = box("©nam", [0, 1, 0, 0, 65]), artist = box("©ART", [0, 1, 0, 0, 66])
        let out = try writing(ConversionMetadata(title: ""), to: mp4(udtas: [quickTime + artist]), ext: "m4a")
        XCTAssertEqual(child(["moov", "udta", "©nam"], of: out), nil)
        XCTAssertEqual(child(["moov", "udta", "©ART"], of: out), [0, 1, 0, 0, 66])
    }

    func testTwoSetsOfTagsAreLeftToFFmpeg() throws {
        let name = box("©nam", data([65]))
        for file in [mp4(udtas: [meta([name, name])]), mp4(udtas: [meta([name]) + meta([name])]),
                     mp4(udtas: [meta([name]), meta([name])]), mp4(udtas: [meta([name])], extra: meta([name])),
                     mp4(udtas: [], extra: box("cmov", [1, 2, 3, 4]))] {
            _ = try edited(file, ext: "m4a", ffmpegRuns: 1) {
                try $0.writeMetadata(to: $1, metadata: ConversionMetadata(title: "T"))
            }
        }
    }

    /// The cover edits' ffmpeg commands take the audio only.
    func testAVideoItCannotReadIsLeftAlone() throws {
        let hdlr = box("hdlr", [UInt8](repeating: 0, count: 8) + Array("vide".utf8) + [UInt8](repeating: 0, count: 13))
        let bytes = mp4(udtas: [], extra: box("trak", box("mdia", hdlr))) + box("moof", [1, 2, 3, 4])
        let out = try edited(bytes, ext: "mp4") { editor, url in
            XCTAssertThrowsError(try editor.stripArtwork(from: url))
        }
        XCTAssertEqual(out, bytes)
    }

    /// A streaming (fragmented) file keeps offsets elsewhere too.
    func testAFragmentedM4AIsLeftToFFmpegUnlessItWouldLoseTags() throws {
        let moof = box("moof", [1, 2, 3, 4])
        _ = try edited(mp4(ilst: box("©nam", data([65])), moovFirst: true) + moof, ext: "m4a", ffmpegRuns: 1) {
            try $0.writeMetadata(to: $1, metadata: ConversionMetadata(title: "T"))
        }
        let bytes = mp4(ilst: freeform("iTunSMPB", "x"), moovFirst: true) + moof
        let out = try edited(bytes, ext: "m4a") { editor, url in
            XCTAssertThrowsError(try editor.writeMetadata(to: url, metadata: ConversionMetadata(title: "T")))
        }
        XCTAssertEqual(out, bytes)
    }
}
#endif
