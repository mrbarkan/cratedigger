import Foundation

/// One complete firmware folder in the root of an iPod: the live `.rockbox`,
/// or a parked one beside it.
public struct FirmwareInstall: Identifiable, Equatable, Sendable {
    public let folderName: String
    public let firmware: DeviceFirmware
    public let receipt: FirmwareReceipt?
    /// Who made it, as far as the folder tells: its receipt, then a
    /// `Distribution:` line in `rockbox-info.txt`, then PodBox's own layout.
    public let sourceID: String?
    /// Without a `rockbox.ipod` it cannot start: it can only be removed.
    public let hasImage: Bool
    /// Whether it has PodBox's `tools/`, which not every zip brings.
    let hasTools: Bool
    /// Changes with the name, size or date of any decoder.
    let decoderMark: String

    public init(folderName: String, firmware: DeviceFirmware, receipt: FirmwareReceipt?,
                distribution: String? = nil, hasImage: Bool = true, hasTools: Bool = false,
                decoderMark: String = "") {
        self.folderName = folderName
        self.firmware = firmware
        self.receipt = receipt
        self.hasImage = hasImage
        self.hasTools = hasTools
        self.decoderMark = decoderMark
        sourceID = receipt?.sourceID ?? Self.sourceID(distribution: distribution, flavour: firmware.flavour)
    }

    /// Without a receipt: what `rockbox-info.txt` says, else PodBox's own layout.
    static func sourceID(distribution: String?, flavour: RockboxFlavour) -> String? {
        let named = distribution.flatMap { line in
            FirmwareCatalogue.sources.first { line.localizedCaseInsensitiveContains($0.name) }
        }
        return named?.id ?? (flavour == .podBox ? "podbox" : nil)
    }

    public var id: String { folderName }
    public var isLive: Bool { DeviceWritePolicy.key(forRelativePath: folderName) == ".rockbox" }
    /// Under the name the steps of the first try give the live one.
    var isAwayForTheTry: Bool { FirmwareFolderName(folderName) == .away }
    public var title: String {
        sourceID.flatMap(FirmwareCatalogue.source(id:))?.name ?? "Unknown Rockbox build"
    }

    /// Two builds of one known maker. Two whose maker nobody knows can be
    /// anything.
    func isSameFirmware(as other: FirmwareInstall) -> Bool { sourceID != nil && sourceID == other.sourceID }

    /// It was added and has not run yet: the copy that was made of the folder
    /// when it was parked holds nothing but what its package brought, and a
    /// firmware writes files of its own as soon as it runs.
    func isUnused(copies: [FirmwareCopy]) -> Bool {
        guard !isLive, let receipt, let copy = copies.first(where: { $0.info.parkedAs == folderName }),
              copy.info.installID == receipt.installID else { return false }
        let brought = Set(receipt.files.map { FirmwareTree.key($0.path) })
            .union([FirmwareReceipt.fileName, FirmwareInstallPlan.ignoreMarker])
        return copy.info.tree.files.allSatisfy { brought.contains(FirmwareTree.key($0.path)) }
    }

    /// Where to look for a newer build: nil when the maker is unknown or has
    /// no file for this model. Its files are in the order that suits this install.
    public var updateSource: FirmwareSource? {
        guard let source = sourceID.flatMap(FirmwareCatalogue.source(id:)),
              let target = firmware.build?.target, source.assetNames[target] != nil
        else { return nil }
        return hasTools ? source.preferringTools : source
    }

    /// Changes when another firmware is in the folder, or other decoders for
    /// the same one, so that a stored update answer about it no longer counts.
    public var installKey: String {
        [folderName, firmware.build?.version ?? "", receipt?.installID.uuidString ?? "", decoderMark]
            .joined(separator: "|")
    }
}

/// The name of a firmware folder in the root of an iPod: `.rockbox`, or one
/// that begins with it. Two are equal when FAT takes them for one name.
public struct FirmwareFolderName: Hashable, Sendable {
    /// The one the iPod starts.
    public static let live = FirmwareFolderName(known: ".rockbox")
    /// Being built. Never an install.
    public static let new = FirmwareFolderName(known: ".rockbox-cd-new")
    /// Built and read back, about to go live.
    public static let ready = FirmwareFolderName(known: ".rockbox-cd-ready")
    /// Being removed. Never an install.
    public static let trash = FirmwareFolderName(known: ".rockbox-cd-trash")
    /// `.rockbox` while the owner does the first try (`FirmwareSheetText.checkSteps`).
    public static let away = FirmwareFolderName(known: ".rockbox-away")

    public let name: String
    private let key: String

    /// nil for anything that is not directly in the root, not a name FAT can
    /// hold, or not a firmware folder's.
    public init?(_ name: String) {
        guard !name.contains("/"), FirmwarePackage.isSafe(name),
              FirmwareTree.key(name).hasPrefix(Self.live.name) else { return nil }
        self.init(known: name)
    }

    private init(known name: String) {
        self.name = name
        key = FirmwareTree.key(name)
    }

    /// An install that is not live: neither `.rockbox` nor one of the
    /// installer's own unfinished folders.
    public var isParked: Bool { ![Self.live, .new, .ready, .trash].contains(self) }

    /// CrateDigger gave it this name. Any other parked one is the owner's.
    var isOurs: Bool { key.hasPrefix(".rockbox-cd-") }

    public static func == (one: Self, other: Self) -> Bool { one.key == other.key }
    public func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

/// Finds the firmware folders on a mounted iPod. Reads only.
public enum FirmwareInstallFinder {

