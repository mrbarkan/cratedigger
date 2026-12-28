import CryptoKit
import XCTest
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

    /// Real packages, when they are at hand: `CRATEDIGGER_FIRMWARE_ZIPS` names a
    /// folder with one for each source in it, such as `rockpod/<name>.zip`.
    static func realZips() throws -> [(sourceID: String, url: URL)] {
        let named = ProcessInfo.processInfo.environment["CRATEDIGGER_FIRMWARE_ZIPS"] ?? ""
        guard !named.isEmpty else { throw XCTSkip("CRATEDIGGER_FIRMWARE_ZIPS names no folder of packages") }
        let root = URL(fileURLWithPath: named, isDirectory: true)
        let found = FirmwareCatalogue.sources.flatMap { source in
            let folder = root.appendingPathComponent(source.id, isDirectory: true)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.filter { $0.hasSuffix(".zip") }.sorted().map { (source.id, folder.appendingPathComponent($0)) }
        }
        return try XCTUnwrap(found.isEmpty ? nil : found, "\(named) holds no package")
    }

    /// Adds each real package to the iPod at `root` and compares what is there
    /// then with the zip, and all else with what was there.
    static func addRealZips(to root: URL, with installer: () -> FirmwareInstaller,
                            copies: () -> [FirmwareCopy]) throws {
        func tree(_ folder: URL) throws -> FirmwareTree {
            try FirmwareTree.read(folder: folder).hashed(folder: folder, checkpoint: {})
        }
        for (sourceID, url) in try realZips() {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let zip = try FirmwareZip(data: data)
            let package = try FirmwarePackage(zip: zip, target: "ipodvideo")
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path).filter {
                FirmwareInstallFinder.type(root.appendingPathComponent($0)) == .typeDirectory && !$0.hasPrefix(".fsevents")
            }
            let before = try names.map { ($0, try tree(root.appendingPathComponent($0))) }
            let start = Date()
            let hash = try DeviceFileIO.sha256(of: url)

            let report = try installer().add(package: package, zip: zip, sourceID: sourceID, packageSHA256: hash)

            print("real package: \(report.folderName), \(report.title) \(report.build), \(package.files.count) files, "
                  + String(format: "%.1f s", Date().timeIntervalSince(start)))
            XCTAssertEqual(report.title, source(sourceID).name)
            XCTAssertEqual(report.notes, [])
            for (name, was) in before {
                let now = try tree(root.appendingPathComponent(name))
                XCTAssertTrue(now.hasSameListing(as: was), name)
                XCTAssertEqual(now.differences(from: was), [], name)
            }
            let added = root.appendingPathComponent(report.folderName)
            let found = try tree(added)
            var expected = try Dictionary(uniqueKeysWithValues: package.files.map {
                ($0.path, SHA256.hash(data: try zip.contents(of: $0.entry)).hexString)
            })
            expected["database.ignore"] = expected["database.ignore"] ?? SHA256.hash(data: Data()).hexString
            XCTAssertEqual(found.files.filter { $0.path != FirmwareReceipt.fileName }
                .reduce(into: [:]) { $0[$1.path] = $1.sha256 }, expected)
            XCTAssertEqual(found.files.count, expected.count + 1)
            let copy = copies().first { $0.info.parkedAs == report.folderName }
            XCTAssertTrue(try FirmwareFolderCheck.check(folder: added, target: "ipodvideo", copy: try XCTUnwrap(copy),
                                                        checkpoint: {}).isProven)
        }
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

    /// Other bytes under the old date, as when they go bad on the disk.
    func spoil(_ path: String, _ data: Data) throws {
        let file = root.appendingPathComponent(path).path
        let date = try FileManager.default.attributesOfItem(atPath: file)[.modificationDate]
        try addFile(path, data)
        try FileManager.default.setAttributes([.modificationDate: date ?? Date()], ofItemAtPath: file)
    }
}
