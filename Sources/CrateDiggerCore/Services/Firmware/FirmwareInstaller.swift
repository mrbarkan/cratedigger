import CryptoKit
import Foundation

/// The only code that writes, renames or removes firmware folders on an iPod
/// (rule F1 of the firmware design), always because the owner pressed for it.
///
/// A new firmware folder is built beside the live one, read back from the disk
/// after a new mount, and only then takes its place with two renames, or, when
/// it is another firmware, a name of its own beside it. A live folder that is
/// replaced is copied to the Mac before and stays whole under another name, and
/// nothing is ever written into it. So up to the renames an error, a stop or a
/// pulled cable leaves the iPod with the firmware it had, and at worst a folder
/// of ours beside it, which `FirmwareSituation` finds.
///
/// One installer and one token make one run. The calls block until the run is
/// over, and one into an iPod that hangs may never return: use a thread of its
/// own. After any error but `FirmwareInstallError.withoutFirmware` and
/// `.unconfirmed` the firmware on the iPod has not changed, which
/// `FirmwareText.failure` says.
public final class FirmwareInstaller: Sendable {
    /// Room to leave on the iPod beside the new folder.
    static let marginOnTheIPod: Int64 = 50_000_000
    /// Room to leave on the Mac beside a copy.
    static let marginOnTheMac: Int64 = 500_000_000
    /// How much of the live folder may be read in Apple's disk mode, where a
    /// long read stops the iPod from answering.
    static let limitInDiskMode: Int64 = 20_000_000
    /// Says of which copy an unfinished `-new` is, so that the next run can go
    /// on with it. It goes before the folder is given another name.
    static let marker = "cratedigger-copy.txt"

