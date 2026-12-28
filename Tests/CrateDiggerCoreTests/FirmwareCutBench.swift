import Foundation
@testable import CrateDiggerCore

/// One way a step on the iPod goes wrong.
enum FirmwareCut: String, CaseIterable {
    /// The step fails, and the iPod goes on answering.
    case fails
    /// The step is made and reports an error all the same.
    case failsThoughMade
    /// The cable is pulled in this step: nothing answers any more, and what
    /// was being written is half there.
    case pulled
    /// The cable is pulled right after it, so that its answer is lost.
    case pulledThoughMade

    var isPulled: Bool { self == .pulled || self == .pulledThoughMade }
    var isMade: Bool { self == .failsThoughMade || self == .pulledThoughMade }
}

/// A run to be cut off, and the state it starts from.
struct FirmwareCutScenario {
    let name: String
    /// The run may not touch what is live, nor anything that is parked.
    var onlyAdds = false
    /// The live one is what `FirmwareRig.package` is an update of.
    var canUpdate = true
    let prepare: (FirmwareRig) throws -> Void
    let run: (FirmwareCutBench, FirmwareInstaller) throws -> Void

    private static let live = ".rockbox", nov = ".rockbox-cd-podbox-20261113", ready = ".rockbox-cd-ready"

    /// A new iPod in the state the run starts from.
    func rig(uuid: String = FakeFirmwareVolume.anyUUID) throws -> FirmwareRig {
        let rig = try FirmwareRig(uuid: uuid)
        try FileManager.default.createDirectory(at: rig.mac, withIntermediateDirectories: true)
        // Small, so that hundreds of runs take seconds.
        try rig.ipod.addFile("\(Self.live)/fonts/big.fnt", Data("a font".utf8))
        // A build before `database.ignore`: the installer has to bring it.
        try FileManager.default.removeItem(at: rig.url("\(Self.live)/database.ignore"))
        try prepare(rig)
        return rig
    }

    /// Updated, and used since.
    private static func updated(_ rig: FirmwareRig) throws {
        try rig.update()
        try rig.ipod.addFile("\(live)/library/user/plays.dat", Data("PLYS, played on".utf8))
        try rig.ipod.addFile("\(live)/games/scores/snake.score", Data("99".utf8))
    }

    private static func runUpdate(_ bench: FirmwareCutBench, _ installer: FirmwareInstaller) throws {
        try bench.update(installer)
    }

    private static func putBackTheFirst(_ bench: FirmwareCutBench, _ installer: FirmwareInstaller) throws {
        guard let copy = bench.copies.copies(volumeUUID: bench.volume.uuid).last
        else { throw CocoaError(.fileNoSuchFile) }
        _ = try installer.putBack(copy, acceptsDamagedLive: false)
    }

