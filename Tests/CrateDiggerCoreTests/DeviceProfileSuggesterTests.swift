#if canImport(XCTest)
import XCTest
@testable import CrateDiggerCore

final class DeviceProfileSuggesterTests: XCTestCase {
    func testRockboxDetectedFromDotRockboxFolder() {
        let (kind, music) = DeviceProfileSuggester.suggest(
            fromTopLevelEntries: [".rockbox", "iPod_Control", "Music", "Podcasts"]
        )
        XCTAssertEqual(kind, .rockboxIPod)
        XCTAssertEqual(music, "Music")
    }

    func testMusicFolderCasingPreserved() {
        let (_, music) = DeviceProfileSuggester.suggest(
            fromTopLevelEntries: [".rockbox", "MUSIC"]
        )
        XCTAssertEqual(music, "MUSIC")
    }

    func testGenericVolumeWithoutMusicFolderDefaultsToMusic() {
        let (kind, music) = DeviceProfileSuggester.suggest(
            fromTopLevelEntries: ["DCIM", "Documents"]
        )
        XCTAssertEqual(kind, .genericExternalStorage)
        XCTAssertEqual(music, "Music")
    }

    func testStockIPodWithoutRockboxIsGeneric() {
        // iPod_Control alone (no .rockbox) isn't a Rockbox device.
        let (kind, _) = DeviceProfileSuggester.suggest(fromTopLevelEntries: ["iPod_Control"])
        XCTAssertEqual(kind, .genericExternalStorage)
    }

    // MARK: A device being added

    /// A folder that stands for a volume.
    private func volume(_ folders: [String], name: String = "IPOD", uuid: String? = "A") throws -> MountedDevice {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NewDevice.\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for folder in folders {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        return MountedDevice(name: name, volumeURL: root, volumeUUID: uuid)
    }

    private func firmware(_ flavour: RockboxFlavour) -> DeviceFirmware {
        DeviceFirmware(flavour: flavour, layout: 5, build: nil)
    }

    func testAPodBoxIPodStartsWithTheLayoutPodBoxAdvises() throws {
        let device = try volume([".rockbox", "MUSIC"])
        let profile = DeviceProfileSuggester.newDevice(from: device, firmware: firmware(.podBox))
        XCTAssertEqual(profile.kind, .rockboxIPod)
        XCTAssertEqual(profile.name, "IPOD")
        XCTAssertEqual(profile.volumeUUID, "A")
        XCTAssertEqual(profile.rootDisplayPath, device.volumeURL.path)
        XCTAssertEqual(profile.musicDirectorySubpath, "MUSIC")
        XCTAssertEqual(profile.transferSettings.templateConfig, RockboxLayoutPreset.podBoxRecommended.template)
        XCTAssertEqual(profile.transferSettings.folderStructureMode, .metadataTemplate)
    }

    func testAnyOtherDeviceKeepsTheSettingsOfItsKind() throws {
        let rockbox = try volume([".rockbox"])
        for found in [nil, firmware(.stockRockbox)] {
            let profile = DeviceProfileSuggester.newDevice(from: rockbox, firmware: found)
            XCTAssertEqual(profile.transferSettings, ExternalDeviceProfile.rockboxIPod().transferSettings)
        }
        let card = DeviceProfileSuggester.newDevice(from: try volume(["DCIM"]), firmware: firmware(.podBox))
        XCTAssertEqual(card.kind, .genericExternalStorage)
        XCTAssertEqual(card.transferSettings, ExternalDeviceProfile.genericStorage().transferSettings)
    }

    /// A saved device is not read again, whatever it is.
    func testOnlyWhatIsNotAddedYetIsOffered() throws {
        let saved = try volume([".rockbox"], name: "MINE", uuid: "A")
        let new = try volume(["Music"], name: "CARD", uuid: "B")
        var profile = ExternalDeviceProfile.rockboxIPod(name: "Mine")
        profile.volumeUUID = "A"
        XCTAssertEqual(DeviceProfileSuggester.newDevices(among: [saved, new], saved: [profile]).map(\.name), ["CARD"])
        XCTAssertEqual(DeviceProfileSuggester.newDevices(among: [saved], saved: [profile]), [])
    }

    func testAnSDCardPlayer() {
        let card = ExternalDeviceProfile.sdCard()
        XCTAssertEqual(card.kind, .sdCard)
        XCTAssertEqual(card.name, "SD Card Player")
        XCTAssertEqual(card.transferSettings.outputFormat, .aac)
        XCTAssertEqual(card.transferSettings.artworkMaxDimension, 600)
    }
}
#endif
