import Foundation

public enum FirmwareFolderProblem: Error, Equatable, LocalizedError {
    case noImage
    case damagedImage
    /// The folder's `rockbox-info.txt` target; empty when it names none.
    case otherModel(String)
    case decoders
    case unreadable([String])
    case differsFromReceipt([String])
    case differsFromCopy([String])

    /// What is wrong, without what to do about it.
    private var finding: String {
        switch self {
        case .noImage:
            return "This firmware folder has no rockbox.ipod, so the iPod could not start it."
        case .damagedImage:
            return "rockbox.ipod in this folder is damaged, so the iPod could not start it."
        case .otherModel(""):
            return "This folder does not say which iPod its firmware is for."
        case .otherModel(let target):
            return "This firmware is for the \(RockboxBuildInfo(target: target, version: nil).modelName), not for this iPod."
        case .decoders:
            return "This folder's audio decoders are missing or do not match, so music would not play."
        case .unreadable(let paths):
            return "\(FirmwareTree.named(paths)) in this folder could not be read, so it may not start."
        case .differsFromReceipt(let paths):
            return "\(FirmwareTree.named(paths)) is not what CrateDigger installed."
        case .differsFromCopy(let paths):
            return "\(FirmwareTree.named(paths)) \(paths.count == 1 ? "is" : "are") not what CrateDigger copied from this "
                + "folder to the Mac, so the folder may be damaged."
        }
    }

    /// The folder is damaged, rather than of another iPod.
    private var isOfTheFolder: Bool {
        if case .otherModel(let target) = self { return target.isEmpty }
        return true
    }

    public var errorDescription: String? {
        if !isOfTheFolder { return finding + " Choose another one." }
        if case .differsFromCopy = self {
            return finding + " Press Put Back a Copy… in Preferences > Devices to use that copy instead."
        }
        return finding + " If this Mac has a copy of it, press Put Back a Copy… in Preferences > Devices."
    }
}

/// A parked firmware folder that may go live: what was found in it.
public struct FirmwareFolderCheck: Sendable {
    /// With the hash of every file that was read.
    public let tree: FirmwareTree
    /// Files the package brought that are not as it brought them: named, not
    /// refused, since the player and the owner may change them.
    public let changedPackageFiles: [String]
    /// A receipt or a copy on the Mac says what the folder should hold.
    public let isProven: Bool
    /// What was written since the copy was made, by a firmware or by hand. With
    /// anything here the copy says nothing about the folder any more.
    let usedSinceCopy: [String]

    var isCopyOutdated: Bool { !usedSinceCopy.isEmpty }

    /// The checks for a folder that is about to go live, with every file read
    /// once. `copy` is the one made when the folder was parked, when this Mac
    /// has it: then everything in the folder must be as it was, or have been
    /// used since. `progress` counts the bytes read, of all there are.
    public static func check(folder: URL, target: String, copy: FirmwareCopy?,
                             progress: (Int64, Int64) -> Void = { _, _ in },
                             checkpoint: () throws -> Void) throws -> FirmwareFolderCheck {
        try look(in: folder, target: target, copy: copy, readsAll: true, progress: progress, checkpoint: checkpoint)
    }

    /// The same for Apple's disk mode, where the iPod stops answering in a long
    /// read: only `rockbox.ipod`, the decoders and `rockbox-info.txt` are read,
    /// and of all others the name and the size have to be right. It says little
    /// without a copy or a receipt to compare with, so there has to be one.
    static func quickly(folder: URL, target: String, copy: FirmwareCopy?,
                        progress: (Int64, Int64) -> Void = { _, _ in },
                        checkpoint: () throws -> Void) throws -> FirmwareFolderCheck {
        try look(in: folder, target: target, copy: copy, readsAll: false, progress: progress, checkpoint: checkpoint)
    }

