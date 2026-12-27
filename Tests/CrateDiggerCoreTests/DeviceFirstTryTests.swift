import XCTest
@testable import CrateDiggerCore

/// What counts as a first try done, and who may pass one.
final class DeviceFirstTryTests: XCTestCase {
    private func record(_ kind: DeviceFileRecord.Kind, _ role: String, volume: String? = "DISK-A") -> DeviceFileRecord {
        DeviceFileRecord(relativePath: "Some/File", kind: kind, role: role, volumeUUID: volume, sessionID: UUID())
    }

    private func done(_ records: DeviceFileRecord..., on volume: String? = "DISK-A") -> Set<DeviceFirstTry> {
        DeviceFirstTry.done(in: records, volumeUUID: volume)
    }

    func testTheMarksAreThoseSavedAlready() {
        XCTAssertEqual(DeviceFirstTry.allCases.map(\.check), ["M5", "M7", "M15"])
    }

    func testWhatWasWrittenCounts() {
        XCTAssertEqual(done(record(.created, "artistPicture")), [.picture])
        XCTAssertEqual(done(record(.replaced, "artistFolderPicture")), [.picture])
        XCTAssertEqual(done(record(.created, "playlist")), [.playlists])
        XCTAssertEqual(done(record(.replaced, "playlist")), [.playlists])
        XCTAssertEqual(done(record(.created, "audio"), record(.created, "cover")), [])
        XCTAssertEqual(done(record(.tempIntent, "playlist")), [])
    }

    func testOnlyWhatASyncRemovedCountsAsARemoval() {
        XCTAssertEqual(done(record(.deleted, DeviceDeleteReason.sentAudio.rawValue)), [.removal])
        XCTAssertEqual(done(record(.deleted, DeviceDeleteReason.userReplace.rawValue),
                            record(.deleted, DeviceDeleteReason.ownedByCrateDigger.rawValue),
                            record(.deleted, DeviceDeleteReason.appleDouble.rawValue)), [])
    }

    func testRemovingItLaterDoesNotUndoIt() {
        XCTAssertEqual(done(record(.created, "artistPicture"),
                            record(.deleted, DeviceDeleteReason.ownedByCrateDigger.rawValue)), [.picture])
    }

    /// Two iPods can use one saved device.
    func testAnotherDiskOrOneWithoutAnIDNeverCounts() {
        XCTAssertEqual(done(record(.created, "playlist", volume: "DISK-B")), [])
        XCTAssertEqual(done(record(.created, "playlist", volume: nil)), [])
        XCTAssertEqual(done(record(.created, "playlist"), on: nil), [])
        XCTAssertEqual(done(record(.created, "playlist", volume: nil), on: nil), [])
    }

    func testATryThatFoundItRightCountsForThatDeviceAndDisk() {
        let iPod = UUID()
        var found = DeviceTriesFoundRight()
        found.add(.playlists, profileID: iPod, volumeUUID: "DISK-A")
        found.add(.picture, profileID: iPod, volumeUUID: "DISK-A")
        found.add(.picture, profileID: iPod, volumeUUID: nil)
        XCTAssertEqual(found.tries(profileID: iPod, volumeUUID: "DISK-A"), [.picture, .playlists])
        XCTAssertEqual(found.tries(profileID: iPod, volumeUUID: "DISK-B"), [])
        XCTAssertEqual(found.tries(profileID: iPod, volumeUUID: nil), [])
        XCTAssertEqual(found.tries(profileID: UUID(), volumeUUID: "DISK-A"), [])
    }

    func testAPlaylistThatIsThereAsItShouldBe() {
        let list = KeptPlaylist(kind: .crate, name: "Jazz"), other = KeptPlaylist(kind: .playlist, name: "Jazz")
        var plan = DevicePlaylistPlan()
        XCTAssertTrue(plan.isAlreadyRight(for: [list]))
        XCTAssertFalse(plan.isAlreadyRight(for: []))
        plan.empty = [list]
        XCTAssertFalse(plan.isAlreadyRight(for: [list]), "none of its songs are on the iPod")
        XCTAssertTrue(plan.isAlreadyRight(for: [list, other]))
        plan.notFound = [other]
        XCTAssertFalse(plan.isAlreadyRight(for: [list, other]))

        plan = DevicePlaylistPlan()
        plan.operations = [.delete(relativePath: "Playlists/Old.m3u8", reason: .ownedByCrateDigger)]
        XCTAssertTrue(plan.isAlreadyRight(for: [list]))
        plan.operations.append(.write(relativePath: "Playlists/Jazz.m3u8", role: .playlist, contents: .data(Data())))
        XCTAssertFalse(plan.isAlreadyRight(for: [list]))
        plan = DevicePlaylistPlan()
        plan.changedOnDevice = ["Playlists/Jazz.m3u8"]
        XCTAssertFalse(plan.isAlreadyRight(for: [list]), "someone changed the one that is there")
        plan = DevicePlaylistPlan()
        plan.refusal = "No."
        XCTAssertFalse(plan.isAlreadyRight(for: [list]))
    }

