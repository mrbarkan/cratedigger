import CryptoKit
import Foundation
import XCTest
@testable import CrateDiggerCore

/// Stands in for the disk of a `FakeIPod`. A test sets what the disk says and
/// what happens while it is unmounted. Used from one thread at a time.
final class FakeFirmwareVolume: FirmwareVolume, @unchecked Sendable {
    static let anyUUID = "0F0F0F0F-1111-2222-3333-444444444444"
    let uuid: String
    let place: URL
    /// Every call fails, as when the cable was pulled.
    var isGone = false
    /// Another disk is mounted where the iPod was.
    var isAnother = false
    var cluster = 4096
    var free: Int64 = 10_000_000_000
    var verdict = FirmwareDiskVerdict.clean
    var remountError: Error?
    /// Runs while the disk is checked.
    var beforeVerdict: () -> Void = {}
    /// Runs whenever a run asks where the iPod is, after that was answered.
    var afterRoot: () throws -> Void = {}
    /// Runs between the unmount and the mount, with how many there were.
    var whileUnmounted: (Int) throws -> Void = { _ in }
    private(set) var remounts = 0
    private(set) var checks = 0

    init(at place: URL, uuid: String = anyUUID) {
        self.place = place
        self.uuid = uuid
    }

    private func answer() throws {
        if isGone { throw FirmwareVolumeError.gone }
        if isAnother { throw FirmwareVolumeError.otherVolume }
    }

    func root() throws -> URL {
        try answer()
        try afterRoot()
        return place
    }

    func clusterSize() throws -> Int {
        try answer()
        return cluster
    }

    func freeBytes() throws -> Int64 {
        try answer()
        return free
    }

    func flush() throws { try answer() }

    func remount() throws {
        try answer()
        if let remountError { throw remountError }
        remounts += 1
        try whileUnmounted(remounts)
    }

    func checkDisk() throws -> FirmwareDiskVerdict {
        try answer()
        checks += 1
        beforeVerdict()
        return verdict
    }
}

/// A fake iPod that runs a PodBox of 13 Nov 2026, a Mac folder for each store,
/// a newer package, and what an installer did.
final class FirmwareRig {
    let ipod: FakeIPod
    let volume: FakeFirmwareVolume
    let mac: URL
    let copies: FirmwareCopyStore
    let packages: FirmwarePackageStore
    let records: FirmwareRunRecordStore
    let zip: FirmwareZip
    let package: FirmwarePackage
    let release: FirmwareRelease
    static let packageHash = String(repeating: "ab", count: 32)
    /// Another firmware, a RockPod of 1 Aug 2026.
    let otherZip: FirmwareZip
    let otherPackage: FirmwarePackage
    static let otherHash = String(repeating: "ef", count: 32)

    /// The steps of the last installer made here.
    private(set) var steps = Steps()

    /// Written from the run, read once it is over.
    final class Steps: @unchecked Sendable {
        var all: [FirmwareStep] = []
        var phases: [FirmwarePhase] = []
        /// Every report, also those of one phase.
        var progress: [(phase: FirmwarePhase, fraction: Double?)] = []

        func fractions(_ phase: FirmwarePhase) -> [Double] {
            progress.filter { $0.phase == phase }.compactMap(\.fraction)
        }
    }

    static let newImage = RockboxImageTests.image(code: [9, 9, 9, 9])

