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

    /// Asks the system's list, never the disk, which may hang.
    func testWhatIsMounted() {
        XCTAssertTrue(MountedFirmwareVolume.isMounted(at: URL(fileURLWithPath: "/", isDirectory: true)))
        XCTAssertFalse(MountedFirmwareVolume.isMounted(at: URL(fileURLWithPath: "/private/tmp/none", isDirectory: true)))
    }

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

    /// The reports as older versions of fsck_msdos write them, made from ours by
    /// Apple's published source: the answer stands on the line of its question
    /// up to macOS 26, and macOS 13 writes no "Warning: " either.
    func testTheReportsOfOlderSystemsReadTheSame() throws {
        for name in ["lost", "dotdot", "pulled", "crosslink", "mixed"] {
            let macOS26 = try report(name).replacingOccurrences(of: "?\n: no", with: "? no")
            XCTAssertTrue(macOS26.contains("? no\n"), name)
            let macOS13 = macOS26.replacingOccurrences(of: "Warning: ", with: "")
            for older in [macOS26, macOS13] {
                let read = try FirmwareDiskVerdict.reading(older, status: 1)
                if case .faulty = try verdict(name) {
                    guard case .faulty(let text) = read, text.contains("cross-linked") else {
                        XCTFail("\(name) must stay faulty: \(read)")
                        continue
                    }
                } else {
                    XCTAssertEqual(read, try verdict(name), name)
                }
            }
        }
    }

    /// FAT32 allows a free count that says "unknown". What fsck printed about
    /// lost clusters beside one, on an image of ours.
    func testAFreeCountThatIsNotSetIsOnlyANote() throws {
        XCTAssertEqual(try verdict("unset"),
                       .harmless(["Found orphan cluster(s)", "Found 3 orphaned clusters",
                                  "Free space in FSInfo block is unset (should be 128941)"]))
    }

    /// fsck closes with its count of files. Without it the rest of the disk was
    /// not looked at, whatever was found before.
    func testACheckThatDiedPartWayProvesNothing() throws {
        let whole = try report("dotdot")
        let cut = try XCTUnwrap(whole.range(of: "** Phase 3")?.lowerBound)
        guard case .faulty = try FirmwareDiskVerdict.reading(
            whole[..<cut] + "File system check exit code is 11\n", status: 1) else {
            return XCTFail("the orphan phase never ran")
        }
        let uncounted = try report("lost").components(separatedBy: "\n")
            .filter { !$0.contains(" files, ") }.joined(separator: "\n")
        guard case .faulty = try FirmwareDiskVerdict.reading(uncounted, status: 1) else {
            return XCTFail("the check did not come to its end")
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
