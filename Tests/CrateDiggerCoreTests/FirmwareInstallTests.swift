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

    /// One that CrateDigger parked is listed without an image, so that the
    /// owner can remove it.
    func testADamagedOneIsListedWhenItIsOurs() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        for name in [".rockbox", ".rockbox-old", ".rockbox-cd-podbox-20261113", ".rockbox-cd-new"] {
            try ipod.addFile("\(name)/config.cfg", Data())
        }
        let installs = FirmwareInstallFinder.installs(volumeRoot: ipod.root)
        XCTAssertEqual(installs.map(\.folderName), [".rockbox-cd-podbox-20261113"])
        XCTAssertEqual(installs.map(\.hasImage), [false])
    }

    /// Where Go Back leads.
    func testWhichInstallTheLiveOneWasBuiltFrom() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        for name in [".rockbox", ".rockbox-a", ".rockbox-b", ".rockbox-c"] { try addInstall(ipod, name) }
        func image(_ name: String) throws -> String {
            try DeviceFileIO.sha256(of: ipod.root.appendingPathComponent("\(name)/rockbox.ipod"))
        }
        func addReceipt(_ name: String, id: UUID = UUID(), from: UUID? = nil, fromImage: String? = nil) throws {
            let receipt = FirmwareReceipt(installID: id, sourceID: "podbox", build: nil, packageSHA256: nil,
                                          imageSHA256: try image(name), builtFrom: from,
                                          builtFromImageSHA256: fromImage, files: [])
            try ipod.addFile("\(name)/cratedigger.json", JSONEncoder().encode(receipt))
        }
        func previous() throws -> [String] {
            let installs = FirmwareInstallFinder.installs(volumeRoot: ipod.root)
            return FirmwareInstallFinder.previous(of: try XCTUnwrap(installs.first), among: installs,
                                                  volumeRoot: ipod.root).map(\.folderName)
        }
        XCTAssertEqual(try previous(), [], "no receipt")
        let id = UUID()
        try addReceipt(".rockbox-a", id: id)
        try addReceipt(".rockbox", from: id)
        XCTAssertEqual(try previous(), [".rockbox-a"])
        try addReceipt(".rockbox", from: UUID())
        XCTAssertEqual(try previous(), [], "it was removed")
        try addReceipt(".rockbox", fromImage: try image(".rockbox-b").uppercased())
        XCTAssertEqual(try previous(), [".rockbox-b"])
        // The same build with a receipt is another install.
        try addReceipt(".rockbox", fromImage: try image(".rockbox-a"))
        XCTAssertEqual(try previous(), [])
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

    /// An update takes the tools from the package alone, so it has to bring some.
    func testAnInstallWithToolsAsksForTheZipWithTools() throws {
        let ipod = try FakeIPod() // PodBox by its flavour
        try addInstall(ipod, ".rockbox")
        func first() throws -> String? {
            let install = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: ipod.root).first)
            return try XCTUnwrap(install.updateSource).assetNames["ipodvideo"]?.first
        }
        XCTAssertEqual(try first(), "rockbox-ipodvideo-5g-no-tools.zip")
        try ipod.addFile(".rockbox/Tools/artcache_pb.exe", Data())
        XCTAssertEqual(try first(), "rockbox-ipodvideo-5g.zip")
    }

    /// An iPod without a live folder still has to be told apart by model.
    func testTheModelComesFromWhatIsThere() throws {
        let rig = try FirmwareRig()
        let live = FirmwareInstall.make(".rockbox", "-261223")
        XCTAssertEqual(FirmwareInstallFinder.target(of: [live], copies: []), "ipodvideo")
        XCTAssertEqual(FirmwareInstallFinder.target(of: [.make(".rockbox-cd-a", "-261113")], copies: []), "ipodvideo")
        XCTAssertNil(FirmwareInstallFinder.target(of: [], copies: []))
        _ = try rig.update() // makes a copy
        let copies = rig.copies.copies(volumeUUID: rig.volume.uuid)
        XCTAssertFalse(copies.isEmpty)
        XCTAssertEqual(FirmwareInstallFinder.target(of: [], copies: copies), "ipodvideo")
    }

    func testSizeLeavesMacTwinsOut() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try ipod.addFile(".rockbox/rockbox.ipod", Data(count: 10))
        try ipod.addFile(".rockbox/codecs/mpa.codec", Data(count: 5))
        try ipod.addFile(".rockbox/codecs/._mpa.codec", FakeIPod.appleDoubleBytes())
        let install = try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: ipod.root).first)
        let size = FirmwareInstallFinder.size(of: install, volumeRoot: ipod.root)
        XCTAssertEqual(size?.files, 2)
        XCTAssertEqual(size?.bytes, 15)
        // Eject stops it, and half a size is none.
        var asked = 0
        XCTAssertNil(FirmwareInstallFinder.size(of: install, volumeRoot: ipod.root,
                                                isCancelled: { asked += 1; return asked > 1 }))
        XCTAssertEqual(asked, 2)
    }

    /// Repairing the decoders of the same build makes an "incomplete" answer void.
    func testTheKeyFollowsTheDecoders() throws {
        let ipod = try FakeIPod(flavour: .noRockbox)
        try addInstall(ipod, ".rockbox")
        let decoder = try ipod.addFile(".rockbox/codecs/flac.codec", Data("cut".utf8))
        func key() throws -> String {
            try XCTUnwrap(FirmwareInstallFinder.installs(volumeRoot: ipod.root).first).installKey
        }
        let broken = try key()
        XCTAssertEqual(try key(), broken)
        try ipod.addFile(".rockbox/codecs/._flac.codec", FakeIPod.appleDoubleBytes())
        XCTAssertEqual(try key(), broken) // a Mac's twin is no decoder

        let old = try FileManager.default.attributesOfItem(atPath: decoder.path)[.modificationDate] as? Date
        try ipod.addFile(".rockbox/codecs/flac.codec", Data("whole".utf8))
        try FileManager.default.setAttributes([.modificationDate: try XCTUnwrap(old)], ofItemAtPath: decoder.path)
        let resized = try key()
        XCTAssertNotEqual(resized, broken)
        // The same size, copied over again.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
                                              ofItemAtPath: decoder.path)
        XCTAssertNotEqual(try key(), resized)
    }
}
