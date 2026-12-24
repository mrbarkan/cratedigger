import XCTest
@testable import CrateDiggerCore

/// Everything about a video that is decided before ffmpeg runs.
final class VideoPlanningTests: XCTestCase {
    private func info(_ path: String = "/Users/me/Downloads/film.mkv", seconds: Double? = 5400,
                      tags: [String: String] = [:]) -> VideoSourceInfo {
        var info = VideoSourceInfo(url: URL(fileURLWithPath: path))
        info.formatName = "mov,mp4,m4a,3gp,3g2,mj2"
        info.durationSeconds = seconds
        info.bytes = 100_000_000
        info.tags = tags
        info.picture = readyPicture()
        return info
    }

    /// A picture that breaks no rule.
    private func readyPicture() -> VideoPictureTrack {
        VideoPictureTrack(index: 0, codec: "h264", profile: "Constrained Baseline", level: 30, width: 320, height: 180,
                          frameRate: VideoFrameRate(25), pixelFormat: "yuv420p", codecTag: "avc1",
                          unitLengthSize: 4, frameCount: 1000)
    }

    private let everyFilter: Set<String> = ["subtitles", "overlay", "zscale", "tonemap"]

    // MARK: Probe

    func testProbeOutputIsRead() throws {
        let json = """
        {"streams":[
          {"index":0,"codec_type":"video","codec_name":"mpeg2video","width":720,"height":576,"sample_aspect_ratio":"64:45",
           "avg_frame_rate":"25/1","field_order":"tb","disposition":{"default":1,"attached_pic":0},
           "side_data_list":[{"side_data_type":"CPB"},{"side_data_type":"Display Matrix","rotation":-90}]},
          {"index":1,"codec_type":"audio","codec_name":"ac3","channels":6,"sample_rate":"48000","tags":{"language":"fre"}},
          {"index":2,"codec_type":"audio","codec_name":"aac","profile":"LC","channels":2,"sample_rate":"44100",
           "disposition":{"default":1},"tags":{"LANGUAGE":"eng","title":"Commentary"}},
          {"index":3,"codec_type":"subtitle","codec_name":"subrip","tags":{"language":"eng"}},
          {"index":4,"codec_type":"subtitle","codec_name":"hdmv_pgs_subtitle","disposition":{"forced":1}},
          {"index":5,"codec_type":"video","codec_name":"png","width":600,"height":900,"disposition":{"attached_pic":1}}],
         "format":{"format_name":"matroska,webm","duration":"61.5","size":"1234","tags":{"TITLE":"A Film"}}}
        """
        let info = try VideoSourceInfo(url: URL(fileURLWithPath: "/a.mkv"), probeOutput: Data(json.utf8))
        XCTAssertEqual(info.durationSeconds, 61.5)
        XCTAssertEqual(info.bytes, 1234)
        XCTAssertEqual(info.tags["title"], "A Film")
        XCTAssertEqual(info.coverIndex, 5)
        let picture = try XCTUnwrap(info.picture)
        XCTAssertEqual(picture.rotation, 90)
        XCTAssertTrue(picture.isInterlaced)
        XCTAssertEqual(picture.displaySize.width, 576)
        XCTAssertEqual(picture.displaySize.height, 1024)
        XCTAssertEqual(info.audio.map(\.label), ["French · 5.1 · AC3", "English · Commentary · Stereo · AAC"])
        XCTAssertEqual(info.subtitles.map(\.position), [0, 1])
        XCTAssertEqual(info.subtitles.map(\.isPicture), [false, true])
        XCTAssertEqual(info.subtitles.map(\.label), ["English", "Unknown language · forced"])

        XCTAssertEqual(info.audioTrack(preferring: "fr")?.index, 1, "fr, fre and fra are one language")
        XCTAssertEqual(info.audioTrack(preferring: "de")?.index, 2, "no German: the default")
        XCTAssertEqual(info.audioTrack(preferring: nil)?.index, 2)
    }

