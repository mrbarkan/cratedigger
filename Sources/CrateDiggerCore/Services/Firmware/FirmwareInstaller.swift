import CryptoKit
import Foundation

/// The only code that writes, renames or removes firmware folders on an iPod
/// (rule F1 of the firmware design), always because the owner pressed for it.
///
/// A new firmware folder is built beside the live one, read back from the disk
/// after a new mount, and only then takes its place with two renames. The live
/// folder is copied to the Mac before and stays whole under another name, and
/// nothing is ever written into it. So up to the renames an error, a stop or a
/// pulled cable leaves the iPod with the firmware it had, and at worst a folder
/// of ours beside it, which `FirmwareSituation` finds.
///
/// One installer and one token make one run. The calls block until the run is
/// over, and one into an iPod that hangs may never return: use a thread of its
/// own. After any error but `FirmwareInstallError.withoutFirmware` and
/// `.unconfirmed` the firmware on the iPod has not changed.
public final class FirmwareInstaller: Sendable {
    /// Room to leave on the iPod beside the new folder.
    static let marginOnTheIPod: Int64 = 50_000_000
    /// Room to leave on the Mac beside a copy.
    static let marginOnTheMac: Int64 = 500_000_000
    /// Says of which copy an unfinished `-new` is, so that the next run can go
    /// on with it. It goes before the folder is given another name.
    static let marker = "cratedigger-copy.txt"

    private let volume: any FirmwareVolume
    private let copies: FirmwareCopyStore
    private let packages: FirmwarePackageStore
    private let records: FirmwareRunRecordStore
    private let target: String
    private let deviceName: String
    private let token: FirmwareRunToken
    private let willDo: @Sendable (FirmwareStep) throws -> Void
    private let progress: @Sendable (FirmwarePhase, Double?) -> Void
    private let freeOnMac: @Sendable (URL) -> Int64?

    /// `target` is the iPod's model as `rockbox-info.txt` names it. `willDo`
    /// is told of every change on the iPod before it is made, and stops the
    /// run by throwing.
    public convenience init(volume: any FirmwareVolume, copies: FirmwareCopyStore, packages: FirmwarePackageStore,
                            records: FirmwareRunRecordStore, target: String, deviceName: String,
                            token: FirmwareRunToken,
                            willDo: @escaping @Sendable (FirmwareStep) throws -> Void = { _ in },
                            progress: @escaping @Sendable (FirmwarePhase, Double?) -> Void) {
        self.init(volume: volume, copies: copies, packages: packages, records: records, target: target,
                  deviceName: deviceName, token: token, willDo: willDo, progress: progress,
                  freeOnMac: { $0.volumeFreeBytesNearby })
    }

    /// Tests hand in how much room the Mac has.
    init(volume: any FirmwareVolume, copies: FirmwareCopyStore, packages: FirmwarePackageStore,
         records: FirmwareRunRecordStore, target: String, deviceName: String, token: FirmwareRunToken,
         willDo: @escaping @Sendable (FirmwareStep) throws -> Void,
         progress: @escaping @Sendable (FirmwarePhase, Double?) -> Void,
         freeOnMac: @escaping @Sendable (URL) -> Int64?) {
        self.volume = volume
        self.copies = copies
        self.packages = packages
        self.records = records
        self.target = target
        self.deviceName = deviceName
        self.token = token
        self.willDo = willDo
        self.progress = progress
        self.freeOnMac = freeOnMac
    }

    // MARK: - What the owner can press

    /// Lays a newer build of the live firmware over everything the owner has.
    /// Also Start Again: what an unfinished run left is removed first.
    /// `package` and `themes` are checked already; `keepsDefaults` keeps the
    /// old value of settings whose default changed.
    public func update(package: FirmwarePackage, zip: FirmwareZip, release: FirmwareRelease,
                       themes: [FirmwareTheme], keepsDefaults: Bool) throws -> FirmwareRunReport {
        let iPod = try lookAtTheIPod()
        guard let live = iPod.live else { throw FirmwareInstallError.noFirmware(device: deviceName) }
        guard live.hasImage else { throw FirmwareFolderProblem.noImage }
        guard live.install.sourceID == release.sourceID else { throw FirmwareInstallError.otherFirmware }
        let changed = FirmwareCatalogue.source(id: release.sourceID)?.changedDefaults ?? []
        let defaults = keepsDefaults ? changed : []

        func plan(_ old: FirmwareTree, in folder: URL) throws -> FirmwareInstallPlan {
            let configs = try FirmwareInstallPlan.filesToRead(in: old).map { path in
                (path, try Data(contentsOf: folder.appendingPathComponent(path)))
            }
            return try .update(old: old, package: package, themes: themes,
                               configs: Dictionary(configs) { first, _ in first }, defaults: defaults)
        }
        enter(.backingUp)
        try removeLeftovers(besidesALiveOne: true)
        // First from the live folder itself, so that what cannot work is said
        // before a minute of copying.
        let liveFolder = try at(.live, under: try volume.root()).url
        let planned = try plan(try list(liveFolder), in: liveFolder)
        try needRoomOnTheIPod(sizes: planned.items.map(\.size), folders: planned.folders.count)

        return try startingOverOnce {
            let saved = try backUp(live)
            let supplies = Supplies(copy: saved, package: package, zip: zip, themes: themes)
            let plan = try plan(saved.info.tree, in: saved.firmwareFolder)
            let brought = try supplies.brought(by: plan)
            let receipt = FirmwareReceipt(
                installID: UUID(), sourceID: release.sourceID, build: package.build.version,
                packageSHA256: release.sha256?.lowercased(), imageSHA256: imageHash(of: brought),
                builtFrom: live.install.receipt?.installID,
                builtFromImageSHA256: live.install.receipt == nil ? live.imageSHA256 : nil, files: brought)
            try build(plan, from: supplies, receipt: receipt, goesOn: false)
            return try swap(.update, incoming: .ready, with: live, saved: saved, in: iPod, notes: plan.notes)
        }
    }