    private func pictures(_ operations: [DeviceFileOperation] = [], there: [String] = [], refusal: String? = nil) -> ArtistPicturePlan {
        ArtistPicturePlan(operations: operations, alreadyHasPicture: there, noPictureYet: ["Nobody"], overBudget: [],
                          unnameable: [], foreign: [], uncertain: [], reasons: [:], refusal: refusal)
    }

    private func picture(of name: String) -> DeviceFileOperation {
        .write(relativePath: "Artwork/People/\(name).jpg", role: .artistPicture, contents: .data(Data()),
               subject: String(PodBoxArtName.key(name)))
    }

    func testAPictureThatIsThere() {
        XCTAssertTrue(pictures(there: ["Björk"]).isAlreadyRight)
        XCTAssertFalse(pictures().isAlreadyRight, "there is none to look at")
        XCTAssertFalse(pictures([picture(of: "Air")], there: ["Björk"]).isAlreadyRight)
        XCTAssertFalse(pictures(there: ["Björk"], refusal: "No.").isAlreadyRight)
    }

    /// The name in the question is that of the picture that is sent.
    func testWhosePictureGoesFirst() {
        func artist(_ name: String, _ tracks: Int) -> ArtistOnDevice {
            ArtistOnDevice(name: name, albumFolders: [], albumTitles: [], trackCount: tracks)
        }
        let artists = [artist("Air", 3), artist("Björk", 9), artist("Can", 20)]
        let plan = pictures([picture(of: "Air"), picture(of: "Björk")], there: ["Can"])
        XCTAssertEqual(ArtistPictureSession.firstArtist(plan, artists: artists), "Björk")
        XCTAssertEqual(ArtistPictureSession.applySelection(plan, artists: artists, changedNames: [], passedM5: false)
            .operations.map(\.relativePath), ["Artwork/People/Björk.jpg"])
        XCTAssertNil(ArtistPictureSession.firstArtist(pictures(), artists: artists))
    }

    /// The one that was asked about, or none.
    func testOnlyThePictureOfThatArtistIsSent() {
        let plan = pictures([picture(of: "Air"), picture(of: "Björk")])
        XCTAssertEqual(ArtistPictureSession.operation(for: "Air", in: plan)?.relativePath, "Artwork/People/Air.jpg")
        XCTAssertNil(ArtistPictureSession.operation(for: "Can", in: plan))
    }

    func testWhoseWasSentLast() {
        func record(_ path: String, _ kind: DeviceFileRecord.Kind = .created, _ role: DeviceFileRole = .artistPicture,
                    on volume: String? = "DISK-A") -> DeviceFileRecord {
            DeviceFileRecord(relativePath: path, kind: kind, role: role.rawValue, volumeUUID: volume, sessionID: UUID())
        }
        let sent = [record("Artwork/People/Air.jpg"), record("Music/Björk/folder.jpg", .created, .artistFolderPicture)]
        XCTAssertEqual(DeviceFirstTry.lastPicture(in: sent, volumeUUID: "DISK-A"), "Björk")
        XCTAssertEqual(DeviceFirstTry.lastPicture(in: Array(sent.prefix(1)) + [record("Playlists/Mix.m3u8", .created, .playlist)],
                                                  volumeUUID: "DISK-A"), "Air")
        XCTAssertNil(DeviceFirstTry.lastPicture(in: sent, volumeUUID: "DISK-B"))
        XCTAssertNil(DeviceFirstTry.lastPicture(in: [record("Artwork/People/Air.jpg", on: nil)], volumeUUID: nil))
    }

    func testWhyNoPictureWasSent() {
        let right = DeviceTryCard.nothingSent(pictures(there: ["Björk"]), deviceName: "IPOD")
        XCTAssertEqual(right.title, "The picture is there already")
        XCTAssertTrue(right.message.contains("Björk") && right.message.contains("It Shows Up"), right.message)
        let none = DeviceTryCard.nothingSent(pictures(), deviceName: "IPOD")
        XCTAssertTrue(none.message.contains("Open Pictures"), none.message)
        XCTAssertEqual(DeviceTryCard.nothingSent(pictures(refusal: "Rescan the device first."), deviceName: "IPOD").message,
                       "Rescan the device first.")
    }

    // MARK: The owner's word

    private func profile(_ volume: String?) -> ExternalDeviceProfile {
        ExternalDeviceProfile(name: "iPod", kind: .rockboxIPod, volumeUUID: volume)
    }

    func testPassingMarksOnlyTheDiskItIsSavedWith() {
        var saved = profile("DISK-A")
        XCTAssertFalse(saved.pass(.picture, on: "DISK-B"))
        XCTAssertFalse(saved.pass(.picture, on: nil))
        XCTAssertNil(saved.podBox)
        XCTAssertTrue(saved.pass(.picture, on: "DISK-A"))
        XCTAssertEqual(saved.podBoxPreferences.passedChecks, ["M5"])
        var unknown = profile(nil)
        XCTAssertFalse(unknown.pass(.picture, on: nil))
    }

    func testCheckAgainTakesBackThatOneOnly() {
        var saved = profile("DISK-A")
        saved.changePodBox { $0.passedChecks = ["M5", "M7", "M15", "M16a"] }
        saved.takeBack(.removal)
        XCTAssertEqual(saved.podBoxPreferences.passedChecks, ["M5", "M7", "M16a"])
    }
}