    static let update = FirmwareCutScenario(name: "update", prepare: { _ in }, run: runUpdate)
    static let updateAgain = FirmwareCutScenario(name: "update over leftovers", prepare: { rig in
        try rig.ipod.addFirmware(ready)
        for folder in ["new", "trash"] { try rig.ipod.addFile(".rockbox-cd-\(folder)/docs/a", Data("a".utf8)) }
    }, run: runUpdate)
    static let goBack = FirmwareCutScenario(name: "go back", prepare: updated) { _ = try $1.switchTo(folderName: nov) }
    /// The name of the parked folder is one that an older copy was made for.
    static let updateAfterGoingBack = FirmwareCutScenario(name: "update after going back", prepare: { rig in
        try updated(rig)
        _ = try rig.installer().switchTo(folderName: nov)
        try rig.ipod.addFile("\(live)/library/user/plays.dat", Data("PLYS, on the older one".utf8))
    }, run: runUpdate)
    static let finish = FirmwareCutScenario(name: "finish", prepare: { rig in
        struct Failed: Error {}
        do {
            try rig.update(rig.installer { step in
                switch step {
                case .undoRename, .rename(from: ready, to: live): throw Failed()
                default: break
                }
            })
        } catch FirmwareInstallError.withoutFirmware {}
    }) { _ = try $1.switchTo(folderName: ready) }
    static let putBack = FirmwareCutScenario(name: "put back", prepare: updated, run: putBackTheFirst)
    static let putBackWithoutLive = FirmwareCutScenario(name: "put back without a live one", prepare: { rig in
        try updated(rig)
        for folder in [live, nov] { try FileManager.default.removeItem(at: rig.url(folder)) }
    }, run: putBackTheFirst)
    /// The live folder has the owner's files and no `rockbox.ipod`, and an
    /// older `-ready` is there.
    static let putBackOverDamaged = FirmwareCutScenario(name: "put back over a damaged one", prepare: { rig in
        try updated(rig)
        try rig.ipod.addFirmware(ready)
        try FileManager.default.removeItem(at: rig.url("\(live)/rockbox.ipod"))
    }, run: putBackTheFirst)
    static let add = FirmwareCutScenario(name: "add", onlyAdds: true, prepare: updated) { try $0.add($1) }
    /// Also with a parked folder that has the name it would get.
    static let addAgain = FirmwareCutScenario(name: "add over leftovers", onlyAdds: true, prepare: { rig in
        try rig.ipod.addFirmware(ready)
        try rig.ipod.addFirmware(".rockbox-cd-rockpod-20260801")
        for folder in ["new", "trash"] { try rig.ipod.addFile(".rockbox-cd-\(folder)/docs/a", Data("a".utf8)) }
    }) { try $0.add($1) }
    /// A copy of another firmware than the one in use.
    static let putBackBeside = FirmwareCutScenario(name: "put back beside", onlyAdds: true, prepare: { rig in
        try updated(rig)
        try rig.add()
        try rig.installer().remove(folderName: rockPod)
    }) { bench, installer in
        guard let copy = bench.copies.copies(volumeUUID: bench.volume.uuid).first(where: { $0.info.sourceID == "rockpod" })
        else { throw CocoaError(.fileNoSuchFile) }
        _ = try installer.putBackBeside(copy)
    }
    /// On another Mac than the one that parked it, which has no copy yet.
    static let remove = FirmwareCutScenario(name: "remove", prepare: { rig in
        try updated(rig)
        try FileManager.default.removeItem(at: rig.copies.root)
    }) { try $1.remove(folderName: nov) }


    private static let dec = ".rockbox-cd-podbox-20261223", rockPod = ".rockbox-cd-rockpod-20260801", aug = ".rockbox-aug"

    /// One without a receipt and without `database.ignore`, which is all the
    /// first half of a switch writes.
    static let prepareSwitch = FirmwareCutScenario(name: "prepare a switch", prepare: { rig in
        try updated(rig)
        try rig.ipod.addFirmware(aug)
        try rig.ipod.addFile("\(aug)/rockbox.ipod", RockboxImageTests.image(code: [8, 8, 8, 8]))
        try FileManager.default.removeItem(at: rig.url("\(aug)/database.ignore"))
    }) { try $1.prepareSwitch(folderName: aug, acceptsUnproven: true, isFirmwareRunning: true) }

    /// Prepared, and PodBox wrote its settings since.
    private static func readyToSwitch(_ rig: FirmwareRig) throws {
        try updated(rig)
        try rig.add()
        try rig.installer().prepareSwitch(folderName: rockPod, isFirmwareRunning: true)
        try rig.ipod.addFile("\(live)/config.cfg", Data("volume: -9\n".utf8))
        try rig.ipod.addFile("\(live)/.resume.cfg", Data("at the eject".utf8))
    }
    static let finishSwitch = FirmwareCutScenario(name: "finish a switch", prepare: readyToSwitch) {
        _ = try $1.finishSwitch(folderName: rockPod)
    }
    /// From a firmware that does not start.
    static let finishSwitchBack = FirmwareCutScenario(name: "finish a switch back", canUpdate: false, prepare: { rig in
        try readyToSwitch(rig)
        _ = try rig.installer().finishSwitch(folderName: rockPod)
        try rig.installer().prepareSwitch(folderName: dec, isFirmwareRunning: false)
    }) { _ = try $1.finishSwitch(folderName: dec) }