    /// Go Back, Switch To, Finish and Put Back: a folder that is on the iPod
    /// already goes live. It is read whole first; what is live is copied to
    /// the Mac and parked.
    public func switchTo(folderName: String) throws -> FirmwareRunReport {
        let iPod = try lookAtTheIPod()
        guard let name = FirmwareFolderName(folderName), name.isParked || name == .ready,
              let incoming = iPod.folder(name) else { throw FirmwareInstallError.notAnInstall(folderName) }
        if let live = iPod.live, live.starts {
            guard name != .ready else { throw FirmwareInstallError.outdated(device: deviceName) }
            guard live.isSameFirmware(sourceID: incoming.install.sourceID, imageSHA256: incoming.imageSHA256)
            else { throw FirmwareInstallError.otherFirmware }
        }

        enter(.checking)
        let place = try at(name, under: try volume.root())
        let copyAtParking = copies.copies(volumeUUID: volume.uuid).first {
            $0.info.parkedAs == incoming.name.name && $0.install == incoming.id
        }
        let check = try FirmwareFolderCheck.check(folder: place.url, target: target, copy: copyAtParking,
                                                  checkpoint: token.checkpoint)
        var notes: [String] = []
        if !check.isProven {
            notes.append("\(name.name) was not made by CrateDigger. It looks complete, but that cannot be proven.")
        }
        if !check.changedPackageFiles.isEmpty {
            notes.append("Changed since CrateDigger installed them: \(FirmwareTree.named(check.changedPackageFiles)).")
        }

        return try startingOverOnce {
            let saved = try iPod.live.map(backUp)
            // Once this folder is parked again, it must not be scanned for music.
            let marker = try at(name, FirmwareInstallPlan.ignoreMarker, under: try volume.root())
            if try !DeviceFileIO.isThere(marker.url) { try writeFile(marker, Data()) }
            return try swap(.switchTo, incoming: name, with: iPod.live, saved: saved, in: iPod, notes: notes)
        }
    }

    /// Writes a copy from the Mac to the iPod and makes it live. When the live
    /// folder cannot be read whole this throws `FirmwareTreeError.unreadable`
    /// with the files, unless `acceptsDamagedLive`: then it is parked as it is.
    /// Without a firmware that starts, a run that was cut off is gone on with.
    public func putBack(_ copy: FirmwareCopy, acceptsDamagedLive: Bool) throws -> FirmwareRunReport {
        let iPod = try lookAtTheIPod()
        let live = iPod.live
        let starts = live?.starts == true
        if let live, starts, !live.isSameFirmware(sourceID: copy.info.sourceID, imageSHA256: copy.info.imageSHA256) {
            throw FirmwareInstallError.otherFirmware
        }
        enter(.backingUp)
        try check(copy)
        let plan = FirmwareInstallPlan.copy(copy.info.tree)
        try removeLeftovers(besidesALiveOne: starts)

        return try startingOverOnce {
            var saved: FirmwareCopy?
            do {
                saved = try live.map(backUp)
            } catch FirmwareTreeError.unreadable where acceptsDamagedLive {
                AppLog.library.warning("Firmware: the live folder cannot be copied whole and is parked as it is")
            }
            try build(plan, from: Supplies(copy: copy), receipt: receipt(forPuttingBack: copy, over: live),
                      goesOn: !starts)
            return try swap(.putBack, incoming: .ready, with: live, saved: saved, in: iPod, notes: [],
                            inUse: [copy.folder])
        }
    }

    /// Removes a parked folder, after a copy of it was made on the Mac.
    public func remove(folderName: String) throws {
        let iPod = try lookAtTheIPod()
        // Without an image it is no install, and so the owner's own.
        guard let name = FirmwareFolderName(folderName), name.isParked,
              let folder = iPod.folder(name), folder.hasImage else {
            throw FirmwareInstallError.notAnInstall(folderName)
        }
        // Else it could be the one that has to be put back.
        guard iPod.live?.starts == true else { throw FirmwareInstallError.noFirmware(device: deviceName) }

        let saved = try startingOverOnce { try backUp(folder) }
        enter(.preparing)
        try discard(name, under: try volume.root())
        tidyTheMac(stillThere: iPod.folders.filter { $0.name != name }, inUse: [saved.folder])
    }