    private static func look(in folder: URL, target: String, copy: FirmwareCopy?, readsAll: Bool,
                             progress: (Int64, Int64) -> Void,
                             checkpoint: () throws -> Void) throws -> FirmwareFolderCheck {
        func isRead(_ file: FirmwareTree.File) -> Bool {
            readsAll || FirmwareUpdateCheck.isCompared(file.path) || FirmwareTree.key(file.path) == "rockbox-info.txt"
        }
        var imageData = Data(), info = Data()
        var heads: [String: Data] = [:]
        let tree: FirmwareTree
        do {
            let listed = try FirmwareTree.read(folder: folder, isCancelled: { (try? checkpoint()) == nil })
            let wanted = FirmwareTree(files: listed.files.filter(isRead), folders: listed.folders)
            var done: Int64 = 0
            let read = try wanted.hashed(folder: folder, checkpoint: checkpoint) { file, piece in
                done += Int64(piece.count)
                progress(done, wanted.bytes)
                let key = FirmwareTree.key(file.path)
                if key == FirmwareTree.image {
                    imageData.append(piece)
                } else if key == "rockbox-info.txt" {
                    info.append(piece)
                } else if FirmwareUpdateCheck.isCompared(key), heads[key] == nil {
                    heads[key] = Data(piece.prefix(12)) // not the piece it is a part of
                }
            }
            tree = FirmwareTree(files: read.files + listed.files.filter { !isRead($0) }, folders: listed.folders)
        } catch FirmwareTreeError.unreadable(let paths) {
            throw FirmwareFolderProblem.unreadable(paths)
        }

        let files = Dictionary(tree.files.map { (FirmwareTree.key($0.path), $0) }) { first, _ in first }
        guard files[FirmwareTree.image] != nil else { throw FirmwareFolderProblem.noImage }
        // The model first: another model's image is also not this one's.
        let found = DeviceFirmwareProbe.buildInfo(rockboxInfo: String(decoding: info, as: UTF8.self)).target
        guard found == target else { throw FirmwareFolderProblem.otherModel(found ?? "") }
        guard RockboxImage.isIntact(imageData, target: target) else { throw FirmwareFolderProblem.damagedImage }

        let decoders = files.keys.filter { $0 != FirmwareTree.image && FirmwareUpdateCheck.isCompared($0) }
        let headers = decoders.compactMap { heads[$0].flatMap(RockboxCodecHeader.init) }
        guard FirmwarePackage.neededDecoders.allSatisfy(decoders.contains),
              headers.count == decoders.count, Set(headers).count == 1
        else { throw FirmwareFolderProblem.decoders }

        let receipt = FirmwareReceipt.read(inFolder: folder) { files[FirmwareTree.image]?.sha256 }
        var changed: [String] = []
        if let receipt {
            func isAsBrought(_ file: FirmwareReceipt.File) -> Bool {
                guard let found = files[FirmwareTree.key(file.path)] else { return false }
                return found.sha256.map { $0 == file.sha256.lowercased() } ?? (found.size == Int64(file.size))
            }
            var wrong: [String] = []
            for file in receipt.files where !isAsBrought(file) {
                if FirmwareUpdateCheck.isCompared(file.path) {
                    wrong.append(file.path)
                } else {
                    changed.append(file.path)
                }
            }
            // A decoder the package did not bring is not what was installed either.
            let brought = Set(receipt.files.map { FirmwareTree.key($0.path) })
            wrong += decoders.filter { !brought.contains($0) }.compactMap { files[$0]?.path }
            guard wrong.isEmpty else { throw FirmwareFolderProblem.differsFromReceipt(wrong.sorted()) }
        }
        var used: [String] = []
        if let copy {
            used = tree.ignoring(besides: copy.info.tree, FirmwareTree.turnsUpByItself)
                .differences(from: copy.info.tree, acceptsUnread: !readsAll)
            guard used.isEmpty || wasUsed(tree, since: copy.info.tree, differences: used, receipt: receipt)
            else { throw FirmwareFolderProblem.differsFromCopy(used) }
        }
        return FirmwareFolderCheck(tree: tree, changedPackageFiles: changed.sorted(),
                                   isProven: receipt != nil || (copy != nil && used.isEmpty),
                                   usedSinceCopy: used)
    }

    /// Whether a firmware or a person made these differences: they leave a new
    /// date on what they write. Bytes that went bad keep the old one, and a
    /// folder that lost files and has nothing new was not used either.
    private static func wasUsed(_ tree: FirmwareTree, since old: FirmwareTree, differences: [String],
                                receipt: FirmwareReceipt?) -> Bool {
        func byKey(_ files: [FirmwareTree.File]) -> [String: FirmwareTree.File] {
            Dictionary(files.map { (FirmwareTree.key($0.path), $0) }) { first, _ in first }
        }
        let now = byKey(tree.files), before = byKey(old.files)
        let brought = Set((receipt?.files ?? []).map { FirmwareTree.key($0.path) })
        let shift = tree.timeShift(from: old)
        var hasNew = false
        for key in Set(differences.map(FirmwareTree.key)) {
            if FirmwareUpdateCheck.isCompared(key) { return false }
            switch (now[key], before[key]) {
            case let (file?, was?):
                let isSameDate = abs(file.modified.timeIntervalSince(was.modified) - shift) < FirmwareTree.sameDate
                if isSameDate { return false }
                hasNew = true
            case (_?, nil): hasNew = true
            case (nil, _?): if brought.contains(key) { return false }
            case (nil, nil): break // a folder
            }
        }
        return hasNew
    }
}
