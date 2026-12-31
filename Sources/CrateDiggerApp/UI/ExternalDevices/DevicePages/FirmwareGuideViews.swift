import CrateDiggerCore
import SwiftUI

/// The firmwares that are not on the device yet, a line each. What else there
/// is to know is on the page each one links to.
struct FirmwaresToTry: View {
    let firmware: FirmwarePageValues
    let press: (DevicePagePress) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !firmware.toTry.isEmpty {
                FirmwarePartTitle("Try another", note: firmware.toTryNote)
                DeviceBoard {
                    ForEach(firmware.toTry) { row in
                        if row.id != firmware.toTry.first?.id { DeviceRowLine() }
                        FirmwareToTryRow(row: row, press: press)
                    }
                }
            }
            if let more = firmware.more {
                DeviceLinkKey(title: more.title, icon: "arrow.up.right") { press(.openAddress(more.page)) }
            }
        }
    }
}

private struct FirmwareToTryRow: View {
    @Environment(\.carbon) private var theme
    let row: FirmwarePageValues.GuideRow
    let press: (DevicePagePress) -> Void

    var body: some View {
        if let entry = FirmwareGuide.entry(id: row.id) {
            HStack(spacing: 14) {
                FirmwareSketch(id: row.id, width: 58)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(CarbonFont.sans(13, weight: .semibold))
                        .foregroundStyle(theme.ink)
                    DeviceNote(entry.wish, size: 12)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 10)
                DeviceLinkKey(title: "Learn More", icon: "arrow.up.right") { press(.openAddress(row.page)) }
                    .accessibilityHint(entry.name)
                if let key = row.key {
                    DeviceTextKey(title: key.title, isOn: key.isOn) { press(.card(key.action)) }
                        .accessibilityHint(entry.name)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }
}
