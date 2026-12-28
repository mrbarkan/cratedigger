import CrateDiggerCore
import SwiftUI

/// What is the matter, with the key that sees to it.
struct FirmwareMessages: View {
    @Environment(\.carbon) private var theme
    let messages: [FirmwarePageValues.Message]
    let press: (DevicePagePress) -> Void
    let getToKnow: () -> Void

    var body: some View {
        DeviceBoard {
            ForEach(messages, id: \.text) { message in
                if message != messages.first { DeviceRowLine(inset: 52) }
                HStack(spacing: 12) {
                    Image(systemName: isUrgent(message) ? "exclamationmark.circle" : "info.circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.pageInks.accent)
                        .frame(width: 26)
                        .accessibilityHidden(true)
                    Text(verbatim: message.text)
                        .font(CarbonFont.sans(12.5))
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let lead = message.lead { key(lead).accessibilityHint(message.text) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(minHeight: 44)
            }
        }
    }

    private func isUrgent(_ message: FirmwarePageValues.Message) -> Bool {
        switch message.lead {
        case .key, .eject, .look: return true
        case .getToKnow, nil: return false
        }
    }

    private func key(_ lead: FirmwarePageValues.Message.Lead) -> DeviceTextKey {
        switch lead {
        case .key(let key): return DeviceTextKey(title: key.title, isOn: key.isOn, lit: true) { press(.card(key.action)) }
        case .getToKnow: return DeviceTextKey(title: "Get to Know Them", lit: true, action: getToKnow)
        case .look(let look): return DeviceTextKey(title: look.title, isOn: look.isOn, lit: true) { press(.lookForFirmware) }
        case .eject(let isOn): return DeviceTextKey(title: "Eject", isOn: isOn, lit: true) { press(.eject) }
        }
    }
}

/// Why a key is off, and what leads on.
struct FirmwareWhyNot: View {
    let whyNot: FirmwarePageValues.WhyNot
    let press: (DevicePagePress) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { DeviceNote(whyNot.text).fixedSize(); lead }
            VStack(alignment: .leading, spacing: 0) { DeviceNote(whyNot.text); lead }
        }
    }

    @ViewBuilder
    private var lead: some View {
        if let key = whyNot.key {
            DeviceLinkKey(title: key.title, isOn: key.isOn) { press(.card(key.action)) }
                .accessibilityHint(whyNot.text)
        }
    }
}

/// Three small lamps in turn while something is looked up. They stand still
/// with Reduce Motion.
private struct FirmwareWorkingLamps: View {
    @Environment(\.carbon) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: reduceMotion ? 3600 : 0.3)) { time in
            let lit = reduceMotion ? nil : Int(time.date.timeIntervalSinceReferenceDate / 0.3) % 3
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(theme.orange)
                        .frame(width: 5, height: 5)
                        .opacity(lit == nil || lit == index ? 1 : 0.25)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The firmware on the device, and its update.
struct FirmwareInUseView: View {
    @Environment(\.carbon) private var theme
    let inUse: FirmwarePageValues.InUse
    /// nil for a firmware the guide does not know.
    let sketch: String?
    let isRunning: Bool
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
                DeviceLamp(isLit: isRunning)
                Text(inUse.status)
                    .font(CarbonFont.sans(12))
                    .foregroundStyle(theme.pageInks.second)
            }
            (Text(verbatim: inUse.name).font(CarbonFont.sans(26, weight: .bold)).foregroundColor(theme.ink)
                + Text(verbatim: inUse.mark.map { "  " + $0 } ?? "").font(CarbonFont.sans(15))
                .foregroundColor(theme.pageInks.second))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if inUse.isDamaged { FirmwareDamaged() }
            if let line = inUse.line { newest(line) }
            if inUse.hasFailed, let tried = inUse.lookedLine { DeviceNote(tried) }
            keys.padding(.top, 5)
            if let whyNot = inUse.whyNot { FirmwareWhyNot(whyNot: whyNot, press: press) }
            if !isLookKeyBesideLine, let looked = inUse.lookedLine {
                HStack(spacing: 8) {
                    DeviceNote(looked)
                    if let look = inUse.look {
                        DeviceLinkKey(title: look.title, isOn: look.isOn) { press(.lookForFirmware) }
                            .accessibilityHint("Looks for a newer firmware")
                    }
                }
            }
        }
    }

    /// There is no answer yet, so looking is what to do next.
    private var isLookKeyBesideLine: Bool { inUse.hasFailed || inUse.lookedLine == nil }

    private func newest(_ line: String) -> some View {
        HStack(spacing: 9) {
            if inUse.isLooking { FirmwareWorkingLamps() }
            if inUse.hasFailed {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.pageInks.accent)
                    .accessibilityHidden(true)
            }
            Text(verbatim: line)
                .font(CarbonFont.sans(12.5))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if isLookKeyBesideLine, let look = inUse.look {
                DeviceTextKey(title: look.title, isOn: look.isOn) { press(.lookForFirmware) }
                    .accessibilityHint("Looks for a newer firmware")
            }
        }
    }

    private var hasKeys: Bool { inUse.main != nil || inUse.goBack != nil || inUse.whatsNew != nil }

    @ViewBuilder
    private var keys: some View {
        if hasKeys || inUse.homepage != nil {
            // Two long names in one row are too much for the smallest window.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { mainKeys; goBack; page }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { mainKeys; page }
                    goBack
                }
            }
        }
    }

    @ViewBuilder
    private var mainKeys: some View {
        if let main = inUse.main {
            DeviceTextKey(title: main.title, isOn: main.isOn, lit: inUse.isMainLit) { press(.card(main.action)) }
        }
        if inUse.whatsNew != nil {
            DeviceTextKey(title: showsNotes ? "Hide What's New" : "What's New", peers: ["Hide What's New"]) {
                showsNotes.toggle()
            }
        }
    }

    @ViewBuilder
    private var goBack: some View {
        if let back = inUse.goBack {
            DeviceTextKey(title: back.title, isOn: back.isOn) { press(.card(back.action)) }
        }
    }

    @ViewBuilder
    private var page: some View {
        if let homepage = inUse.homepage {
            DeviceLinkKey(title: "Open Its Page", icon: "arrow.up.right") { press(.openAddress(homepage)) }
                .accessibilityHint(inUse.name)
                .padding(.leading, hasKeys ? 4 : 0)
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
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(news.notes.enumerated()), id: \.offset) { index, line in
                        Text(verbatim: line.text)
                            .font(CarbonFont.sans(12, weight: line.isHeading ? .semibold : .regular))
                            .foregroundStyle(theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, line.isHeading && index > 0 ? 7 : 0)
                            .accessibilityAddTraits(line.isHeading ? .isHeader : [])
                    }
                }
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
    let title: String
    let others: [FirmwarePageValues.Other]
    let press: (DevicePagePress) -> Void

    var body: some View {
        DeviceBoard(title: title) {
            ForEach(others) { other in
                if other.id != others.first?.id { DeviceRowLine() }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(verbatim: other.name)
                                .font(CarbonFont.sans(12.5, weight: .semibold))
                                .foregroundStyle(theme.ink)
                            if other.isDamaged { FirmwareDamaged() }
                        }
                        let small = [other.mark, other.size].compactMap { $0 }.joined(separator: " · ")
                        if !small.isEmpty { DeviceNote(small) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 10)
                    ForEach(other.keys, id: \.title) { key in
                        DeviceTextKey(title: key.title, isOn: key.isOn) { press(.card(key.action)) }
                            .accessibilityHint(other.name)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(minHeight: 46)
            }
        }
    }
}
