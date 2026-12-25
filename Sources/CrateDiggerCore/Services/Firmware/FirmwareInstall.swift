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
    /// Whether it has PodBox's `tools/`, which not every zip brings.
    let hasTools: Bool
    /// Changes with the name, size or date of any decoder.
    let decoderMark: String

    public init(folderName: String, firmware: DeviceFirmware, receipt: FirmwareReceipt?,
                distribution: String? = nil, hasTools: Bool = false, decoderMark: String = "") {
        self.folderName = folderName
        self.firmware = firmware
        self.receipt = receipt
        self.hasTools = hasTools
        self.decoderMark = decoderMark
        let named = distribution.flatMap { line in
            FirmwareCatalogue.sources.first { line.localizedCaseInsensitiveContains($0.name) }
        }
        sourceID = receipt?.sourceID ?? named?.id ?? (firmware.flavour == .podBox ? "podbox" : nil)
    }

    public var id: String { folderName }
    public var isLive: Bool { DeviceWritePolicy.key(forRelativePath: folderName) == ".rockbox" }
    public var title: String {
        sourceID.flatMap(FirmwareCatalogue.source(id:))?.name ?? "Unknown Rockbox build"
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

/// Finds the firmware folders on a mounted iPod. Reads only.
public enum FirmwareInstallFinder {
    /// The installer's own folders that are not installs.
    private static let unfinished: Set<String> = [".rockbox-cd-new", ".rockbox-cd-ready", ".rockbox-cd-trash"]

    /// The live one first, then the parked ones by name.
    public static func installs(volumeRoot: URL) -> [FirmwareInstall] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: volumeRoot.path)) ?? []
        let found = names.compactMap { install(named: $0, volumeRoot: volumeRoot) }
        return found.sorted { ($0.isLive ? 0 : 1, $0.folderName) < ($1.isLive ? 0 : 1, $1.folderName) }
    }

    private static func install(named name: String, volumeRoot: URL) -> FirmwareInstall? {
        let key = DeviceWritePolicy.key(forRelativePath: name)
        guard key.hasPrefix(".rockbox"), !unfinished.contains(key) else { return nil }
        let folder = volumeRoot.appendingPathComponent(name, isDirectory: true)
        // Neither attribute read follows a symlink.
        func type(_ url: URL) -> FileAttributeType? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        }
        guard type(volumeRoot.appendingPathComponent(name)) == .typeDirectory,
              type(folder.appendingPathComponent("rockbox.ipod")) == .typeRegular,
              let firmware = DeviceFirmwareProbe.probe(volumeRoot: volumeRoot, folderName: name)
        else { return nil }
        let info = DeviceFirmwareProbe.readCapped(folder.appendingPathComponent("rockbox-info.txt"),
                                                  cap: DeviceFirmwareProbe.rockboxInfoCap, fileManager: .default)
        let distribution = info.flatMap {
            DeviceFirmwareProbe.configValues(String(decoding: $0, as: UTF8.self))["distribution"]
        }
        return FirmwareInstall(folderName: name, firmware: firmware,
                               receipt: FirmwareReceipt.read(inFolder: folder), distribution: distribution,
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