    // MARK: Rules

    func testAReadyPicturePassesAndEachBrokenRuleIsNamed() {
        let format = "mov,mp4,m4a"
        XCTAssertNil(PodBoxVideoRules.pictureProblem(readyPicture(), formatName: format))
        let breaks: [(String, (inout VideoPictureTrack) -> Void)] = [
            ("codec", { $0.codec = "mpeg4" }), ("profile", { $0.profile = "High" }), ("no profile", { $0.profile = nil }),
            ("level", { $0.level = 31 }), ("no level", { $0.level = nil }), ("width", { $0.width = 642 }),
            ("height", { $0.height = 482 }), ("odd", { $0.width = 319 }), ("colours", { $0.pixelFormat = "yuv420p10le" }),
            ("full range", { $0.pixelFormat = "yuvj420p" }), ("interlaced", { $0.isInterlaced = true }),
            ("turned", { $0.rotation = 90 }), ("pixels", { $0.pixelAspect = 1.33 }),
            ("rate", { $0.frameRate = VideoFrameRate(30001, 1000) }), ("no rate", { $0.frameRate = nil }),
            ("avc3", { $0.codecTag = "avc3" }), ("length", { $0.unitLengthSize = 2 }), ("frames", { $0.frameCount = 400_001 }),
        ]
        for (name, change) in breaks {
            var picture = readyPicture()
            change(&picture)
            XCTAssertNotNil(PodBoxVideoRules.pictureProblem(picture, formatName: format), name)
        }
        XCTAssertNotNil(PodBoxVideoRules.pictureProblem(readyPicture(), formatName: "mpegts"))
    }

    func testFinishedFileRules() {
        var file = info()
        file.audio = [VideoAudioTrack(index: 1, codec: "aac", profile: "LC", channels: 2, sampleRate: 48_000)]
        XCTAssertNil(PodBoxVideoRules.fileProblem(file, largestPicture: 1000))
        XCTAssertNotNil(PodBoxVideoRules.fileProblem(file, largestPicture: nil))
        XCTAssertNotNil(PodBoxVideoRules.fileProblem(file, largestPicture: 262_145))
        file.bytes = PodBoxVideoRules.maximumFileBytes + 1
        XCTAssertNotNil(PodBoxVideoRules.fileProblem(file, largestPicture: 1000))
        file.bytes = 1
        file.audio.append(file.audio[0])
        XCTAssertNotNil(PodBoxVideoRules.fileProblem(file, largestPicture: 1000))
    }

    private func trace(_ changes: [String: Int] = [:], slices: Int = 1) -> String {
        func line(_ name: String, _ value: Int) -> String {
            "[trace_headers @ 0x1] 12          \(name)                     1 = \(changes[name] ?? value)"
        }
        let head = ["[trace_headers @ 0x1] Sequence Parameter Set", line("profile_idc", 66), line("level_idc", 30),
                    line("max_num_ref_frames", 1), line("frame_mbs_only_flag", 1),
                    "[trace_headers @ 0x1] Picture Parameter Set", line("entropy_coding_mode_flag", 0),
                    line("num_slice_groups_minus1", 0), line("num_ref_idx_l0_default_active_minus1", 0),
                    "frame=  1 fps=0.0", "[trace_headers @ 0x1] Packet: 4207 bytes, key frame, pts 0"]
        let slice = ["[trace_headers @ 0x1] Slice Header", line("slice_type", 7), line("num_ref_idx_l0_active_minus1", 0),
                     line("ref_pic_list_modification_flag_l0", 0)]
        return (head + Array(repeating: slice, count: slices).flatMap { $0 }).joined(separator: "\n")
    }

