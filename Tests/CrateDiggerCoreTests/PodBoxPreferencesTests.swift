import XCTest
@testable import CrateDiggerCore

final class PodBoxPreferencesTests: XCTestCase {
    /// A Rockbox iPod profile exactly as this branch encoded it before
    /// `podBox` existed (PreferencesStore's default JSONEncoder, keys sorted).
    private let savedBeforePodBox = """
    {"createdAt":800000000,"id":"6F1C2A4E-8B3D-4F5A-9C7E-1D2B3A4C5E6F","kind":"rockbox_ipod","musicDirectorySubpath":"Music","name":"PodBox iPod","transferSettings":{"artworkMaxDimension":600,"artworkMode":"none","bitrateKbps":192,"deviceProfile":"generic","folderStructureMode":"metadata_template","mode":"convert_during_transfer","outputFormat":"mp3","sampleRateHz":44100,"templateConfig":{"preset":"custom","separators":[],"tokenOrder":["album_artist","album","disabled","disabled","disabled"]},"writesFolderCoverArt":true},"updatedAt":800000100,"volumeUUID":"00000000-1111-2222-3333-444444444444"}
    """

    func testProfileSavedWithoutPodBoxDecodesNil() throws {
        let profile = try JSONDecoder().decode(ExternalDeviceProfile.self, from: Data(savedBeforePodBox.utf8))
        XCTAssertNil(profile.podBox)
        XCTAssertEqual(profile.podBoxPreferences, PodBoxPreferences())
        XCTAssertEqual(profile.name, "PodBox iPod")
        XCTAssertEqual(profile.kind, .rockboxIPod)
        XCTAssertEqual(profile.transferSettings.templateConfig.tokenOrder,
                       [.albumArtist, .album, .disabled, .disabled, .disabled])

        // Saving it again adds nothing while podBox is still nil.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(profile), as: UTF8.self), savedBeforePodBox)
    }

    func testDefaultsAreOffForPictures() {
        let preferences = PodBoxPreferences()
        XCTAssertEqual(preferences.artistPictures, .off)
        XCTAssertFalse(preferences.findsArtistPicturesAutomatically, "nothing is fetched until the owner asks")
        XCTAssertEqual(preferences.passedChecks, [])

        XCTAssertNil(ExternalDeviceProfile.rockboxIPod().podBox)
        XCTAssertEqual(ExternalDeviceProfile.rockboxIPod().podBoxPreferences.artistPictures, .off)
        XCTAssertEqual(ExternalDeviceProfile(name: "x").podBoxPreferences.artistPictures, .off)
    }

