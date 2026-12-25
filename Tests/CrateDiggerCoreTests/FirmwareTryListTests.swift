import XCTest
@testable import CrateDiggerCore

/// The rows of Try Another Firmware.
final class FirmwareTryListTests: XCTestCase {
    private let rockPod = ".rockbox-cd-rockpod-20260801"
    private typealias Row = FirmwareTryList.Row

    /// "18.8 MB", or "18,8 MB" on a Mac that writes it so.
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private var releases: [String: FirmwareTryList.Answer] {
        ["rockpod": .read(FirmwareFixtures.release(sourceID: "rockpod", tag: "v5.5", size: 18_800_000, sha256: "AB12",
                                                   fileDate: "2026-08-01T10:00:00Z")),
         "rockwheel": .read(FirmwareFixtures.release(sourceID: "rockwheel", tag: "v3.0.1", size: 75_000_000, sha256: "cd34",
                                                     fileDate: "2026-12-02T10:00:00Z"))]
    }

    private func list(_ live: FirmwareInstall = .make(), parked: [FirmwareInstall] = [],
                      answers: [String: FirmwareTryList.Answer]? = nil,
                      zip: FirmwareTryList.PickedZip? = nil) -> FirmwareTryList {
        FirmwareTryList(live: live, installs: [live] + parked, copies: [], answers: answers ?? releases, zip: zip)
    }

    private func parkedRockPod(package: String?, hasImage: Bool = true) -> FirmwareInstall {
        .make(rockPod, "0a3446e729-260801", flavour: .stockRockbox,
              receipt: .make(package: package, source: "rockpod"), hasImage: hasImage)
    }

    // MARK: What can be tried

    func testTheOthersOfThisModelAreListed() {
        XCTAssertEqual(list().rows, [
            Row(choice: .source("rockpod"), title: "RockPod", text: "5.5 · 1 Aug 2026 · \(size(18_800_000)) to download",
                notes: ["CrateDigger has not seen RockPod start on this iPod model."], press: .add),
            Row(choice: .source("rockwheel"), title: "RockWheel", text: "3.0.1 · 2 Dec 2026 · \(size(75_000_000)) to download",
                notes: ["CrateDigger has not seen RockWheel start on this iPod model."], press: .add),
        ])
        XCTAssertFalse(list().canReadAgain)
    }

    /// PodBox is what the hand checks were made with, and it has no version.
    func testPodBoxIsListedWhenAnotherIsInUse() {
        let live = FirmwareInstall.make(".rockbox", "-260801", flavour: .stockRockbox, receipt: .make(package: nil, source: "rockpod"))
        let rows = list(live, answers: ["podbox": .read(FirmwareFixtures.release(size: 24_800_000))]).rows
        XCTAssertEqual(rows.map(\.title), ["PodBox", "RockWheel"])
        XCTAssertEqual(rows[0].text, "23 Dec 2026 · \(size(24_800_000)) to download")
        XCTAssertEqual(rows[0].notes, [])
    }

    func testWhichFirmwaresThereAreForAnIPod() {
        func ids(_ live: FirmwareInstall?) -> [String] { FirmwareTryList.sources(for: live).map(\.id) }
        XCTAssertEqual(ids(.make()), ["rockpod", "rockwheel"])
        XCTAssertEqual(ids(.make(".rockbox", "-260811", flavour: .unknownRockbox)), ["podbox", "rockpod", "rockwheel"])
        XCTAssertEqual(ids(.make(target: "ipod6g")), [])
        XCTAssertEqual(ids(nil), [])
    }

    /// One failing does not hide the others.
    func testARowSaysWhyItsReleaseCouldNotBeRead() {
        var answers = releases
        answers["rockpod"] = .failed("This Mac is offline.")
        let some = list(answers: answers)
        XCTAssertEqual(some.rows[0], Row(choice: .source("rockpod"), title: "RockPod",
                                         text: "Could not check. This Mac is offline.", notes: [], press: nil))
        XCTAssertEqual(some.rows[1].press, .add)
        XCTAssertTrue(some.canReadAgain)
        let none = list(answers: [:])
        XCTAssertEqual(none.rows.map(\.text), ["Looking for its newest release…", "Looking for its newest release…"])
        XCTAssertEqual(none.rows.map(\.press), [nil, nil])
        XCTAssertFalse(none.canReadAgain, "it is still being read")
    }