    /// What the marker in this folder says.
    static func copyBegun(inFolder folder: URL) -> String? {
        DeviceFirmwareProbe.readCapped(folder.appendingPathComponent(marker), cap: 4096, fileManager: .default)
            .flatMap { $0.isEmpty ? nil : String(decoding: $0, as: UTF8.self) }
    }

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
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod()
            let live = try liveThatStarts(on: iPod)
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
                let saved = try backUp(live, in: iPod)
                let supplies = Supplies(copy: saved, package: package, zip: zip, themes: themes)
                let plan = try plan(saved.info.tree, in: saved.firmwareFolder)
                let brought = try supplies.brought(by: plan)
                let receipt = FirmwareReceipt(
                    installID: UUID(), sourceID: release.sourceID, build: package.build.version,
                    packageSHA256: release.sha256?.lowercased(), imageSHA256: imageHash(of: brought),
                    builtFrom: live.install.receipt?.installID,
                    builtFromImageSHA256: live.install.receipt == nil ? live.imageSHA256 : nil, files: brought)
                // If the new one does not start, the way back is in disk mode,
                // where its copy saves reading it.
                let built = try build(plan, from: supplies, receipt: receipt, goesOn: false, keepsACopy: true)
                return try swap(.update, incoming: .ready, with: live, saved: saved, in: iPod,
                                notes: plan.notes + [built.noCopyNote].compactMap { $0 })
            }
        }
    }

    /// Try Another: builds the package beside the live firmware, without a file
    /// of the owner's, reads it back and parks it. Nothing goes live, and the
    /// live folder is not even copied. `sourceID` and `packageSHA256` are nil
    /// when they are not known. Also Try Again: what an unfinished run left is
    /// removed first.
    ///
    /// Once the folder is parked the work is done. The Mac gets a copy of it
    /// too, which says what the folder has to hold when it is switched to. When
    /// that fails, or is stopped, the report says so.
    public func add(package: FirmwarePackage, zip: FirmwareZip, sourceID: String?,
                    packageSHA256: String?) throws -> FirmwareAddReport {
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod()
            let live = try liveThatStarts(on: iPod)
            let hash = packageSHA256?.lowercased()
            if let hash, live.install.receipt?.packageSHA256?.lowercased() == hash { throw FirmwareInstallError.alreadyInUse }
            if let hash, let there = iPod.folders.first(where: {
                $0.name.isParked && $0.install.receipt?.packageSHA256?.lowercased() == hash
            }) { throw FirmwareInstallError.alreadyThere(there.name.name) }

            enter(.preparing)
            let plan = try FirmwareInstallPlan.fresh(package)
            let sizes = plan.items.map(\.size)
            try needRoomOnTheMac(for: sizes.reduce(0, +))
            try removeLeftovers(besidesALiveOne: true)
            try needRoomOnTheIPod(sizes: sizes, folders: plan.folders.count)

            let supplies = Supplies(copy: nil, package: package, zip: zip)
            let brought = try supplies.brought(by: plan)
            let receipt = FirmwareReceipt(
                installID: UUID(), sourceID: sourceID, build: package.build.version, packageSHA256: hash,
                imageSHA256: imageHash(of: brought), builtFrom: nil, builtFromImageSHA256: nil, files: brought)
            return try buildBeside(plan, from: supplies, receipt: receipt, in: iPod)
        }
    }

    /// Builds a folder beside the live one, parks it and has the Mac keep a copy.
    private func buildBeside(_ plan: FirmwareInstallPlan, from supplies: Supplies, receipt: FirmwareReceipt,
                             in iPod: OnTheIPod) throws -> FirmwareAddReport {
        let built = try build(plan, from: supplies, receipt: receipt, goesOn: false).tree
        let added = try park(imageSHA256: receipt.imageSHA256)
        let now = OnTheIPod(folders: iPod.folders.filter { $0.name != .ready } + [added], notes: iPod.notes)
        let note = noteAfterCopying(added, in: now, expecting: built, inUse: supplies.copy)
        tidyPackages(stillThere: now.folders)
        return FirmwareAddReport(folderName: added.name.name, title: added.install.title,
                                 build: FirmwareText.buildText(added.install) ?? "",
                                 notes: now.notes + [note].compactMap { $0 })
    }

    /// Go Back, Switch To, Finish and Put Back: a folder that is on the iPod
    /// already goes live, when it is another build of the live firmware or when
    /// there is no live one. It is read whole first; what is live is copied to
    /// the Mac and parked. When nothing vouches for the folder this throws
    /// `FirmwareInstallError.unproven` before anything is changed: a question
    /// for the owner, and `acceptsUnproven` when they have said yes.
    ///
    /// Without a live firmware that starts the iPod is in Apple's disk mode,
    /// which cannot be trusted with a long read. `isFirmwareRunning` is false
    /// when the USB name does not prove otherwise. Then a folder that the Mac has
    /// the copy of, or that was read back whole as `-ready`, only gets the quick
    /// check, and of the live one only what the Mac has no copy of is read.
    public func switchTo(folderName: String, acceptsUnproven: Bool = false,
                         isFirmwareRunning: Bool = true) throws -> FirmwareRunReport {
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod()
            guard let name = FirmwareFolderName(folderName), name.isParked || name == .ready,
                  let incoming = iPod.folder(name) else { throw FirmwareInstallError.notAnInstall(folderName) }
            if let live = iPod.live, live.hasImage {
                // One that cannot be read cannot be copied either, and nothing
                // is decided on a single read that failed.
                guard live.starts else { throw FirmwareTreeError.unreadable([FirmwareTree.image]) }
                guard name != .ready else { throw FirmwareInstallError.outdated(device: deviceName) }
                guard live.isSameFirmware(sourceID: incoming.install.sourceID, imageSHA256: incoming.imageSHA256)
                else { throw FirmwareInstallError.otherFirmware }
            }

            let copyAtParking = copyMadeAtParking(incoming)
            let hasProof = copyAtParking != nil || (name == .ready && incoming.install.receipt != nil)
            let readsLittle = !isFirmwareRunning || iPod.live?.hasImage != true
            let check = try checkOrReadAll(incoming, against: copyAtParking, quickly: readsLittle && hasProof)
            guard check.isProven || acceptsUnproven else { throw FirmwareInstallError.unproven(name.name) }
            let notes = notes(on: check)
            if check.isCopyOutdated { try keep(copyAtParking) }

            return try startingOverOnce {
                let saved = try iPod.live.map { live in
                    let copy = readsLittle ? try wholeCopy(ofLive: live, in: iPod) : nil
                    return try copy.map { try refresh($0, of: live, in: iPod, limit: .max) } ?? backUp(live, in: iPod)
                }
                try hideFromTheDatabase(name)
                return try swap(.switchTo, incoming: name, with: iPod.live, saved: saved, in: iPod,
                                isInDiskMode: !isFirmwareRunning, notes: notes)
            }
        }
    }

    /// The first half of a switch to another firmware: everything long, done
    /// while the present one runs. Checks the parked folder whole and has the
    /// Mac keep what the second half needs: a copy of that folder, which says
    /// what it has to hold, and one of the live folder. It changes nothing on
    /// the iPod but a missing `database.ignore` in the parked folder. Asks with
    /// `FirmwareInstallError.unproven` as `switchTo` does. Gives sentences for
    /// the owner.
    ///
    /// `isFirmwareRunning`: the iPod's USB name proves it. When it does not, the
    /// iPod may be in Apple's disk mode, as when the new firmware does not
    /// start. Then nothing is read that the Mac has a copy of already.
    @discardableResult
    public func prepareSwitch(folderName: String, acceptsUnproven: Bool = false,
                              isFirmwareRunning: Bool) throws -> [String] {
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod()
            let live = try liveThatStarts(on: iPod)
            let incoming = try parkedOne(folderName, on: iPod)
            let copyAtParking = copyMadeAtParking(incoming)
            let check = try checkOrReadAll(incoming, against: copyAtParking,
                                           quickly: !isFirmwareRunning && copyAtParking != nil)
            guard check.isProven || acceptsUnproven else {
                throw FirmwareInstallError.unproven(incoming.name.name)
            }
            let needsCopy = copyAtParking == nil || check.isCopyOutdated
            let copyOfLive = isFirmwareRunning ? nil : try wholeCopy(ofLive: live, in: iPod)
            let listed = try list(try at(.live, under: try volume.root()).url)
            let isEnough = copyOfLive.map { $0.bytesChanged(in: listed) <= Self.limitInDiskMode } ?? false
            // The second half makes one more of the live folder, and disk mode
            // is no place to find out that the Mac is full.
            try needRoomOnTheMac(for: (needsCopy ? check.tree.bytes : 0)
                                 + (isEnough ? listed.bytes : listed.bytes * 2))

            if check.isCopyOutdated { try keep(copyAtParking) }
            try hideFromTheDatabase(incoming.name)
            if needsCopy { try keepACopy(of: incoming, in: iPod, expecting: check.tree) }
            if !isEnough {
                _ = try startingOverOnce {
                    try copyOfLive.map { try refresh($0, of: live, in: iPod, limit: .max) } ?? backUp(live, in: iPod)
                }
            }
            return notes(on: check) + iPod.notes
        }
    }

    /// The second half, in Apple's disk mode: what `prepareSwitch` looked at is
    /// compared by its list, what the firmware wrote to the live folder since is
    /// copied to the Mac, at most 20 MB, and then come the two renames. No disk
    /// check and no long read. It goes by what is on the Mac's disk, so the app
    /// may have been closed in between.
    ///
    /// The caller has to know that no firmware runs: one that does could write
    /// its settings into the other's folder.
    public func finishSwitch(folderName: String) throws -> FirmwareRunReport {
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod(checksDisk: false)
            let live = try liveThatStarts(on: iPod)
            let incoming = try parkedOne(folderName, on: iPod)
            guard let copyAtParking = copyMadeAtParking(incoming), let copyOfLive = copy(ofLive: live, in: iPod)
            else { throw FirmwareInstallError.notPrepared(device: deviceName) }
            guard try !check(incoming, against: copyAtParking, quickly: true).isCopyOutdated
            else { throw FirmwareInstallError.notPrepared(device: deviceName) }

            return try startingOverOnce {
                let saved = try refresh(copyOfLive, of: live, in: iPod, limit: Self.limitInDiskMode)
                return try swap(.switchTo, incoming: incoming.name, with: live, saved: saved, in: iPod,
                                isInDiskMode: true, notes: [])
            }
        }
    }

    /// Writes a copy from the Mac to the iPod and makes it live. When the live
    /// folder cannot be read whole this throws `FirmwareTreeError.unreadable`
    /// with the files, unless `acceptsDamagedLive`: then it is parked as it is.
    /// Without a firmware that starts, a run that was cut off is gone on with.
    public func putBack(_ copy: FirmwareCopy, acceptsDamagedLive: Bool) throws -> FirmwareRunReport {
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod()
            let live = iPod.live
            let starts = live?.starts == true
            if let live, starts,
               !live.isSameFirmware(sourceID: copy.info.sourceID, imageSHA256: copy.info.imageSHA256) {
                throw FirmwareInstallError.otherFirmware
            }
            enter(live == nil ? .preparing : .backingUp)
            try check(copy)
            let plan = FirmwareInstallPlan.copy(copy.info.tree)
            try removeLeftovers(besidesALiveOne: starts, inUse: copy)
            // Said before a minute of copying. Without a firmware that starts,
            // what an earlier run wrote counts, and only `build` knows that.
            if starts { try needRoomOnTheIPod(sizes: plan.items.map(\.size), folders: plan.folders.count) }

            return try startingOverOnce {
                var saved: FirmwareCopy?
                do {
                    saved = try live.map { try backUp($0, in: iPod, inUse: [copy.folder]) }
                } catch FirmwareTreeError.unreadable where acceptsDamagedLive {
                    AppLog.library.warning("Firmware: the live folder cannot be copied whole and is parked as it is")
                }
                try build(plan, from: Supplies(copy: copy), receipt: receipt(forPuttingBack: copy, over: live),
                          goesOn: !starts)
                return try swap(.putBack, incoming: .ready, with: live, saved: saved, in: iPod, puttingBack: copy,
                                notes: [])
            }
        }
    }

    /// The same for a copy of another firmware than the live one: it is built
    /// beside that one and parked, as `add` does with a package. Nothing goes live.
    public func putBackBeside(_ copy: FirmwareCopy) throws -> FirmwareAddReport {
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod()
            _ = try liveThatStarts(on: iPod)
            enter(.preparing)
            try check(copy)
            let plan = FirmwareInstallPlan.copy(copy.info.tree)
            let sizes = plan.items.map(\.size)
            try needRoomOnTheMac(for: sizes.reduce(0, +))
            try removeLeftovers(besidesALiveOne: true, inUse: copy)
            try needRoomOnTheIPod(sizes: sizes, folders: plan.folders.count)
            return try buildBeside(plan, from: Supplies(copy: copy), receipt: receipt(forPuttingBack: copy, over: nil),
                                   in: iPod)
        }
    }

    /// Removes a parked folder, after a copy of it was made on the Mac. When it
    /// cannot be read whole this throws `FirmwareTreeError.unreadable` with the
    /// files, unless `acceptsNoCopy`: then it goes without one. Gives sentences
    /// for the owner, as does `removeUnfinished`.
    @discardableResult
    public func remove(folderName: String, acceptsNoCopy: Bool = false) throws -> [String] {
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod()
            // Without an image it is no install, and so the owner's own, unless
            // CrateDigger parked it: a damaged one that a copy was put back over.
            guard let name = FirmwareFolderName(folderName), name.isParked,
                  let folder = iPod.folder(name), folder.hasImage || name.isOurs else {
                throw FirmwareInstallError.notAnInstall(folderName)
            }
            // Else it could be the one that has to be put back.
            guard iPod.live?.starts == true else { throw FirmwareInstallError.noFirmware(device: deviceName) }

            var saved: FirmwareCopy?
            do {
                saved = try startingOverOnce { try backUp(folder, in: iPod) }
            } catch FirmwareTreeError.unreadable where acceptsNoCopy {
                AppLog.library.warning("Firmware: a folder that cannot be copied whole is removed without a copy")
            }
            // The copy from before is the good one when this one is damaged, and
            // nothing here can tell damage from use.
            if let before = copies.copies(volumeUUID: volume.uuid).first(where: { $0.info.parkedAs == name.name }),
               saved.map({ !$0.info.tree.isLike(before.info.tree) }) ?? true {
                try keep(before)
            }
            enter(.removing, 0)
            let count = saved.map { $0.info.tree.files.count + $0.info.tree.folders.count + 1 } ?? 0
            var removed = 0
            try discard(name, under: try volume.root()) {
                removed += 1
                report(.removing, done: Int64(removed), of: Int64(count))
            }
            tidyPackages(stillThere: iPod.folders.filter { $0.name != name })
            return iPod.notes
        }
    }

    /// Removes `-new`, `-ready` and `-trash`. Without a firmware that starts
    /// only `-trash`: the others may be what is needed to get one.
    @discardableResult
    public func removeUnfinished() throws -> [String] {
        try sayingWhenTheIPodWent {
            let iPod = try lookAtTheIPod()
            enter(.removing)
            try removeLeftovers(besidesALiveOne: iPod.live?.starts == true)
            return iPod.notes
        }
    }

    /// Around every run. A call that failed because the iPod is no longer there
    /// says anything from "No such file" to that a folder is damaged; the owner
    /// is told what it was. The errors after which the firmware may have
    /// changed stay as they are.
    private func sayingWhenTheIPodWent<T>(_ run: () throws -> T) throws -> T {
        do {
            return try run()
        } catch let error as FirmwareInstallError where error.mayHaveChangedTheFirmware {
            throw error
        } catch let error where !(error is CancellationError) {
            do { _ = try volume.root() } catch let gone as FirmwareVolumeError {
                AppLog.library.info("Firmware: the iPod went: \(error.localizedDescription, privacy: .private)")
                // Its own answer says more, such as that it did not mount again.
                throw error is FirmwareVolumeError ? error : gone
            }
            throw error
        }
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
    /// one place and the owner's music would go with ours. Only the second half
    /// of a switch goes without the check: the first has made it, and in disk
    /// mode every read counts.
    private func lookAtTheIPod(checksDisk: Bool = true) throws -> OnTheIPod {
        let notes = checksDisk ? try notesFromTheDiskCheck() : []
        if !checksDisk { enter(.checking) }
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

    private func notesFromTheDiskCheck() throws -> [String] {
        enter(.checkingDisk)
        try token.checkpoint()
        let verdict = try volume.checkDisk()
        try token.checkpoint() // a stop had to wait for it
        switch verdict {
        case .clean:
            return []
        case .harmless(let findings):
            AppLog.library.info("Firmware: harmless disk faults: \(findings.joined(separator: "; "), privacy: .private)")
            return ["The disk of \(deviceName) has small faults that a pulled cable leaves. "
                    + "Repair them with First Aid in Disk Utility when you have time."]
        case .faulty(let findings):
            AppLog.library.error("Firmware: faulty disk: \(findings, privacy: .private)")
            throw FirmwareInstallError.diskFault(device: deviceName)
        }
    }

    /// For a run that builds beside the live one, or parks it for another
    /// firmware: that one has to work.
    private func liveThatStarts(on iPod: OnTheIPod) throws -> Folder {
        guard let live = iPod.live else { throw FirmwareInstallError.noFirmware(device: deviceName) }
        guard live.hasImage else { throw FirmwareFolderProblem.noImage }
        // It may not start, and then `-ready` may be the only one that does.
        guard live.starts else { throw FirmwareTreeError.unreadable([FirmwareTree.image]) }
        return live
    }

    /// An install that is there under this name and not live.
    private func parkedOne(_ folderName: String, on iPod: OnTheIPod) throws -> Folder {
        guard let name = FirmwareFolderName(folderName), name.isParked, let folder = iPod.folder(name)
        else { throw FirmwareInstallError.notAnInstall(folderName) }
        return folder
    }

    /// The checks for a folder that is about to go live.
    private func check(_ incoming: Folder, against copy: FirmwareCopy?, quickly: Bool) throws -> FirmwareFolderCheck {
        enter(.checking, 0)
        let folder = try at(incoming.name, under: try volume.root()).url
        let look = quickly ? FirmwareFolderCheck.quickly : FirmwareFolderCheck.check
        return try look(folder, target, copy, { report(.checking, done: $0, of: $1) }, token.checkpoint)
    }

    /// The quick check goes by the copy. When the folder was used since, all of
    /// it has to be read, as on a Mac that has no copy.
    private func checkOrReadAll(_ incoming: Folder, against copy: FirmwareCopy?, quickly: Bool) throws -> FirmwareFolderCheck {
        let found = try check(incoming, against: copy, quickly: quickly)
        return quickly && found.isCopyOutdated ? try check(incoming, against: copy, quickly: false) : found
    }

    private func notes(on check: FirmwareFolderCheck) -> [String] {
        let used = "It was used since this Mac copied it, on another Mac or by hand. The older copy stays on this Mac too."
        return (check.isCopyOutdated ? [used] : []) + (check.changedPackageFiles.isEmpty ? []
            : ["Changed since CrateDigger installed them: \(FirmwareTree.named(check.changedPackageFiles))."])
    }

    /// Before a folder that is there already goes live: once it is parked
    /// again, it must not be scanned for music.
    private func hideFromTheDatabase(_ name: FirmwareFolderName) throws {
        let marker = try at(name, FirmwareInstallPlan.ignoreMarker, under: try volume.root())
        if try !DeviceFileIO.isThere(marker.url) { try writeFile(marker, Data()) }
    }

    private func list(_ folder: URL) throws -> FirmwareTree {
        try FirmwareTree.read(folder: folder, isCancelled: { (try? token.checkpoint()) == nil })
    }

    // MARK: - Step 1: the copy on the Mac

    /// The copy that says what a parked folder has to hold.
    private func copyMadeAtParking(_ folder: Folder) -> FirmwareCopy? {
        copies.copies(volumeUUID: volume.uuid).first {
            $0.info.parkedAs == folder.name.name && $0.install == folder.id
        }
    }

    /// The newest copy of the live folder. Not one of a folder that is parked
    /// there: without receipts, two of one build are the same install.
    private func copy(ofLive live: Folder, in iPod: OnTheIPod) -> FirmwareCopy? {
        copies.copies(volumeUUID: volume.uuid).first { copy in
            copy.install == live.id && !iPod.folders.contains { $0.name.name == copy.info.parkedAs }
        }
    }

    /// The copy that saves reading most of the live folder. Never one that the
    /// Mac's disk damaged: that would only be found out later on, each time
    /// anew. A live folder without an image does not say which install it is, so
    /// the copy with most of its files counts.
    private func wholeCopy(ofLive live: Folder, in iPod: OnTheIPod) throws -> FirmwareCopy? {
        let listed = try list(try at(live.name, under: try volume.root()).url)
        let parked = Set(iPod.folders.map(\.name.name))
        return copies.copies(volumeUUID: volume.uuid)
            .filter { ($0.install == live.id || !live.hasImage) && !($0.info.parkedAs.map(parked.contains) ?? false) }
            .map { (copy: $0, changed: $0.bytesChanged(in: listed)) }
            .sorted { ($0.changed, $1.copy.info.createdAt) < ($1.changed, $0.copy.info.createdAt) }
            .first { copies.problems(in: $0.copy) == nil }?.copy
    }

    /// Before the folder it is of is copied anew, or goes: it stays on the Mac.
    private func keep(_ copy: FirmwareCopy?) throws {
        do {
            try copy.map(copies.keep)
        } catch {
            throw FirmwareInstallError.noRecord(error.localizedDescription)
        }
    }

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

    /// A proven copy of one folder. Names every file that cannot be read. Older
    /// copies that are no longer needed go at once: a run that fails later on
    /// would leave one more each time.
    private func backUp(_ folder: Folder, in iPod: OnTheIPod, inUse: [URL] = []) throws -> FirmwareCopy {
        enter(.backingUp, 0)
        let url = try at(folder.name, under: try volume.root()).url
        let listed = try list(url)
        try needRoomOnTheMac(for: listed.bytes)
        do {
            let saved = try copies.makeCopy(of: url, about: about(folder.install),
                                            progress: { report(.backingUp, done: $0, of: $1) },
                                            checkpoint: token.checkpoint)
            tidyCopies(stillThere: iPod.folders, inUse: inUse + [saved.folder])
            return saved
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

    private func about(_ install: FirmwareInstall) -> FirmwareCopy.About {
        let build = install.firmware.build
        return FirmwareCopy.About(
            volumeUUID: volume.uuid, deviceName: deviceName, title: install.title, sourceID: install.sourceID,
            build: build?.version, buildDay: build?.buildDay, installID: install.receipt?.installID)
    }

    /// A new proven copy of the live folder, made of an older one and of what
    /// was written since, which may be `limit` bytes. Unlike `backUp` it never
    /// goes on to read the rest.
    private func refresh(_ copy: FirmwareCopy, of live: Folder, in iPod: OnTheIPod, limit: Int64) throws -> FirmwareCopy {
        enter(.backingUp, 0)
        let url = try at(live.name, under: try volume.root()).url
        try needRoomOnTheMac(for: try list(url).bytes)
        do {
            let saved = try copies.refreshed(copy, from: url, about: about(live.install), limit: limit,
                                             progress: { report(.backingUp, done: $0, of: $1) },
                                             checkpoint: token.checkpoint)
            tidyCopies(stillThere: iPod.folders, inUse: [copy.folder, saved.folder])
            return saved
        } catch let error as DeviceFileIOError where error.path.hasPrefix(url.path + "/") {
            guard error.code != ENOENT else { throw FirmwareCopyError.changed(device: deviceName) }
            throw FirmwareTreeError.unreadable([String(error.path.dropFirst(url.path.count + 1))])
        }
    }

    /// Has the Mac keep a copy of a parked folder, and notes that it is of that
    /// one. It has to hold what was just found or built there, or it would
    /// vouch for something else.
    private func keepACopy(of folder: Folder, in iPod: OnTheIPod, expecting tree: FirmwareTree,
                           inUse: FirmwareCopy? = nil) throws {
        let saved = try startingOverOnce { try backUp(folder, in: iPod, inUse: [inUse?.folder].compactMap { $0 }) }
        let wrong = saved.info.tree.ignoring(besides: tree) { $0 == FirmwareInstallPlan.ignoreMarker }
            .differences(from: tree)
        guard wrong.isEmpty else {
            try copies.remove(saved)
            throw FirmwareCopyError.mismatch(wrong)
        }
        try noteOnTheCopy(saved, parkedAs: folder.name)
    }

    /// Copies a folder that was just built and parked. Gives a sentence for the
    /// owner when that fails: the folder on the iPod is good without a copy.
    private func noteAfterCopying(_ folder: Folder, in iPod: OnTheIPod, expecting built: FirmwareTree,
                                  inUse: FirmwareCopy?) -> String? {
        do {
            try keepACopy(of: folder, in: iPod, expecting: built, inUse: inUse)
            return nil
        } catch {
            AppLog.library.warning("Firmware: no copy of the new folder: \(error.localizedDescription, privacy: .private)")
            return noCopyNote(of: folder.install, because: error)
        }
    }

    private func noCopyNote(of install: FirmwareInstall, because error: Error) -> String {
        let missing = "\(FirmwareText.name(of: install)) is complete on \(deviceName), but this Mac has no copy of it yet."
        return error is CancellationError ? missing : missing + " " + error.localizedDescription
    }

    // MARK: - Steps 2 and 3: a new folder, built and read back

    /// Where the bytes of a new folder come from, all of it on the Mac: a copy
    /// that is put back, a package that is added, or for an update both.
    private struct Supplies {
        let copy: FirmwareCopy?
        let package: FirmwarePackage?
        let zip: FirmwareZip?
        let themes: [FirmwareTheme]
        /// The copy's files by the exact bytes of their names.
        private let listed: [Data: FirmwareTree.File]

        init(copy: FirmwareCopy?, package: FirmwarePackage? = nil, zip: FirmwareZip? = nil,
             themes: [FirmwareTheme] = []) {
            self.copy = copy
            self.package = package
            self.zip = zip
            self.themes = themes
            listed = Dictionary((copy?.info.tree.files ?? []).map { (Data($0.path.utf8), $0) }) { first, _ in first }
        }

        var kind: FirmwareRunRecord.Kind {
            if package == nil { return .putBack }
            return copy == nil ? .add : .update
        }

        func file(_ path: String) throws -> FirmwareTree.File {
            guard let file = listed[Data(path.utf8)] else { throw damaged(path) }
            return file
        }

        /// The owner can only choose another copy when it was one they chose.
        func damaged(_ path: String) -> Error {
            package == nil ? FirmwareInstallError.copyDamaged([path]) : FirmwareCopyError.mismatch([path])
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
            let found = try FirmwareFolderCheck.check(folder: copy.firmwareFolder, target: target, copy: copy,
                                                      checkpoint: token.checkpoint)
            // Nobody uses a copy.
            if found.isCopyOutdated { throw FirmwareInstallError.copyDamaged(found.usedSinceCopy) }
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
    /// only when it is exactly what was planned calls it `-ready`. Gives what
    /// the folder holds.
    ///
    /// `keepsACopy`: what is read back stays on the Mac as a copy of it. When
    /// that fails, a sentence for the owner says so.
    ///
    /// `goesOn`: there is no firmware that starts, so the iPod is in Apple's
    /// disk mode, which may stop answering. Then what an earlier run wrote of
    /// the same copy stays, and what reads back wrong is written once more.
    @discardableResult
    private func build(_ plan: FirmwareInstallPlan, from supplies: Supplies, receipt: FirmwareReceipt,
                       goesOn: Bool, keepsACopy: Bool = false) throws -> (tree: FirmwareTree, noCopyNote: String?) {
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
        for path in plan.folders + items.map(\.path) { _ = try at(.new, path, under: root) }
        try note(supplies.kind, copy: supplies.kind == .putBack ? supplies.copy : nil, isSwitching: false,
                 goesLive: .ready, parking: nil)

        let copyToGoOnWith = goesOn ? supplies.copy : nil
        let begun = try copyToGoOnWith.flatMap { try unfinishedFolder(of: $0, under: root) }
        if begun == nil {
            try removeLeftovers([.trash, .new] + (goesOn ? [] : [.ready]), inUse: supplies.copy)
        }
        let written = try goOn(with: begun, items: items, from: supplies, under: root)
        let missing = items.filter { !written.contains($0.path) }
        try needRoomOnTheIPod(sizes: missing.map(\.size), folders: plan.folders.count)

        if begun == nil {
            try makeFolder(try at(.new, under: root))
            if let copyToGoOnWith {
                try writeFile(try at(.new, Self.marker, under: root), Data(copyToGoOnWith.info.folderName.utf8))
            }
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

        var noCopy: Error?
        var wrong = try differencesOnTheDisk(from: expected, keepsACopy: keepsACopy) { noCopy = $0 }
        root = try volume.root()
        if goesOn, !wrong.isEmpty {
            let again = Set(wrong.map(FirmwareTree.key))
            for path in wrong {
                let place = try at(.new, path, under: root)
                if FirmwareInstallFinder.type(place.url) == .typeRegular { try removeFile(place) }
            }
            // One key can stand for two names, and only one of them be wrong.
            for item in items where again.contains(FirmwareTree.key(item.path)) {
                if try !DeviceFileIO.isThere(at(.new, item.path, under: root).url) { try write(item) }
            }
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
        if goesOn { try removeLeftovers([.trash, .ready], inUse: supplies.copy) }
        try renameFolder(.new, to: .ready, under: root)
        let install = FirmwareInstallFinder.describe(folderNamed: FirmwareFolderName.ready.name, volumeRoot: root)
        return (expected, noCopy.flatMap { error in install.map { noCopyNote(of: $0, because: error) } })
    }

    /// Gives `-ready` a free name of its own beside the live one.
    private func park(imageSHA256: String) throws -> Folder {
        let root = try volume.root()
        guard let install = FirmwareInstallFinder.describe(folderNamed: FirmwareFolderName.ready.name, volumeRoot: root)
        else { throw FirmwareInstallError.notAnInstall(FirmwareFolderName.ready.name) }
        let name = try freeName(for: install, under: root)
        // An older copy is of a folder that had this name before.
        try noteOnTheCopy(nil, parkedAs: name)
        do {
            try renameFolder(.ready, to: name, under: root)
        } catch {
            // A rename can report an error and be made all the same.
            func isThere(_ name: FirmwareFolderName) -> Bool? {
                try? DeviceFileIO.isThere(at(name, under: volume.root()).url)
            }
            guard isThere(name) == true, isThere(.ready) == false else { throw error }
        }
        try flushDisk()
        records.close(volumeUUID: volume.uuid)
        AppLog.library.info("Firmware: another one was added")
        guard let parked = FirmwareInstallFinder.describe(folderNamed: name.name, volumeRoot: try volume.root())
        else { throw FirmwareInstallError.notAnInstall(name.name) }
        return Folder(name: name, install: parked, imageSHA256: imageSHA256)
    }

    /// What is in `-new`, when it was begun from this very copy. One that
    /// cannot be read is not gone on with. It is no error either: that would
    /// ask the owner about the firmware in use, and there may be none.
    private func unfinishedFolder(of copy: FirmwareCopy, under root: URL) throws -> FirmwareTree? {
        let folder = try at(.new, under: root).url
        guard Self.copyBegun(inFolder: folder) == copy.info.folderName else { return nil }
        do {
            return try list(folder)
        } catch FirmwareTreeError.unreadable {
            _ = try volume.root() // or it is the iPod that went
            return nil
        }
    }

    /// Keeps the files of an unfinished folder that have the planned size and
    /// date, and removes the others. The date is set last, so one without it
    /// was cut off. Gives the paths of those kept. The receipt is another one
    /// in each run, and with `rockbox.ipod` always written last.
    private func goOn(with begun: FirmwareTree?, items: [FirmwareInstallPlan.Item], from supplies: Supplies,
                      under root: URL) throws -> Set<String> {
        let ends = [FirmwareReceipt.fileName, FirmwareTree.image]
        // By the names themselves: a key can stand for two.
        let planned = Dictionary(items.map { ($0.path, $0) }) { first, _ in first }
        func isAsPlanned(_ file: FirmwareTree.File) throws -> Bool {
            guard let item = planned[file.path], item.size == file.size,
                  !ends.contains(FirmwareTree.key(file.path)) else { return false }
            guard case .old(let path) = item.origin else { return true }
            // FAT keeps dates in steps of 2 s.
            return abs(try supplies.file(path).modified.timeIntervalSince(file.modified)) < 2
        }
        var kept: Set<String> = []
        for file in begun?.files ?? [] where FirmwareTree.key(file.path) != Self.marker {
            if try isAsPlanned(file) {
                kept.insert(file.path)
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
        guard let copy = supplies.copy else { throw supplies.damaged(path) }
        let isImage = FirmwareTree.key(item.path) == FirmwareTree.image
        var hash = ""
        try writeFile(place, modified: isImage ? nil : file.modified) { write in
            hash = try FirmwareTree.readFile(copy.firmwareFolder.appendingPathComponent(path),
                                             checkpoint: token.checkpoint) {
                try write($0)
                wrote(Int64($0.count))
            }.sha256
        }
        guard hash == file.sha256 else { throw supplies.damaged(path) }
    }

    /// Reads all of `-new` after a new mount, so from the iPod's disk and not
    /// from the Mac's memory. Paths that are missing, extra or different.
    ///
    /// `keepsACopy`: the same read also makes a copy on the Mac, which stays
    /// when nothing is wrong. A Mac that cannot is no fault of the folder: it is
    /// read without a copy then, and `noCopy` gets the reason.
    private func differencesOnTheDisk(from expected: FirmwareTree, keepsACopy: Bool = false,
                                      noCopy: (Error) -> Void = { _ in }) throws -> [String] {
        enter(.checking, 0)
        try flushDisk()
        try announce(.remount)
        try volume.remount()
        try token.checkpoint()
        let folder = try at(.new, under: try volume.root()).url
        if keepsACopy {
            do {
                return try differencesInACopy(of: folder, from: expected)
            } catch let error where !(error is CancellationError) {
                _ = try volume.root() // or it is the iPod that went
                AppLog.library.warning("Firmware: no copy of the new folder: \(error.localizedDescription, privacy: .private)")
                noCopy(error)
            }
        }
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

    private func differencesInACopy(of folder: URL, from expected: FirmwareTree) throws -> [String] {
        guard let install = FirmwareInstallFinder.describe(folderNamed: FirmwareFolderName.new.name,
                                                           volumeRoot: folder.deletingLastPathComponent())
        else { throw FirmwareInstallError.notAnInstall(FirmwareFolderName.new.name) }
        try needRoomOnTheMac(for: expected.bytes)
        let copy = try copies.makeCopy(of: folder, about: about(install),
                                       progress: { report(.checking, done: $0, of: $1) }, checkpoint: token.checkpoint)
        let wrong = copy.info.tree.differences(from: expected)
        if !wrong.isEmpty { try copies.remove(copy) }
        return wrong
    }

    // MARK: - Step 4: the swap

    /// Parks the live folder and makes `incoming` live. Everything that can
    /// fail comes before `makeLive`, and after it the iPod is left alone.
    private func swap(_ kind: FirmwareRunRecord.Kind, incoming: FirmwareFolderName, with live: Folder?,
                      saved: FirmwareCopy?, in iPod: OnTheIPod, puttingBack: FirmwareCopy? = nil,
                      isInDiskMode: Bool = false, notes: [String]) throws -> FirmwareRunReport {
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
        // Told by the copy made under the name it is about to lose.
        let isUnused = iPod.folder(incoming)?.install.isUnused(copies: copies.copies(volumeUUID: volume.uuid)) ?? false
        guard token.beginSwitching() else { throw CancellationError() }
        defer { token.endSwitching() }
        try note(kind, copy: puttingBack, isSwitching: true, goesLive: incoming, parking: parkedAs)
        if let parkedAs { try noteOnTheCopy(saved, parkedAs: parkedAs) }
        try makeLive(incoming, parking: parkedAs, under: root)
        AppLog.library.info("Firmware: \(kind.rawValue, privacy: .public) done")

        // What was parked or live before is still there, and `-ready` was the
        // one that has just gone live.
        var stillThere = iPod.folders.filter { $0.name != .ready }
        if incoming == .ready {
            stillThere.append(Folder(name: .live, install: install, imageSHA256: install.receipt?.imageSHA256))
        }
        tidyPackages(stillThere: stillThere)
        return FirmwareRunReport(
            parkedAs: parkedAs?.name, liveTitle: install.title, liveBuild: FirmwareText.buildText(install) ?? "",
            notes: notes + iPod.notes, wasWithoutLive: isInDiskMode || live?.starts != true,
            removable: olderInstalls(than: [live?.install, install], in: iPod, besides: incoming),
            hasAnother: iPod.folders.contains { $0.hasImage && $0.name != incoming && $0.name != .ready },
            isUnused: isUnused)
    }

    /// Keeps on the Mac what is about to be done to the iPod.
    private func note(_ kind: FirmwareRunRecord.Kind, copy: FirmwareCopy?, isSwitching: Bool,
                      goesLive: FirmwareFolderName, parking parkedAs: FirmwareFolderName?) throws {
        do {
            try records.save(FirmwareRunRecord(
                volumeUUID: volume.uuid, startedAt: Date(), kind: kind, copy: copy?.info.folderName,
                isSwitching: isSwitching, goesLive: goesLive.name, livesOnAs: parkedAs?.name))
        } catch {
            throw FirmwareInstallError.noRecord(error.localizedDescription)
        }
    }

    /// Before the renames, or a run that is cut off between them would leave a
    /// parked folder that is compared with an older copy, or with none.
    private func noteOnTheCopy(_ saved: FirmwareCopy?, parkedAs: FirmwareFolderName) throws {
        do {
            try copies.note(parkedAs: parkedAs.name, of: saved, volumeUUID: volume.uuid)
        } catch {
            throw FirmwareInstallError.noRecord(error.localizedDescription)
        }
    }

    /// The two renames, with a flush after each and nothing else between them.
    /// A stop waits until they are done. The record is open from before the
    /// first until the iPod has confirmed the second.
    private func makeLive(_ incoming: FirmwareFolderName, parking parkedAs: FirmwareFolderName?,
                          under root: URL) throws {
        do {
            if let parkedAs {
                try renameFolder(.live, to: parkedAs, under: root)
                try flushDisk()
            }
            try renameFolder(incoming, to: .live, under: root)
        } catch {
            // A rename can report an error and be made all the same.
            let found = try whatIsThere(besides: incoming, parkedAs)
            let isMade = found.live && !found.incoming && (parkedAs == nil || found.parked)
            if !isMade {
                if let parkedAs { try undo(parkedAs, for: incoming) }
                throw error
            }
        }
        do {
            try flushDisk()
        } catch {
            throw FirmwareInstallError.unconfirmed(device: deviceName)
        }
        records.close(volumeUUID: volume.uuid)
    }

    /// Which of the folders of a switch have their names. An iPod that does not
    /// say so has not confirmed anything.
    private func whatIsThere(besides incoming: FirmwareFolderName, _ parkedAs: FirmwareFolderName?) throws
        -> (live: Bool, incoming: Bool, parked: Bool) {
        do {
            let root = try volume.root()
            func isThere(_ name: FirmwareFolderName) throws -> Bool { try DeviceFileIO.isThere(at(name, under: root).url) }
            return (try isThere(.live), try isThere(incoming), try parkedAs.map(isThere) ?? false)
        } catch {
            throw FirmwareInstallError.unconfirmed(device: deviceName)
        }
    }

    /// After a rename that failed: the old folder gets its name back. The
    /// record stays, and says what Start Again is.
    private func undo(_ parkedAs: FirmwareFolderName, for incoming: FirmwareFolderName) throws {
        var found = try whatIsThere(besides: incoming, parkedAs)
        if !found.live {
            do {
                let root = try volume.root()
                try announce(.undoRename(from: parkedAs.name, to: FirmwareFolderName.live.name))
                try DeviceFileIO.renameFolder(at(parkedAs, under: root).url, to: at(.live, under: root).url)
            } catch {
                AppLog.library.error("Firmware: the undo reported an error: \(error.localizedDescription, privacy: .private)")
                found = try whatIsThere(besides: incoming, parkedAs)
                guard found.live else { throw FirmwareInstallError.withoutFirmware(device: deviceName) }
            }
            guard (try? flushDisk()) != nil else { throw FirmwareInstallError.unconfirmed(device: deviceName) }
            found = try whatIsThere(besides: incoming, parkedAs)
        }
        // With both there, it is not the old one that is live.
        if found.parked { throw FirmwareInstallError.unconfirmed(device: deviceName) }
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

    /// Installs CrateDigger built, of the one source of both the one just parked
    /// and the one now live, and from an earlier day than either: after Go Back
    /// the one in between is no older one. A switch to another firmware makes
    /// nothing older.
    private func olderInstalls(than both: [FirmwareInstall?], in iPod: OnTheIPod,
                               besides incoming: FirmwareFolderName) -> [String] {
        let known = both.compactMap { $0 }
        let days = known.compactMap(\.firmware.build?.buildDay)
        guard known.count == both.count, let source = known.first?.sourceID,
              known.allSatisfy({ $0.sourceID == source }),
              days.count == both.count, let day = days.min() else { return [] }
        return iPod.folders.filter { folder in
            folder.name.isParked && folder.name != incoming && folder.install.receipt != nil
                && folder.install.sourceID == source
                && folder.install.firmware.build?.buildDay.map { $0 < day } == true
        }.map(\.name.name).sorted()
    }

    /// Removes the copies that are no longer needed, now that there is a newer
    /// proven one.
    private func tidyCopies(stillThere: [Folder], inUse: [URL]) {
        let all = copies.copies(volumeUUID: volume.uuid)
        guard isEachKnown(stillThere, by: all) else { return }
        for copy in FirmwareCopyStore.removable(all, stillThere: stillThere.compactMap(\.id),
                                                parkedAs: Set(stillThere.map(\.name.name)), inUse: Set(inUse)) {
            do {
                try copies.remove(copy)
            } catch {
                AppLog.library.warning("Firmware: an old copy stays: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Removes the downloads that none of these installs came from. A damaged
    /// one no longer tells, but the copy made when it was parked does.
    private func tidyPackages(stillThere: [Folder]) {
        let all = copies.copies(volumeUUID: volume.uuid)
        guard isEachKnown(stillThere, by: all) else { return }
        let names = Set(stillThere.map(\.name.name))
        let copied = all.filter { $0.info.parkedAs.map(names.contains) ?? false }.compactMap { copy in
            FirmwareReceipt.read(inFolder: copy.firmwareFolder) { copy.info.imageSHA256 }?.packageSHA256
        }
        packages.removeUnused(volumeUUID: volume.uuid,
                              installed: Set(stillThere.compactMap(\.install.receipt?.packageSHA256) + copied))
    }

    /// An install that could not be read may be the one a copy or a download is
    /// of, unless the copy made when it was parked says so.
    private func isEachKnown(_ folders: [Folder], by copies: [FirmwareCopy]) -> Bool {
        let copied = Set(copies.compactMap(\.info.parkedAs))
        return folders.allSatisfy { $0.id != nil || copied.contains($0.name.name) }
    }

    // MARK: - Room

    private func needRoomOnTheMac(for bytes: Int64) throws {
        if let free = freeOnMac(copies.root), free < bytes + Self.marginOnTheMac {
            throw FirmwareInstallError.noRoomOnMac(missing: bytes + Self.marginOnTheMac - free)
        }
    }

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
    /// directly in the root, and not out of it again. A package's and a theme's
    /// names passed `FirmwarePackage.checkNames`; the owner's files keep the
    /// names the iPod itself gave, `Loud?.cfg` too, which macOS can put on FAT.
    private func at(_ folder: FirmwareFolderName, _ inside: String = "", under root: URL) throws -> Place {
        let url = root.appendingPathComponent(folder.name, isDirectory: true)
        guard !inside.isEmpty else { return Place(folder: folder, url: url, path: folder.name) }
        let parts = inside.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(where: { ["", ".", ".."].contains($0) }) else {
            throw FirmwareInstallError.unsafeName(inside)
        }
        return Place(folder: folder, url: url.appendingPathComponent(inside), path: folder.name + "/" + inside)
    }

    /// Before each change: a run that was stopped makes no more of them.
    private func announce(_ step: FirmwareStep) throws {
        try token.checkpoint()
        try willDo(step)
        token.begin(step)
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

    /// What an earlier run may have left, and with all of it what the Mac noted
    /// about that run.
    private func removeLeftovers(besidesALiveOne: Bool, inUse: FirmwareCopy? = nil) throws {
        try removeLeftovers(besidesALiveOne ? [.trash, .ready, .new] : [.trash], inUse: inUse)
        if besidesALiveOne { records.close(volumeUUID: volume.uuid) }
    }

    private func removeLeftovers(_ names: [FirmwareFolderName], inUse: FirmwareCopy?) throws {
        let root = try volume.root()
        for name in names where try DeviceFileIO.isThere(try at(name, under: root).url) {
            forgetCopies(ofUnfinished: name, under: root, besides: inUse)
            try discard(name, under: root)
        }
    }

    /// A folder that never went live was never used, and its copy is of no use
    /// without it, unless it is the one that is being put back.
    private func forgetCopies(ofUnfinished name: FirmwareFolderName, under root: URL, besides inUse: FirmwareCopy?) {
        guard name == .new || name == .ready,
              let id = FirmwareInstallFinder.describe(folderNamed: name.name, volumeRoot: root)?.receipt?.installID
        else { return }
        for copy in copies.copies(volumeUUID: volume.uuid)
        where copy.info.installID == id && copy.info.parkedAs == nil && !copy.info.isFirst && copy.folder != inUse?.folder {
            try? copies.remove(copy)
        }
    }

    /// Removes a whole folder. It is called `-trash` first, down to the disk,
    /// so that a half-removed one never looks like an install. `willRemove` is
    /// told of each file and folder in it.
    private func discard(_ name: FirmwareFolderName, under root: URL, willRemove: () -> Void = {}) throws {
        let trash = try at(.trash, under: root)
        if name != .trash {
            if try DeviceFileIO.isThere(trash.url) { try discard(.trash, under: root) }
            try renameFolder(name, to: .trash, under: root)
            try flushDisk()
        }
        try DeviceFileIO.removeTree(trash.url) { url in
            try announce(.remove(trash.path + url.path.dropFirst(trash.url.path.count)))
            willRemove()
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