    static let all = [update, updateAgain, updateAfterGoingBack, goBack, finish, putBack, putBackWithoutLive, putBackOverDamaged,
                      add, addAgain, putBackBeside, remove, prepareSwitch, finishSwitch, finishSwitchBack]
}

/// An iPod and a Mac on which one run is cut off or one button is pressed:
/// folders of their own, filled from another pair, and a volume that can be
/// pulled out.
final class FirmwareCutBench {
    /// A volume whose every call fails while the iPod is unplugged.
    final class Volume: FirmwareVolume, @unchecked Sendable {
        let real: any FirmwareVolume
        var isGone = false
        init(_ real: any FirmwareVolume) { self.real = real }

        private func here() throws -> any FirmwareVolume {
            if isGone { throw FirmwareVolumeError.gone }
            return real
        }

        var uuid: String { real.uuid }
        func root() throws -> URL { try here().root() }
        func clusterSize() throws -> Int { try here().clusterSize() }
        func freeBytes() throws -> Int64 { try here().freeBytes() }
        func remount() throws { try here().remount() }
        func checkDisk() throws -> FirmwareDiskVerdict { try here().checkDisk() }
        func flush() throws { try here().flush() }
    }

    /// One thing the owner can press, with what it is pressed for.
    enum Button: Equatable {
        case removeUnfinished, startAgain, tryAgain, switchTo(String), putBack(copy: String)
    }

    let root, mac: URL
    let volume: Volume
    let copies: FirmwareCopyStore
    let records: FirmwareRunRecordStore
    private let packages: FirmwarePackageStore
    private let rig: FirmwareRig
    /// Takes the disk away and brings it back.
    private let unplug, plugIn: () throws -> Void
    /// The steps of the last run.
    private(set) var steps: [FirmwareStep] = []
    /// What each `write` of the last run wrote.
    private(set) var written: [Int: Data] = [:]

    /// `root` and `mac` are folders that are there. `rig` only gives the package.
    init(root: URL, mac: URL, volume: any FirmwareVolume, rig: FirmwareRig,
         unplug: @escaping () throws -> Void, plugIn: @escaping () throws -> Void) {
        self.root = root
        self.mac = mac
        self.volume = Volume(volume)
        self.rig = rig
        self.unplug = unplug
        self.plugIn = plugIn
        copies = FirmwareCopyStore(root: mac.appendingPathComponent("Copies", isDirectory: true))
        packages = FirmwarePackageStore(root: mac.appendingPathComponent("Packages", isDirectory: true))
        records = FirmwareRunRecordStore(folder: mac.appendingPathComponent("Runs", isDirectory: true))
    }

    /// The iPod and the Mac as they are in two other folders, and nothing else.
    func fill(root otherRoot: URL, mac otherMac: URL) throws {
        try Self.fill(root, from: otherRoot)
        try Self.fill(mac, from: otherMac)
    }

    /// Keeps the present state in two new folders.
    func save(root otherRoot: URL, mac otherMac: URL) throws {
        for (folder, other) in [(root, otherRoot), (mac, otherMac)] {
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            try Self.fill(other, from: folder)
        }
    }