    /// Said here, and not after the owner has waited for the download.
    func testAReleaseWithoutAChecksumCannotBeAdded() {
        let row = list(answers: ["rockpod": .read(FirmwareFixtures.release(sourceID: "rockpod", sha256: nil))]).rows[0]
        XCTAssertNil(row.press)
        XCTAssertEqual(row.text, "RockPod published no checksum for this file, so CrateDigger cannot prove the download.")
    }

    // MARK: What is on the iPod already

    func testTheVeryReleaseIsSwitchedTo() {
        let row = list(parked: [parkedRockPod(package: "ab12")]).rows[0]
        XCTAssertEqual(row.press, .switchTo(rockPod))
        XCTAssertEqual(row.text, "5.5 · 1 Aug 2026")
        XCTAssertEqual(row.notes, ["It is on the iPod already."])
        XCTAssertEqual(list(parked: [parkedRockPod(package: "ab12", hasImage: false)]).rows[0].press, .add, "a damaged one")
    }

    /// Else the owner would look for the settings of the one they had.
    func testAnotherBuildThatIsThereIsNamed() {
        let row = list(parked: [parkedRockPod(package: "ff00")]).rows[0]
        XCTAssertEqual(row.press, .add)
        XCTAssertEqual(row.notes.first, "Another RockPod is on the iPod already. To keep its settings and plays, switch to "
                       + "that one and update it.")
    }

    // MARK: A zip the owner picked

