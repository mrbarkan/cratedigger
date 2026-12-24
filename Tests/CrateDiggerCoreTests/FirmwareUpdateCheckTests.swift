import XCTest
@testable import CrateDiggerCore

final class FirmwareUpdateCheckTests: XCTestCase {
    private let live: [String: UInt32] = ["rockbox.ipod": 1, "codecs/mpa.codec": 2]

    private func install(_ version: String? = "-261113", packageSHA256: String? = nil) -> FirmwareInstall {
        let receipt = packageSHA256.map {
            FirmwareReceipt(installID: UUID(), sourceID: "podbox", build: "-261113", packageSHA256: $0,
                            imageSHA256: "00", builtFrom: nil, builtFromImageSHA256: nil, files: [])
        }
        return FirmwareInstall(folderName: ".rockbox",
                               firmware: DeviceFirmware(flavour: .podBox, layout: 5,
                                                        build: RockboxBuildInfo(target: "ipodvideo",
                                                                                version: version)),
                               receipt: receipt)
    }

    private func answer(_ install: FirmwareInstall, _ release: FirmwareRelease,
                        archive: [String: UInt32]? = nil, live: [String: UInt32]? = nil) -> FirmwareUpdateAnswer {
        FirmwareUpdateCheck.answer(install: install, release: release, live: live ?? self.live, archive: archive)
    }

    func testAReceiptWithTheReleasesHashIsUpToDate() {
        XCTAssertEqual(answer(install(packageSHA256: "AA11"), FirmwareFixtures.release()), .upToDate)
        XCTAssertEqual(answer(install(packageSHA256: "bb"), FirmwareFixtures.release()), .newer)
    }

    func testNoHashOnEitherSideIsNotAMatch() {
        XCTAssertEqual(answer(install(), FirmwareFixtures.release(sha256: nil)), .newer)
    }

    func testTheSameImageAndDecodersAreUpToDate() {
        var archive = live
        XCTAssertEqual(answer(install(), FirmwareFixtures.release(), archive: archive), .upToDate)
        // A decoder only the iPod has does not matter.
        archive["codecs/mpa.codec"] = nil
        XCTAssertEqual(answer(install(), FirmwareFixtures.release(), archive: archive), .upToDate)
    }

    func testADecoderThatDiffersOrIsMissingIsIncomplete() {
        let differs: [String: UInt32] = ["rockbox.ipod": 1, "codecs/mpa.codec": 3]
        XCTAssertEqual(answer(install(), FirmwareFixtures.release(), archive: differs), .incomplete)
        var missing = live
        missing["codecs/flac.codec"] = 4
        XCTAssertEqual(answer(install(), FirmwareFixtures.release(), archive: missing), .incomplete)
    }

    func testAnotherImageGoesByTheDay() {
        let archive: [String: UInt32] = ["rockbox.ipod": 9]
        XCTAssertEqual(answer(install(), FirmwareFixtures.release(), archive: archive), .newer)
    }

    func testUnreadLiveFilesGoByTheDay() {
        let result = FirmwareUpdateCheck.answer(install: install(), release: FirmwareFixtures.release(),
                                                live: nil, archive: live)
        XCTAssertEqual(result, .newer)
    }

    /// The release's day is its day in UTC, wherever this Mac is.
    func testDaysAroundMidnightInUTC() {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        for zone in ["Pacific/Kiritimati", "Pacific/Pago_Pago", "UTC"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            let late = FirmwareFixtures.release(fileDate: "2026-11-13T23:50:00Z")
            let early = FirmwareFixtures.release(fileDate: "2026-11-14T00:10:00Z")
            XCTAssertEqual(answer(install("-261113"), late), .cannotTell, zone)
            XCTAssertEqual(answer(install("-261113"), early), .newer, zone)
            XCTAssertEqual(answer(install("-261114"), late), .cannotTell, zone)
            XCTAssertEqual(answer(install("-261114"), early), .cannotTell, zone)
        }
    }

    func testAMonthAndAYearAreNewer() {
        XCTAssertEqual(answer(install("-261130"), FirmwareFixtures.release()), .newer)
        XCTAssertEqual(answer(install("-251231"), FirmwareFixtures.release()), .newer)
        XCTAssertEqual(answer(install("-270101"), FirmwareFixtures.release()), .cannotTell)
        XCTAssertEqual(answer(install(nil), FirmwareFixtures.release()), .cannotTell)
    }