    func testHeaderTrace() {
        XCTAssertNil(H264HeaderCheck.problem(inTrace: trace()))
        for (field, value) in [("profile_idc", 77), ("level_idc", 31), ("max_num_ref_frames", 2), ("frame_mbs_only_flag", 0),
                               ("entropy_coding_mode_flag", 1), ("num_slice_groups_minus1", 1),
                               ("num_ref_idx_l0_default_active_minus1", 2), ("slice_type", 6),
                               ("num_ref_idx_l0_active_minus1", 1), ("ref_pic_list_modification_flag_l0", 1)] {
            XCTAssertNotNil(H264HeaderCheck.problem(inTrace: trace([field: value])), field)
        }
        XCTAssertNil(H264HeaderCheck.problem(inTrace: trace(slices: 10)))
        XCTAssertNotNil(H264HeaderCheck.problem(inTrace: trace(slices: 11)))
        XCTAssertNotNil(H264HeaderCheck.problem(inTrace: ""), "nothing seen is nothing proven")
    }

    // MARK: Guess

    private func guess(_ path: String, seconds: Double = 5400, tags: [String: String] = [:]) -> VideoDetails {
        VideoGuess.details(for: info(path, seconds: seconds, tags: tags))
    }

    func testMovieNames() {
        XCTAssertEqual(guess("/d/Le Fabuleux Destin d'Amélie (2001).mkv"),
                       VideoDetails(kind: .movie, title: "Le Fabuleux Destin d'Amélie", year: 2001))
        XCTAssertEqual(guess("/d/Blade.Runner.2049.2017.1080p.BluRay.x264-GRP.mkv"),
                       VideoDetails(kind: .movie, title: "Blade Runner 2049", year: 2017))
        XCTAssertEqual(guess("/d/Blade Runner 2049.mkv"), VideoDetails(kind: .movie, title: "Blade Runner 2049"))
        XCTAssertEqual(guess("/d/Wonder Woman 1984.mkv"), VideoDetails(kind: .movie, title: "Wonder Woman 1984"))
        XCTAssertEqual(guess("/d/2012.mkv"), VideoDetails(kind: .movie, title: "2012"))
        XCTAssertEqual(guess("/d/1080p.mkv").title, "1080p", "a name that is all junk is still a name")
        XCTAssertEqual(guess("/d/x.mkv", tags: ["title": "The Third Man", "date": "1949-09-01"]),
                       VideoDetails(kind: .movie, title: "The Third Man", year: 1949))
        XCTAssertEqual(guess("/d/x.mkv", tags: ["title": "The.Third.Man.1949.720p"]).title, "The Third Man")
    }

    func testEpisodes() {
        XCTAssertEqual(guess("/d/The.Office.US.S02E05.Halloween.720p.WEB-DL.mkv", seconds: 1300),
                       VideoDetails(kind: .tvShow, title: "Halloween", show: "The Office US", season: 2, episode: 5))
        XCTAssertEqual(guess("/d/Twin Peaks 1x02 - Traces to Nowhere.avi"),
                       VideoDetails(kind: .tvShow, title: "Traces to Nowhere", show: "Twin Peaks", season: 1, episode: 2))
        XCTAssertEqual(guess("/d/Fargo/Season 3/s03e01.mkv"),
                       VideoDetails(kind: .tvShow, show: "Fargo", season: 3, episode: 1))
        XCTAssertEqual(guess("/d/TV Shows/Planet Earth/Mountains.mkv"),
                       VideoDetails(kind: .tvShow, title: "Mountains", show: "Planet Earth", season: 1))
        XCTAssertEqual(guess("/d/a.m4v", tags: ["show": "Lost", "season_number": "4", "episode_sort": "9", "title": "The Shape of Things"]),
                       VideoDetails(kind: .tvShow, title: "The Shape of Things", show: "Lost", season: 4, episode: 9))
        XCTAssertEqual(guess("/d/Screen 1920x1080 capture.mov").kind, .movie, "a size is not an episode")
    }

