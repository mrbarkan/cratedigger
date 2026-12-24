import CryptoKit
import XCTest
@testable import CrateDiggerCore

final class FirmwareInstallTests: XCTestCase {
    private func addInstall(_ ipod: FakeIPod, _ folder: String, info: String = FakeIPod.rockboxInfo) throws {
        try ipod.addFile("\(folder)/rockbox.ipod", Data("image of \(folder)".utf8))
        try ipod.addFile("\(folder)/rockbox-info.txt", Data(info.utf8))
    }

    func testLiveFirstThenParkedByName() throws {
        let ipod = try FakeIPod()
        try addInstall(ipod, ".rockbox")
        try addInstall(ipod, ".rockbox_backup")
        try addInstall(ipod, ".rockbox-cd-podbox-261113")
        try addInstall(ipod, ".rockbox-cd-new")
        try addInstall(ipod, ".rockbox-cd-ready")
        try addInstall(ipod, ".rockbox-cd-trash")
        try ipod.addFile(".rockbox-x", Data("a file".utf8))
        try ipod.addFile("._.rockbox_backup", FakeIPod.appleDoubleBytes())
        try ipod.addFile(".rockbox-empty/config.cfg", Data())
        try FileManager.default.createSymbolicLink(
            at: ipod.root.appendingPathComponent(".rockbox-link"),
            withDestinationURL: ipod.root.appendingPathComponent(".rockbox_backup"))
        let before = try ipod.manifest()

        let installs = FirmwareInstallFinder.installs(volumeRoot: ipod.root)

        XCTAssertEqual(installs.map(\.folderName), [".rockbox", ".rockbox-cd-podbox-261113", ".rockbox_backup"])
        XCTAssertEqual(installs.map(\.isLive), [true, false, false])
        XCTAssertEqual(try ipod.manifest(), before)
    }

    func testWithoutALiveFolderOnlyTheParkedOnesAreListed() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try addInstall(ipod, ".rockbox_backup")
        XCTAssertEqual(FirmwareInstallFinder.installs(volumeRoot: ipod.root).map(\.isLive), [false])
    }

    func testAVolumeThatIsGoneHasNone() {
        let gone = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)", isDirectory: true)
        XCTAssertEqual(FirmwareInstallFinder.installs(volumeRoot: gone), [])
    }

    func testSourceAndTitle() throws {
        let ipod = try FakeIPod() // the live one is PodBox by its flavour
        try addInstall(ipod, ".rockbox")
        try addInstall(ipod, ".rockbox_backup")
        try addInstall(ipod, ".rockbox-old",
                       info: FakeIPod.rockboxInfo + "Distribution: RockWheel 3.0\n")
        let installs = FirmwareInstallFinder.installs(volumeRoot: ipod.root)
        XCTAssertEqual(installs.map(\.sourceID), ["podbox", "rockwheel", nil])
        XCTAssertEqual(installs.map(\.title), ["PodBox", "RockWheel", "Unknown Rockbox build"])
    }

    func testAValidReceiptNamesTheSource() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try addInstall(ipod, ".rockbox")
        let hash = SHA256.hash(data: Data("image of .rockbox".utf8)).map { String(format: "%02x", $0) }.joined()
        let receipt = FirmwareReceipt(installID: UUID(), sourceID: "rockpod", build: "-261223",
                                      packageSHA256: nil, imageSHA256: hash, builtFrom: nil,
                                      builtFromImageSHA256: nil, files: [])
        try ipod.addFile(".rockbox/cratedigger.json", JSONEncoder().encode(receipt))

        let install = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: ipod.root).first)

        XCTAssertEqual(install.receipt, receipt)
        XCTAssertEqual(install.title, "RockPod")
        XCTAssertTrue(install.installKey.contains(receipt.installID.uuidString))
        XCTAssertTrue(install.installKey.contains("-261108"))
    }

    func testSizeLeavesMacTwinsOut() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try ipod.addFile(".rockbox/rockbox.ipod", Data(count: 10))
        try ipod.addFile(".rockbox/codecs/mpa.codec", Data(count: 5))
        try ipod.addFile(".rockbox/codecs/._mpa.codec", FakeIPod.appleDoubleBytes())
        let install = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: ipod.root).first)
        let size = FirmwareInstallFinder.size(of: install, volumeRoot: ipod.root)
        XCTAssertEqual(size.files, 2)
        XCTAssertEqual(size.bytes, 15)
    }
}