    private static func fill(_ folder: URL, from other: URL) throws {
        for name in try names(folder) { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        for name in try names(other) {
            try FileManager.default.copyItem(at: other.appendingPathComponent(name),
                                             to: folder.appendingPathComponent(name))
        }
    }

    /// Not what macOS keeps for itself on a real disk.
    private static func names(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { ![".fseventsd", ".Spotlight-V100", ".Trashes", ".TemporaryItems"].contains($0) }.sorted()
    }

    // MARK: Runs

    func update(_ installer: FirmwareInstaller) throws {
        _ = try installer.update(package: rig.package, zip: rig.zip, release: rig.release, themes: [],
                                 keepsDefaults: true)
    }

    func add(_ installer: FirmwareInstaller) throws {
        _ = try installer.add(package: rig.otherPackage, zip: rig.otherZip, sourceID: "rockpod",
                              packageSHA256: FirmwareRig.otherHash)
    }

    /// Runs `body` to its end and notes its steps.
    func record(_ body: (FirmwareInstaller) throws -> Void) throws {
        steps = []
        written = [:]
        func noteWritten() throws {
            guard case .write(let path) = steps.last else { return }
            written[steps.count - 1] = try Data(contentsOf: root.appendingPathComponent(path))
        }
        try body(installer {
            try noteWritten()
            self.steps.append($0)
        })
        try noteWritten()
    }

    /// Runs `body` with step `n` of `reference` going wrong, and connects the
    /// iPod again. Gives the error the run ended with.
    func cut(at n: Int, _ how: FirmwareCut, like reference: FirmwareCutBench,
             _ body: (FirmwareInstaller) throws -> Void) throws -> Error? {
        steps = []
        var problem: Error?
        let failure = DeviceFileIOError(operation: "Test", path: "", code: EIO)
        let installer = installer { step in
            if self.volume.isGone { throw failure }
            self.steps.append(step)
            guard self.steps.count == n + 1 else { return }
            do {
                if how.isMade { try self.make(step, writing: reference.written[n]) }
                if how.isPulled {
                    if case .write(let path) = step { try self.leaveHalf(path, of: reference.written[n], how, n) }
                    self.volume.isGone = true
                    try self.unplug()
                }
            } catch {
                problem = error
            }
            throw failure
        }
        var ended: Error?
        do { try body(installer) } catch { ended = error }
        if volume.isGone {
            try plugIn()
            volume.isGone = false
        }
        if let problem { throw problem }
        return ended
    }

    /// What the installer was about to do.
    private func make(_ step: FirmwareStep, writing data: Data?) throws {
        func url(_ path: String) -> URL { root.appendingPathComponent(path) }
        switch step {
        case .makeFolder(let path): try DeviceFileIO.makeFolder(url(path))
        case .write(let path):
            guard let data else { throw CocoaError(.fileNoSuchFile) }
            try DeviceFileIO.writeFile(url(path), modified: nil) { try $0(data) }
        case let .rename(from, to), let .undoRename(from, to): try DeviceFileIO.renameFolder(url(from), to: url(to))
        case .remove(let path): try FileManager.default.removeItem(at: url(path))
        case .flush: try volume.flush()
        case .remount: try volume.remount()
        }
    }

    /// Half of a file, in every second step with its full size and nothing in
    /// the other half, and half of a temporary file beside it.
    private func leaveHalf(_ path: String, of data: Data?, _ how: FirmwareCut, _ n: Int) throws {
        guard let data else { throw CocoaError(.fileNoSuchFile) }
        let half = data.prefix(data.count / 2)
        let file = root.appendingPathComponent(path)
        if how == .pulled {
            try (n % 2 == 0 ? half : half + Data(count: data.count - half.count)).write(to: file)
        }
        // Nothing but the unfinished folder ever has one.
        if path.hasPrefix(".rockbox-cd-new/") { try half.write(to: DeviceFileIO.tempURL(for: file)) }
    }

    private func installer(_ willDo: @escaping (FirmwareStep) throws -> Void) -> FirmwareInstaller {
        /// A run is on the thread that asked for it, so nothing is shared.
        final class Hook: @unchecked Sendable {
            let run: (FirmwareStep) throws -> Void
            init(_ run: @escaping (FirmwareStep) throws -> Void) { self.run = run }
        }
        let hook = Hook(willDo)
        return FirmwareInstaller(volume: volume, copies: copies, packages: packages, records: records,
                                 target: "ipodvideo", deviceName: "IPOD", token: FirmwareRunToken(),
                                 willDo: { try hook.run($0) }, progress: { _, _ in }, freeOnMac: { _ in nil })
    }

    // MARK: What is offered

    func situation() throws -> FirmwareSituation {
        .decide(try FirmwareSituation.look(volumeRoot: root), record: records.record(volumeUUID: volume.uuid))
    }

    /// Every button, best first: one for each folder to choose, and for each
    /// copy that has a firmware in it. A copy of a live folder without one is
    /// refused, whoever offers it.
    func buttons() throws -> [Button] {
        try situation().offers.flatMap { offer -> [Button] in
            switch offer {
            case .removeUnfinished, .finishRemoving: return [.removeUnfinished]
            case .startAgain: return [.startAgain]
            case .tryAgain: return [.tryAgain]
            case .putBackAgain(let copy): return copyButtons().filter { $0 == .putBack(copy: copy) }
            case .finish(let name), .putBack(let name): return [.switchTo(name)]
            case .choose(let names): return names.map(Button.switchTo)
            case .putBackCopy: return copyButtons()
            }
        }
    }

    /// Also in the Firmware section, whatever is on the iPod.
    func copyButtons() -> [Button] {
        copies.copies(volumeUUID: volume.uuid).filter { !$0.info.imageSHA256.isEmpty }
            .map { .putBack(copy: $0.info.folderName) }
    }

    func press(_ button: Button) throws {
        let installer = installer { _ in }
        switch button {
        case .removeUnfinished: try installer.removeUnfinished()
        case .startAgain: try update(installer)
        case .tryAgain: try add(installer)
        case .switchTo(let name):
            do {
                _ = try installer.switchTo(folderName: name)
            } catch FirmwareInstallError.unproven {
                _ = try installer.switchTo(folderName: name, acceptsUnproven: true) // the owner says yes
            }
        case .putBack(let name):
            guard let copy = copies.copies(volumeUUID: volume.uuid).first(where: { $0.info.folderName == name })
            else { throw CocoaError(.fileNoSuchFile) }
            let live = FirmwareInstallFinder.installs(volumeRoot: root).first(where: \.isLive)
            guard case .putBackBeside = FirmwareJob.puttingBack(copy, live: live) else {
                _ = try installer.putBack(copy, acceptsDamagedLive: false)
                return
            }
            let added = try installer.putBackBeside(copy).folderName
            try self.installer { _ in }.prepareSwitch(folderName: added, isFirmwareRunning: true)
            _ = try self.installer { _ in }.finishSwitch(folderName: added)
        }
    }

    // MARK: Looking

    /// Path to hash, or to "folder".
    typealias Contents = [String: String]

    static func contents(_ folder: URL) throws -> Contents {
        let tree = try FirmwareTree.read(folder: folder).hashed(folder: folder, checkpoint: {})
        return Dictionary(uniqueKeysWithValues: tree.files.map { ($0.path, $0.sha256 ?? "") }
                          + tree.folders.map { ($0, "folder") })
    }

    /// The firmware folders by name, but for the owner's own backup.
    func folders() throws -> [String: Contents] {
        let names = try Self.names(root).filter { $0.hasPrefix(".rockbox") && $0 != ".rockbox_backup" }
        return Dictionary(uniqueKeysWithValues: try names.map {
            ($0, try Self.contents(root.appendingPathComponent($0)))
        })
    }

    /// Everything else, with the dates of its files.
    func outside() throws -> [String: String] {
        try dated { !$0.hasPrefix(".rockbox") || $0 == ".rockbox_backup" }
    }

    /// The live folder and the parked ones, with the dates of their files.
    func installs() throws -> [String: String] {
        try dated { FirmwareFolderName($0).map { $0 == .live || $0.isParked } ?? false }
    }

    private func dated(_ isWanted: (String) -> Bool) throws -> [String: String] {
        var result: [String: String] = [:]
        for name in try Self.names(root) where isWanted(name) {
            let folder = root.appendingPathComponent(name)
            let tree = try FirmwareTree.read(folder: folder).hashed(folder: folder, checkpoint: {})
            result[name] = "folder"
            for folder in tree.folders { result[name + "/" + folder] = "folder" }
            for file in tree.files {
                result[name + "/" + file.path] = "\(file.sha256 ?? "") \(Int(file.modified.timeIntervalSince1970))"
            }
        }
        return result
    }
}