    func testDoubleEpisodesLeadingNumbersAndReleaseWordsInFront() {
        let double = VideoDetails(kind: .tvShow, show: "Lost", season: 1, episode: 1)
        XCTAssertEqual(guess("/d/Lost.S01E01-E02.720p.mkv"), double)
        XCTAssertEqual(guess("/d/Lost.S01E01E02.mkv"), double)
        XCTAssertEqual(guess("/d/Lost S01E01 E2E Testing.mkv").title, "E2E Testing")

        XCTAssertEqual(guess("/d/Breaking Bad/Season 02/03 - Bit by a Dead Bee.mkv"),
                       VideoDetails(kind: .tvShow, title: "Bit by a Dead Bee", show: "Breaking Bad", season: 2, episode: 3))
        XCTAssertEqual(guess("/d/Breaking Bad/Season 02/03.mkv"),
                       VideoDetails(kind: .tvShow, show: "Breaking Bad", season: 2, episode: 3))
        XCTAssertEqual(guess("/d/TV Shows/Doctor Who/1st Night.mkv").title, "1st Night")
        XCTAssertEqual(guess("/d/12 Angry Men.mkv"), VideoDetails(kind: .movie, title: "12 Angry Men"))

        XCTAssertEqual(guess("/d/Show.1080p.S01E02.mkv"), VideoDetails(kind: .tvShow, show: "Show", season: 1, episode: 2))
        XCTAssertEqual(guess("/d/Twin Peaks DVD S01E02.avi"),
                       VideoDetails(kind: .tvShow, show: "Twin Peaks", season: 1, episode: 2))
        XCTAssertEqual(guess("/d/Show.1080p.S01E02.The.One.WEB-DL.mkv").title, "The One")
        XCTAssertEqual(guess("/d/Heat.1995.1080p.DD5.1x264-GRP.mkv"), VideoDetails(kind: .movie, title: "Heat", year: 1995))
    }

    func testMusicVideos() {
        XCTAssertEqual(guess("/d/Björk - Army of Me (Official Video) [jPeheoBa2_Y].mp4", seconds: 240),
                       VideoDetails(kind: .musicVideo, title: "Army of Me", artist: "Björk"))
        XCTAssertEqual(guess("/d/Music Videos/Karma Police.mp4", seconds: 260),
                       VideoDetails(kind: .musicVideo, title: "Karma Police"))
        XCTAssertEqual(guess("/d/Mission - Impossible.mkv", seconds: 6000).kind, .movie, "too long for a song")
        XCTAssertEqual(guess("/d/v.mp4", tags: ["media_type": "6", "artist": "Can", "title": "Can - Halleluhwah (Audio)"]),
                       VideoDetails(kind: .musicVideo, title: "Halleluhwah", artist: "Can"))
        XCTAssertEqual(guess("/d/Lost S01E01.mp4", tags: ["media_type": "9"]).kind, .movie, "the tag comes first")
    }

    // MARK: Destination

    func testThreeShelves() throws {
        let movie = try VideoDestination(for: VideoDetails(kind: .movie, title: "Amélie", year: 2001))
        XCTAssertEqual(movie.videoPath, "Movies/Amélie (2001)/Amélie (2001).m4v")
        XCTAssertEqual(movie.posterPath, "Movies/Amélie (2001)/poster.jpg")
        let episode = try VideoDestination(for: VideoDetails(kind: .tvShow, show: "Fargo", season: 3, episode: 1))
        XCTAssertEqual(episode.videoPath, "TV Shows/Fargo/Season 3/Fargo S03E01.m4v")
        XCTAssertEqual(episode.posterPath, "TV Shows/Fargo/poster.jpg")
        let song = try VideoDestination(for: VideoDetails(kind: .musicVideo, title: "Army of Me", artist: "Björk"))
        XCTAssertEqual(song.videoPath, "Music Videos/Björk - Army of Me.m4v")
        XCTAssertEqual(song.posterPath, "Music Videos/Björk - Army of Me.jpg")
        XCTAssertEqual(try VideoDestination(for: VideoDetails(kind: .tvShow, title: "Pilot", show: "Fargo")).videoPath,
                       "TV Shows/Fargo/Season 1/Fargo - Pilot.m4v")
    }