    /// Removes `-new`, `-ready` and `-trash`. Without a firmware that starts
    /// only `-trash`: the others may be what is needed to get one.
    public func removeUnfinished() throws {
        let iPod = try lookAtTheIPod()
        enter(.preparing)
        try removeLeftovers(besidesALiveOne: iPod.live?.starts == true)
    }

    // MARK: - What is on the iPod

    /// One firmware folder as the run found it.
    private struct Folder {
        let name: FirmwareFolderName
        let install: FirmwareInstall
        /// Of its `rockbox.ipod`: empty when it has none, as in a copy's
        /// `copy.json`, and nil when it cannot be read.
        let imageSHA256: String?

        var hasImage: Bool { imageSHA256 != "" }
        /// The iPod can load it. One that cannot be read is as good as none.
        var starts: Bool { imageSHA256.map { !$0.isEmpty } ?? false }
        var id: FirmwareCopy.Install? {
            imageSHA256.map { FirmwareCopy.Install(installID: install.receipt?.installID, imageSHA256: $0) }
        }

        /// Two builds of one known source, or the very same build of an unknown one.
        func isSameFirmware(sourceID: String?, imageSHA256 image: String?) -> Bool {
            if let sourceID, sourceID == install.sourceID { return true }
            return starts && image == imageSHA256
        }
    }

    private struct OnTheIPod {
        /// Not `-new` and `-trash`, which are never an install.
        let folders: [Folder]
        /// From the disk check.
        let notes: [String]

        var live: Folder? { folder(.live) }
        func folder(_ name: FirmwareFolderName) -> Folder? { folders.first { $0.name == name } }
    }

    /// Begins every run: the disk has no fault, and what is on it. A folder is
    /// neither written nor removed on a faulty disk, where two files can share
    /// one place and the owner's music would go with ours.
    private func lookAtTheIPod() throws -> OnTheIPod {
        enter(.checkingDisk)
        try token.checkpoint()
        var notes: [String] = []
        switch try volume.checkDisk() {
        case .clean:
            break
        case .harmless(let findings):
            AppLog.library.info("Firmware: harmless disk faults: \(findings.joined(separator: "; "), privacy: .private)")
            notes.append("The disk of \(deviceName) has small faults that a pulled cable leaves. "
                         + "Repair them with First Aid in Disk Utility when you have time.")
        case .faulty(let findings):
            AppLog.library.error("Firmware: faulty disk: \(findings, privacy: .private)")
            throw FirmwareInstallError.diskFault(device: deviceName)
        }

        // The check has long to be silent; what follows answers for each file.
        token.enter(.backingUp)
        let root = try volume.root()
        var folders: [Folder] = []
        for entry in try FileManager.default.contentsOfDirectory(atPath: root.path) {
            try token.checkpoint()
            guard let name = FirmwareFolderName(entry), name != .new, name != .trash,
                  let install = FirmwareInstallFinder.describe(folderNamed: entry, volumeRoot: root) else { continue }
            let image = try at(name, FirmwareTree.image, under: root).url
            let hash = try DeviceFileIO.isThere(image)
                ? install.receipt?.imageSHA256.lowercased() ?? (try? DeviceFileIO.sha256(of: image)) : ""
            folders.append(Folder(name: name, install: install, imageSHA256: hash))
        }
        return OnTheIPod(folders: folders, notes: notes)
    }

    private func list(_ folder: URL) throws -> FirmwareTree {
        try FirmwareTree.read(folder: folder, isCancelled: { (try? token.checkpoint()) == nil })
    }

    // MARK: - Step 1: the copy on the Mac

    /// Runs `run`, and once more from its beginning when the live folder
    /// changed under it: the copy is no longer what is there.
    private func startingOverOnce<T>(_ run: () throws -> T) throws -> T {
        do {
            return try run()
        } catch FirmwareCopyError.changed {
            AppLog.library.info("Firmware: the live folder changed during the run, starting over once")
            return try run()
        }
    }

