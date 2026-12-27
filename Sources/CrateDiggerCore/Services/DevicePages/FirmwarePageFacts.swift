import Foundation

/// Everything the Firmware page of a device is worked out from.
public struct FirmwarePageFacts: Equatable, Sendable {
    public var deviceName: String
    /// `DeviceOverviewFacts.isIPod`: PodBox also runs on other
    /// players, which cannot make the try.
    public var isIPod: Bool
    public var isConnected: Bool
    public var isMatchedByUUID: Bool
    /// Where it is mounted now, for the steps of the try.
    public var volume: URL?
    /// Of the disk the device is saved with; empty when another one is connected.
    public var lastSeen = DeviceLastSeen()
    /// nil only until the firmware of a connected device was looked at. A
    /// device without one, or that could not be listed, has actions that say so.
    public var actions: FirmwareActions?
    /// All on the device, as last found.
    public var installs: [FirmwareInstall] = []
    /// What the probe read of `.rockbox`, also of one that cannot start.
    public var firmware: DeviceFirmware?
    public var situation: FirmwareSituation?
    /// The check of the firmware that is in use now.
    public var record: FirmwareCheckRecord?
    public var isChecking = false
    /// The owner asked for the look in `record`, since the app was opened.
    public var wasLookAskedFor = false
    /// Bytes by folder name, as far as they were counted.
    public var sizes: [String: Int64] = [:]
    /// Those of this iPod on this Mac, also while it is away.
    public var copies: [FirmwareCopy] = []
    public var notes: [PodBoxNote] = []
    /// The profile's `passedChecks`.
    public var passed: Set<String> = []
    /// `FirmwareTryOpened.contains` for this device and the disk connected now.
    public var hasOpenedTry = false
    /// `FirmwareTryOpened.hasSeenAway`, the same.
    public var hasSeenAway = false
    /// `PreferencesStore.firmwareGuideReleases`.
    public var releases = FirmwareGuideReleases()
    /// Set while firmware work holds the iPod: `FirmwarePageValues.holdLine`.
    public var holdLine: String?

    public init(deviceName: String, isIPod: Bool, isConnected: Bool, isMatchedByUUID: Bool) {
        self.deviceName = deviceName
        self.isIPod = isIPod
        self.isConnected = isConnected
        self.isMatchedByUUID = isMatchedByUUID
    }

    var noun: String { isIPod ? "iPod" : "device" }
    var live: FirmwareInstall? { installs.first(where: \.isLive) }
    /// For what is known of the iPod: also while its folder is away.
    var target: String? {
        (live?.firmware ?? firmware ?? installs.first(where: \.isAwayForTheTry)?.firmware)?.build?.target
    }
}
