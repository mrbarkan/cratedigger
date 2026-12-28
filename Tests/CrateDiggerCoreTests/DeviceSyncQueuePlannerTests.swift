#if canImport(XCTest)
import Foundation
import XCTest
@testable import CrateDiggerCore

/// The offline queue's side of the device review: a last-known catalog moved
/// onto the staging tree, the entries a queue-time plan adds, the answers
/// those entries carry back to SYNC, and where SYNC reads each entry's bytes.
final class DeviceSyncQueuePlannerTests: XCTestCase {
    private var scratch: URL!
    private var staging: URL!
    /// Where the device was mounted when its catalog was saved. Never created:
    /// the catalog is all a queue-time review reads of it.
    private let deviceRoot = URL(fileURLWithPath: "/Volumes/IPOD", isDirectory: true)

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeviceSyncQueuePlannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        scratch = base.resolvingSymlinksInPath()
        staging = scratch.appendingPathComponent("Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    // MARK: - Rebasing the catalog

    func testRebasedCatalogKeepsRelativePathsUnderTheStagingRoot() {
        let onDevice = track(number: 1, path: "/Volumes/IPOD/Music/Miles Davis/Kind of Blue/01 Track 1.flac")

        let rebased = DeviceSyncQueuePlanner.catalog([onDevice], rebasedFrom: deviceRoot, onto: staging)

        XCTAssertEqual(rebased.map(\.track.fileURL.path),
                       [staging.appendingPathComponent("Music/Miles Davis/Kind of Blue/01 Track 1.flac").path])
        XCTAssertEqual(rebased.first?.track.id, onDevice.track.id)
        XCTAssertEqual(rebased.first?.track.formatName, "FLAC")
        XCTAssertEqual(rebased.first?.metadata, onDevice.metadata)
    }

    func testRebasedCatalogDropsTracksOutsideTheDeviceRoot() {
        let catalog = [
            track(number: 1, path: "/Volumes/IPOD 1/Music/A/01 Track 1.flac"),
            track(number: 2, path: "/Volumes/OTHER/Music/A/02 Track 2.flac"),
            track(number: 3, path: "/Volumes/IPOD")
        ]

        XCTAssertEqual(DeviceSyncQueuePlanner.catalog(catalog, rebasedFrom: deviceRoot, onto: staging), [])
    }

    func testRebasedCatalogMatchesTheRootIgnoringCase() {
        let onDevice = track(number: 1, path: "/Volumes/ipod/Music/A/01 Track 1.flac")

        let rebased = DeviceSyncQueuePlanner.catalog([onDevice], rebasedFrom: deviceRoot, onto: staging)

        XCTAssertEqual(rebased.map(\.track.fileURL.path),
                       [staging.appendingPathComponent("Music/A/01 Track 1.flac").path])
    }

    // MARK: - Queue-time review

    func testQueueTimeReviewFillsGapsInTheLastKnownFolder() throws {
        let profile = copyProfile()
        // Filed under an older template; the profile now plans Artist/Year/Album.
        let catalog = [1, 2].map {
            track(number: $0, path: "/Volumes/IPOD/Music/Miles Davis/Kind of Blue/0\($0) Track \($0).flac")
        }
        let review = DeviceTransferResolver().review(
            sending: sent([1, 2, 3]),
            catalog: DeviceSyncQueuePlanner.catalog(catalog, rebasedFrom: deviceRoot, onto: staging),
            profile: profile,
            mountedAt: staging,
            leftAlone: []
        )
        XCTAssertEqual(review.albums.map(\.status), [.gaps])

        let plan = try DeviceTransferResolver().resolve(review, decisions: [:], profile: profile, mountedAt: staging)
        let entries = DeviceSyncQueuePlanner.entries(for: plan, stagingRoot: staging, decisions: [:], kinds: [:], queued: [])

        XCTAssertEqual(entries.map(\.destinationRelativePath), ["Music/Miles Davis/Kind of Blue/03 Track 3.flac"])
        XCTAssertEqual(entries.map(\.decision), [nil])
        XCTAssertEqual(entries.map(\.isStaged), [false])
        XCTAssertEqual(entries.map(\.sourceModifiedAt), [.distantPast])
        XCTAssertEqual(plan.skippedPresent, 2, "the two already there are not queued")
    }

    func testQueueTimeAnswerIsRecordedOnTheAlbumsEntries() throws {
        let profile = copyProfile()
        let catalog = [1, 2].map {
            track(number: $0, format: "MP3", path: "/Volumes/IPOD/Music/Miles Davis/Kind of Blue/0\($0) Track \($0).mp3")
        }
        let review = DeviceTransferResolver().review(
            sending: sent([1, 2]),
            catalog: DeviceSyncQueuePlanner.catalog(catalog, rebasedFrom: deviceRoot, onto: staging),
            profile: profile,
            mountedAt: staging,
            leftAlone: []
        )
        let identity = try XCTUnwrap(review.needingDecision.first?.identity)

        let decisions: [DeviceAlbumIdentity: DeviceAlbumDecision] = [identity: .replace]
        let plan = try DeviceTransferResolver().resolve(review, decisions: decisions, profile: profile, mountedAt: staging)
        let entries = DeviceSyncQueuePlanner.entries(for: plan, stagingRoot: staging, decisions: decisions, kinds: review.differenceKinds, queued: [])

        XCTAssertEqual(entries.map(\.destinationRelativePath), [
            "Music/Miles Davis/Kind of Blue/01 Track 1.flac",
            "Music/Miles Davis/Kind of Blue/02 Track 2.flac"
        ])
        XCTAssertEqual(entries.map(\.decision), [.replace, .replace])
        XCTAssertEqual(entries.map(\.decisionKind), [.sameRelease, .sameRelease],
                       "the kind of difference is stored beside the answer")
    }

    func testLeaveItAlbumIsNotQueued() throws {
        let profile = copyProfile()
        let catalog = [track(number: 1, format: "MP3", path: "/Volumes/IPOD/Music/Miles Davis/Kind of Blue/01 Track 1.mp3")]
        let review = DeviceTransferResolver().review(
            sending: sent([1]),
            catalog: DeviceSyncQueuePlanner.catalog(catalog, rebasedFrom: deviceRoot, onto: staging),
            profile: profile,
            mountedAt: staging,
            leftAlone: []
        )
        let identity = try XCTUnwrap(review.needingDecision.first?.identity)

        let decisions: [DeviceAlbumIdentity: DeviceAlbumDecision] = [identity: .leave]
        let plan = try DeviceTransferResolver().resolve(review, decisions: decisions, profile: profile, mountedAt: staging)

        XCTAssertEqual(DeviceSyncQueuePlanner.entries(for: plan, stagingRoot: staging, decisions: decisions, kinds: review.differenceKinds, queued: []), [])
        XCTAssertEqual(plan.leftAlone, 1)
    }

    func testQueueTimeReviewIgnoresStagedBakes() throws {
        let profile = copyProfile()
        // A bake of another source, staged at the name this track plans onto.
        let staged = staging.appendingPathComponent("Music/Miles Davis/1959/Kind of Blue/01 Track 1.flac")
        try FileManager.default.createDirectory(at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: staged.path, contents: Data())
        let queued = DeviceSyncQueueEntry(
            track: track(number: 1, path: scratch.appendingPathComponent("Other/01 Track 1.flac").path),
            destinationRelativePath: "Music/Miles Davis/1959/Kind of Blue/01 Track 1.flac",
            isStaged: true, sourceModifiedAt: .distantPast
        )
        let resolver = DeviceTransferResolver(fileManager: DeviceSyncQueuePlanner.catalogOnlyFileManager(stagingRoot: staging))

        let review = resolver.review(sending: sent([1]), catalog: [], profile: profile, mountedAt: staging, leftAlone: [])

        // Not a device clash, so not asked about now: SYNC asks against the device.
        XCTAssertEqual(review.albums.map(\.status), [.new])
        XCTAssertTrue(review.needingDecision.isEmpty)
        let plan = try resolver.resolve(review, decisions: [:], profile: profile, mountedAt: staging)
        let entries = DeviceSyncQueuePlanner.entries(for: plan, stagingRoot: staging, decisions: [:],
                                                     kinds: review.differenceKinds, queued: [queued])
        XCTAssertEqual(entries.map(\.destinationRelativePath),
                       ["Music/Miles Davis/1959/Kind of Blue/01 Track 1 (2).flac"])
        XCTAssertEqual(entries.map(\.decision), [nil])
    }

    func testCatalogOnlyFileManagerSeesFilesOutsideTheStagingTree() throws {
        let outside = scratch.appendingPathComponent("outside.txt")
        FileManager.default.createFile(atPath: outside.path, contents: Data())
        let inside = staging.appendingPathComponent("inside.txt")
        FileManager.default.createFile(atPath: inside.path, contents: Data())
        let fm = DeviceSyncQueuePlanner.catalogOnlyFileManager(stagingRoot: staging)

        XCTAssertTrue(fm.fileExists(atPath: outside.path))
        XCTAssertFalse(fm.fileExists(atPath: inside.path))
        var isDirectory: ObjCBool = false
        XCTAssertFalse(fm.fileExists(atPath: staging.path, isDirectory: &isDirectory))
    }

    // MARK: - Entries

    func testEntriesSkipSourcesAlreadyQueued() throws {
        let profile = copyProfile()
        let tracks = sent([1, 2])
        let review = DeviceTransferResolver().review(sending: tracks, catalog: [], profile: profile,
                                                     mountedAt: staging, leftAlone: [])
        let plan = try DeviceTransferResolver().resolve(review, decisions: [:], profile: profile, mountedAt: staging)
        let queued = DeviceSyncQueueEntry(track: tracks[0], destinationRelativePath: "Music/Elsewhere/01.flac",
                                          isStaged: false, sourceModifiedAt: .distantPast)

        let entries = DeviceSyncQueuePlanner.entries(for: plan, stagingRoot: staging, decisions: [:], kinds: [:], queued: [queued])

        XCTAssertEqual(entries.map(\.track.track.fileURL), [tracks[1].track.fileURL])
    }

    func testEntriesStepPastAPathTheQueueAlreadyHolds() throws {
        let profile = copyProfile()
        let review = DeviceTransferResolver().review(sending: sent([1]), catalog: [], profile: profile,
                                                     mountedAt: staging, leftAlone: [])
        let plan = try DeviceTransferResolver().resolve(review, decisions: [:], profile: profile, mountedAt: staging)
        // Another source file, queued earlier, planned onto the same name.
        let other = track(number: 1, path: scratch.appendingPathComponent("Other/01 Track 1.flac").path)
        let queued = DeviceSyncQueueEntry(track: other,
                                          destinationRelativePath: "music/miles davis/1959/kind of blue/01 Track 1.flac",
                                          isStaged: false, sourceModifiedAt: .distantPast)

        let entries = DeviceSyncQueuePlanner.entries(for: plan, stagingRoot: staging, decisions: [:], kinds: [:], queued: [queued])

        XCTAssertEqual(entries.map(\.destinationRelativePath),
                       ["Music/Miles Davis/1959/Kind of Blue/01 Track 1 (2).flac"])
    }

    // MARK: - Stored decisions

    func testStoredDecisionsArePerAlbum() {
        let kindOfBlue = sent([1, 2])
        let blueTrain = sent([1], folder: "Src/Blue Train", album: "Blue Train")
        let entries = [
            entry(kindOfBlue[0], .replace),
            entry(kindOfBlue[1], nil),
            entry(blueTrain[0], .keepBoth)
        ]

        XCTAssertEqual(DeviceSyncQueuePlanner.storedDecisions(for: entries), [
            DeviceAlbumIdentity(artist: "Miles Davis", album: "Kind of Blue"): DeviceStoredDecision(.replace, for: .sameRelease),
            DeviceAlbumIdentity(artist: "Miles Davis", album: "Blue Train"): DeviceStoredDecision(.keepBoth, for: .sameRelease)
        ])
    }

    func testConflictingStoredDecisionsAreAskedAgain() {
        let tracks = sent([1, 2])
        let entries = [entry(tracks[0], .replace), entry(tracks[1], .keepBoth)]

        XCTAssertEqual(DeviceSyncQueuePlanner.storedDecisions(for: entries), [:])
    }

    func testSameAnswerForDifferentKindsIsAskedAgain() {
        let tracks = sent([1, 2])
        let entries = [entry(tracks[0], .replace, kind: .sameRelease),
                       entry(tracks[1], .replace, kind: .differentRelease)]

        XCTAssertEqual(DeviceSyncQueuePlanner.storedDecisions(for: entries), [:])
    }

    /// Queues saved before the kind was stored still load; their answers
    /// come back without a kind, which SYNC asks about again.
    func testEntrySavedWithoutAKindDecodes() throws {
        let saved = entry(sent([1])[0], .replace)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        json.removeValue(forKey: "decisionKind")
        let decoded = try JSONDecoder().decode(DeviceSyncQueueEntry.self,
                                               from: JSONSerialization.data(withJSONObject: json))

        XCTAssertEqual(decoded.decision, .replace)
        XCTAssertNil(decoded.decisionKind)
        XCTAssertEqual(decoded.storedDecision, DeviceStoredDecision(.replace, for: nil))
    }

    // MARK: - Where SYNC reads an entry

    func testFreshBakeIsCopied() {
        let baked = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(source(staged: true, bakedAt: baked, stagedExists: true, sourceModified: baked), .staged)
        // The bake stands on its own once the source is gone.
        XCTAssertEqual(source(staged: true, bakedAt: baked, stagedExists: true, sourceModified: nil), .staged)
    }

    func testStaleBakeIsConvertedAgain() {
        XCTAssertEqual(source(staged: true, bakedAt: Date(timeIntervalSince1970: 1_000), stagedExists: true,
                              sourceModified: Date(timeIntervalSince1970: 2_000)), .convert)
    }

    func testBakeInAnotherFormatIsConvertedAgain() {
        let baked = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(source(staged: true, bakedAt: baked, stagedExists: true, sourceModified: baked,
                              stagedName: "01 Track 1.m4a", destinationName: "01 Track 1.mp3"), .convert)
    }

    /// The bake is all there is of the song.
    func testBakeInAnotherFormatIsSentWhenItsSourceIsGone() {
        let baked = Date(timeIntervalSince1970: 1_000)
        for converts in [true, false] {
            XCTAssertEqual(source(staged: true, bakedAt: baked, stagedExists: true, sourceModified: nil, converts: converts,
                                  stagedName: "01 Track 1.m4a", destinationName: "01 Track 1.mp3"), .convertedEarlier)
        }
    }

    private func plan(_ destinations: [String], overwrites: Bool = false,
                      kind: DeviceTransferFilePlan.Copy.Kind = .new, deletes: Bool = true) -> DeviceTransferFilePlan {
        let album = DeviceAlbumIdentity(artist: "Miles Davis", album: "Kind of Blue")
        return DeviceTransferFilePlan(
            copies: zip(sent(Array(1...destinations.count)), destinations).map {
                .init(source: $0, destinationURL: deviceRoot.appendingPathComponent($1), overwrites: overwrites, kind: kind, album: album)
            },
            deletionsByAlbum: deletes ? [album: [deviceRoot.appendingPathComponent("Music/Old.mp3")]] : [:], coverFolders: [:],
            skippedPresent: 4, leftAlone: 1, replacedAlbums: 1, keptBothAlbums: 0, gapAlbums: 0)
    }

    func testAnEarlierBakeLandsUnderItsOwnExtension() {
        let plan = plan(["Music/One.mp3", "Music/Two.mp3"], deletes: false)
        let first = plan.copies[0].source.track.fileURL.path, second = plan.copies[1].source.track.fileURL.path
        let landing = DeviceSyncQueuePlanner.landingAsConverted(
            plan, sources: [first: .convertedEarlier, second: .convert], bakedExtension: { _ in "m4a" }, fileExists: { _ in false })
        XCTAssertEqual(landing.plan.copies.map(\.destinationURL.path), ["/Volumes/IPOD/Music/One.m4a", "/Volumes/IPOD/Music/Two.mp3"])
        XCTAssertEqual(landing.sources, [first: .staged, second: .convert])
        XCTAssertEqual(landing.plan.deletions, plan.deletions)
        XCTAssertEqual(landing.plan.skippedPresent, 4)
        XCTAssertEqual(landing.plan.copies[1], plan.copies[1])
    }

    /// Nobody was asked about the other name.
    func testAnEarlierBakeNeverLandsOnAnotherFile() {
        func landed(_ plan: DeviceTransferFilePlan, exists: Set<String> = []) -> [String] {
            let path = plan.copies[0].source.track.fileURL.path
            let landing = DeviceSyncQueuePlanner.landingAsConverted(
                plan, sources: [path: .convertedEarlier], bakedExtension: { _ in "m4a" }, fileExists: { exists.contains($0.lastPathComponent) })
            guard case .unavailable? = landing.sources[path] else { return landing.plan.copies.map(\.destinationURL.lastPathComponent) }
            XCTAssertEqual(landing.plan.copies, plan.copies)
            return []
        }
        func new(_ names: [String], overwrites: Bool = false) -> DeviceTransferFilePlan {
            plan(names, overwrites: overwrites, deletes: false)
        }
        XCTAssertEqual(landed(new(["Music/One.mp3"])), ["One.m4a"])
        XCTAssertEqual(landed(new(["Music/One.mp3"]), exists: ["One.m4a"]), [])
        XCTAssertEqual(landed(new(["Music/One.mp3", "Music/one.m4a"])), [], "another song of this Sync has the name")
        XCTAssertEqual(landed(new(["Music/One.mp3"], overwrites: true)), [], "the old one would stay beside it")
        XCTAssertEqual(landed(plan(["Music/One.mp3"])), [], "old songs of the album would be deleted for it")
        XCTAssertEqual(landed(plan(["Music/One.mp3"], kind: .replacement, deletes: false)), [], "it replaces a song")
    }

    // MARK: - What waits, and what becomes of it

    private func waiting(_ entries: [DeviceSyncQueueEntry], away: Set<Int> = [],
                         _ change: (inout ExternalDeviceTransferSettings) -> Void = { _ in }) -> DeviceWaitingSongs {
        var settings = ExternalDeviceTransferSettings(outputFormat: .mp3, bitrateKbps: 192)
        change(&settings)
        return .look(at: entries, settings: settings) { url in
            away.contains { url.lastPathComponent.hasPrefix("0\($0) ") } ? nil : Date(timeIntervalSince1970: 1_000)
        }
    }

    private func baked(_ numbers: [Int], _ ext: String = "mp3", at modified: TimeInterval = 1_000, madeWith: String?) -> [DeviceSyncQueueEntry] {
        sent(numbers).map {
            var entry = DeviceSyncQueueEntry(track: $0, destinationRelativePath: "Music/\($0.track.title ?? "").\(ext)", isStaged: true,
                                             sourceModifiedAt: Date(timeIntervalSince1970: modified))
            entry.madeWith = madeWith
            return entry
        }
    }

    func testConvertAgainChangesOnlyWhatWasMadeWithOtherSettings() throws {
        let settings = ExternalDeviceTransferSettings(outputFormat: .mp3, bitrateKbps: 192)
        let recipe = try XCTUnwrap(settings.conversionPreset?.recipe)
        let entries = baked([1, 2], madeWith: recipe) + [entry(sent([3])[0], nil)]
        XCTAssertEqual(waiting(entries), .init(count: 2, madeAnew: 0, changeable: 0, withoutOriginal: 0))
        XCTAssertEqual(waiting(entries, away: [1]), .init(count: 2, madeAnew: 0, changeable: 0, withoutOriginal: 1))
        let changes: [(inout ExternalDeviceTransferSettings) -> Void] = [
            { $0.bitrateKbps = 320 }, { $0.sampleRateHz = 48_000 }, { $0.deviceProfile = .ipodLegacySafe },
            { $0.artworkMode = .none }, { $0.artworkMaxDimension = 300 },
        ]
        for change in changes {
            XCTAssertEqual(waiting(entries, change), .init(count: 2, madeAnew: 0, changeable: 2, withoutOriginal: 0))
        }
        XCTAssertEqual(waiting(baked([1], madeWith: nil)), .init(count: 1, madeAnew: 0, changeable: 1, withoutOriginal: 0),
                       "nobody knows how it was made")
    }

    /// `source` leaves their bakes aside too.
    func testWhatSyncMakesAnewByItself() {
        XCTAssertEqual(waiting(baked([1, 2], "m4a", madeWith: nil), away: [2]),
                       .init(count: 2, madeAnew: 1, changeable: 0, withoutOriginal: 1))
        XCTAssertEqual(waiting(baked([1], at: 5, madeWith: nil)), .init(count: 1, madeAnew: 1, changeable: 0, withoutOriginal: 0))
        // The songs in the library are FLACs.
        XCTAssertEqual(waiting(baked([1], madeWith: nil)) { $0.mode = .copyOriginals },
                       .init(count: 1, madeAnew: 1, changeable: 0, withoutOriginal: 0))
        XCTAssertEqual(waiting(baked([1], "flac", at: 5, madeWith: nil)) { $0.mode = .copyOriginals },
                       .init(count: 1, madeAnew: 0, changeable: 1, withoutOriginal: 0), "a FLAC made of a FLAC")
    }

    func testMissingBakeFallsBackToTheSource() {
        let baked = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(source(staged: true, bakedAt: baked, stagedExists: false, sourceModified: baked), .convert)
        guard case .unavailable = source(staged: true, bakedAt: baked, stagedExists: false, sourceModified: nil) else {
            return XCTFail("no bake and no source: nothing to write")
        }
    }

    func testUnbakedEntryIsConvertedOrCopied() {
        XCTAssertEqual(source(staged: false, stagedExists: false, sourceModified: .distantPast), .convert)
        XCTAssertEqual(source(staged: false, stagedExists: false, sourceModified: .distantPast, converts: false), .copy)
        guard case .unavailable = source(staged: false, stagedExists: false, sourceModified: nil) else {
            return XCTFail("a missing source can't be written")
        }
    }

    // MARK: - Fixtures

    private func copyProfile() -> ExternalDeviceProfile {
        var profile = ExternalDeviceProfile.genericStorage(name: "Test")
        profile.transferSettings.mode = .copyOriginals
        profile.transferSettings.folderStructureMode = .metadataTemplate
        return profile
    }

    private func source(
        staged: Bool,
        bakedAt: Date = .distantPast,
        stagedExists: Bool,
        sourceModified: Date?,
        converts: Bool = true,
        stagedName: String = "01 Track 1.mp3",
        destinationName: String = "01 Track 1.mp3"
    ) -> DeviceSyncQueuePlanner.SyncSource {
        let entry = DeviceSyncQueueEntry(track: sent([1])[0], destinationRelativePath: "Music/\(stagedName)",
                                         isStaged: staged, sourceModifiedAt: bakedAt)
        return DeviceSyncQueuePlanner.source(
            for: entry,
            stagedURL: staging.appendingPathComponent("Music/\(stagedName)"),
            destination: URL(fileURLWithPath: "/Volumes/IPOD/Music/\(destinationName)"),
            converts: converts,
            stagedFileExists: stagedExists,
            sourceModifiedAt: sourceModified
        )
    }

    private func entry(
        _ track: LoadedTrack,
        _ decision: DeviceAlbumDecision?,
        kind: DeviceDifferenceKind? = .sameRelease
    ) -> DeviceSyncQueueEntry {
        DeviceSyncQueueEntry(track: track, destinationRelativePath: track.track.fileURL.lastPathComponent,
                             isStaged: false, sourceModifiedAt: .distantPast, decision: decision,
                             decisionKind: decision == nil ? nil : kind)
    }

    /// Library tracks being sent; their files are never read.
    private func sent(_ numbers: [Int], folder: String = "Src/Kind of Blue", album: String = "Kind of Blue") -> [LoadedTrack] {
        numbers.map { number in
            track(number: number, album: album,
                  path: scratch.appendingPathComponent("\(folder)/0\(number) Track \(number).flac").path,
                  year: 1959)
        }
    }

    private func track(
        number: Int,
        album: String = "Kind of Blue",
        format: String = "FLAC",
        path: String,
        year: Int? = nil
    ) -> LoadedTrack {
        let audio = AudioTrack(
            fileURL: URL(fileURLWithPath: path),
            title: "Track \(number)",
            artist: "Miles Davis",
            album: album,
            formatName: format,
            bitrateKbps: format == "MP3" ? 128 : 900,
            sampleRateHz: 44_100,
            year: year,
            trackNumber: number
        )
        let metadata = ConversionMetadata(
            title: "Track \(number)", artist: "Miles Davis", album: album, trackNumber: number, year: year
        )
        return LoadedTrack(track: audio, metadata: metadata)
    }

    // MARK: - Converting on the way

    /// Queued as .m4a; the device now takes .mp3. The conversion must be
    /// written under the destination's extension, or ffmpeg picks the wrong
    /// muxer (an MP3 stream in an MP4 file, landing as .mp3).
    func testConversionOnTheWayUsesTheDestinationsExtension() throws {
        let ffmpeg = scratch.appendingPathComponent("ffmpeg")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: ffmpeg)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffmpeg.path)
        let runner = OutputRecordingRunner()
        let service = try ConversionService(ffmpegExecutableURL: ffmpeg, commandRunner: runner)
        let preset = try XCTUnwrap(ConversionPreset.defaultPresets.first { $0.outputFormat == .mp3 })