    func testEveryDestinationPassesThePolicyAndThePlayersPathLimit() throws {
        let policy = DeviceWritePolicy(musicSubpath: "Music", enabledRoles: DeviceFileRole.forVideos)
        let names = ["R.E.M.", "What?", "AC/DC: \"Live\"", "CON", "ROCKBO~1", " .hidden ", String(repeating: "é", count: 400),
                     String(repeating: "👩‍👩‍👧", count: 60), "a\\b|c<d>", "..x"]
        for name in names {
            for kind in VideoKind.allCases {
                let details = VideoDetails(kind: kind, title: name, year: 1999, show: name, season: 1, episode: 2, artist: name)
                let destination = try VideoDestination(for: details, playerPathPrefix: "/<HDD0>")
                XCTAssertNoThrow(try policy.checkWrite(destination.videoPath, role: .video), destination.videoPath)
                XCTAssertNoThrow(try policy.checkWrite(destination.videoPath + ".cdtmp", role: .temp))
                XCTAssertNoThrow(try policy.checkWrite(destination.posterPath, role: .videoPoster), destination.posterPath)
                XCTAssertTrue(FATName.fitsPlayerPath(destination.videoPath, prefix: "/<HDD0>"))
            }
        }
    }

    func testMissingDetailsAndClashes() throws {
        for details in [VideoDetails(kind: .movie, title: " ", year: 2000), VideoDetails(kind: .tvShow, title: "x"),
                        VideoDetails(kind: .tvShow, show: "Lost"), VideoDetails(kind: .musicVideo, artist: "Can")] {
            XCTAssertThrowsError(try VideoDestination(for: details)) {
                guard case VideoError.missingDetail = $0 else { return XCTFail("\($0)") }
            }
        }
        let all = try ["What?", "Other", "WHAT"].map { try VideoDestination(for: VideoDetails(kind: .movie, title: $0)) }
        XCTAssertEqual(VideoDestination.clashes(in: all), [2])
    }

    // MARK: Plan

    func testSizesFitTheirBoxAndAreNeverScaledUp() {
        func small(_ w: Double, _ h: Double) -> [Int] {
            let size = VideoConversionPlan.fitted((w, h), in: VideoSize.small.box); return [size.0, size.1]
        }
        XCTAssertEqual(small(1920, 1080), [320, 180])
        XCTAssertEqual(small(640, 480), [320, 240])
        XCTAssertEqual(small(1920, 804), [320, 134])
        XCTAssertEqual(small(1080, 1920), [136, 240])
        XCTAssertEqual(small(201, 99), [202, 100], "to the nearest even number")
        XCTAssertEqual(small(4000, 40), [320, 16])
        let large = VideoConversionPlan.fitted((176, 144), in: VideoSize.large.box)
        XCTAssertEqual([large.0, large.1], [176, 144])
    }

    func testFrameRates() throws {
        func rate(_ n: Int, _ d: Int = 1, seconds: Double = 60) throws -> String {
            try VideoConversionPlan.frameRate(for: VideoFrameRate(n, d), seconds: seconds).argument
        }
        XCTAssertEqual(try rate(24000, 1001), "24000/1001")
        XCTAssertEqual(try rate(24), "24")
        XCTAssertEqual(try rate(25), "25")
        XCTAssertEqual(try rate(50), "25")
        XCTAssertEqual(try rate(60000, 1001), "30000/1001")
        XCTAssertEqual(try rate(60), "30")
        XCTAssertEqual(try rate(240), "30")
        XCTAssertEqual(try rate(90), "30")
        XCTAssertEqual(try rate(48), "24")
        XCTAssertEqual(try rate(12), "15")
        XCTAssertEqual(try rate(2987, 100), "30000/1001", "a phone's uneven rate")
        XCTAssertEqual(try rate(30, seconds: 4 * 3600), "25", "400,000 pictures is all the player indexes")
        XCTAssertThrowsError(try rate(30, seconds: 10 * 3600))
        XCTAssertEqual(try VideoConversionPlan.frameRate(for: nil, seconds: nil).argument, "30")
    }