    /// The live one first, then the parked ones by name. Those have a
    /// `rockbox.ipod`; one that CrateDigger parked is listed without it too, or
    /// the owner could never remove a damaged one.
    public static func installs(volumeRoot: URL) -> [FirmwareInstall] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: volumeRoot.path)) ?? []
        let found = names.compactMap { install(named: $0, volumeRoot: volumeRoot) }
        return found.sorted { ($0.isLive ? 0 : 1, $0.folderName) < ($1.isLive ? 0 : 1, $1.folderName) }
    }

    private static func install(named name: String, volumeRoot: URL) -> FirmwareInstall? {
        guard let folderName = FirmwareFolderName(name), folderName == .live || folderName.isParked,
              hasImage(folderNamed: name, volumeRoot: volumeRoot) || (folderName.isParked && folderName.isOurs)
        else { return nil }
        return describe(folderNamed: name, volumeRoot: volumeRoot)
    }

    /// The parked installs that `live` was built from, which Go Back returns
    /// to: its receipt names one by its ID, or by the hash of its image when it
    /// had no receipt. With none or more than one the owner has to choose.
    /// Reads the image of each that has no receipt.
    public static func previous(of live: FirmwareInstall, among installs: [FirmwareInstall],
                                volumeRoot: URL) -> [FirmwareInstall] {
        guard let receipt = live.receipt else { return [] }
        return installs.filter { install in
            guard !install.isLive, install.hasImage else { return false }
            if let id = receipt.builtFrom { return install.receipt?.installID == id }
            guard install.receipt == nil, let image = receipt.builtFromImageSHA256 else { return false }
            let file = volumeRoot.appendingPathComponent(install.folderName).appendingPathComponent(FirmwareTree.image)
            return (try? DeviceFileIO.sha256(of: file)) == image.lowercased()
        }
    }

    /// A folder with a `rockbox.ipod` in it, both looked at by name alone.
    static func hasImage(folderNamed name: String, volumeRoot: URL) -> Bool {
        let folder = volumeRoot.appendingPathComponent(name)
        return type(folder) == .typeDirectory && type(folder.appendingPathComponent("rockbox.ipod")) == .typeRegular
    }

    /// Does not follow a symlink.
    static func type(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// Any firmware folder, the installer's own and one without a
    /// `rockbox.ipod` too. nil when it is not a folder.
    static func describe(folderNamed name: String, volumeRoot: URL) -> FirmwareInstall? {
        let folder = volumeRoot.appendingPathComponent(name, isDirectory: true)
        guard type(volumeRoot.appendingPathComponent(name)) == .typeDirectory,
              let firmware = DeviceFirmwareProbe.probe(volumeRoot: volumeRoot, folderName: name)
        else { return nil }
        let info = DeviceFirmwareProbe.readCapped(folder.appendingPathComponent("rockbox-info.txt"),
                                                  cap: DeviceFirmwareProbe.rockboxInfoCap, fileManager: .default)
        let distribution = info.flatMap {
            DeviceFirmwareProbe.configValues(String(decoding: $0, as: UTF8.self))["distribution"]
        }
        return FirmwareInstall(folderName: name, firmware: firmware,
                               receipt: FirmwareReceipt.read(inFolder: folder), distribution: distribution,
                               hasImage: hasImage(folderNamed: name, volumeRoot: volumeRoot),
                               hasTools: type(folder.appendingPathComponent("tools")) == .typeDirectory,
                               decoderMark: decoderMark(folder: folder))
    }

    private static func decoderMark(folder: URL) -> String {
        let codecs = folder.appendingPathComponent("codecs", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: codecs.path)) ?? []
        let lines = names.filter { FirmwareUpdateCheck.isCompared("codecs/" + $0) }.sorted().map { name in
            let file = try? FileManager.default.attributesOfItem(atPath: codecs.appendingPathComponent(name).path)
            let date = (file?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(name) \(file?[.size] as? Int ?? 0) \(Int(date))"
        }
        return String(FirmwareZip.crc32(Data(lines.joined(separator: "\n").utf8)), radix: 16)
    }

    /// The iPod's model as its firmware names it, which every folder that goes
    /// live has to match: from the live one, else from a copy made of this
    /// iPod, else from a parked one. nil when none of them says.
    public static func target(of installs: [FirmwareInstall], copies: [FirmwareCopy]) -> String? {
        if let live = installs.first(where: \.isLive)?.firmware.build?.target { return live }
        for copy in copies {
            if let target = describe(folderNamed: ".rockbox", volumeRoot: copy.folder)?.firmware.build?.target {
                return target
            }
        }
        return installs.compactMap { $0.firmware.build?.target }.first
    }

    /// How much the install holds, without the Mac's `._` files. nil when
    /// `isCancelled` said to let go of the iPod.
    public static func size(of install: FirmwareInstall, volumeRoot: URL,
                            isCancelled: () -> Bool = { false }) -> (files: Int, bytes: Int64)? {
        let folder = volumeRoot.appendingPathComponent(install.folderName, isDirectory: true)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        var total: (files: Int, bytes: Int64) = (0, 0)
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys)
            ?? FileManager.DirectoryEnumerator() {
            guard !isCancelled() else { return nil }
            guard !url.lastPathComponent.hasPrefix("._"),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
            else { continue }
            total.files += 1
            total.bytes += Int64(values.fileSize ?? 0)
        }
        return total
    }
}