    /// A proven copy of one folder. Names every file that cannot be read.
    private func backUp(_ folder: Folder) throws -> FirmwareCopy {
        enter(.backingUp, 0)
        let url = try at(folder.name, under: try volume.root()).url
        let listed = try list(url)
        if let free = freeOnMac(copies.root), free < listed.bytes + Self.marginOnTheMac {
            throw FirmwareInstallError.noRoomOnMac(missing: listed.bytes + Self.marginOnTheMac - free)
        }
        let build = folder.install.firmware.build
        let about = FirmwareCopy.About(
            volumeUUID: volume.uuid, deviceName: deviceName, title: folder.install.title,
            sourceID: folder.install.sourceID, build: build?.version, buildDay: build?.buildDay,
            installID: folder.install.receipt?.installID)
        do {
            return try copies.makeCopy(of: url, about: about,
                                       progress: { report(.backingUp, done: $0, of: $1) }, checkpoint: token.checkpoint)
        } catch let error as DeviceFileIOError where error.code == ENOENT {
            // A file went between the listing and its turn. When the iPod went
            // itself, the next run says so.
            throw FirmwareCopyError.changed(device: deviceName)
        } catch let error where !(error is CancellationError || error is FirmwareCopyError) {
            // Is it the iPod that cannot be read? This names every such file.
            _ = try volume.root()
            _ = try list(url).hashed(folder: url, checkpoint: token.checkpoint)
            throw error
        }
    }

    // MARK: - Steps 2 and 3: a new folder, built and read back

    /// Where the bytes of a new folder come from, all of it on the Mac.
    private struct Supplies {
        let copy: FirmwareCopy
        let package: FirmwarePackage?
        let zip: FirmwareZip?
        let themes: [FirmwareTheme]
        /// The copy's files by the exact bytes of their names.
        private let listed: [Data: FirmwareTree.File]

        init(copy: FirmwareCopy, package: FirmwarePackage? = nil, zip: FirmwareZip? = nil,
             themes: [FirmwareTheme] = []) {
            self.copy = copy
            self.package = package
            self.zip = zip
            self.themes = themes
            listed = Dictionary(copy.info.tree.files.map { (Data($0.path.utf8), $0) }) { first, _ in first }
        }

        func file(_ path: String) throws -> FirmwareTree.File {
            guard let file = listed[Data(path.utf8)] else { throw FirmwareInstallError.copyDamaged([path]) }
            return file
        }

        /// nil for a file of the copy, which is too large to hold in memory.
        func contents(of origin: FirmwareInstallPlan.Origin) throws -> Data? {
            switch origin {
            case .old: return nil
            case .text(let data): return data
            case let .theme(theme, file): return try themes[theme].zip.contents(of: themes[theme].files[file].entry)
            case .package(let index):
                guard let package, let zip else { throw FirmwarePackageError.notFirmware }
                return try zip.contents(of: package.files[index].entry)
            }
        }

        func hash(of item: FirmwareInstallPlan.Item) throws -> String? {
            if case .old(let path) = item.origin { return try file(path).sha256 }
            return try contents(of: item.origin).map { SHA256.hash(data: $0).hexString }
        }

        /// What the package and the themes bring, for the receipt.
        func brought(by plan: FirmwareInstallPlan) throws -> [FirmwareReceipt.File] {
            try plan.items.compactMap { item in
                switch item.origin {
                case .old, .text: return nil
                case .package, .theme:
                    return FirmwareReceipt.File(path: item.path, size: Int(item.size),
                                                sha256: try hash(of: item) ?? "")
                }
            }
        }
    }

    private func imageHash(of files: [FirmwareReceipt.File]) -> String {
        files.first { FirmwareTree.key($0.path) == FirmwareTree.image }?.sha256 ?? ""
    }

    /// The copy is as it was made, and is a firmware this iPod can start.
    private func check(_ copy: FirmwareCopy) throws {
        do {
            _ = try FirmwareFolderCheck.check(folder: copy.firmwareFolder, target: target, copy: copy,
                                              checkpoint: token.checkpoint)
        } catch FirmwareFolderProblem.differsFromCopy(let paths) {
            throw FirmwareInstallError.copyDamaged(paths)
        } catch FirmwareFolderProblem.unreadable(let paths) {
            throw FirmwareInstallError.copyDamaged(paths)
        } catch let problem as FirmwareFolderProblem {
            if case .otherModel = problem { throw problem }
            throw FirmwareInstallError.copyCannotStart
        }
    }

    /// The copy's own receipt with a new install ID, or the little that is
    /// known: an install of ours is never without an ID.
    private func receipt(forPuttingBack copy: FirmwareCopy, over live: Folder?) -> FirmwareReceipt {
        let old = FirmwareReceipt.read(inFolder: copy.firmwareFolder) { copy.info.imageSHA256 }
        let compared = copy.info.tree.files.filter { FirmwareUpdateCheck.isCompared($0.path) }.map {
            FirmwareReceipt.File(path: $0.path, size: Int($0.size), sha256: $0.sha256 ?? "")
        }
        return FirmwareReceipt(
            installID: UUID(), sourceID: old == nil ? copy.info.sourceID : old?.sourceID,
            build: old?.build ?? copy.info.build, packageSHA256: old?.packageSHA256,
            imageSHA256: copy.info.imageSHA256, builtFrom: live?.install.receipt?.installID,
            builtFromImageSHA256: live?.install.receipt == nil ? live?.imageSHA256 : nil,
            files: old?.files ?? compared)
    }

