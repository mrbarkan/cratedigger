import XCTest
@testable import CrateDiggerCore

/// Everything a saved device holds has a place where the owner sees it.
final class DeviceFieldPlacesTests: XCTestCase {
    private static let keptByCrateDigger = "kept by CrateDigger"

    /// Each key of a saved device, as it is written, and where it is.
    private static let places: [String: String] = [
        "id": keptByCrateDigger, "createdAt": keptByCrateDigger, "updatedAt": keptByCrateDigger,
        "volumeUUID": keptByCrateDigger, "rootBookmark": keptByCrateDigger,
        "name": "Setup", "kind": "Setup", "iconID": "Setup", "rootDisplayPath": "Setup", "musicDirectorySubpath": "Setup",

        "transferSettings.mode": "Setup", "transferSettings.outputFormat": "Setup", "transferSettings.bitrateKbps": "Setup",
        "transferSettings.deviceProfile": "Setup",
        "transferSettings.sampleRateHz": "Setup, set in CNVRT", "transferSettings.folderStructureMode": "Setup",
        "transferSettings.templateConfig.preset": "Setup", "transferSettings.templateConfig.tokenOrder": "Setup",
        "transferSettings.templateConfig.separators": "Setup", "transferSettings.templateConfig.omitsMissingYear": "Setup",
        "transferSettings.artworkMode": "Artwork", "transferSettings.artworkMaxDimension": "Artwork",
        "transferSettings.writesFolderCoverArt": "Artwork",

        "podBox.appleDoubleCleanup": "Setup", "podBox.passedChecks": "Setup",
        "podBox.artistPictures": "Artwork", "podBox.findsArtistPicturesAutomatically": "Artwork",
        "podBox.keptPlaylists": "Music", "podBox.keptArtists": "Music", "podBox.importsPlaysOnSync": "Music", 
        "podBox.keptListsAreIncomplete": keptByCrateDigger,
    ]

    func testEveryFieldOfASavedDeviceHasAPlace() throws {
        var podBox = PodBoxPreferences()
        podBox.passedChecks = ["M5"]
        podBox.keptPlaylists = [KeptPlaylist(kind: .crate, name: "Jazz")]
        podBox.keptArtists = ["Air"]
        let settings = ExternalDeviceTransferSettings(
            bitrateKbps: 64, sampleRateHz: 48_000, artworkMaxDimension: 1024,
            templateConfig: FolderTemplateConfig(preset: .custom, tokenOrder: [.album], separators: [.slash], omitsMissingYear: true))
        let device = ExternalDeviceProfile(name: "IPOD", kind: .rockboxIPod, rootBookmark: Data([1]), rootDisplayPath: "/Volumes/IPOD",
                                           volumeUUID: "1111", iconID: "classic.black", transferSettings: settings, podBox: podBox)
        // An empty field would leave no key, and so go unnoticed.
        for value in Mirror(reflecting: device).children.map(\.value) + Mirror(reflecting: settings).children.map(\.value) {
            let mirror = Mirror(reflecting: value)
            XCTAssertFalse(mirror.displayStyle == .optional && mirror.children.isEmpty, "give every field a value here")
        }

        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(device)) as? [String: Any])
        let keys = Self.keys(saved)
        for key in keys { XCTAssertNotNil(Self.places[key], "\(key) has no place on the device pages") }
        XCTAssertEqual(Set(Self.places.keys).subtracting(keys), [], "no longer saved")
    }

    private static func keys(_ object: [String: Any], in path: String = "") -> Set<String> {
        object.reduce(into: []) { keys, field in
            if let inner = field.value as? [String: Any] {
                keys.formUnion(self.keys(inner, in: path + field.key + "."))
            } else {
                keys.insert(path + field.key)
            }
        }
    }
}
