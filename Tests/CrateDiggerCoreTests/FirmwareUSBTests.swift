import XCTest
@testable import CrateDiggerCore

/// What a USB name says, and that only a disk on USB has one. No test looks at
/// a connected iPod.
final class FirmwareUSBTests: XCTestCase {
    private func sighting(_ product: String?, _ vendor: String?) -> FirmwareUSBSighting {
        FirmwareUSBSighting(device: 1, product: product, vendor: vendor)
    }

    func testARockboxFirmwareGivesItsName() {
        XCTAssertEqual(sighting("PodBox media player", "PodBox").firmwareName, "PodBox")
        XCTAssertEqual(sighting("Rockbox media player", "Rockbox.org").firmwareName, "Rockbox")
        // Either of the two names it, without letter case.
        XCTAssertEqual(sighting("PODBOX MEDIA PLAYER", nil).firmwareName, "PodBox")
        XCTAssertEqual(sighting("Media Player", "rockbox").firmwareName, "Rockbox")
        XCTAssertTrue(sighting("PodBox media player", "PodBox").isFirmware)
    }

    func testAnythingElseProvesNoFirmware() {
        // Apple's disk mode; RockWheel and a PodBox told to Identify As Apple.
        XCTAssertFalse(sighting("iPod", "Apple").isFirmware)
        XCTAssertFalse(sighting("iPod", "Apple Inc.").isFirmware)
        // Another maker's player, and a name that is not a player's.
        XCTAssertFalse(sighting("USB media player", "Acme").isFirmware)
        XCTAssertFalse(sighting("PodBox", "PodBox").isFirmware)
        XCTAssertFalse(sighting(nil, "PodBox").isFirmware)
        XCTAssertFalse(sighting(nil, nil).isFirmware)
    }

    func testOnlyADiskOnUSBIsSighted() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Not a mounted volume at all, and the Mac's own disk.
        XCTAssertNil(FirmwareUSB.sighting(volumeRoot: folder))
        XCTAssertNil(FirmwareUSB.sighting(volumeRoot: URL(fileURLWithPath: "/", isDirectory: true)))
    }
}

/// On a FAT image, which is mounted like an iPod and hangs on no USB device.
final class FirmwareUSBSandboxTests: FirmwareSandboxTestCase {
    func testADiskImageIsNotSighted() throws {
        XCTAssertNil(FirmwareUSB.sighting(volumeRoot: try image().mountPoint))
    }
}
