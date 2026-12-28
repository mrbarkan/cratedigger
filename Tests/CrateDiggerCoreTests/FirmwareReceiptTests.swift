import CryptoKit
import XCTest
@testable import CrateDiggerCore

final class FirmwareReceiptTests: XCTestCase {
    private var folder: URL!
    private let image = Data("image".utf8)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Receipt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try image.write(to: folder.appendingPathComponent("rockbox.ipod"))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func write(imageSHA256: String) throws -> FirmwareReceipt {
        let receipt = FirmwareReceipt(installID: UUID(), sourceID: "podbox", build: "-261223",
                                      packageSHA256: "ab", imageSHA256: imageSHA256, builtFrom: UUID(),
                                      builtFromImageSHA256: nil,
                                      files: [.init(path: "rockbox.ipod", size: 5, sha256: imageSHA256)])
        try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent(FirmwareReceipt.fileName))
        return receipt
    }

    func testAReceiptThatMatchesTheImageCounts() throws {
        let hash = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
        let receipt = try write(imageSHA256: hash)
        XCTAssertEqual(FirmwareReceipt.read(inFolder: folder), receipt)
    }

    func testAnotherImageBesideItDoesNotCount() throws {
        _ = try write(imageSHA256: "00")
        XCTAssertNil(FirmwareReceipt.read(inFolder: folder))
    }

    /// So that the whole app gets one answer to "is this PodBox?".
    func testAReceiptThatCountsSetsTheFlavour() throws {
        let ipod = try FakeIPod(flavour: .podBox(layout: 5)) // PodBox by its layout
        try ipod.addFile(".rockbox/rockbox.ipod", image)
        func flavour() -> RockboxFlavour? { DeviceFirmwareProbe.probe(volumeRoot: ipod.root)?.flavour }
        func writeReceipt(_ sourceID: String, imageSHA256: String) throws {
            let receipt = FirmwareReceipt(installID: UUID(), sourceID: sourceID, build: "-261223",
                                          packageSHA256: nil, imageSHA256: imageSHA256, builtFrom: nil,
                                          builtFromImageSHA256: nil, files: [])
            try ipod.addFile(".rockbox/cratedigger.json", JSONEncoder().encode(receipt))
        }
        let hash = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()

        try writeReceipt("rockpod", imageSHA256: hash)
        XCTAssertEqual(flavour(), .stockRockbox)
        try writeReceipt("rockpod", imageSHA256: "00")
        XCTAssertEqual(flavour(), .podBox)
        try writeReceipt("a source of a later version", imageSHA256: hash)
        XCTAssertEqual(flavour(), .podBox)
    }

    func testGarbageAndMissingFiles() throws {
        XCTAssertNil(FirmwareReceipt.read(inFolder: folder))
        try Data([0xff, 0x00, 0x7b]).write(to: folder.appendingPathComponent(FirmwareReceipt.fileName))
        XCTAssertNil(FirmwareReceipt.read(inFolder: folder))
        let hash = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
        _ = try write(imageSHA256: hash)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("rockbox.ipod"))
        XCTAssertNil(FirmwareReceipt.read(inFolder: folder))
    }
}
