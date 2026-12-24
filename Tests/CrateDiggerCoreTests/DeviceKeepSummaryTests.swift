import XCTest
@testable import CrateDiggerCore

final class DeviceKeepSummaryTests: XCTestCase {
    private let copying: ExternalDeviceTransferSettings = {
        var settings = ExternalDeviceTransferSettings()
        settings.mode = .copyOriginals
        return settings
    }()

    private func removal(_ track: LoadedTrack, bytes: Int64 = 1_000_000) -> DeviceKeepRemoval {
        DeviceKeepRemoval(relativePath: track.track.title, bytes: bytes, libraryPaths: ["/Lib/x"], sentIn: UUID(), track: track)
    }

    private func album(_ name: String, artist: String = "Beach House", count: Int) -> [LoadedTrack] {
        (1...count).map { keepSong("/Volumes/CDTEST/Music/\(name)/\($0).m4a", "Song \($0)", artist: artist, album: name, number: $0) }
    }

    private func summary(removing: [LoadedTrack] = [], adding: [LoadedTrack] = [], catalog: [LoadedTrack] = [],
                         settings: ExternalDeviceTransferSettings? = nil, sourceBytes: Int64 = 1_000_000) -> DeviceKeepSummary {
        var plan = DeviceKeepPlan()
        plan.toRemove = removing.map { removal($0) }
        plan.toAdd = adding
        return DeviceKeepSummary(plan: plan, catalog: catalog, library: adding, settings: settings ?? copying,
                                 libraryFile: { _ in .readable(bytes: sourceBytes) })
    }

    func testAlbumsAreGroupedAndAPartSaysSo() {
        let bloom = album("Bloom", count: 10), dream = album("Teen Dream", count: 12)
        let part = summary(removing: bloom + dream.prefix(3), catalog: bloom + dream)
        XCTAssertEqual(part.removing.map(\.album), ["Bloom", "Teen Dream"])
        XCTAssertEqual(part.removing.map(\.countText), ["10 tracks", "3 of 12 tracks"])
        XCTAssertEqual(part.tracksToRemove, 13)
        XCTAssertEqual(part.bytesToRemove, 13_000_000)
        XCTAssertEqual(DeviceKeepText.question(part, deviceName: "IPOD"), "Remove 13 tracks from IPOD?")
        XCTAssertEqual(DeviceKeepText.removeButton(part), "Remove 13 Tracks and Sync")

        let whole = summary(removing: bloom + dream, catalog: bloom + dream)
        XCTAssertEqual(DeviceKeepText.question(whole, deviceName: "IPOD"), "Remove 2 albums from IPOD?")
        let one = summary(removing: [bloom[0]], catalog: [bloom[0]])
        XCTAssertEqual(DeviceKeepText.question(one, deviceName: "IPOD"), "Remove 1 album from IPOD?")
        XCTAssertEqual(DeviceKeepText.removeButton(one), "Remove 1 Track and Sync")
    }

    func testAdditionsAreEstimatedAtTheDevicesFormat() {
        let track = keepSong("/Lib/a.flac", "A", seconds: 100)
        XCTAssertEqual(summary(adding: [track]).bytesToAdd, 1_000_000)
        var converting = ExternalDeviceTransferSettings()
        converting.mode = .convertDuringTransfer
        converting.bitrateKbps = 192
        XCTAssertEqual(summary(adding: [track], settings: converting).bytesToAdd, 2_400_000)
    }

    func testRemovalsGoFirstOnlyWhenTheAdditionsDoNotFitWithoutThem() {
        let bloom = album("Bloom", count: 10)
        let both = summary(removing: bloom, adding: [keepSong("/Lib/a.mp3", "A")], catalog: bloom, sourceBytes: 5_000_000)
        let margin = DeviceFileExecutor.freeSpaceMargin
        XCTAssertEqual(both.order(freeBytes: margin + 5_000_000), .additionsFirst)
        XCTAssertEqual(both.order(freeBytes: margin + 4_999_999), .removalsFirst)
        XCTAssertEqual(summary(removing: bloom, adding: [keepSong("/Lib/a.mp3", "A")], catalog: bloom, sourceBytes: 11_000_000)
            .order(freeBytes: margin), .doesNotFit(short: 1_000_000))
        XCTAssertEqual(both.order(freeBytes: nil), .additionsFirst)
        XCTAssertEqual(summary(removing: bloom, catalog: bloom).order(freeBytes: 0), .additionsFirst)
    }

    func testTheStatusLine() {
        XCTAssertEqual(DeviceKeepText.statusLine(toAdd: 12, toRemove: 3, newPlays: 48), "12 TO ADD · 3 TO REMOVE · 48 NEW PLAYS")
        XCTAssertEqual(DeviceKeepText.statusLine(toAdd: 0, toRemove: 3, newPlays: 1), "3 TO REMOVE · 1 NEW PLAY")
        XCTAssertNil(DeviceKeepText.statusLine(toAdd: 0, toRemove: 0))
    }

    func testEveryStopSaysWhatToDo() {
        let list = DeviceKeepSource.list(KeptPlaylist(kind: .crate, name: "Jazz"))
        let stops: [DeviceKeepRemovalStop] = [.libraryDisconnected, .notMatchedByVolumeID, .ticksIncomplete, .memoryDamaged,
                                              .memoryFromNewerVersion, .catalogOutOfDate, .sourceNotFound(list), .sourceEmptied(list)]
        let messages = stops.map { DeviceKeepText.message($0, deviceName: "IPOD") }
        XCTAssertEqual(Set(messages).count, stops.count)
        XCTAssertTrue(messages.allSatisfy { $0.hasPrefix("Nothing is removed from IPOD: ") })
        XCTAssertTrue(messages[6].contains("“Jazz”"))
    }

    func testSpokenWordIsToldByGenreMediaTypeOrFile() {
        func isSpoken(_ genre: String?, path: String = "/a.mp3", tag: (String, String)? = nil) -> Bool {
            let tags = tag.map { [MetadataTagPair(key: $0.0, value: $0.1)] } ?? []
            return DeviceSpaceUse.isSpokenWord(keepSong(path, "x", genre: genre, tags: tags))
        }
        for genre in ["Audiobook", "Fantasy Audio Book", "spoken word", "Speech", "Podcasts", "podcast/News", "Books", "(101)"] {
            XCTAssertTrue(isSpoken(genre), genre)
        }
        for genre in ["Bookworm Pop", "Rock", "Podcastle", nil] { XCTAssertFalse(isSpoken(genre), genre ?? "none") }
        XCTAssertTrue(isSpoken(nil, path: "/a.M4B"))
        XCTAssertTrue(isSpoken("Rock", tag: ("stik", "2")))
        XCTAssertTrue(isSpoken(nil, tag: ("MEDIA TYPE", "Podcast")))
        XCTAssertFalse(isSpoken("Rock", tag: ("stik", "1")))
    }
}
