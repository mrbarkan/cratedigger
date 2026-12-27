import XCTest
@testable import CrateDiggerCore

/// What the Mac notes about a device, to show it while it is unplugged.
final class DeviceLastSeenTests: XCTestCase {
    private var directory: URL!
    private var store: DeviceLastSeenStore!
    private let id = UUID()
    private let monday = Date(timeIntervalSince1970: 1_800_000_000)
    private var tuesday: Date { monday.addingTimeInterval(86_400) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeviceLastSeenTests-\(UUID().uuidString)", isDirectory: true)
        store = DeviceLastSeenStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var file: URL { directory.appendingPathComponent("\(id.uuidString).json") }

    private var connection: DeviceLastSeen.Connection {
        DeviceLastSeen.Connection(
            model: "iPod Video 5.5G", firmwareName: "PodBox", firmwareBuildDay: "2026-12-23",
            otherFirmwares: ["Rockbox 4.0"], hasRockboxFolder: true, hasFirmwareCopy: true,
            hasUnfinishedFirmware: false, videoLimit: "Videos up to 640 × 480",
            notes: [PodBoxNote(kind: .playLogOff, text: "The play log is off.", items: ["a"], menuPath: "Settings")])
    }

    private func podBox(_ values: [String: String]) -> PlayerSettings {
        PlayerSettings(values: values, flavour: .podBox, target: "ipodvideo", buildDay: "2026-12-23")
    }

    private func full() -> DeviceLastSeen {
        var seen = DeviceLastSeen()
        seen.connected = .init(connection, at: monday, volumeUUID: "DISK-A")
        seen.settings = .init(podBox(["volume limit": "-6"]), at: monday, volumeUUID: "DISK-A")
        seen.music = .init(.init(songs: 1_200, lists: 4), at: monday, volumeUUID: "DISK-A")
        seen.space = .init(DeviceSpaceUse(files: [], videoBytes: 10, videos: 3, capacity: 100, free: 40),
                           at: monday, volumeUUID: "DISK-A")
        seen.lastSync = .init(.init(outcome: .stopped, added: 5, removed: 2), at: monday, volumeUUID: "DISK-A")
        return seen
    }

    func testNothingNotedReadsAsEmpty() {
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), DeviceLastSeen())
    }

    func testEverythingSurvivesARoundTrip() {
        let noted = full()
        store.update(profileID: id, volumeUUID: "DISK-A") { $0 = noted }
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), noted)
        XCTAssertEqual(DeviceLastSeenStore(directory: directory).load(profileID: id, volumeUUID: "DISK-A"), noted)
    }

    /// Noted by builds that did not know which of the others are damaged.
    func testARecordWithoutTheDamagedOnesCanStillBeRead() throws {
        var damaged = connection
        damaged.damagedFirmwares = [0]
        let data = try JSONEncoder().encode(damaged)
        XCTAssertEqual(try JSONDecoder().decode(DeviceLastSeen.Connection.self, from: data), damaged)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["damagedFirmwares"] = nil
        let read = try JSONDecoder().decode(DeviceLastSeen.Connection.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(read, connection)
    }

    func testADamagedOtherIsNoted() {
        let noted = DeviceLastSeen.Connection(
            installs: [.make(), .make(".rockbox-cd-podbox-20261001", "-261001", hasImage: false)], firmware: nil,
            hasFirmwareCopy: false, situation: .calm, notes: [])
        XCTAssertEqual(noted.damagedFirmwares, [0])
    }

    func testEachPartKeepsItsOwnDate() {
        store.update(profileID: id, volumeUUID: "DISK-A") { $0 = self.full() }
        store.update(profileID: id, volumeUUID: "DISK-A") {
            $0.music = .init(.init(songs: 1_300, lists: 4), at: self.tuesday, volumeUUID: "DISK-A")
        }
        let seen = store.load(profileID: id, volumeUUID: "DISK-A")
        XCTAssertEqual(seen.music?.at, tuesday)
        XCTAssertEqual(seen.music?.value.songs, 1_300)
        XCTAssertEqual(seen.connected?.at, monday)
        XCTAssertEqual(seen.space?.at, monday)
    }

    func testADamagedFileReadsEmptyAndALaterNoteRepairsIt() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json {".utf8).write(to: file)
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), DeviceLastSeen())
        store.update(profileID: id, volumeUUID: "DISK-A") { $0.music = self.full().music }
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A").music, full().music)
    }

    /// Rewrites the stored file as another build could have left it.
    private func alter(_ change: (inout [String: Any]) -> Void) throws {
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        change(&stored)
        try JSONSerialization.data(withJSONObject: stored).write(to: file)
    }

    func testAPartOfAnUnknownShapeIsDroppedAlone() throws {
        store.update(profileID: id, volumeUUID: "DISK-A") { $0 = self.full() }
        try alter { stored in
            var seen = stored["seen"] as? [String: Any] ?? [:]
            seen["music"] = ["value": "a shape of some other build"]
            stored["seen"] = seen
        }
        var expected = full()
        expected.music = nil
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), expected)
    }

    func testAFileFromANewerBuildReadsAsNothingNoted() throws {
        store.update(profileID: id, volumeUUID: "DISK-A") { $0 = self.full() }
        try alter { $0["version"] = 99 }
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), DeviceLastSeen())

        // Its notes are there again for the newer build.
        let newer = try Data(contentsOf: file)
        store.update(profileID: id, volumeUUID: "DISK-A") { $0.music = self.full().music }
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }

    /// Also one whose shape this build cannot read at all.
    func testANewerFileOfAnotherShapeIsNotWrittenOver() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let newer = Data(#"{"version":2,"disks":[]}"#.utf8)
        try newer.write(to: file)
        store.update(profileID: id, volumeUUID: "DISK-A") { $0.music = self.full().music }
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }

    func testANoteOfAnUnknownKindIsDroppedAlone() throws {
        store.update(profileID: id, volumeUUID: "DISK-A") {
            $0 = self.full()
            $0.connected?.value.notes.append(PodBoxNote(kind: .macFiles, text: "Mac files."))
        }
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains(#""macFiles""#))
        try text.replacingOccurrences(of: #""macFiles""#, with: #""someNewKind""#)
            .write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), full())
    }

    /// The owner chose another disk for the device, and it was unplugged
    /// before anything was noted.
    func testAnotherDisksNotesAreNeverShown() {
        store.update(profileID: id, volumeUUID: "DISK-A") { $0 = self.full() }
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-B"), DeviceLastSeen())
        XCTAssertEqual(store.load(profileID: id, volumeUUID: nil), DeviceLastSeen())

        let music = DeviceLastSeen.Dated(DeviceLastSeen.Music(songs: 1, lists: 0), at: tuesday,
                                         volumeUUID: "DISK-B")
        var expected = DeviceLastSeen()
        expected.music = music
        XCTAssertEqual(store.update(profileID: id, volumeUUID: "DISK-B") { $0.music = music }, expected)
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-B"), expected)
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), DeviceLastSeen(), "and are gone with the next note")
    }

    func testSettingsAreNotedAndOldRecordsStillRead() throws {
        func firmware(_ config: String, version: String = "-261223", layout: Int? = 5, unreadable: Bool = false) -> DeviceFirmware {
            DeviceFirmware(flavour: .podBox, layout: layout, build: RockboxBuildInfo(target: "ipodvideo", version: version),
                           config: PodBoxConfig(defaultConfig: nil, config: config, isUnreadable: unreadable))
        }
        func note(_ firmware: DeviceFirmware, at date: Date) -> DeviceLastSeen.Dated<PlayerSettings>? {
            store.update(profileID: id, volumeUUID: "DISK-A") { $0.noteSettings(of: firmware, at: date, volumeUUID: "DISK-A") }
            return store.load(profileID: id, volumeUUID: "DISK-A").settings
        }

        // Only what the page shows, and never the volume of some earlier day.
        let noted = DeviceLastSeen.Dated(podBox(["volume limit": "-6"]), at: monday, volumeUUID: "DISK-A")
        XCTAssertEqual(note(firmware("volume: -31\nvolume limit: -6\nkbd: x\nlast.fm key: secret"), at: monday), noted)
        // The file could not be read this time; what is known of this build stays, with its day.
        XCTAssertEqual(note(firmware("", unreadable: true), at: tuesday), noted)
        // Another build has settings of its own.
        XCTAssertNil(note(firmware("", version: "-261224", unreadable: true), at: tuesday))
        XCTAssertNotNil(note(firmware("eq enabled: on"), at: monday))
        XCTAssertNil(note(firmware("theme: scrim", layout: nil), at: tuesday), "it has not started yet")

        store.update(profileID: id, volumeUUID: "DISK-A") { $0 = self.full() }
        for old in [nil, ["value": ["volume limit": "-6"], "at": 0, "volumeUUID": "DISK-A"]] as [[String: Any]?] {
            try alter { stored in
                var seen = stored["seen"] as? [String: Any] ?? [:]
                seen["settings"] = old
                stored["seen"] = seen
            }
            var expected = full()
            expected.settings = nil
            XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), expected)
        }
    }

    func testAnotherDisksPartsAreForgotten() {
        var seen = full()
        seen.music = .init(.init(songs: 1, lists: 0), at: monday, volumeUUID: "DISK-B")
        seen.space?.volumeUUID = nil
        var forNewDisk = seen
        forNewDisk.forget(exceptVolume: "DISK-B")
        XCTAssertEqual(forNewDisk, {
            var expected = DeviceLastSeen()
            expected.music = seen.music
            return expected
        }())
        // A disk with no id cannot be told from any other.
        seen.forget(exceptVolume: nil)
        XCTAssertEqual(seen, DeviceLastSeen())
    }

    func testRemove() {
        store.update(profileID: id, volumeUUID: "DISK-A") { $0 = self.full() }
        store.remove(profileID: id)
        XCTAssertEqual(store.load(profileID: id, volumeUUID: "DISK-A"), DeviceLastSeen())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
