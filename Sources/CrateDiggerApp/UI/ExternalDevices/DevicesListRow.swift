import CrateDiggerCore
import Foundation

/// A saved device in Preferences: what it is and whether it is here.
struct DevicesListRow: Identifiable, Equatable {
    let id: UUID
    let name: String
    let kind: String
    /// "Connected", "Last seen 24 Dec" or "Not connected", as on its Overview.
    let status: String
    let isConnected: Bool
    /// nil: there is no picture of it, only a symbol of its kind.
    let pictureID: String?
    let symbolName: String

    /// The page Open leads to.
    static let opens = DevicePage.overview

    static func rows(_ saved: [ExternalDeviceProfile], connected: Set<UUID>,
                     lastSeen: (ExternalDeviceProfile) -> DeviceLastSeen) -> [DevicesListRow] {
        saved.map { profile in
            let isConnected = connected.contains(profile.id)
            return DevicesListRow(
                id: profile.id, name: profile.name, kind: profile.kind.title,
                status: DeviceGlance.status(isConnected: isConnected, lastSeen: lastSeen(profile)),
                isConnected: isConnected, pictureID: profile.pictureID, symbolName: profile.symbolName)
        }
    }
}
