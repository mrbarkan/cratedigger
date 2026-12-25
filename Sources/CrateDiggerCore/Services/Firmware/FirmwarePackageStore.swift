import Foundation

/// The downloaded zips on the Mac, in a folder for each iPod. Those of the
/// installs still on that iPod are kept: a project may replace its release,
/// and then the file cannot be had again.
public struct FirmwarePackageStore: Sendable {
    public let root: URL

    /// `root` is a folder of its own, beside that of the copies.
    public init(root: URL) {
        self.root = root
    }

    /// Where the packages and themes for one iPod are downloaded to.
    public func folder(volumeUUID: String) -> URL {
        root.appendingPathComponent(volumeUUID.uppercased(), isDirectory: true)
    }

    /// The downloads among `names`, `<sha256>.zip` or a cut-off one's `.part`,
    /// that are not the package of any install. No other file is ours.
    static func removable(_ names: [String], installed: Set<String>) -> [String] {
        let kept = Set(installed.map { $0.lowercased() + ".zip" })
        return names.filter { name in
            name.range(of: "^[0-9a-f]{64}\\.zip(\\.part)?$", options: .regularExpression) != nil
                && !kept.contains(name)
        }
    }

    /// `installed` are the packages' hashes, as the receipts on the iPod give them.
    func removeUnused(volumeUUID: String, installed: Set<String>) {
        let folder = folder(volumeUUID: volumeUUID)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in Self.removable(names, installed: installed) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
