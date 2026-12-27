import Foundation

/// The pages of a device in the main window, in the order of their keys.
public enum DevicePage: String, CaseIterable, Codable, Sendable {
    case browse, overview, music, artwork, firmware, settings, setup

    public var title: String {
        switch self {
        case .browse: return "Browse"
        case .overview: return "Overview"
        case .music: return "Music"
        case .artwork: return "Artwork"
        case .firmware: return "Firmware"
        case .settings: return "iPod Settings"
        case .setup: return "Setup"
        }
    }
}

/// What decides which pages a device has. The last three are what is found
/// now, or was when it was last seen.
public struct DevicePageFacts: Equatable, Sendable {
    public var kind: ExternalDeviceKind
    public var hasRockboxFolder, hasFirmwareCopy, hasUnfinishedFirmware: Bool

    public init(kind: ExternalDeviceKind, hasRockboxFolder: Bool, hasFirmwareCopy: Bool, hasUnfinishedFirmware: Bool) {
        self.kind = kind
        self.hasRockboxFolder = hasRockboxFolder
        self.hasFirmwareCopy = hasFirmwareCopy
        self.hasUnfinishedFirmware = hasUnfinishedFirmware
    }

    /// Until a device was looked at, and while it is away, what was last seen
    /// on it counts too.
    public func adding(_ lastSeen: DeviceLastSeen, isLookedAt: Bool) -> DevicePageFacts {
        guard !isLookedAt, let seen = lastSeen.connected?.value else { return self }
        return DevicePageFacts(kind: kind, hasRockboxFolder: hasRockboxFolder || seen.hasRockboxFolder,
                               hasFirmwareCopy: hasFirmwareCopy || seen.hasFirmwareCopy,
                               hasUnfinishedFirmware: hasUnfinishedFirmware || seen.hasUnfinishedFirmware)
    }
}

public enum DevicePages {
    /// Those that exist so far. A page not built yet is no key in the row.
    public static let built: [DevicePage] = [.browse, .overview, .music, .artwork, .firmware, .settings, .setup]

    /// PodBox also runs on players that are not iPods, so what was found
    /// counts as well as the kind.
    public static func pages(_ facts: DevicePageFacts) -> [DevicePage] {
        let hasFirmware = facts.kind == .rockboxIPod || facts.hasRockboxFolder || facts.hasFirmwareCopy
            || facts.hasUnfinishedFirmware
        return DevicePage.allCases.filter { hasFirmware || ($0 != .firmware && $0 != .settings) }
    }
}

/// What can happen while a device is on screen that may turn the page.
public enum DevicePageEvent: Sendable, Equatable {
    case search, reveal, columnsOrGallery, sameSourceRefreshed, backgroundJobEnded
    case chose(DevicePage)
}

/// Per saved device, until the app quits.
public struct DevicePageState: Equatable, Sendable {
    private var chosen: [UUID: DevicePage] = [:]

    public init() {}

    public func page(for profileID: UUID, among pages: [DevicePage]) -> DevicePage {
        guard let page = chosen[profileID], pages.contains(page) else { return .overview }
        return page
    }

    public mutating func handle(_ event: DevicePageEvent, profileID: UUID) {
        switch event {
        case .search, .reveal, .columnsOrGallery: chosen[profileID] = .browse
        case .chose(let page): chosen[profileID] = page
        case .sameSourceRefreshed, .backgroundJobEnded: break
        }
    }

    /// For a device that was removed.
    public mutating func forget(profileID: UUID) {
        chosen[profileID] = nil
    }

    /// What the panel draws: Browse while CNVRT or the theme picker is open,
    /// without forgetting the page.
    public func shown(for profileID: UUID, among pages: [DevicePage], rightColumnTaken: Bool) -> DevicePage {
        rightColumnTaken ? .browse : page(for: profileID, among: pages)
    }
}
