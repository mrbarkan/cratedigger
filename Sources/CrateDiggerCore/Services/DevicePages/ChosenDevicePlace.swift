import Foundation

/// The folder that was chosen as the place of a device. A device is told by
/// its disk, so only the top of one can be it.
public struct ChosenDevicePlace: Equatable, Sendable {
    let path: String
    /// The top of the disk it is on; nil when the system cannot say.
    let diskPath: String?
    /// The disk macOS runs from.
    let isOfThisMac: Bool

    init(path: String, diskPath: String?, isOfThisMac: Bool) {
        self.path = path
        self.diskPath = diskPath
        self.isOfThisMac = isOfThisMac
    }

    public init(_ url: URL) {
        let url = URL(fileURLWithPath: url.path, isDirectory: true).resolvingSymlinksInPath()
        let values = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeIsRootFileSystemKey])
        let disk = values?.volume?.standardizedFileURL.path
        self.init(path: url.path, diskPath: disk,
                  isOfThisMac: values?.volumeIsRootFileSystem == true || disk?.hasPrefix("/System/Volumes") == true)
    }

    /// Why it cannot be the place of `device`. nil also for the folder it is
    /// saved with, from when one could be chosen: that one still works.
    public func refusal(for device: ExternalDeviceProfile) -> String? {
        guard path != device.rootDisplayPath else { return nil }
        guard diskPath != nil, !isOfThisMac else { return "This is on the disk of this Mac. Choose the disk of \(device.name)." }
        return path == diskPath ? nil : "Choose the disk itself, not a folder on it."
    }
}
