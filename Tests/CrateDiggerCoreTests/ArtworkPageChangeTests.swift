import XCTest
@testable import CrateDiggerCore

/// Each choice on the Artwork page changes its own field and no other.
final class ArtworkPageChangeTests: XCTestCase {
    private func changed(_ change: ArtworkPageChange) -> ExternalDeviceProfile {
        var device = ExternalDeviceProfile(name: "iPod", kind: .rockboxIPod)
        device.apply(change)
        return device
    }

    func testEachChangesOneField() {
        var expected = changed(.finds(false))
        XCTAssertNil(expected.podBox, "nothing changed, so nothing is written")
        expected.transferSettings.artworkMode = .preserve
        XCTAssertEqual(changed(.coverMode(.preserve)).transferSettings, expected.transferSettings)

        expected = changed(.finds(false))
        expected.transferSettings.artworkMaxDimension = 300
        XCTAssertEqual(changed(.coverSize(300)).transferSettings, expected.transferSettings)
        XCTAssertNil(changed(.coverSize(nil)).transferSettings.artworkMaxDimension)

        expected = changed(.finds(false))
        expected.transferSettings.writesFolderCoverArt.toggle()
        XCTAssertEqual(changed(.coverFile(expected.transferSettings.writesFolderCoverArt)).transferSettings, expected.transferSettings)

        XCTAssertEqual(changed(.pictures(.artistFolders)).podBoxPreferences.artistPictures, .artistFolders)
        XCTAssertEqual(changed(.finds(true)).podBoxPreferences.findsArtistPicturesAutomatically, true)
    }
}
