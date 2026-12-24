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
}
