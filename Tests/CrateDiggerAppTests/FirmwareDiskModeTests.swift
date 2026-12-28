import AppKit
@testable import CrateDiggerApp
@testable import CrateDiggerCore
import XCTest

/// What the app leaves alone on an iPod that is, or may be, in Apple's disk
/// mode: it stops answering there after some ten seconds of reading. With the
/// real view model, so it needs folders of its own.
@MainActor
final class FirmwareDiskModeTests: XCTestCase {
    private let parked = ".rockbox-cd-podbox-20261113"
    private var iPod: URL!

    private let apple = FirmwareUSBSighting(device: 3, product: "iPod", vendor: "Apple")
    private let podBox = FirmwareUSBSighting(device: 3, product: "PodBox media player", vendor: "PodBox")

    override func setUp() async throws {
        iPod = FileManager.default.temporaryDirectory.appendingPathComponent("FirmwareDiskMode-\(UUID().uuidString)")
        for (folder, version) in [(".rockbox", "2612c0a-261225"), (parked, "1111111-261113")] {
            let url = iPod.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: url.appendingPathComponent("library"), withIntermediateDirectories: true)
            try Data("Target: ipodvideo\nVersion: \(version)\n".utf8).write(to: url.appendingPathComponent("rockbox-info.txt"))
            try Data(count: 1000).write(to: url.appendingPathComponent("rockbox.ipod"))
        }
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: iPod) }

    private func state() throws -> FirmwareState {
        FirmwareState(installs: FirmwareInstallFinder.installs(volumeRoot: iPod),
                      situation: .decide(try FirmwareSituation.look(volumeRoot: iPod), record: nil))
    }

    private func model(_ sighting: FirmwareUSBSighting, kind: ExternalDeviceKind = .rockboxIPod) throws
        -> (LibraryViewModel, MountedDevice, ExternalDeviceProfile) {
        let environment = ProcessInfo.processInfo.environment
        guard environment["CRATEDIGGER_CRATES_DIR"] != nil, environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("needs CRATEDIGGER_CRATES_DIR and CFFIXED_USER_HOME")
        }
        let suite = "FirmwareDiskMode.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let uuid = try XCTUnwrap(iPod.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
        let device = MountedDevice(name: "FAKEPOD", volumeURL: iPod, volumeUUID: uuid)
        var profile = ExternalDeviceProfile(name: "FAKEPOD", kind: kind)
        profile.volumeUUID = uuid
        prefs.savedExternalDeviceProfiles = [profile]
        let model = LibraryViewModel(prefs: prefs)
        model.usbSighting = { _ in sighting }
        model.mountedDevices = [device]
        return (model, device, profile)
    }

    /// Whether the parked folder was walked for its size, which nobody asked for.
    private func isRead(_ model: LibraryViewModel, _ profile: ExternalDeviceProfile) async throws -> Bool {
        // The look that `init` starts comes first, with no iPod to find.
        for _ in 0 ..< 60 { try await Task.sleep(for: .milliseconds(10)) }
        model.firmwareStates = [profile.id: try state()]
        XCTAssertNil(model.iPodHeldByFirmware)
        model.loadFirmwareSizes(profileID: profile.id)
        for _ in 0 ..< 60 where model.firmwareStates[profile.id]?.sizes[parked] == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return model.firmwareStates[profile.id]?.sizes[parked] != nil
    }

    func testARunningFirmwareIsRead() async throws {
        let (model, device, profile) = try model(podBox)
        XCTAssertFalse(model.isInDiskMode(device))
        let isRead = try await isRead(model, profile)
        XCTAssertTrue(isRead)
    }

    /// The app was started again, or the cable was out for a moment, while the
    /// iPod stayed in disk mode. Nothing remembers that, but its name may say so.
    func testAnIPodThatMayBeInDiskModeIsLeftAlone() async throws {
        let (model, device, profile) = try model(apple)
        model.diskModeConnection = 2
        XCTAssertFalse(model.isInDiskMode(device), "nothing proves it")
        let isRead = try await isRead(model, profile)
        XCTAssertFalse(isRead)
    }

    /// An iPod with Apple's own firmware always has that name.
    func testAnotherKindOfDeviceIsReadWhateverItsName() async throws {
        let (model, _, profile) = try model(apple, kind: .directFilePlayer)
        let isRead = try await isRead(model, profile)
        XCTAssertTrue(isRead)
    }

    func testALongRunIsNotStartedInKnownDiskMode() async throws {
        let (model, device, profile) = try model(apple)
        func problem(_ job: FirmwareJob) throws -> String? {
            let sheet = FirmwareSheetModel(library: model, profileID: profile.id, deviceName: "FAKEPOD", state: try state(),
                                           action: .update)
            return model.firmwareStartProblem(on: device, isBusy: false, for: job, in: sheet)
        }
        XCTAssertNil(try problem(.update), "only a guess")
        model.diskModeConnection = 3
        XCTAssertTrue(model.isInDiskMode(device))
        XCTAssertNotNil(try problem(.update))
        XCTAssertNotNil(try problem(.remove(parked)))
        XCTAssertNil(try problem(.switchTo(parked)), "the way back")
    }
}
