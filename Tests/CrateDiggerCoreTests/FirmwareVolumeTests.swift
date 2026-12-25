import XCTest
@testable import CrateDiggerCore

/// What can be settled without a volume. The verdicts are read from what
/// `diskutil verifyVolume` really said (macOS 27) about FAT32 images damaged
/// on purpose, kept in `Fixtures/diskutil-verify-*.txt`; the calls on a volume
/// are in `FirmwareVolumeSandboxTests`.
final class FirmwareVolumeTests: XCTestCase {
    private func report(_ name: String) throws -> String {
        let file = "diskutil-verify-\(name).txt"
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(file)", withExtension: nil)
            ?? Bundle.module.url(forResource: file, withExtension: nil, subdirectory: "Fixtures"),
            "missing fixture \(file)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func verdict(_ name: String, status: Int32 = 1) throws -> FirmwareDiskVerdict {
        try FirmwareDiskVerdict.reading(try report(name), status: status)
    }

    // MARK: Verdicts

    func testACheckThatPassesIsClean() throws {
        XCTAssertEqual(try verdict("clean", status: 0), .clean)
        // Left marked dirty, or with a wrong free count: the check itself passes.
        XCTAssertEqual(try verdict("dirty", status: 0), .clean)
        XCTAssertEqual(try verdict("freecount", status: 0), .clean)
    }

    func testLostClustersAreHarmless() throws {
        XCTAssertEqual(try verdict("lost"),
                       .harmless(["Found orphan cluster(s)", "Found 3 orphaned clusters"]))
    }

    func testAWrongDotDotEntryIsHarmless() throws {
        XCTAssertEqual(try verdict("dotdot"),
                       .harmless(["`..' entry in /SUB/INNER has incorrect start cluster"]))
    }

    func testWhatAPulledCableLeavesIsHarmless() throws {
        XCTAssertEqual(try verdict("pulled"),
                       .harmless(["Found orphan cluster(s)", "Found 3 orphaned clusters",
                                  "Free space in FSInfo block (128841) not correct (128941)"]))
    }

    /// The report without the "Warning: " in front of each line, as fsck wrote
    /// it before it was part of FSKit.
    func testTheSameFaultsWithoutTheWarningPrefix() throws {
        let plain = try report("pulled").replacingOccurrences(of: "Warning: ", with: "")
        guard case .harmless = try FirmwareDiskVerdict.reading(plain, status: 1) else {
            return XCTFail("a pulled cable's report must stay harmless")
        }
    }

    func testAnyOtherFaultIsFaulty() throws {
        // "mixed" has lost clusters too: one other fault is enough.
        for (name, expected) in [("crosslink", "cross-linked"), ("longfile", "should at most be"),
                                 ("intofree", "marked free"), ("outofrange", "out of range"),
                                 ("badstart", "out of range"), ("mixed", "cross-linked")] {
            guard case .faulty(let text) = try verdict(name) else {
                XCTFail("\(name) must be faulty")
                continue
            }
            XCTAssertTrue(text.contains(expected), "\(name): \(text)")
            XCTAssertFalse(text.contains("orphan cluster(s)") && name == "mixed",
                           "the message names the fault that matters: \(text)")
        }
    }

    func testADiskInUseIsNotAFault() throws {
        XCTAssertThrowsError(try verdict("inuse")) {
            XCTAssertEqual($0 as? FirmwareVolumeError, .inUse)
        }
    }

    func testUnknownTextWithAFailureIsFaulty() throws {
        for output in ["", "Error: -69999: Something new", "Unable to find disk for disk99s1"] {
            guard case .faulty = try FirmwareDiskVerdict.reading(output, status: 1) else {
                XCTFail("must be faulty: \(output)")
                continue
            }
        }
        // A harmless fault beside a line nobody has seen.
        let added = try report("lost").replacingOccurrences(
            of: "** Phase 3", with: "Warning: The FATs are on fire\n** Phase 3")
        XCTAssertEqual(try FirmwareDiskVerdict.reading(added, status: 1), .faulty("The FATs are on fire"))
        // A check that stopped before it could say its exit code.
        let cutShort = try report("lost").components(separatedBy: "File system check exit code")[0]
        guard case .faulty = try FirmwareDiskVerdict.reading(cutShort, status: 1) else {
            return XCTFail("a report that stops half way proves nothing")
        }
    }

    // MARK: The rest

    func testTheOldPlaceIsAskedForOnlyOutsideVolumes() {
        XCTAssertNil(MountedFirmwareVolume.mountPath(for: "/Volumes/SomePlayer"))
        XCTAssertEqual(MountedFirmwareVolume.mountPath(for: "/private/tmp/x/mnt")?.path, "/private/tmp/x/mnt")
    }

    func testACallThatDoesNotAnswerIsGivenUpOn() {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        XCTAssertThrowsError(try MountedFirmwareVolume.answer(within: 0.05) { () -> Int in
            release.wait()
            return 1
        }) {
            XCTAssertEqual($0 as? FirmwareVolumeError, .noAnswer)
        }
        XCTAssertEqual(try MountedFirmwareVolume.answer(within: 5) { 2 }, 2)
    }

    /// Only reads: a temporary folder is on the Mac's own disk.
    func testAFolderThatIsNoVolumeIsRefused() throws {
        XCTAssertThrowsError(try MountedFirmwareVolume(volumeRoot: FileManager.default.temporaryDirectory,
                                                       uuid: UUID().uuidString)) {
            XCTAssertEqual($0 as? FirmwareVolumeError, .notMounted)
        }
    }

    func testEveryErrorSaysWhatToDo() {
        let errors: [FirmwareVolumeError] = [.inUse, .notMounted, .gone, .otherVolume, .noAnswer,
                                             .checkFailed("it did not finish in 10 minutes")]
        for error in errors {
            let text = error.errorDescription ?? ""
            XCTAssertTrue(text.contains("iPod"), text)
            XCTAssertTrue(["try again", "connect it", "Connect"].contains { text.contains($0) }, text)
        }
        XCTAssertEqual(FirmwareVolumeError.inUse.errorDescription,
                       "Another app is using the iPod. Close it and try again.")
    }
}
