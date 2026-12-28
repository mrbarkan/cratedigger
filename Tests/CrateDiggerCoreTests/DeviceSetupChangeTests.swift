import XCTest
@testable import CrateDiggerCore

/// The choices on the Setup page: what each changes, and what it asks first.
final class DeviceSetupChangeTests: XCTestCase {
    private let iPod: ExternalDeviceProfile = {
        var device = ExternalDeviceProfile.rockboxIPod(name: "IPOD")
        device.volumeUUID = "1111"
        device.transferSettings.outputFormat = .mp3
        device.transferSettings.bitrateKbps = 64
        device.transferSettings.sampleRateHz = 48_000
        return device
    }()

    private func changed(_ device: ExternalDeviceProfile, by change: DeviceSetupChange) -> ExternalDeviceProfile {
        var device = device
        change.apply(to: &device)
        return device
    }

    func testEachChangeTouchesOneField() {
        func check(_ change: DeviceSetupChange, line: UInt = #line, _ expected: (inout ExternalDeviceProfile) -> Void) {
            var device = iPod
            expected(&device)
            XCTAssertNotEqual(device, iPod, "\(change)", line: line)
            XCTAssertEqual(changed(iPod, by: change), device, "\(change)", line: line)
        }
        check(.mode(.copyOriginals)) { $0.transferSettings.mode = .copyOriginals }
        check(.format(.opus)) { $0.transferSettings.outputFormat = .opus }
        check(.bitrate(320)) { $0.transferSettings.bitrateKbps = 320 }
        check(.compatibility(.ipodLegacySafe)) { $0.transferSettings.deviceProfile = .ipodLegacySafe }
        check(.picture("classic.black")) { $0.iconID = "classic.black" }
        check(.cleansAfterTransfer(true)) { $0.changePodBox { $0.appleDoubleCleanup = true } }
        check(.layout(.podBoxRecommended)) { $0.transferSettings.templateConfig = RockboxLayoutPreset.podBoxRecommended.template! }
        // The covers go with the kind, as ever.
        check(.kind(.sdCard)) { $0.setKind(.sdCard) }
    }

    func testALayoutIsMadeOfFolders() {
        var flat = iPod
        flat.transferSettings.folderStructureMode = .flat
        let device = changed(flat, by: .layout(.artistAlbum))
        XCTAssertEqual(device.transferSettings.folderStructureMode, .metadataTemplate)
        XCTAssertEqual(RockboxLayoutPreset.matching(device.transferSettings.templateConfig), .artistAlbum)
    }

    func testAKindThatChangesTheCoversAsks() {
        let device = iPod
        XCTAssertEqual(DeviceSetupChange.kind(.sdCard).question(for: device, hasAlbums: false), .init(
            title: "Change the kind to SD Card Player?",
            message: "This also changes the covers: inside the songs, and no cover.jpg in the album folders.", key: "Change Kind"))
        var card = ExternalDeviceProfile(name: "CARD", kind: .sdCard)
        XCTAssertEqual(DeviceSetupChange.kind(.rockboxIPod).question(for: card, hasAlbums: false)?.message,
                       "This also changes the covers: none inside the songs, and a cover.jpg in each album folder.")
        XCTAssertNil(DeviceSetupChange.kind(.genericExternalStorage).question(for: card, hasAlbums: true))
        // Its covers are like that already.
        card.transferSettings.artworkMode = .none
        card.transferSettings.writesFolderCoverArt = true
        XCTAssertNil(DeviceSetupChange.kind(.rockboxIPod).question(for: card, hasAlbums: true))
    }

    func testANewLayoutAsksOnlyWhenThereAreAlbums() {
        let change = DeviceSetupChange.layout(.podBoxRecommended), device = iPod
        XCTAssertNil(change.question(for: device, hasAlbums: false))
        XCTAssertEqual(change.question(for: device, hasAlbums: true), .init(
            title: "Change the folder layout?",
            message: "New albums will use this layout. Albums already on the iPod stay where they are.", key: "Change Layout"))
        XCTAssertNil(change.question(for: changed(device, by: change), hasAlbums: true), "it has that one")
    }