    init(live: Bool = true, uuid: String = FakeFirmwareVolume.anyUUID) throws {
        ipod = try FakeIPod(flavour: live ? .podBox(layout: 5) : .noRockbox)
        if live {
            try ipod.addFirmware()
            try ipod.addFile(".rockbox/eqs/mine.cfg", Data("eq".utf8))
            try ipod.addFile(".rockbox/docs/help.txt", Data("old help".utf8))
            try ipod.addFile(".rockbox/fonts/big.fnt", Data((0..<(5 << 19)).map { UInt8($0 % 251) })) // 2.5 MB
            try ipod.addFile(".rockbox/codecs/old.codec", FirmwareFixtures.codec())
            // One day in whole seconds, the 13th of November 2026: a date with
            // a fraction can come back from a copy rounded to another one.
            for path in ipod.allRelativePaths(under: ".rockbox") {
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_794_528_000)],
                                                      ofItemAtPath: ipod.root.appendingPathComponent(path).path)
            }
        }
        try ipod.addFile("Music/A/B/song.m4a", Data("music".utf8))
        try ipod.addFile("Playlists/mine.m3u8", Data("list".utf8))
        volume = FakeFirmwareVolume(at: ipod.root, uuid: uuid)
        mac = FileManager.default.temporaryDirectory
            .appendingPathComponent("FirmwareRig-\(UUID().uuidString)", isDirectory: true)
        TestFolders.removeAfterTest(mac)
        copies = FirmwareCopyStore(root: mac.appendingPathComponent("Copies", isDirectory: true))
        packages = FirmwarePackageStore(root: mac.appendingPathComponent("Packages", isDirectory: true))
        records = FirmwareRunRecordStore(folder: mac.appendingPathComponent("Runs", isDirectory: true))
        (zip, package) = try Self.package()
        release = FirmwareFixtures.release(sha256: Self.packageHash)
        (otherZip, otherPackage) = try Self.package(
            info: "Target: ipodvideo\nVersion: 0a3446e729-260801\n", image: RockboxImageTests.image(code: [3, 3, 3, 3]),
            extra: ["config.cfg": "its own", "docs/rockpod.txt": "about it", "wps/a/b.bmp": "picture"])
    }

    deinit { try? FileManager.default.removeItem(at: mac) }

    static func package(info: String = "Target: ipodvideo\nVersion: -261223\n", image: Data = newImage,
                        extra: [String: String] = ["docs/help.txt": "new help", "config.cfg": "from the zip"]) throws
        -> (FirmwareZip, FirmwarePackage) {
        var items = [ZipMaker.Item(".rockbox/backdrops/"), .init(".rockbox/rockbox-info.txt", info),
                     .init(".rockbox/rockbox.ipod", image, deflated: true)]
        items += ["mpa", "aac", "alac", "flac", "vorbis"].map {
            .init(".rockbox/codecs/\($0).codec", FirmwareFixtures.codec(loadAddress: 0x03f00000))
        }
        items += extra.sorted { $0.key < $1.key }.map { .init(".rockbox/\($0.key)", $0.value) }
        let zip = try FirmwareZip(data: ZipMaker.zip(items))
        return (zip, try FirmwarePackage(zip: zip, target: "ipodvideo"))
    }

    /// `willDo` gets each step after it was noted, `onProgress` each report.
    func installer(token: FirmwareRunToken = FirmwareRunToken(), freeOnMac: Int64? = nil,
                   onProgress: @escaping (FirmwarePhase, Double?) -> Void = { _, _ in },
                   willDo: @escaping (FirmwareStep) throws -> Void = { _ in }) -> FirmwareInstaller {
        let steps = Steps()
        self.steps = steps
        let hook = Hook(willDo), progressHook = Hook<(FirmwarePhase, Double?)> { onProgress($0.0, $0.1) }
        return FirmwareInstaller(
            volume: volume, copies: copies, packages: packages, records: records, target: "ipodvideo",
            deviceName: "IPOD", token: token,
            willDo: { step in
                steps.all.append(step)
                try hook.run(step)
            },
            progress: { phase, fraction in
                steps.progress.append((phase, fraction))
                if steps.phases.last != phase { steps.phases.append(phase) }
                try? progressHook.run((phase, fraction))
            },
            freeOnMac: { _ in freeOnMac })
    }

    /// A run is on the test's own thread, so nothing is shared.
    private final class Hook<Value>: @unchecked Sendable {
        let run: (Value) throws -> Void
        init(_ run: @escaping (Value) throws -> Void) { self.run = run }
    }

    @discardableResult
    func update(_ installer: FirmwareInstaller? = nil, keepsDefaults: Bool = true) throws -> FirmwareRunReport {
        try (installer ?? self.installer()).update(package: package, zip: zip, release: release, themes: [],
                                                   keepsDefaults: keepsDefaults)
    }

    @discardableResult
    func add(_ installer: FirmwareInstaller? = nil, sourceID: String? = "rockpod",
             sha256: String? = FirmwareRig.otherHash) throws -> FirmwareAddReport {
        try (installer ?? self.installer()).add(package: otherPackage, zip: otherZip, sourceID: sourceID,
                                                packageSHA256: sha256)
    }

    // MARK: Looking

    /// What changed on the iPod in `run` without a step that said so.
    func changesNobodyAnnounced(_ run: (FirmwareInstaller) throws -> Void) throws -> [String] {
        var unannounced: [String] = []
        var known = Set(ipod.allRelativePaths())
        var last: FirmwareStep?
        try run(installer { step in
            // What the step before this one changed is what it said.
            let now = Set(self.ipod.allRelativePaths())
            let changed = now.symmetricDifference(known)
            known = now
            switch last {
            case .makeFolder(let path), .write(let path), .remove(let path):
                if changed != [path] { unannounced.append("\(String(describing: last)): \(changed)") }
            case .rename: break
            default: if !changed.isEmpty { unannounced.append("\(String(describing: last)): \(changed)") }
            }
            last = step
        })
        return unannounced
    }

    /// Every file and folder under a folder in the root, "" for all of it:
    /// path inside it to "dir" or the hash and date.
    func contents(_ folder: String, dates: Bool = true) throws -> [String: String] {
        var result: [String: String] = [:]
        for path in ipod.allRelativePaths(under: folder) {
            let url = ipod.root.appendingPathComponent(path)
            let inside = folder.isEmpty ? path : String(path.dropFirst(folder.count + 1))
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
            guard info.st_mode & S_IFMT == S_IFREG else { result[inside] = "dir"; continue }
            let date = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
            // A date set through Foundation is right to a few hundred nanoseconds.
            result[inside] = try DeviceFileIO.sha256(of: url) + (dates ? String(format: " %.3f", date) : "")
        }
        return result
    }

    /// All that is not in a firmware folder in the root.
    func outside() throws -> [String: String] {
        try contents("").filter { !$0.key.hasPrefix(".rockbox") }
    }

    /// The firmware folders in the root.
    func folders() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: ipod.root.path)) ?? [])
            .filter { $0.hasPrefix(".rockbox") }.sorted()
    }

    func url(_ path: String) -> URL { ipod.root.appendingPathComponent(path) }

    func text(_ path: String) throws -> String { try String(contentsOf: url(path), encoding: .utf8) }

    func situation() throws -> FirmwareSituation {
        FirmwareSituation.decide(try FirmwareSituation.look(volumeRoot: ipod.root),
                                 record: records.record(volumeUUID: volume.uuid))
    }
}
