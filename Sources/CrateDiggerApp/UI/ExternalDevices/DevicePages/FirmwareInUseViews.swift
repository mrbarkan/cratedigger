import CrateDiggerCore
import SwiftUI

/// What is the matter, with the key that sees to it.
struct FirmwareMessages: View {
    @Environment(\.carbon) private var theme
    let messages: [FirmwarePageValues.Message]
    let press: (DevicePagePress) -> Void

    var body: some View {
        DeviceBoard {
            ForEach(messages, id: \.text) { message in
                if message != messages.first { DeviceRowLine(inset: 52) }
                HStack(spacing: 12) {
                    Image(systemName: message.key == nil ? "info.circle" : "exclamationmark.circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.pageInks.accent)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    Text(verbatim: message.text)
                        .font(CarbonFont.sans(12.5))
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let key = message.key {
                        DeviceTextKey(title: key.title, isOn: key.isOn, lit: true) { press(.card(key.action)) }
                            .accessibilityHint(message.text)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(minHeight: 44)
            }
        }
    }
}

/// The firmware the device runs, and its update.
struct FirmwareInUseView: View {
    @Environment(\.carbon) private var theme
    let inUse: FirmwarePageValues.InUse
    /// nil for a firmware the guide does not know.
    let sketch: String?
    let isConnected: Bool
    let noun: String
    let isWide: Bool
    let press: (DevicePagePress) -> Void
    @State private var showsNotes = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 22) {
                if let sketch { FirmwareSketchPicture(id: sketch, width: 164) }
                running.frame(maxWidth: .infinity, alignment: .leading)
                if isWide, !inUse.promises.isEmpty { promises.frame(width: 282, alignment: .leading) }
            }
            if !isWide, !inUse.promises.isEmpty { promises }
            if showsNotes, let news = inUse.whatsNew { notes(news) }
        }
    }

    private var running: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                DeviceLamp(isLit: isConnected)
                Text(isConnected ? "Running on this \(noun)" : "Last seen on this \(noun)")
                    .font(CarbonFont.sans(12))
                    .foregroundStyle(theme.ink2)
            }
            (Text(verbatim: inUse.name).font(CarbonFont.sans(26, weight: .bold)).foregroundColor(theme.ink)
                + Text(verbatim: inUse.mark.map { "  " + $0 } ?? "").font(CarbonFont.sans(15)).foregroundColor(theme.ink2))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if inUse.isDamaged { FirmwareDamaged() }
            if let line = inUse.line {
                Text(verbatim: line)
                    .font(CarbonFont.sans(12.5))
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            keys.padding(.top, 5)
        }
    }

    private var hasKeys: Bool { inUse.main != nil || inUse.goBack != nil || inUse.whatsNew != nil }

    @ViewBuilder
    private var keys: some View {
        if hasKeys || inUse.homepage != nil {
            HStack(spacing: 8) {
                if let main = inUse.main {
                    DeviceTextKey(title: main.title, isOn: main.isOn, lit: true) { press(.card(main.action)) }
                }
                if inUse.whatsNew != nil {
                    DeviceTextKey(title: "What's New") { showsNotes.toggle() }
                        .accessibilityValue(showsNotes ? "Open" : "Closed")
                }
                if let back = inUse.goBack {
                    DeviceTextKey(title: back.title, isOn: back.isOn) { press(.card(back.action)) }
                }
                if let homepage = inUse.homepage {
                    DeviceLinkKey(title: "Its Page", icon: "arrow.up.right") { press(.openAddress(homepage)) }
                        .padding(.leading, hasKeys ? 4 : 0)
                }
            }
        }
    }

    private var promises: some View {
        VStack(alignment: .leading, spacing: 8) {
            DeviceHeading("When you update")
            ForEach(inUse.promises, id: \.self) { FirmwarePoint(text: $0, icon: "checkmark") }
            if let line = inUse.downloadLine { DeviceNote(line).padding(.leading, 18) }
        }
    }

    private func notes(_ news: FirmwarePageValues.WhatsNew) -> some View {
        DeviceBoard(title: "What's new") {
            // Other people's words: verbatim, so nothing in them becomes a link.
            ScrollView {
                Text(verbatim: news.notes)
                    .font(CarbonFont.sans(12))
                    .foregroundStyle(theme.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(height: 190)
            DeviceRowLine()
            DeviceNote(news.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
    }
}

private struct FirmwareDamaged: View {
    @Environment(\.carbon) private var theme

    var body: some View {
        Text("Damaged")
            .font(CarbonFont.sans(11, weight: .semibold))
            .foregroundStyle(theme.pageInks.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.pageInks.accent.opacity(0.6), lineWidth: 0.8))
    }
}

/// One point of a list, with a tick or a dot before it.
struct FirmwarePoint: View {
    @Environment(\.carbon) private var theme
    let text: String
    let icon: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: icon == "checkmark" ? 8.5 : 4, weight: .bold))
                .foregroundStyle(icon == "checkmark" ? theme.cyan : theme.pageInks.quiet)
                .frame(width: 10)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(CarbonFont.sans(12))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The other firmwares on the device.
struct FirmwareOthers: View {
    @Environment(\.carbon) private var theme
    let others: [FirmwarePageValues.Other]
    let noun: String
    let press: (DevicePagePress) -> Void

    var body: some View {
        DeviceBoard(title: "Also on this \(noun)") {
            ForEach(others) { other in
                if other.id != others.first?.id { DeviceRowLine() }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: other.line)
                            .font(CarbonFont.sans(12.5, weight: .semibold))
                            .foregroundStyle(theme.ink)
                        let small = [other.mark, other.size].compactMap { $0 }.joined(separator: " · ")
                        if !small.isEmpty { DeviceNote(small) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 10)
                    ForEach(other.keys, id: \.title) { key in
                        DeviceTextKey(title: key.title, isOn: key.isOn) { press(.card(key.action)) }
                            .accessibilityHint(other.line)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(minHeight: 46)
            }
        }
    }
}