    /// Writes `-new`, reads all of it back from the disk after a new mount, and
    /// only when it is exactly what was planned calls it `-ready`.
    ///
    /// `goesOn`: there is no firmware that starts, so the iPod is in Apple's
    /// disk mode, which may stop answering. Then what an earlier run wrote of
    /// the same copy stays, and what reads back wrong is written once more.
    private func build(_ plan: FirmwareInstallPlan, from supplies: Supplies, receipt: FirmwareReceipt,
                       goesOn: Bool) throws {
        enter(.preparing, 0)
        // `database.ignore` first, so that the player never scans half a folder
        // for music. The receipt and `rockbox.ipod` last: without those it is
        // no install.
        func isKey(_ key: String) -> (FirmwareInstallPlan.Item) -> Bool { { FirmwareTree.key($0.path) == key } }
        let receiptData = try JSONEncoder().encode(receipt)
        let last = [FirmwareInstallPlan.Item(path: FirmwareReceipt.fileName, size: Int64(receiptData.count),
                                             origin: .text(receiptData))] + plan.items.filter(isKey(FirmwareTree.image))
        let first = plan.items.filter(isKey(FirmwareInstallPlan.ignoreMarker))
        let ends = Set((first + last).map { FirmwareTree.key($0.path) })
        let items = first + plan.items.filter { !ends.contains(FirmwareTree.key($0.path)) } + last
        let expected = FirmwareTree(files: try items.map { item in
            try token.checkpoint()
            return FirmwareTree.File(path: item.path, size: item.size, modified: Date(),
                                     sha256: try supplies.hash(of: item))
        }, folders: plan.folders)

        var root = try volume.root()
        // A name the iPod cannot keep is said before anything is written.
        for path in plan.folders + items.map(\.path) { _ = try at(.new, path, under: root) }

        let begun = goesOn ? try unfinishedFolder(of: supplies.copy, under: root) : nil
        if begun == nil {
            try removeLeftovers([.trash, .new] + (goesOn ? [] : [.ready]))
        }
        let written = try goOn(with: begun, items: items, under: root)
        let missing = items.filter { !written.contains(FirmwareTree.key($0.path)) }
        try needRoomOnTheIPod(sizes: missing.map(\.size), folders: plan.folders.count)

        if begun == nil {
            try makeFolder(try at(.new, under: root))
            if goesOn { try writeFile(try at(.new, Self.marker, under: root), Data(supplies.copy.info.folderName.utf8)) }
        }
        var done: Int64 = 0
        let total = missing.reduce(0) { $0 + $1.size }
        func write(_ item: FirmwareInstallPlan.Item) throws {
            try self.write(item, from: supplies, under: root) {
                done += $0
                self.report(.preparing, done: done, of: total)
            }
        }
        for item in missing.filter(isKey(FirmwareInstallPlan.ignoreMarker)) { try write(item) }
        for folder in plan.folders {
            let place = try at(.new, folder, under: root)
            if try begun == nil || !DeviceFileIO.isThere(place.url) { try makeFolder(place) }
        }
        for item in missing where !isKey(FirmwareInstallPlan.ignoreMarker)(item) { try write(item) }

        var wrong = try differencesOnTheDisk(from: expected)
        root = try volume.root()
        if goesOn, !wrong.isEmpty {
            let again = Set(wrong.map(FirmwareTree.key))
            for path in wrong {
                let place = try at(.new, path, under: root)
                if FirmwareInstallFinder.type(place.url) == .typeRegular { try removeFile(place) }
            }
            for item in items where again.contains(FirmwareTree.key(item.path)) { try write(item) }
            wrong = try differencesOnTheDisk(from: expected)
            root = try volume.root()
        }
        // Without its marker the next run begins anew, rather than going on
        // with a folder that will not come right.
        if goesOn { try removeFile(try at(.new, Self.marker, under: root)) }
        guard wrong.isEmpty else {
            AppLog.library.error("Firmware: \(wrong.count) files read back wrong: \(FirmwareTree.named(wrong), privacy: .private)")
            throw FirmwareInstallError.writtenWrongly
        }
        // An older `-ready` was the only other hope until now.
        if goesOn { try removeLeftovers([.trash, .ready]) }
        try renameFolder(.new, to: .ready, under: root)
    }

    /// What is in `-new`, when it was begun from this very copy.
    private func unfinishedFolder(of copy: FirmwareCopy, under root: URL) throws -> FirmwareTree? {
        let marker = try at(.new, Self.marker, under: root).url
        guard let begun = DeviceFirmwareProbe.readCapped(marker, cap: 4096, fileManager: .default),
              begun == Data(copy.info.folderName.utf8) else { return nil }
        return try list(try at(.new, under: root).url)
    }

