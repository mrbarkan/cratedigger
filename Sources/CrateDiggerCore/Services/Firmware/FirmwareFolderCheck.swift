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

    public var errorDescription: String? {
        let restore = "Put back a copy from this Mac instead."
        switch self {
        case .noImage:
            return "This firmware folder has no rockbox.ipod, so the iPod could not start it. \(restore)"
        case .damagedImage:
            return "rockbox.ipod in this folder is damaged, so the iPod could not start it. \(restore)"
        case .otherModel(""):
            return "This folder does not say which iPod its firmware is for. \(restore)"
        case .otherModel(let target):
            let model = RockboxBuildInfo(target: target, version: nil).modelName
            return "This firmware is for the \(model), not for this iPod. Choose another one."
        case .decoders:
            return "This folder's audio decoders are missing or do not match, so music would not play. \(restore)"
        case .unreadable(let paths):
            return "\(FirmwareTree.named(paths)) in this folder could not be read, so it may not start. \(restore)"
        case .differsFromReceipt(let paths):
            return "\(FirmwareTree.named(paths)) is not what CrateDigger installed. \(restore)"
        case .differsFromCopy(let paths):
            return "\(FirmwareTree.named(paths)) changed since CrateDigger copied this folder to the Mac. "
                + "Put back that copy instead."
        }
    }
}

/// A parked firmware folder that may go live: what was found in it.
public struct FirmwareFolderCheck: Sendable {
    /// Hashed.
    public let tree: FirmwareTree
    /// Files the package brought that are not as it brought them: named, not
    /// refused, since the player and the owner may change them.
    public let changedPackageFiles: [String]
    /// A receipt or a copy on the Mac says what the folder should hold.
    public let isProven: Bool

    /// The checks for a folder that is about to go live, with every file read
    /// once. `copy` is the one made when the folder was parked, when this Mac
    /// has it: then everything in the folder must be as it was. `progress`
    /// counts the bytes read, of all there are.
    public static func check(folder: URL, target: String, copy: FirmwareCopy?,
                             progress: (Int64, Int64) -> Void = { _, _ in },
                             checkpoint: () throws -> Void) throws -> FirmwareFolderCheck {
        var imageData = Data(), info = Data()
        var heads: [String: Data] = [:]
        let tree: FirmwareTree
        do {
            let listed = try FirmwareTree.read(folder: folder, isCancelled: { (try? checkpoint()) == nil })
            var done: Int64 = 0
            tree = try listed.hashed(folder: folder, checkpoint: checkpoint) { file, piece in
                done += Int64(piece.count)
                progress(done, listed.bytes)
                let key = FirmwareTree.key(file.path)
                if key == FirmwareTree.image {
                    imageData.append(piece)
                } else if key == "rockbox-info.txt" {
                    info.append(piece)
                } else if FirmwareUpdateCheck.isCompared(key), heads[key] == nil {
                    heads[key] = Data(piece.prefix(12)) // not the piece it is a part of
                }
            }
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
            var wrong: [String] = []
            for file in receipt.files
            where files[FirmwareTree.key(file.path)]?.sha256 != file.sha256.lowercased() {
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
        if let copy {
            // The installer adds a missing `database.ignore` itself, before the
            // folder goes live, and may be stopped right after.
            let differences = tree.ignoring(besides: copy.info.tree) {
                FirmwareTree.isFinderFile($0) || $0 == FirmwareInstallPlan.ignoreMarker
            }.differences(from: copy.info.tree)
            guard differences.isEmpty else { throw FirmwareFolderProblem.differsFromCopy(differences) }
        }
        return FirmwareFolderCheck(tree: tree, changedPackageFiles: changed.sorted(),
                                   isProven: receipt != nil || copy != nil)
    }
}
