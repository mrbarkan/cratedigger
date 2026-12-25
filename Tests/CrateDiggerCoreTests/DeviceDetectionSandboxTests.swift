import XCTest
@testable import CrateDiggerCore

/// On a disk image that detection can see (`FirmwareSandboxTestCase`).
final class DeviceDetectionSandboxTests: FirmwareSandboxTestCase {

    /// The system's list hands out URLs that remember what they were told. One
    /// that was ejected right then became a device with the name and the free
    /// space of the Mac's own disk, when the folder it was mounted on stayed.
    func testADiskThatIsEjectedMeanwhileIsNoDevice() throws {
        let image = try image(isVisible: true)
        let listed = try XCTUnwrap(DeviceDetectionService().volumes().first { $0.path == image.mountPoint.path })
        XCTAssertEqual(DeviceDetectionService.device(at: listed)?.volumeUUID, image.uuid)

        let again = try XCTUnwrap(DeviceDetectionService().volumes().first { $0.path == image.mountPoint.path })
        _ = try output("/usr/sbin/diskutil", ["unmount", "/dev/" + device(at: image.mountPoint)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.mountPoint.path), "the folder stays")
        XCTAssertNil(DeviceDetectionService.device(at: again))
    }
}
