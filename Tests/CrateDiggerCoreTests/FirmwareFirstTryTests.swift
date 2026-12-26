import XCTest
@testable import CrateDiggerCore

/// The try before CrateDigger changes a firmware counts for one iPod, by its disk.
final class FirmwareFirstTryTests: XCTestCase {
    private func profile(disk: String?) -> ExternalDeviceProfile {
        var profile = ExternalDeviceProfile(name: "IPOD", kind: .rockboxIPod)
        profile.volumeUUID = disk
        return profile
    }

    private func isPassed(_ profile: ExternalDeviceProfile) -> Bool {
        profile.podBoxPreferences.passedChecks.contains(FirmwareActions.m16aCheck)
    }

    func testItPassesOnlyForTheIPodItWasMadeOn() {
        var one = profile(disk: "DISK-A")
        XCTAssertFalse(one.passFirmwareTry(on: "DISK-B"))
        XCTAssertFalse(one.passFirmwareTry(on: nil))
        XCTAssertFalse(isPassed(one))
        XCTAssertTrue(one.passFirmwareTry(on: "DISK-A"))
        XCTAssertTrue(isPassed(one))

        var unknown = profile(disk: nil)
        XCTAssertFalse(unknown.passFirmwareTry(on: nil), "one with no ID cannot be told from another")
        XCTAssertFalse(isPassed(unknown))
    }

    func testAnotherDiskInTheSameDeviceHasToTryAgain() {
        var device = profile(disk: "DISK-A")
        XCTAssertTrue(device.passFirmwareTry(on: "DISK-A"))
        device.bind(bookmark: nil, path: "/Volumes/OTHER", volumeUUID: "DISK-B")
        XCTAssertFalse(isPassed(device))
    }

    func testTryAgainTakesOnlyThisOneBack() {
        var device = profile(disk: "DISK-A")
        device.changePodBox { $0.passedChecks = [DeviceKeepPlanner.m15Check] }
        XCTAssertTrue(device.passFirmwareTry(on: "DISK-A"))
        device.takeBackFirmwareTry()
        XCTAssertEqual(device.podBoxPreferences.passedChecks, [DeviceKeepPlanner.m15Check])
    }

    func testTheStepsAreOpenedForOneDeviceAndDisk() {
        let device = UUID()
        var opened = FirmwareTryOpened()
        opened.open(profileID: device, volumeUUID: "DISK-A")
        XCTAssertTrue(opened.contains(profileID: device, volumeUUID: "DISK-A"))
        XCTAssertFalse(opened.contains(profileID: device, volumeUUID: "DISK-B"))
        XCTAssertFalse(opened.contains(profileID: UUID(), volumeUUID: "DISK-A"))
        opened.open(profileID: device, volumeUUID: nil)
        XCTAssertFalse(opened.contains(profileID: device, volumeUUID: nil))
    }
}
