import CrateDiggerCore
import SwiftUI

// The boards of the Setup page.

struct SetupSendingBoard: View {
    @Environment(\.carbon) private var theme
    let sending: SetupPageValues.Sending
    let main: DevicePageAction?
    let press: (DevicePagePress) -> Void

    private func change(_ change: DeviceSetupChange) { press(.setup(change)) }

    var body: some View {
        DeviceBoard {
            DeviceSettingRow(title: "Songs", note: sending.modeNote) {
                DeviceChoice(label: "Songs", options: sending.modes, selection: sending.mode) { change(.mode($0)) }
            }
            if !sending.formats.isEmpty {
                DeviceRowLine(inset: 14)
                DeviceSettingRow(title: "Format") {
                    HStack(spacing: 8) {
                        DevicePopUp(label: "Format", options: sending.formats, selection: sending.format) { change(.format($0)) }
                        if !sending.bitrates.isEmpty {
                            DevicePopUp(label: "Bitrate", options: sending.bitrates, selection: sending.bitrate) { change(.bitrate($0)) }
                        }
                    }
                }
            }
            if let older = sending.olderIPods {
                DeviceRowLine(inset: 14)
                DeviceSettingRow(title: older.title, note: older.caption) {
                    DeviceSwitch(label: older.title, isOn: older.isOn, canChange: older.canChange) {
                        change(.compatibility($0 ? .ipodLegacySafe : .generic))
                    }
                }
            }
            if !sending.layouts.isEmpty {
                DeviceRowLine(inset: 14)
                DeviceSettingRow(title: "Folder layout", note: sending.layoutNote) {
                    DeviceChoice(label: "Folder layout", options: sending.layouts, selection: sending.layout) { change(.layout($0)) }
                }
            }
            ForEach(sending.setInConversion) { line in
                DeviceRowLine(inset: 14)
                DeviceSettingRow(title: line.title, note: line.note) {
                    Text(verbatim: line.value)
                        .font(CarbonFont.sans(12))
                        .foregroundStyle(theme.ink)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if let waiting = sending.waiting {
                DeviceRowLine(inset: 14)
                DeviceSettingRow(title: waiting.title, note: waiting.note) {
                    if let again = waiting.again { DeviceActionKey(key: again, main: main) { press(.page($0)) } }
                }
            }
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: "Albums left alone", note: sending.leftAloneNote) {
                if let again = sending.askAgain { DeviceActionKey(key: again, main: main) { press(.page($0)) } }
            }
        }
    }
}

/// The first tries, each with the way to its card.
struct SetupTriesBoard: View {
    @Environment(\.carbon) private var theme
    let tries: [SetupPageValues.TryRow]
    let press: (DeviceCard.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                DeviceHeading("What was tried on it")
                Spacer(minLength: 0)
                DeviceNote(SetupPageValues.triesNote)
            }
            .padding(.horizontal, 2)
            rows
        }
    }

    private var rows: some View {
        DeviceBoard {
            ForEach(tries) { row in
                if row.id != tries.first?.id { DeviceRowLine(inset: 14) }
                HStack(spacing: 14) {
                    HStack(spacing: 14) {
                        Text(verbatim: row.title)
                            .font(CarbonFont.sans(12.5, weight: .medium))
                            .foregroundStyle(theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 7) {
                            DeviceLamp(isLit: row.works, size: 6, isWaiting: !row.works)
                            // Both, so that the keys and lamps line up.
                            ZStack(alignment: .leading) {
                                Text("Not yet").hidden()
                                Text(verbatim: row.state)
                            }
                            .font(CarbonFont.sans(12))
                            .foregroundStyle(theme.pageInks.quiet)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    ZStack(alignment: .trailing) {
                        DeviceLinkKey(title: "Show Me How") {}.hidden()
                        DeviceLinkKey(title: row.key, spoken: "\(row.key), \(row.title)", isQuiet: row.works) { press(row.action) }
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
            }
        }
    }
}

struct SetupDeviceBoard: View {
    @Environment(\.carbon) private var theme
    @Environment(\.interfaceStyle) private var interfaceStyle
    let device: SetupPageValues.Device
    let profile: ExternalDeviceProfile
    @ObservedObject var fields: DeviceTextFields
    let main: DevicePageAction?
    let press: (DevicePagePress) -> Void
    @State private var choosesPicture = false

    private static let fieldWidth: CGFloat = 170

    var body: some View {
        DeviceBoard {
            DeviceSettingRow(title: "Name and picture", note: fields.nameRefusal ?? device.nameNote) {
                HStack(spacing: 10) {
                    DeviceField(prompt: "Name", text: $fields.name,
                                saved: .init(restore: fields.restoreName, commit: { fields.commit() }))
                        .frame(width: Self.fieldWidth)
                    pictureKey
                }
            }
            if choosesPicture {
                DeviceIconPicker(selection: Binding(get: { device.picture }, set: { press(.setup(.picture($0))) }))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: "Kind") {
                DevicePopUp(label: "Kind", options: device.kinds, selection: device.kind, canChange: device.canChange) {
                    press(.setup(.kind($0)))
                }
            }
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: "Where it is", note: device.place) {
                DeviceActionKey(key: device.choosePlace, main: main) { press(.page($0)) }
            }
            .id(DevicePageSpot.Part.place)
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: "Music folder", note: fields.musicFolderSays ?? device.musicFolderNote) {
                DeviceField(prompt: "Top of the disk", icon: "folder", text: $fields.musicFolder,
                            saved: .init(restore: fields.restoreMusicFolder, commit: { fields.commit() }), canChange: device.canChange)
                    .frame(width: Self.fieldWidth)
                    .accessibilityLabel("Music folder")
            }
        }
    }

    /// Opens the pictures to choose from, under the row.
    private var pictureKey: some View {
        let shape = CarbonGeometry.styledShape(6, for: interfaceStyle)
        func press() {
            ClickPlayer.shared.play(.key)
            withCarbonMovement(CarbonMotion.panel) { choosesPicture.toggle() }
        }
        return Button(action: press) {
            DevicePicture(profile: profile, height: 30)
                .frame(width: 36, height: 38)
                .background(shape.fill(theme.pageInks.chosen))
                .overlay(shape.strokeBorder(choosesPicture ? theme.orange : theme.pageInks.edge.opacity(0.6), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.carbonHover)
        .deviceKeyFocus(press)
        .accessibilityLabel(choosesPicture ? "Hide the pictures" : "Choose another picture")
    }
}

struct SetupUpkeepBoard: View {
    @Environment(\.carbon) private var theme
    let upkeep: SetupPageValues.Upkeep
    let main: DevicePageAction?
    let press: (DevicePagePress) -> Void

    var body: some View {
        DeviceBoard(title: "Upkeep") {
            if let macFiles = upkeep.macFiles {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.pageInks.accent)
                        .accessibilityHidden(true)
                    Text(verbatim: macFiles)
                        .font(CarbonFont.sans(12))
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                DeviceRowLine(inset: 14)
            }
            DeviceSettingRow(title: "Mac leftovers", note: upkeep.macLeftovers) {
                DeviceActionKey(key: upkeep.clearNow, main: main) { press(.page($0)) }
            }
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: upkeep.clears.title, note: [upkeep.clears.caption, upkeep.whyNot].compactMap { $0 }.joined(separator: " ")) {
                DeviceSwitch(label: upkeep.clears.title, isOn: upkeep.clears.isOn, canChange: upkeep.clears.canChange) {
                    press(.setup(.cleansAfterTransfer($0)))
                }
            }
            if let looks = upkeep.looksDaily {
                DeviceRowLine(inset: 14)
                DeviceSettingRow(title: looks.title, note: looks.caption) {
                    DeviceSwitch(label: looks.title, isOn: looks.isOn, canChange: looks.canChange) {
                        press(.looksDailyForFirmware($0))
                    }
                }
            }
            DeviceRowLine(inset: 14)
            HStack(spacing: 12) {
                DeviceNote(upkeep.removeNote).frame(maxWidth: .infinity, alignment: .leading)
                DeviceActionKey(key: upkeep.remove, main: main) { press(.page($0)) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }
}
