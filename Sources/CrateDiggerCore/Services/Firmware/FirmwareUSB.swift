import Darwin
import Foundation
import IOKit

/// The iPod as the USB bus shows it: which connection it is, and by what names.
public struct FirmwareUSBSighting: Equatable, Sendable {
    /// The USB device's ID in the I/O registry: given once, so an iPod that
    /// left the bus and came back has another one.
    public let device: UInt64
    public let product, vendor: String?

    public init(device: UInt64, product: String?, vendor: String?) {
        self.device = device
        self.product = product
        self.vendor = vendor
    }

    /// The firmware these names prove is running, such as "PodBox media
    /// player". nil proves nothing: RockWheel gives Apple's own name, and so
    /// does PodBox with Identify As changed.
    public var firmwareName: String? {
        guard product?.localizedCaseInsensitiveContains("media player") == true else { return nil }
        return ["PodBox", "Rockbox"].first { name in
            [product, vendor].contains { $0?.localizedCaseInsensitiveContains(name) == true }
        }
    }

    /// Apple's own name: Apple's disk mode, Apple's firmware, or one that calls
    /// itself so.
    public var isNamedByApple: Bool {
        product == "iPod" && vendor?.localizedCaseInsensitiveContains("Apple") == true
    }

    public var isFirmware: Bool { firmwareName != nil }
}

public enum FirmwareUSB {
    /// The USB device a mounted volume hangs on; nil for a disk image, for a
    /// disk that is not on USB and for a path that is not where a volume is
    /// mounted. It reads the system's mount table and I/O registry only, so it
    /// never waits for a disk that hangs.
    public static func sighting(volumeRoot: URL) -> FirmwareUSBSighting? {
        guard let disk = diskName(mountedAt: volumeRoot.path),
              let matching = IOBSDNameMatching(kIOMainPortDefault, 0, disk) else { return nil }
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        // Up from the volume through its disk to the device it is plugged in as.
        while entry != IO_OBJECT_NULL, IOObjectConformsTo(entry, "IOUSBHostDevice") == 0 {
            var parent = io_registry_entry_t(IO_OBJECT_NULL)
            let found = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = found == KERN_SUCCESS ? parent : io_registry_entry_t(IO_OBJECT_NULL)
        }
        guard entry != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(entry) }

        var device: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(entry, &device) == KERN_SUCCESS else { return nil }
        func text(_ key: String) -> String? {
            IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue() as? String
        }
        return FirmwareUSBSighting(device: device, product: text("USB Product Name"),
                                   vendor: text("USB Vendor Name"))
    }

    /// "disk4s2" for what is mounted at `path`, from the system's table.
    private static func diskName(mountedAt path: String) -> String? {
        var table: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&table, MNT_NOWAIT)
        guard let table else { return nil }
        defer { free(table) }
        func text<T>(_ field: T) -> String {
            withUnsafeBytes(of: field) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        }
        for entry in UnsafeBufferPointer(start: table, count: Int(max(count, 0)))
        where text(entry.f_mntonname) == path {
            let from = text(entry.f_mntfromname)
            return from.hasPrefix("/dev/") ? String(from.dropFirst("/dev/".count)) : nil
        }
        return nil
    }
}