    private func plan(_ source: VideoSourceInfo, _ size: VideoSize = .small, proven: Bool = false,
                      audio: Int? = nil, subtitles: Int? = nil, filters: Set<String>? = nil) throws -> VideoConversionPlan {
        try VideoConversionPlan(source: source,
                                choices: VideoChoices(details: VideoDetails(kind: .movie, title: "T"), size: size,
                                                      audioIndex: audio, subtitleIndex: subtitles),
                                pictureIsProven: proven, filters: filters ?? everyFilter)
    }

    func testOnlyAProvenPictureThatFitsIsCopied() throws {
        var source = info()
        source.subtitles = [VideoSubtitleTrack(index: 2, position: 0, codec: "subrip")]
        XCTAssertTrue(try plan(source, proven: true).copiesPicture)
        XCTAssertFalse(try plan(source, proven: false).copiesPicture)
        XCTAssertFalse(try plan(source, proven: true, subtitles: 2).copiesPicture, "text has to be drawn in")
        source.picture?.width = 640
        XCTAssertFalse(try plan(source, proven: true).copiesPicture)
        XCTAssertTrue(try plan(source, .large, proven: true).copiesPicture)
        source.bytes = 5_000_000_000
        XCTAssertFalse(try plan(source, .large, proven: true).copiesPicture)
    }

    func testSoundIsCopiedOnlyWhenReadyAndFallsBackForVeryLongVideos() throws {
        var source = info()
        XCTAssertEqual(try plan(source).sound, .none)
        source.audio = [VideoAudioTrack(index: 1, codec: "aac", profile: "LC", channels: 2, sampleRate: 44_100),
                        VideoAudioTrack(index: 2, codec: "ac3", channels: 6, sampleRate: 48_000)]
        XCTAssertEqual(try plan(source).sound, .copy(index: 1))
        XCTAssertEqual(try plan(source, .large, audio: 2).sound, .encode(index: 2, sampleRate: 48_000, kilobits: 160))
        source.audio[0].profile = "HE-AAC"
        XCTAssertEqual(try plan(source).sound, .encode(index: 1, sampleRate: 44_100, kilobits: 128))
        source.durationSeconds = 4.5 * 3600
        XCTAssertEqual(try plan(source, audio: 2).sound, .encode(index: 2, sampleRate: 32_000, kilobits: 128))
        source.durationSeconds = 6 * 3600
        XCTAssertThrowsError(try plan(source))
    }

    func testAConvertedFileNeverPassesFourGigabytes() throws {
        for hours in [1.0, 3, 4, 5] {
            for size in VideoSize.allCases {
                var source = info(seconds: hours * 3600)
                source.audio = [VideoAudioTrack(index: 1, codec: "ac3", channels: 6, sampleRate: 48_000)]
                let made = try plan(source, size)
                guard case .encode(_, _, _, let kilobits) = made.picture else { return XCTFail() }
                let largest = Double(kilobits + size.soundRate) * 1000 / 8 * hours * 3600
                XCTAssertLessThan(largest, Double(PodBoxVideoRules.maximumFileBytes), "\(size) \(hours) h")
                XCTAssertEqual(Double(made.largestBytes), largest, accuracy: 1)
                XCTAssertLessThan(made.estimatedBytes, made.largestBytes)
                XCTAssertGreaterThan(made.estimatedBytes, 0)
            }
        }
    }