    private func picked(_ info: String = "Target: ipodvideo\nVersion: abc-260801\n") throws -> FirmwarePickedZip {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FirmwareTry-\(UUID().uuidString)")
        TestFolders.removeAfterTest(folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("my build.zip")
        try zipData(info).write(to: file)
        return try FirmwarePickedZip(contentsOf: file, target: "ipodvideo")
    }

    private func zipData(_ info: String) -> Data {
        ZipMaker.zip([.init(".rockbox/rockbox-info.txt", info), .init(".rockbox/rockbox.ipod", RockboxImageTests.image())]
                     + ["mpa", "aac", "alac", "flac", "vorbis"].map { .init(".rockbox/codecs/\($0).codec", FirmwareFixtures.codec()) })
    }

    func testAPickedZip() throws {
        let zip = try picked()
        let row = try XCTUnwrap(list(zip: .read(zip)).rows.last)
        XCTAssertEqual(row.choice, .zip)
        XCTAssertEqual(row.title, "my build.zip")
        XCTAssertTrue(row.text.hasPrefix("build of 1 Aug 2026 · "), row.text)
        XCTAssertEqual(row.notes, ["CrateDigger does not know who made this firmware.",
                                   "CrateDigger has not seen it start on this iPod model."])
        XCTAssertEqual(row.press, .add)
        XCTAssertTrue(try XCTUnwrap(list(zip: .read(picked("Target: ipodvideo\nVersion: 4.0\n"))).rows.last).text
            .hasPrefix("version 4.0 · "))
        let there = list(parked: [parkedRockPod(package: zip.sha256.uppercased())], zip: .read(zip)).rows.last
        XCTAssertEqual(there?.press, .switchTo(rockPod))
        XCTAssertEqual(there?.notes, ["It is on the iPod already."])
    }

    /// Every page after this one goes by what the zip says of itself.
    func testAPickedZipIsNamedByWhatItSays() throws {
        let zip = try picked("Target: ipodvideo\nVersion: 3.0.1\nDistribution: RockWheel\n")
        XCTAssertEqual(list(zip: .read(zip)).rows.last?.notes, [
            "The zip says it is RockWheel. CrateDigger cannot prove that.",
            "CrateDigger has not seen RockWheel start on this iPod model."])
        XCTAssertEqual(list(zip: .read(zip)).rows.last?.press, .add)
        let rig = try FirmwareRig()
        let report = try rig.installer().add(package: zip.package, zip: zip.zip, sourceID: nil, packageSHA256: zip.sha256)
        XCTAssertEqual(report.title, "RockWheel")
    }

    /// Update is what keeps the owner's settings and plays.
    func testAZipOfTheFirmwareInUseIsSaid() throws {
        let zip = try picked("Target: ipodvideo\nVersion: abc-261230\nDistribution: PodBox\n")
        XCTAssertEqual(list(zip: .read(zip)).rows.last?.notes, [
            "The zip says it is PodBox, as the one in use is. CrateDigger cannot prove that.",
            "It starts with settings and plays of its own. To keep yours, use Update… instead."])
        XCTAssertEqual(list(zip: .read(zip)).rows.last?.press, .add)

        let live = FirmwareInstall.make(receipt: .make(package: zip.sha256.uppercased()))
        let row = list(live, zip: .read(zip)).rows.last
        XCTAssertNil(row?.press, "it would be there twice")
        XCTAssertEqual(row?.text, "This is the firmware in use now.")
        XCTAssertEqual(row?.notes, [])
    }

    /// A big file from an external drive was read whole to be refused for its
    /// size. This one cannot be read at all.
    func testAFileThatIsFarTooBigIsNotRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FirmwareTry-\(UUID().uuidString)")
        TestFolders.removeAfterTest(folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("film.zip")
        try Data("PK".utf8).write(to: file)
        XCTAssertEqual(truncate(file.path, 1_000_000_000), 0)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertThrowsError(try FirmwarePickedZip(contentsOf: file, target: "ipodvideo")) {
            XCTAssertEqual($0 as? FirmwareZipError, .tooLarge)
        }
        XCTAssertThrowsError(try FirmwareZip(contentsOf: file)) { XCTAssertEqual($0 as? FirmwareZipError, .tooLarge) }
    }

    func testAZipThatIsNoFirmwareSaysWhy() {
        let row = list(zip: .failed("a.zip", FirmwarePackageError.ownBootloader.localizedDescription)).rows.last
        XCTAssertEqual(row, Row(choice: .zip, title: "a.zip", text: "This firmware needs its own bootloader, which CrateDigger "
                                + "does not install.", notes: [], press: nil))
        XCTAssertEqual(list(zip: .reading("a.zip")).rows.last,
                       Row(choice: .zip, title: "a.zip", text: "Checking it…", notes: [], press: nil))
        XCTAssertFalse(list(zip: .failed("a.zip", "No.")).canReadAgain, "another zip is chosen instead")
    }

    /// The owner said yes to one file, and the run reads it again.
    func testAZipThatChangedMeanwhileIsNotTaken() throws {
        let zip = try picked()
        XCTAssertEqual(try zip.readAgain(target: "ipodvideo"), zip)
        try zipData("Target: ipodvideo\nVersion: abc-260802\n").write(to: zip.file)
        XCTAssertThrowsError(try zip.readAgain(target: "ipodvideo")) {
            XCTAssertEqual($0.localizedDescription, "my build.zip changed since you chose it. Choose it again.")
        }
        XCTAssertThrowsError(try FirmwarePickedZip(contentsOf: zip.file, target: "ipod6g")) {
            XCTAssertEqual($0 as? FirmwarePackageError, .wrongModel(found: "ipodvideo", wanted: "ipod6g"))
        }
    }

    /// What the projects really publish, picked as a file.
    func testRealZipsCanBePicked() throws {
        for (sourceID, url) in try FirmwareFixtures.realZips() {
            let row = try XCTUnwrap(list(zip: .read(FirmwarePickedZip(contentsOf: url, target: "ipodvideo"))).rows.last)
            XCTAssertEqual(row.press, .add, sourceID)
            XCTAssertTrue(row.text.contains(" · "), "\(sourceID): \(row.text)")
            XCTAssertEqual(row.notes.contains { $0.hasPrefix("The zip says it is") }, sourceID != "rockpod", "\(row.notes)")
        }
    }

    // MARK: The choice

    func testWhatTheButtonStarts() {
        XCTAssertEqual(FirmwareTryList.Choice.source("rockpod").job, .add(sourceID: "rockpod"))
        XCTAssertEqual(FirmwareTryList.Choice.zip.job, .add(sourceID: nil))
        let some = list(parked: [parkedRockPod(package: "ab12")])
        XCTAssertFalse(some.canAdd(nil))
        XCTAssertFalse(some.canAdd(.source("rockpod")), "it is there")
        XCTAssertTrue(some.canAdd(.source("rockwheel")))
        XCTAssertFalse(some.canAdd(.zip), "none was picked")
    }

    /// Its servers ask automated visitors to stay away.
    func testOfficialRockboxIsAPageAndAZip() {
        XCTAssertEqual(FirmwareTryList.rockboxPage.host, "www.rockbox.org")
        XCTAssertEqual(FirmwareSheetText.officialRockbox(for: .make()), "CrateDigger does not download official Rockbox itself. "
                       + "Get the zip for the iPod Video from its page, then choose it here.")
    }
}