    func testAHigherVersionIsNewerAndANumberAloneIsNeverUpToDate() {
        let release = FirmwareFixtures.release(sourceID: "rockwheel", tag: "v3.0.1")
        XCTAssertEqual(answer(install("2.2.1"), release), .newer)
        XCTAssertEqual(answer(install("3.0"), release), .newer)
        XCTAssertEqual(answer(install("v3.0.1"), release), .cannotTell)
        XCTAssertEqual(answer(install("3.0.1-261224"), release), .cannotTell)
        XCTAssertEqual(answer(install("3.1"), release), .cannotTell)
        XCTAssertEqual(answer(install("-261113"), release), .cannotTell)
        XCTAssertEqual(answer(install("1234abc-261113"), release), .cannotTell)
    }

    func testLiveCRCsReadTheImageAndTheDecodersOnly() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try ipod.addFile(".rockbox/rockbox.ipod", Data("image".utf8))
        try ipod.addFile(".rockbox/codecs/MPA.codec", Data("mpa".utf8))
        try ipod.addFile(".rockbox/codecs/._MPA.codec", FakeIPod.appleDoubleBytes())
        try ipod.addFile(".rockbox/codecs/notes.txt", Data("x".utf8))
        let folder = ipod.root.appendingPathComponent(".rockbox")
        XCTAssertEqual(FirmwareUpdateCheck.liveCRCs(folder: folder), [
            "rockbox.ipod": FirmwareZip.crc32(Data("image".utf8)),
            "codecs/mpa.codec": FirmwareZip.crc32(Data("mpa".utf8)),
        ])
    }

    func testLiveCRCsAreNilWhenAnythingCannotBeRead() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        let folder = ipod.root.appendingPathComponent(".rockbox")
        XCTAssertNil(FirmwareUpdateCheck.liveCRCs(folder: folder))
        try ipod.addFile(".rockbox/rockbox.ipod", Data("image".utf8))
        XCTAssertNil(FirmwareUpdateCheck.liveCRCs(folder: folder)) // no codecs folder
        let decoder = try ipod.addFile(".rockbox/codecs/mpa.codec", Data("mpa".utf8))
        XCTAssertNotNil(FirmwareUpdateCheck.liveCRCs(folder: folder))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: decoder.path)
        XCTAssertNil(FirmwareUpdateCheck.liveCRCs(folder: folder))
    }

    func testTheArchivesCRCsComeFromTheFirmwareFolderOnly() throws {
        let zip = try FirmwareZip(data: ZipMaker.zip([
            .init(".rockbox/rockbox.ipod", "image"), .init(".rockbox/codecs/FLAC.codec", "flac"),
            .init(".rockbox/codecs/._mpa.codec", "twin"), .init(".rockbox/tools/codecs/x.codec", "no"),
            .init("rockbox.ipod", "no"),
        ]))
        XCTAssertEqual(FirmwareUpdateCheck.crcs(entries: zip.entries), [
            "rockbox.ipod": FirmwareZip.crc32(Data("image".utf8)),
            "codecs/flac.codec": FirmwareZip.crc32(Data("flac".utf8)),
        ])
    }

    func testIsDue() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertTrue(FirmwareUpdateCheck.isDue(last: nil, now: now))
        XCTAssertFalse(FirmwareUpdateCheck.isDue(last: now.addingTimeInterval(-86_399), now: now))
        XCTAssertTrue(FirmwareUpdateCheck.isDue(last: now.addingTimeInterval(-86_400), now: now))
        XCTAssertTrue(FirmwareUpdateCheck.isDue(last: now.addingTimeInterval(60), now: now))
    }

    func testPreferences() throws {
        let suite = "FirmwarePreferences-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        let profile = UUID()

        XCTAssertTrue(store.checksForFirmware)
        store.checksForFirmware = false
        XCTAssertFalse(store.checksForFirmware)

        XCTAssertNil(store.firmwareCheck(profileID: profile))
        let record = FirmwareCheckRecord(checkedAt: Date(timeIntervalSince1970: 100), installKey: "k",
                                         answer: .failed("This Mac is offline."),
                                         release: FirmwareFixtures.release())
        store.setFirmwareCheck(record, profileID: profile)
        XCTAssertEqual(store.firmwareCheck(profileID: profile), record)
        XCTAssertNil(store.firmwareCheck(profileID: UUID()))

        // A newer app's record, with an answer this one does not know.
        let key = "cratedigger.firmware.check.\(profile.uuidString)"
        let stored = String(decoding: try XCTUnwrap(defaults.data(forKey: key)), as: UTF8.self)
        defaults.set(Data(stored.replacingOccurrences(of: "\"failed\"", with: "\"later\"").utf8), forKey: key)
        XCTAssertNil(store.firmwareCheck(profileID: profile))

        store.setFirmwareCheck(nil, profileID: profile)
        XCTAssertNil(defaults.data(forKey: key))
    }
}
