import XCTest
@testable import CrateDiggerCore

/// What the videos sheet decides: which files are videos, where each would
/// land, whether there is room, and what the report says.
final class VideoBatchTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("VideoBatch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func touch(_ path: String, bytes: Int = 1) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }

    private func movie(_ title: String) -> VideoDetails { VideoDetails(kind: .movie, title: title) }

    // MARK: Files

    func testADropIsSplitIntoVideosAndTheRest() throws {
        let film = try touch("film.MKV"), song = try touch("song.flac"), twin = try touch("._film.mkv")
        _ = try touch("Season 1/e10.mp4")
        _ = try touch("Season 1/e2.mp4")
        _ = try touch("Season 1/._e2.mp4")
        _ = try touch("Album/01.flac")
        _ = try touch("Album/bonus.mp4")
        let season = folder.appendingPathComponent("Season 1"), album = folder.appendingPathComponent("Album")

        let found = VideoFiles.split([film, song, twin, season, album])
        XCTAssertEqual(found.videos.map(\.lastPathComponent), ["film.MKV", "e2.mp4", "e10.mp4"])
        XCTAssertEqual(found.others.map(\.lastPathComponent), ["song.flac", "._film.mkv", "Album"],
                       "an album with a bonus video is still music")
    }

    // MARK: Details

    func testAnotherKindIsGuessedAgainAndKeepsWhatWasTyped() {
        let info = VideoSourceInfo(url: URL(fileURLWithPath: "/d/Can - Halleluhwah.mp4"))
        var details = VideoGuess.details(for: info)
        XCTAssertEqual(details.kind, .movie, "no length, so nothing says music video")
        details = details.changed(to: .musicVideo, for: info)
        XCTAssertEqual(details.artist, "Can")
        XCTAssertEqual(details.title, "Halleluhwah")

        details.title = "Halleluhwah (Live)"
        details.year = 1971
        details = details.changed(to: .movie, for: info)
        XCTAssertEqual(details, VideoDetails(kind: .movie, title: "Halleluhwah (Live)", year: 1971))
    }

    func testAKindThatNeedsANumberGetsItsDefault() {
        let info = VideoSourceInfo(url: URL(fileURLWithPath: "/d/TV Shows/Lost/Pilot.mkv"))
        let show = movie("Pilot").changed(to: .tvShow, for: info)
        XCTAssertEqual(show, VideoDetails(kind: .tvShow, title: "Pilot", show: "Lost", season: 1))
    }

    // MARK: Languages

    func testLanguagesOfAListAndTheTrackForOne() {
        var first = VideoSourceInfo(url: URL(fileURLWithPath: "/a.mkv")), second = first
        first.audio = [VideoAudioTrack(index: 1, codec: "aac", channels: 2, language: "por"),
                       VideoAudioTrack(index: 2, codec: "aac", channels: 2, language: nil)]
        second.audio = [VideoAudioTrack(index: 1, codec: "aac", channels: 2, language: "en-US"),
                        VideoAudioTrack(index: 2, codec: "aac", channels: 2, language: "eng")]
        XCTAssertEqual(VideoLanguageChoice.audio(in: [first, second]).map(\.name), ["English", "Portuguese"])

        first.subtitles = [VideoSubtitleTrack(index: 3, position: 0, codec: "subrip", language: "eng", isForced: true),
                           VideoSubtitleTrack(index: 4, position: 1, codec: "subrip", language: "eng"),
                           VideoSubtitleTrack(index: 5, position: 2, codec: "subrip", language: "fre")]
        XCTAssertEqual(VideoLanguageChoice.subtitles(in: [first, second]).map(\.name), ["English", "French"])
        XCTAssertEqual(first.subtitleTrack(in: "en")?.index, 4, "whole subtitles before the forced ones")
        XCTAssertEqual(first.subtitleTrack(in: "fr")?.index, 5)
        XCTAssertNil(second.subtitleTrack(in: "en"))
    }

    // MARK: Places

    func testPlacesOnAPlayer() throws {
        let iPod = try FakeIPod()
        let before = try iPod.manifest()
        let door = DeviceTransferDoor.onTempFolder(iPod.root, musicSubpath: "Music",
                                                   journalDirectory: folder.appendingPathComponent("journal"),
                                                   enabledRoles: DeviceFileRole.forVideos)
        let ours = try touch("ours.m4v", bytes: 40)
        try door.copyVideo(from: ours, to: iPod.root.appendingPathComponent("Movies/Ours/Ours.m4v"), replacesOurs: false)
        let foreign = iPod.root.appendingPathComponent("Movies/Foreign/Foreign.m4v")
        try FileManager.default.createDirectory(at: foreign.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 7).write(to: foreign)

        let places = VideoPlace.places(for: [movie("New"), movie("Ours"), movie("Foreign"), movie("new"), movie(" "), movie("")],
                                       in: .device(door, playerPathPrefix: "/<HDD0>"))
        XCTAssertEqual(places.map(\.state), [
            .free, .alreadyThere, .notOurs, .clash,
            .blocked("Fill in the title so the video gets a place on the iPod."),
            .blocked("Fill in the title so the video gets a place on the iPod."),
        ])
        XCTAssertEqual(places[0].path, "Movies/New/New.m4v")
        XCTAssertNil(places[4].path)
        XCTAssertEqual(places.map { $0.isWritten(replacing: false) }, [true, false, false, false, false, false])
        XCTAssertEqual(places.map { $0.isWritten(replacing: true) }, [true, true, false, false, false, false])
        XCTAssertEqual(places.map(\.needsAnswer), [false, false, false, true, true, true])
        iPod.assertPlayerStateUntouched(since: before)
    }

    func testPlacesInAMacFolderAndBeforeOneIsChosen() throws {
        _ = try touch("Movies/Heat/Heat.m4v")
        XCTAssertEqual(VideoPlace.places(for: [movie("Heat"), movie("Ran")], in: .folder(folder)).map(\.state),
                       [.alreadyThere, .free])
        XCTAssertEqual(VideoPlace.places(for: [movie("Heat"), movie("heat"), movie("")], in: nil).map(\.state),
                       [.free, .clash, .blocked("Fill in the title so the video gets a place on the iPod.")])
    }

    func testAPlayersDiskIsRefusedAsAMacFolder() throws {
        let iPod = try FakeIPod()
        // The fake's root is a plain folder, not a volume, so only the marker test applies to it.
        XCTAssertTrue(VideoJobRunner.isPlayer(iPod.root))
        XCTAssertNil(VideoTarget.folderProblem(folder))
        XCTAssertNotNil(VideoTarget.folderProblem(URL(fileURLWithPath: "/System/Library")), "nothing can be written there")
    }

    // MARK: Room

    func testTheListIsMeasuredAgainstBothDisks() {
        let gigabyte: Int64 = 1_000_000_000
        func problem(_ sizes: [Int64], largest: Int64? = nil, mac: Int64?, destination: Int64?) -> String? {
            VideoRoom.problem(sizes: sizes, largest: largest ?? sizes.max(), freeOnMac: mac, freeAtDestination: destination, destinationName: "IPOD")
        }
        XCTAssertNil(problem([gigabyte, gigabyte], mac: 2 * gigabyte, destination: 3 * gigabyte),
                     "one at a time on the Mac, all of them on the iPod")
        XCTAssertNil(problem([gigabyte], mac: nil, destination: nil), "unknown room is checked again at each file")
        XCTAssertNil(problem([], mac: 0, destination: 0))
        XCTAssertEqual(problem([gigabyte, gigabyte], mac: 9 * gigabyte, destination: gigabyte),
                       "Not enough room on IPOD: these videos need about 2 GB and 1 GB is free. Choose Small, take some off the list, or free up space.")
        let mac = problem([gigabyte], mac: gigabyte / 2, destination: 9 * gigabyte)
        XCTAssertEqual(mac?.hasPrefix("Not enough room on this Mac to convert:"), true)
        XCTAssertEqual(mac?.contains("500 MB is free"), true)
        XCTAssertNotNil(problem([gigabyte], largest: 2 * gigabyte, mac: 2 * gigabyte, destination: 9 * gigabyte),
                        "the Mac needs room for a video that reaches its cap")
    }

    func testTheSizeIsEstimatedWithoutRunningAnything() throws {
        var info = VideoSourceInfo(url: URL(fileURLWithPath: "/a.mkv"))
        info.durationSeconds = 3600
        info.picture = VideoPictureTrack(index: 0, codec: "hevc", width: 1920, height: 1080, frameRate: VideoFrameRate(25))
        func size(_ size: VideoSize) throws -> Int64 {
            try VideoConversionPlan.sizes(for: info, choices: VideoChoices(details: movie("A"), size: size)).likely
        }
        XCTAssertEqual(Double(try size(.small)), 243_000_000, accuracy: 60_000_000)
        XCTAssertGreaterThan(try size(.large), try size(.small))
        info.durationSeconds = 40 * 3600
        XCTAssertThrowsError(try size(.small))
    }

    // MARK: Players

    func testEveryPlayerThatCannotShowVideoSaysWhy() {
        XCTAssertNotNil(DeviceFirmware.videoNotice(for: nil), "no Rockbox at all")
        let build = RockboxBuildInfo(target: "ipodvideo", version: "-261224")
        XCTAssertNil(DeviceFirmware.videoNotice(for: DeviceFirmware(flavour: .podBox, layout: 5, build: build)))
    }

    // MARK: Report

    func testReportTitlesAndCounts() {
        typealias Entry = VideoReport.Entry
        let written = Entry(name: "a", result: .finished(.written(bytes: 1, withPoster: false)))
        let skipped = Entry(name: "b", result: .finished(.skipped))
        let foreign = Entry(name: "c", result: .finished(.leftAlone))
        let failed = Entry(name: "d", result: .failed("No."))
        let stopped = Entry(name: "e", result: .stopped)

        let good = VideoReport(entries: [written, written], placeName: "IPOD")
        XCTAssertEqual(good.title, "Sent to IPOD")
        XCTAssertEqual(good.summary, "2 videos done.")
        XCTAssertEqual(good.outcome, .completed)

        let mixed = VideoReport(entries: [written, skipped, foreign, failed], placeName: nil)
        XCTAssertEqual(mixed.title, "Finished with problems")
        XCTAssertEqual(mixed.summary, "1 video done, 1 already there, 1 left alone, 1 failed.")
        XCTAssertEqual(mixed.outcome, .completed)

        let bad = VideoReport(entries: [failed], placeName: nil)
        XCTAssertEqual(bad.title, "No video was converted")
        XCTAssertEqual(bad.outcome, .failed)

        let cancelled = VideoReport(entries: [written, stopped, stopped], placeName: "IPOD")
        XCTAssertEqual(cancelled.title, "Stopped")
        XCTAssertEqual(cancelled.summary, "1 video done, 2 not converted.")
        XCTAssertEqual(cancelled.outcome, .cancelled)

        XCTAssertEqual(VideoReport(entries: [skipped], placeName: "IPOD").title, "Nothing new to send")
        XCTAssertEqual(VideoReport(entries: [skipped, foreign], placeName: nil).title, "Nothing new to convert")
        XCTAssertEqual(foreign.line, "Left alone: a file CrateDigger did not put there has this name.")
        XCTAssertEqual(failed.line, "No.")
    }
}
