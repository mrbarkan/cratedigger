import Foundation
@testable import CrateDiggerCore

/// Shared by the firmware tests: the three release answers (cut to the fields
/// read) and short ways to make a release.
enum FirmwareFixtures {
    static func releaseJSON(_ sourceID: String) throws -> Data {
        let name = "Fixtures/firmware-release-\(sourceID)"
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    static func source(_ id: String) -> FirmwareSource { FirmwareCatalogue.source(id: id)! }

    static func release(sourceID: String = "podbox", tag: String = "latest", size: Int = 1000,
                        sha256: String? = "aa11", fileDate: String = "2026-12-23T18:26:49Z") -> FirmwareRelease {
        FirmwareRelease(sourceID: sourceID, title: "Latest build", tag: tag, notes: "", assetName: "rockbox.zip",
                        assetURL: URL(string: "https://github.com/a/b/releases/download/latest/rockbox.zip")!,
                        size: size, sha256: sha256, fileDate: ISO8601DateFormatter().date(from: fileDate)!)
    }

    /// The header of a `.codec` file; "RCOD" is a decoder, "RENC" an encoder.
    static func codec(magic: UInt32 = 0x52434F44, loadAddress: UInt32 = 0x03e00000) -> Data {
        var data = Data()
        data.append32(magic)
        data.append16(15)
        data.append16(0x33)
        data.append32(loadAddress)
        return data
    }
}

extension FakeIPod {
    /// A firmware folder that passes every check, with a few of the owner's
    /// files and an empty folder.
    func addFirmware(_ folder: String = ".rockbox") throws {
        try addFile("\(folder)/rockbox.ipod", RockboxImageTests.image())
        try addFile("\(folder)/rockbox-info.txt", Data("Target: ipodvideo\nVersion: -261113\n".utf8))
        for name in ["mpa", "aac", "alac", "flac", "vorbis"] {
            try addFile("\(folder)/codecs/\(name).codec", FirmwareFixtures.codec())
        }
        try addFile("\(folder)/config.cfg", Data("volume: -20\n".utf8))
        try addFile("\(folder)/library/user/plays.dat", Data("PLYS".utf8))
        try addFile("\(folder)/database.ignore", Data())
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("\(folder)/eqs", isDirectory: true), withIntermediateDirectories: true)
    }
}