    func testAChangeToTheSameValueChangesNothing() {
        let device = iPod
        let same: [DeviceSetupChange] = [
            .kind(.rockboxIPod), .layout(.artistAlbum), .layout(.custom), .mode(.convertDuringTransfer), .format(.mp3), .bitrate(64),
            .compatibility(device.transferSettings.deviceProfile), .picture(nil), .cleansAfterTransfer(false),
        ]
        for change in same {
            XCTAssertEqual(changed(device, by: change), device, "\(change)")
            XCTAssertNil(change.question(for: device, hasAlbums: true), "\(change)")
        }
    }

    /// Only these two are refused while a Sync of the device runs.
    func testOnlyTheKindWaitsForSync() {
        XCTAssertTrue(DeviceSetupChange.kind(.sdCard).waitsForSync)
        for change in [DeviceSetupChange.layout(.artistAlbum), .mode(.copyOriginals), .format(.aac), .bitrate(96),
                       .compatibility(.generic), .picture(nil), .cleansAfterTransfer(true)] {
            XCTAssertFalse(change.waitsForSync, "\(change)")
        }
    }

    func testAnotherDiskAsks() throws {
        var device = iPod
        XCTAssertNil(DeviceSetupChange.anotherDisk(for: device, volumeUUID: "1111"))
        XCTAssertNil(DeviceSetupChange.anotherDisk(for: device, volumeUUID: "2222"), "nothing was tried")
        XCTAssertEqual(DeviceSetupChange.anotherDisk(for: device, volumeUUID: nil)?.message,
                       "This disk gives no ID, so CrateDigger will know IPOD only by its name and can do less with it.")
        device.volumeUUID = nil
        XCTAssertNil(DeviceSetupChange.anotherDisk(for: device, volumeUUID: nil), "there is no ID to lose")
        device.volumeUUID = "1111"
        device.changePodBox { $0.passedChecks = ["M5"] }
        XCTAssertNil(DeviceSetupChange.anotherDisk(for: device, volumeUUID: "1111"))
        XCTAssertEqual(DeviceSetupChange.anotherDisk(for: device, volumeUUID: "2222"), .init(
            title: "Use this disk for IPOD?", message: "What you tried on the last one has to be tried again.", key: "Use This Disk"))
        let noID = try XCTUnwrap(DeviceSetupChange.anotherDisk(for: device, volumeUUID: nil))
        XCTAssertEqual(noID.message, "This disk gives no ID, so CrateDigger will know IPOD only by its name and can do less with it. "
                       + "What you tried on the last one has to be tried again.")
    }

    /// Two saved devices with one disk would each be the other.
    func testADiskOfAnotherDeviceIsRefused() throws {
        let one = iPod
        var two = ExternalDeviceProfile.rockboxIPod(name: "Nano")
        two.volumeUUID = "2222"
        func taken(_ uuid: String?, _ path: String = "/Volumes/IPOD", by device: ExternalDeviceProfile? = nil,
                   _ others: [ExternalDeviceProfile]? = nil, mounted: [UUID: String] = [:]) -> String? {
            DeviceSetupChange.takenDisk(for: device ?? one, volumeUUID: uuid, path: path, saved: others ?? [one, two],
                                        mounted: mounted)?.message
        }
        let refusal = "This disk belongs to Nano, which CrateDigger already knows. Open that one, or remove it first."
        XCTAssertEqual(taken("2222"), refusal)
        XCTAssertEqual(taken("2222", "/Volumes/IPOD/Music"), refusal)
        XCTAssertNil(taken("1111"), "its own")
        XCTAssertNil(taken("3333", mounted: [two.id: "/Volumes/IPOD"]), "both have an ID, and they differ")

        // Without an ID only the place can tell.
        XCTAssertEqual(taken(nil, mounted: [two.id: "/Volumes/IPOD"]), refusal)
        XCTAssertEqual(taken(nil, "/Volumes/IPOD/Music", mounted: [two.id: "/Volumes/IPOD"]), refusal)
        XCTAssertNil(taken(nil, "/Volumes/IPOD 1", mounted: [two.id: "/Volumes/IPOD"]))
        XCTAssertNil(taken(nil), "it is not there now")
        XCTAssertNil(taken(nil, mounted: [one.id: "/Volumes/IPOD"]), "its own")
        var byName = two
        byName.volumeUUID = nil
        XCTAssertEqual(taken("3333", by: one, [one, byName], mounted: [byName.id: "/Volumes/IPOD"]), refusal)
        XCTAssertNil(taken("3333", by: one, [one, byName]))
        XCTAssertNil(taken("1111", by: one, [one, byName], mounted: [byName.id: "/Volumes/IPOD"]), "its own")
    }