    func testPartialPodBoxObjectDecodesWithDefaults() throws {
        let partial = try JSONDecoder().decode(PodBoxPreferences.self, from: Data(#"{"artistPictures":"artworkFolder"}"#.utf8))
        XCTAssertEqual(partial.artistPictures, .artworkFolder)
        XCTAssertFalse(partial.findsArtistPicturesAutomatically)
        XCTAssertEqual(partial.passedChecks, [])

        let empty = try JSONDecoder().decode(PodBoxPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, PodBoxPreferences())

        // Inside a profile too.
        let withPodBox = savedBeforePodBox.replacingOccurrences(
            of: #""name":"PodBox iPod","#, with: #""name":"PodBox iPod","podBox":{"passedChecks":["M5"]},"#)
        let profile = try JSONDecoder().decode(ExternalDeviceProfile.self, from: Data(withPodBox.utf8))
        XCTAssertEqual(profile.podBox?.passedChecks, ["M5"])
        XCTAssertEqual(profile.podBoxPreferences.artistPictures, .off)
    }

    func testUnknownPodBoxValueDoesNotLoseTheProfile() throws {
        let newer = savedBeforePodBox.replacingOccurrences(
            of: #""name":"PodBox iPod","#,
            with: #""name":"PodBox iPod","podBox":{"artistPictures":"somewhereNew","passedChecks":["M5"]},"#)
        let profile = try JSONDecoder().decode(ExternalDeviceProfile.self, from: Data(newer.utf8))
        XCTAssertEqual(profile.name, "PodBox iPod")
        XCTAssertEqual(profile.podBoxPreferences.artistPictures, .off)
        XCTAssertEqual(profile.podBoxPreferences.passedChecks, ["M5"], "the rest is kept")

        let list = "[" + newer + "," + savedBeforePodBox + "]"
        XCTAssertEqual(try JSONDecoder().decode([ExternalDeviceProfile].self, from: Data(list.utf8)).count, 2)
    }

    /// A profile saved with the retired `sweepsAppleDouble` key still reads.
    func testRetiredSweepKeyIsIgnored() throws {
        let old = try JSONDecoder().decode(PodBoxPreferences.self,
                                           from: Data(#"{"sweepsAppleDouble":false,"passedChecks":["M5"]}"#.utf8))
        XCTAssertEqual(old.passedChecks, ["M5"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("sweepsAppleDouble"))
    }

    /// `lastSeenFirmware` was never read or written; a profile that carries it still reads.
    func testRetiredLastSeenFirmwareKeyIsIgnored() throws {
        let old = try JSONDecoder().decode(PodBoxPreferences.self,
                                           from: Data(#"{"lastSeenFirmware":"PodBox layout 5","passedChecks":["M5"]}"#.utf8))
        XCTAssertEqual(old.passedChecks, ["M5"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("lastSeenFirmware"))
    }

    func testBringingPlaysBackOnSyncIsOffAndSaved() throws {
        XCTAssertFalse(try JSONDecoder().decode(PodBoxPreferences.self, from: Data("{}".utf8)).importsPlaysOnSync)
        var preferences = PodBoxPreferences()
        preferences.importsPlaysOnSync = true
        XCTAssertEqual(try JSONDecoder().decode(PodBoxPreferences.self, from: JSONEncoder().encode(preferences)), preferences)
    }

    /// Preferences is open while a crate is renamed and an import undone.
    func testAnOpenEditFollowsWhatTheAppSaved() {
        func list(_ name: String) -> KeptPlaylist { KeptPlaylist(kind: .crate, name: name) }
        var opened = PodBoxPreferences()
        opened.keptPlaylists = [list("A"), list("B")]
        opened.importsPlaysOnSync = true
        var saved = opened
        saved.keptPlaylists = [list("A2"), list("B")]
        saved.importsPlaysOnSync = false
        var edit = opened
        edit.keptPlaylists = [list("A"), list("C")]
        edit.passedChecks = ["M7"]

        let followed = edit.following(saved, opened: opened)
        XCTAssertEqual(followed.keptPlaylists, [list("C"), list("A2")])
        XCTAssertFalse(followed.importsPlaysOnSync)
        XCTAssertEqual(followed.passedChecks, ["M7"], "what the owner changed stays")
        XCTAssertEqual(edit.following(opened, opened: opened), edit)
    }

    func testATickThisBuildCannotReadIsNotedAndStaysNoted() throws {
        let json = #"{"keptPlaylists":[{"kind":"crate","name":"Jazz"},{"kind":"mood","name":"Rain"}],"keptArtists":["Beach House"]}"#
        let read = try JSONDecoder().decode(PodBoxPreferences.self, from: Data(json.utf8))
        XCTAssertEqual(read.keepRules, DeviceKeepRules(lists: [KeptPlaylist(kind: .crate, name: "Jazz")],
                                                       artists: ["Beach House"], isIncomplete: true))
        // Saved by this build, the lost tick is gone, and the note is not.
        let again = try JSONDecoder().decode(PodBoxPreferences.self, from: JSONEncoder().encode(read))
        XCTAssertTrue(again.keepRules.isIncomplete)
        XCTAssertFalse(PodBoxPreferences().keepRules.isIncomplete)
    }

    /// A version from before the ticks drops their key and keeps the checks.
    func testTicksAnOlderVersionDroppedAreNoted() throws {
        func read(_ json: String) throws -> PodBoxPreferences { try JSONDecoder().decode(PodBoxPreferences.self, from: Data(json.utf8)) }
        XCTAssertTrue(try read(#"{"passedChecks":["M5","M7"]}"#).keptListsAreIncomplete)
        XCTAssertTrue(try read(#"{"passedChecks":["M15"]}"#).keptListsAreIncomplete)
        XCTAssertFalse(try read(#"{"passedChecks":["M5"]}"#).keptListsAreIncomplete)
        XCTAssertFalse(try read(#"{"passedChecks":["M7"],"keptPlaylists":[]}"#).keptListsAreIncomplete, "unticked by the owner")
    }

    func testPreferencesThatCannotBeReadAtAllCountAsIncomplete() throws {
        var profile = ExternalDeviceProfile(name: "iPod", kind: .rockboxIPod)
        profile.podBox = PodBoxPreferences()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
        object["podBox"] = "not an object"
        let read = try JSONDecoder().decode(ExternalDeviceProfile.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(read.podBoxPreferences.keepRules.isIncomplete)
    }

    func testRoundTrip() throws {
        var preferences = PodBoxPreferences()
        preferences.artistPictures = .artistFolders
        preferences.findsArtistPicturesAutomatically = true
        preferences.passedChecks = ["M5", "M12"]
        var profile = ExternalDeviceProfile.rockboxIPod()
        profile.podBox = preferences

        let decoded = try JSONDecoder().decode(ExternalDeviceProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(decoded.podBox, preferences)
        XCTAssertEqual(decoded, profile)
        XCTAssertEqual(ExternalDeviceProfile(name: "y", podBox: preferences).podBox, preferences)
    }
}