    func testAnFFmpegWithoutTheFiltersSaysSoOrGoesWithout() throws {
        var source = info()
        source.subtitles = [VideoSubtitleTrack(index: 2, position: 0, codec: "subrip")]
        XCTAssertThrowsError(try plan(source, subtitles: 2, filters: [])) {
            XCTAssertEqual($0 as? VideoError, .cannotDrawSubtitles)
        }
        source.picture?.colorTransfer = "smpte2084"
        XCTAssertTrue(try plan(source).mapsTones)
        XCTAssertFalse(try plan(source, filters: []).mapsTones)
    }

    func testFilterValuesAreEscapedForBothReaders() {
        XCTAssertEqual(VideoConversionPlan.escaped("a b.mkv"), "a b.mkv")
        XCTAssertEqual(VideoConversionPlan.escaped("it's"), "it\\\\\\'s")
        XCTAssertEqual(VideoConversionPlan.escaped("a:b"), "a\\\\:b")
        XCTAssertEqual(VideoConversionPlan.escaped("a,b;c[d]"), "a\\,b\\;c\\[d\\]")
    }

    func testTagsPerKind() {
        func names(_ details: VideoDetails) -> [String] { details.metadata.map { "\($0.name)=\($0.value)" } }
        XCTAssertEqual(names(VideoDetails(kind: .movie, title: "T", year: 1999, show: "S", artist: "A")),
                       ["media_type=9", "title=T", "date=1999"])
        XCTAssertEqual(names(VideoDetails(kind: .tvShow, show: "S", season: 2, episode: 5)),
                       ["media_type=10", "show=S", "season_number=2", "episode_sort=5"])
        XCTAssertEqual(names(VideoDetails(kind: .musicVideo, title: "T", artist: "A")),
                       ["media_type=6", "title=T", "artist=A"])
    }

    // MARK: Which players

    func testWhichPlayersShowVideo() {
        func firmware(_ target: String?, _ version: String?, _ flavour: RockboxFlavour = .podBox) -> DeviceFirmware {
            DeviceFirmware(flavour: flavour, layout: 5, build: RockboxBuildInfo(target: target, version: version))
        }
        let cases: [(String?, String?, RockboxFlavour, Bool)] = [
            ("ipodvideo", "abc-261222", .podBox, true), ("ipodvideo", "abc-261221", .podBox, false),
            ("ipod6g", "-270101", .podBox, true), ("ipod6g", nil, .podBox, true),
            ("erosqnative", "-261222", .podBox, false), ("erosqnative", "-261223", .podBox, true),
            ("ipodcolor", "-270101", .podBox, false), (nil, nil, .podBox, false),
            ("ipodvideo", "-270101", .stockRockbox, false),
        ]
        for (target, version, flavour, plays) in cases {
            let firmware = firmware(target, version, flavour)
            let name = "\(target ?? "-") \(version ?? "-") \(flavour)"
            XCTAssertEqual(DeviceCapabilities(firmware: firmware, fileSystem: "msdos").contains(.video), plays, name)
            XCTAssertEqual(firmware.videoNotice == nil, plays, name)
        }
        XCTAssertTrue(firmware("ipodvideo", "-261108").videoNotice!.contains("too old"))
        XCTAssertTrue(firmware("ipodcolor", "-270101").videoNotice!.contains("iPod photo"))
    }

    func testNextStepsAfterVideos() {
        let firmware = DeviceFirmware(flavour: .podBox, layout: 5, build: nil)
        XCTAssertEqual(PodBoxNextSteps.after(.videos, firmware: firmware), [PodBoxNextSteps.ejectOnly, PodBoxNextSteps.videos])
        XCTAssertEqual(PodBoxNextSteps.after([.videos, .audio], firmware: firmware),
                       [PodBoxNextSteps.ejectAndUpdate, PodBoxNextSteps.videos])
    }
}