    // MARK: Convert Again

    private func entry(_ name: String, converted: Bool) -> DeviceSyncQueueEntry {
        let file = URL(fileURLWithPath: "/Library/\(name).flac")
        let track = LoadedTrack(track: AudioTrack(fileURL: file, title: name, artist: "Air", album: "Moon", durationSeconds: 1),
                                metadata: ConversionMetadata(title: name))
        return DeviceSyncQueueEntry(track: track, destinationRelativePath: "Music/\(name).mp3", isStaged: converted,
                                    sourceModifiedAt: converted ? Date(timeIntervalSince1970: 5) : .distantPast, decision: .replace)
    }

    func testConvertAgainThrowsAwayOnlyWhatWasConverted() {
        let queue = [entry("One", converted: true), entry("Two", converted: false), entry("Three", converted: true)]
        let again = DeviceSyncQueuePlanner.madeAnew(queue) { _ in true }
        XCTAssertEqual(again.entries.map(\.id), queue.map(\.id), "in its order")
        XCTAssertEqual(again.entries.map(\.isStaged), [false, false, false])
        XCTAssertEqual(again.entries[0].sourceModifiedAt, .distantPast)
        XCTAssertEqual(again.entries.map(\.decision), [.replace, .replace, .replace], "the answers stay")
        XCTAssertEqual(again.thrownAway, [queue[0], queue[2]])
        XCTAssertEqual(again.kept, 0)

        let twice = DeviceSyncQueuePlanner.madeAnew(again.entries) { _ in true }
        XCTAssertEqual(twice.entries, again.entries)
        XCTAssertEqual(twice.thrownAway, [])
    }

    /// The converted file is all there is of it.
    func testASongWhoseOriginalIsAwayKeepsItsConvertedFile() {
        let queue = [entry("One", converted: true), entry("Two", converted: true)]
        let again = DeviceSyncQueuePlanner.madeAnew(queue) { $0.id == queue[0].id }
        XCTAssertEqual(again.entries, [again.entries[0], queue[1]])
        XCTAssertEqual(again.thrownAway, [queue[0]])
        XCTAssertEqual(again.kept, 1)
    }

    func testWhatConvertAgainDidIsSaidInOneLine() {
        func said(_ count: Int, kept: Int = 0, converts: Bool = true) -> String {
            DeviceSyncQueuePlanner.madeAnewNotice(count: count, kept: kept, converts: converts)
        }
        XCTAssertEqual(said(12), "12 SONGS TO CONVERT AGAIN")
        XCTAssertEqual(said(1), "1 SONG TO CONVERT AGAIN")
        XCTAssertEqual(said(10, kept: 2), "10 SONGS TO CONVERT AGAIN, 2 ORIGINALS NOT FOUND")
        XCTAssertEqual(said(0, kept: 1), "1 ORIGINAL NOT FOUND")
        XCTAssertEqual(said(3, converts: false), "3 ORIGINALS TO SEND")
    }

    func testConvertAgainForSomeSongs() {
        let queue = [entry("One", converted: true), entry("Two", converted: true)]
        let again = DeviceSyncQueuePlanner.madeAnew(queue, only: [queue[1].track.track.id]) { _ in true }
        XCTAssertEqual(again.entries.map(\.isStaged), [true, false])
    }
}