        let sourceURL = scratch.appendingPathComponent("Library/01 So What.flac")
        try FileManager.default.createDirectory(at: sourceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("flac".utf8).write(to: sourceURL)
        let track = LoadedTrack(track: AudioTrack(fileURL: sourceURL, title: "So What"),
                                metadata: ConversionMetadata(title: "So What"))
        let entry = DeviceSyncQueueEntry(track: track, destinationRelativePath: "Music/Miles Davis/Kind of Blue/01 So What.m4a",
                                         isStaged: true, sourceModifiedAt: Date())
        let copy = DeviceTransferFilePlan.Copy(
            source: track, destinationURL: deviceRoot.appendingPathComponent("Music/Miles Davis/Kind of Blue/01 So What.mp3"),
            overwrites: false, kind: .new, album: DeviceAlbumIdentity(artist: "Miles Davis", album: "Kind of Blue"))
        let source = DeviceSyncQueuePlanner.source(
            for: entry, stagedURL: staging.appendingPathComponent(entry.destinationRelativePath),
            destination: copy.destinationURL, converts: true, stagedFileExists: true, sourceModifiedAt: Date())
        XCTAssertEqual(source, .convert, "the bake's extension no longer matches the device")

        let runRoot = scratch.appendingPathComponent("SyncRun", isDirectory: true)
        let output = try DeviceSyncQueuePlanner.convertOnTheWay(
            copy, index: 3, source: sourceURL, metadata: track.metadata, stagingRoot: runRoot,
            service: service, preset: preset)

        XCTAssertEqual(output.pathExtension, "mp3")
        XCTAssertTrue(output.path.hasPrefix(runRoot.path), "on the Mac, in this run's folder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(runner.runs.count, 1)
        // ffmpeg writes a temporary file, so the muxer is named: the destination's.
        XCTAssertEqual(runner.runs.first.map { Array($0.suffix(3).dropLast()) }, ["-f", "mp3"])
    }

    // MARK: - Retargeting a queue at the current format

    private func queueEntry(_ path: String, isStaged: Bool = false,
                            source: String = "/Library/x.flac") -> DeviceSyncQueueEntry {
        let track = LoadedTrack(track: AudioTrack(fileURL: URL(fileURLWithPath: source), title: "x"),
                                metadata: ConversionMetadata(title: "x"))
        return DeviceSyncQueueEntry(track: track, destinationRelativePath: path,
                                    isStaged: isStaged, sourceModifiedAt: .distantPast)
    }

    func testUnbakedEntriesTakeTheNewExtensionAndBakedOnesKeepTheirs() {
        let entries = [
            queueEntry("Music/R.E.M/Murmur/01 Radio.m4a"),
            queueEntry("Music/R.E.M/Murmur/02 Pilgrimage.m4a", isStaged: true),
            queueEntry("Music/R.E.M/Murmur/03 Laughing.MP3"),
        ]

        let result = DeviceSyncQueuePlanner.retargeted(entries, toExtension: "mp3")

        XCTAssertEqual(result.map(\.destinationRelativePath), [
            "Music/R.E.M/Murmur/01 Radio.mp3",
            "Music/R.E.M/Murmur/02 Pilgrimage.m4a",
            "Music/R.E.M/Murmur/03 Laughing.MP3",
        ])
        XCTAssertEqual(result.map(\.id), entries.map(\.id))
    }

    func testRetargetedKeepsAQueuedBookAnM4B() {
        let entries = [queueEntry("Music/A/Book.m4b", source: "/Library/Book.m4b")]

        XCTAssertEqual(DeviceSyncQueuePlanner.retargeted(entries, toExtension: "m4a"), entries)
    }

    func testRetargetedPathsStayUnique() {
        let entries = [
            queueEntry("Music/A/01 Song.flac"),
            queueEntry("Music/A/01 Song.m4a"),
            queueEntry("Music/A/01 song.mp3", isStaged: true),
        ]

        let result = DeviceSyncQueuePlanner.retargeted(entries, toExtension: "mp3")

        XCTAssertEqual(result.map(\.destinationRelativePath), [
            "Music/A/01 Song (2).mp3",
            "Music/A/01 Song (3).mp3",
            "Music/A/01 song.mp3",
        ])
    }
}

/// Records every run's arguments and leaves a file at the output path
/// (ffmpeg's last argument).
private final class OutputRecordingRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    var runs: [[String]] { lock.withLock { recorded } }

    func run(executableURL: URL, arguments: [String]) throws -> CommandOutput {
        lock.withLock { recorded.append(arguments) }
        try Data("mp3".utf8).write(to: URL(fileURLWithPath: arguments.last ?? ""))
        return CommandOutput(terminationStatus: 0, standardOutput: "", standardError: "")
    }
}
#endif