    /// Keeps the files of an unfinished folder that have the planned size, and
    /// removes the others. Gives the keys of those kept. The receipt is another
    /// one in each run, and with `rockbox.ipod` always written last.
    private func goOn(with begun: FirmwareTree?, items: [FirmwareInstallPlan.Item], under root: URL) throws -> Set<String> {
        let ends = [FirmwareReceipt.fileName, FirmwareTree.image]
        let planned = Dictionary(items.map { (FirmwareTree.key($0.path), $0.size) }) { first, _ in first }
        var kept: Set<String> = []
        for file in begun?.files ?? [] where FirmwareTree.key(file.path) != Self.marker {
            let key = FirmwareTree.key(file.path)
            if planned[key] == file.size, !ends.contains(key) {
                kept.insert(key)
            } else {
                try removeFile(try at(.new, file.path, under: root))
            }
        }
        return kept
    }

    /// One file of the new folder. The owner's files keep their dates;
    /// `rockbox.ipod` always gets a new one, by which the player notices that
    /// it was replaced.
    private func write(_ item: FirmwareInstallPlan.Item, from supplies: Supplies, under root: URL,
                       wrote: @escaping (Int64) -> Void) throws {
        let place = try at(.new, item.path, under: root)
        guard case .old(let path) = item.origin else {
            return try writeFile(place, try supplies.contents(of: item.origin) ?? Data(), wrote: wrote)
        }
        let file = try supplies.file(path)
        let isImage = FirmwareTree.key(item.path) == FirmwareTree.image
        var hash = ""
        try writeFile(place, modified: isImage ? nil : file.modified) { write in
            hash = try FirmwareTree.readFile(supplies.copy.firmwareFolder.appendingPathComponent(path),
                                             checkpoint: token.checkpoint) {
                try write($0)
                wrote(Int64($0.count))
            }.sha256
        }
        guard hash == file.sha256 else { throw FirmwareInstallError.copyDamaged([path]) }
    }

    /// Reads all of `-new` after a new mount, so from the iPod's disk and not
    /// from the Mac's memory. Paths that are missing, extra or different.
    private func differencesOnTheDisk(from expected: FirmwareTree) throws -> [String] {
        enter(.checking, 0)
        try flushDisk()
        try announce(.remount)
        try volume.remount()
        try token.checkpoint()
        let folder = try at(.new, under: try volume.root()).url
        do {
            var done: Int64 = 0
            let found = try list(folder).hashed(folder: folder, checkpoint: token.checkpoint) { _, piece in
                done += Int64(piece.count)
                report(.checking, done: done, of: expected.bytes)
            }
            return found.ignoring(besides: expected) { $0 == Self.marker }.differences(from: expected)
        } catch FirmwareTreeError.unreadable(let paths) {
            _ = try volume.root() // or it is the iPod that went
            return paths
        }
    }

    // MARK: - Step 4: the swap

    /// Parks the live folder and makes `incoming` live. Everything that can
    /// fail comes before `makeLive`, and after it the iPod is left alone.
    private func swap(_ kind: FirmwareRunRecord.Kind, incoming: FirmwareFolderName, with live: Folder?,
                      saved: FirmwareCopy?, in iPod: OnTheIPod, notes: [String],
                      inUse: [URL] = []) throws -> FirmwareRunReport {
        enter(.switching)
        try flushDisk()
        let root = try volume.root()
        guard let install = FirmwareInstallFinder.describe(folderNamed: incoming.name, volumeRoot: root) else {
            throw FirmwareInstallError.notAnInstall(incoming.name)
        }
        let liveFolder = try at(.live, under: root).url
        if let saved {
            guard saved.info.tree.hasSameListing(as: try list(liveFolder)) else {
                throw FirmwareCopyError.changed(device: deviceName)
            }
        } else if live == nil, try DeviceFileIO.isThere(liveFolder) {
            throw FirmwareCopyError.changed(device: deviceName)
        }
        let parkedAs = try live.map { try freeName(for: $0.install, under: root) }
        let record = FirmwareRunRecord(volumeUUID: volume.uuid, startedAt: Date(), kind: kind,
                                       goesLive: incoming.name, livesOnAs: parkedAs?.name)

        try makeLive(incoming, parking: parkedAs, record: record, under: root)
        AppLog.library.info("Firmware: \(kind.rawValue, privacy: .public) done")

        if let saved, let parkedAs {
            do {
                try copies.note(saved, parkedAs: parkedAs.name)
            } catch {
                AppLog.library.warning("Firmware: the copy was not marked: \(error.localizedDescription, privacy: .private)")
            }
        }
        if let saved {
            // What was parked or live before is still there, and `-ready` was
            // the one that has just gone live.
            var stillThere = iPod.folders.filter { $0.name != .ready }
            if incoming == .ready {
                stillThere.append(Folder(name: .live, install: install, imageSHA256: install.receipt?.imageSHA256))
            }
            tidyTheMac(stillThere: stillThere, inUse: inUse + [saved.folder])
        }
        return FirmwareRunReport(
            parkedAs: parkedAs?.name, liveTitle: install.title, liveBuild: FirmwareText.buildText(install) ?? "",
            notes: notes + iPod.notes, wasWithoutLive: live?.starts != true,
            removable: olderInstalls(than: live, in: iPod, besides: incoming))
    }

