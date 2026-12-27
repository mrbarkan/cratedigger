#if DEBUG
import Foundation

/// Made-up facts for `CRATEDIGGER_DEVICE_PAGE=settings:<state>`.
public enum PlayerSettingsSample: String, CaseIterable, Sendable {
    case changed
    /// As PodBox starts on a new iPod.
    case usual
    /// Settings Mode is Everything, so no row is hidden.
    case everything
    /// Than the PodBox the table is of.
    case newer
    case classic, rockbox, unreadable
    case notStarted = "not-started"
    case unplugged
    case neverSeen = "never-seen"

    public var facts: PlayerSettingsFacts {
        let isAway = self == .unplugged || self == .neverSeen
        var device = DeviceOverviewFacts(kind: .rockboxIPod, deviceName: "Demo iPod", isConnected: !isAway, isMatchedByUUID: true)
        if self == .unplugged {
            device.lastSeen.noteSettings(of: firmware, at: Date().addingTimeInterval(-4 * 86_400), volumeUUID: nil)
        }
        if self == .changed {
            device.notes = [PodBoxNote(kind: .playLogOff, text: "The play log is off on this player, so plays cannot be imported.",
                                       menuPath: PlayerSettingsTable.menuPath("play log"))]
        }
        return PlayerSettingsFacts(device: device, firmware: isAway ? nil : firmware)
    }

    private var firmware: DeviceFirmware {
        let build = RockboxBuildInfo(target: self == .classic ? "ipod6g" : "ipodvideo",
                                     version: self == .newer ? "-270115" : "-261223")
        return DeviceFirmware(flavour: self == .rockbox ? .stockRockbox : .podBox,
                              layout: self == .rockbox || self == .notStarted ? nil : 5, build: build,
                              config: PodBoxConfig(defaultConfig: nil, config: config, isUnreadable: self == .unreadable))
    }

    private var config: String {
        switch self {
        case .usual: return Self.firstLines
        case .everything: return Self.lines + "\nsettings mode: everything"
        // The Classic writes tenths.
        case .classic: return Self.lines.replacingOccurrences(of: "bass: 6", with: "bass: 60")
        default: return Self.lines
        }
    }

    private static let firstLines = """
        theme: /.rockbox/themes/scrim.cfg
        dynamic colors: on
        database artist art: on
        font: /.rockbox/fonts/18-noto-sans.fnt
        replaygain type: off
        """

    private static let lines = """
        volume limit: -6
        eq enabled: on
        sound profile: Sennheiser HD 600
        loudness: on
        bass: 6
        theme: /.rockbox/themes/iclassic_square.cfg
        dynamic colors: on
        font: /.rockbox/fonts/18-noto-sans.fnt
        backlight timeout: 90
        idle poweroff: 10
        play log: off
        database scan paths: /Music:/Podcasts
        shuffle: on
        """
}
#endif