    /// The two renames, with a flush after each and nothing else between them.
    /// A stop waits until they are done. The record is open from before the
    /// first until the iPod has confirmed the second.
    private func makeLive(_ incoming: FirmwareFolderName, parking parkedAs: FirmwareFolderName?,
                          record: FirmwareRunRecord, under root: URL) throws {
        guard token.beginSwitching() else { throw CancellationError() }
        defer { token.endSwitching() }
        do {
            try records.save(record)
        } catch {
            throw FirmwareInstallError.noRecord(error.localizedDescription)
        }
        do {
            if let parkedAs {
                try renameFolder(.live, to: parkedAs, under: root)
                try flushDisk()
            }
            try renameFolder(incoming, to: .live, under: root)
        } catch {
            guard let parkedAs else {
                // Without a live folder before, nothing was taken away, and
                // the record goes on saying what was meant. But a rename can
                // report an error and be made all the same.
                guard let live = try? at(.live, under: volume.root()).url,
                      (try? DeviceFileIO.isThere(live)) == false
                else { throw FirmwareInstallError.unconfirmed(device: deviceName) }
                throw error
            }
            try undo(parkedAs)
            throw error
        }
        do {
            try flushDisk()
        } catch {
            throw FirmwareInstallError.unconfirmed(device: deviceName)
        }
        records.close(volumeUUID: volume.uuid)
    }

    /// After a rename that failed: the old folder gets its name back, and the
    /// record is closed. When that cannot be done the record stays open.
    private func undo(_ parkedAs: FirmwareFolderName) throws {
        let unconfirmed = FirmwareInstallError.unconfirmed(device: deviceName)
        guard let root = try? volume.root(), let live = try? at(.live, under: root).url,
              let parked = try? at(parkedAs, under: root).url,
              let isLiveThere = try? DeviceFileIO.isThere(live), let isParkedThere = try? DeviceFileIO.isThere(parked)
        else { throw unconfirmed }

        // A rename can report an error and be made all the same: with both
        // there, the second one was.
        if isLiveThere, isParkedThere { throw unconfirmed }
        if !isLiveThere {
            do {
                try announce(.undoRename(from: parkedAs.name, to: FirmwareFolderName.live.name))
                try DeviceFileIO.renameFolder(parked, to: live)
            } catch {
                AppLog.library.error("Firmware: the first rename was not undone: \(error.localizedDescription, privacy: .private)")
                throw FirmwareInstallError.withoutFirmware(device: deviceName)
            }
            guard (try? flushDisk()) != nil else { throw unconfirmed }
        }
        records.close(volumeUUID: volume.uuid)
    }

    /// `.rockbox-cd-<source>-<day or version>`, with a number when that is taken.
    private func freeName(for install: FirmwareInstall, under root: URL) throws -> FirmwareFolderName {
        let build = install.firmware.build
        let mark = build?.buildDay?.replacingOccurrences(of: "-", with: "") ?? build?.version.map { version in
            String(version.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }.prefix(20))
        }
        let base = [".rockbox-cd", install.sourceID ?? "unknown", mark].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: "-")
        for number in 1...999 {
            // A version may end in a dot, which FAT would drop.
            guard let name = FirmwareFolderName(number == 1 ? base : "\(base)-\(number)"), name.isParked else { continue }
            if try !DeviceFileIO.isThere(try at(name, under: root).url) { return name }
        }
        throw FirmwareInstallError.unsafeName(base)
    }

    // MARK: - Step 5: afterwards, on the Mac

    /// Installs CrateDigger built, of the source of the one just parked and
    /// from an earlier day.
    private func olderInstalls(than parked: Folder?, in iPod: OnTheIPod, besides incoming: FirmwareFolderName) -> [String] {
        guard let parked, let source = parked.install.sourceID,
              let day = parked.install.firmware.build?.buildDay else { return [] }
        return iPod.folders.filter { folder in
            folder.name.isParked && folder.name != incoming && folder.install.receipt != nil
                && folder.install.sourceID == source
                && folder.install.firmware.build?.buildDay.map { $0 < day } == true
        }.map(\.name.name).sorted()
    }

    /// Removes the copies and downloads that are no longer needed, now that
    /// there is a newer proven copy.
    private func tidyTheMac(stillThere: [Folder], inUse: [URL]) {
        // An install that could not be read may be the one a copy is of.
        guard !stillThere.contains(where: { $0.id == nil }) else { return }
        let removable = FirmwareCopyStore.removable(copies.copies(volumeUUID: volume.uuid),
                                                    stillThere: stillThere.compactMap(\.id), inUse: Set(inUse))
        for copy in removable {
            do {
                try copies.remove(copy)
            } catch {
                AppLog.library.warning("Firmware: an old copy stays: \(error.localizedDescription, privacy: .private)")
            }
        }
        packages.removeUnused(volumeUUID: volume.uuid,
                              installed: Set(stillThere.compactMap(\.install.receipt?.packageSHA256)))
    }

    // MARK: - Room

    private func needRoomOnTheIPod(sizes: [Int64], folders: Int) throws {
        let needed = FirmwareTree.room(sizes: sizes, folders: folders, clusterSize: try volume.clusterSize())
            + Self.marginOnTheIPod
        let free = try volume.freeBytes()
        if free < needed { throw FirmwareInstallError.noRoom(device: deviceName, missing: needed - free) }
    }

    // MARK: - Changes on the iPod, each announced

    /// A place in a firmware folder, and how a step names it.
    private struct Place {
        let folder: FirmwareFolderName
        let url: URL
        let path: String
    }

    /// The only way a path on the iPod is made here: in a firmware folder
    /// directly in the root, by a name FAT can hold.
    private func at(_ folder: FirmwareFolderName, _ inside: String = "", under root: URL) throws -> Place {
        let url = root.appendingPathComponent(folder.name, isDirectory: true)
        guard !inside.isEmpty else { return Place(folder: folder, url: url, path: folder.name) }
        guard FirmwarePackage.isSafePath(inside) else { throw FirmwareInstallError.unsafeName(inside) }
        return Place(folder: folder, url: url.appendingPathComponent(inside), path: folder.name + "/" + inside)
    }

    /// Before each change: a run that was stopped makes no more of them.
    private func announce(_ step: FirmwareStep) throws {
        try token.checkpoint()
        try willDo(step)
    }

    private func makeFolder(_ place: Place) throws {
        try refuseTheLiveOne(place)
        try announce(.makeFolder(place.path))
        let twins = ProvenanceTwins.beforeCreating([place.url])
        try DeviceFileIO.makeFolder(place.url)
        DeviceFileIO.removeProvenanceTwins(twins)
    }

    private func writeFile(_ place: Place, modified: Date?,
                           body: ((Data) throws -> Void) throws -> Void) throws {
        try refuseTheLiveOne(place)
        try announce(.write(place.path))
        let twins = ProvenanceTwins.beforeCreating([place.url])
        try DeviceFileIO.writeFile(place.url, modified: modified, body: body)
        DeviceFileIO.removeProvenanceTwins(twins)
    }

    private func writeFile(_ place: Place, _ data: Data, wrote: (Int64) -> Void = { _ in }) throws {
        try writeFile(place, modified: nil) { write in
            for start in stride(from: data.startIndex, to: data.endIndex, by: 1 << 20) {
                try token.checkpoint()
                let piece = data[start..<min(start + (1 << 20), data.endIndex)]
                try write(piece)
                wrote(Int64(piece.count))
            }
        }
    }

    private func removeFile(_ place: Place) throws {
        try refuseTheLiveOne(place)
        try announce(.remove(place.path))
        try DeviceFileIO.remove(place.url)
    }

    private func renameFolder(_ from: FirmwareFolderName, to: FirmwareFolderName, under root: URL) throws {
        try announce(.rename(from: from.name, to: to.name))
        try DeviceFileIO.renameFolder(try at(from, under: root).url, to: try at(to, under: root).url)
    }

    private func flushDisk() throws {
        try announce(.flush)
        try volume.flush()
    }

    /// What an earlier run may have left.
    private func removeLeftovers(besidesALiveOne: Bool) throws {
        try removeLeftovers(besidesALiveOne ? [.trash, .ready, .new] : [.trash])
    }

    private func removeLeftovers(_ names: [FirmwareFolderName]) throws {
        let root = try volume.root()
        for name in names where try DeviceFileIO.isThere(try at(name, under: root).url) {
            try discard(name, under: root)
        }
    }

    /// Removes a whole folder. It is called `-trash` first, down to the disk,
    /// so that a half-removed one never looks like an install.
    private func discard(_ name: FirmwareFolderName, under root: URL) throws {
        let trash = try at(.trash, under: root)
        if name != .trash {
            if try DeviceFileIO.isThere(trash.url) { try discard(.trash, under: root) }
            try renameFolder(name, to: .trash, under: root)
            try flushDisk()
        }
        try DeviceFileIO.removeTree(trash.url) { url in
            try announce(.remove(trash.path + url.path.dropFirst(trash.url.path.count)))
        }
    }

    /// Nothing is ever written or removed inside the live folder.
    private func refuseTheLiveOne(_ place: Place) throws {
        if place.folder == .live { throw FirmwareInstallError.unsafeName(place.path) }
    }

    // MARK: - Telling the app

    private func enter(_ phase: FirmwarePhase, _ fraction: Double? = nil) {
        AppLog.library.info("Firmware: \(String(describing: phase), privacy: .public)")
        token.enter(phase)
        progress(phase, fraction)
    }

    private func report(_ phase: FirmwarePhase, done: Int64, of total: Int64) {
        progress(phase, total > 0 ? min(Double(done) / Double(total), 1) : nil)
    }
}
