import AppKit
import CrateDiggerCore
import SwiftUI

/// What has to be tried once before CrateDigger changes the firmware, and its
/// steps once they are asked for.
struct FirmwareTryCard: View {
    @Environment(\.carbon) private var theme
    let first: FirmwarePageValues.Try
    let press: (DevicePagePress) -> Void

    var body: some View {
        DeviceBoard {
            HStack(spacing: 12) {
                Image(systemName: first.isPassed ? "checkmark.circle" : "hand.raised")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.pageInks.accent)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(FirmwarePageValues.Try.title)
                        .font(CarbonFont.sans(13, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(FirmwarePageValues.Try.text)
                        .font(CarbonFont.sans(11.5))
                        .foregroundStyle(theme.ink2)
                    if let whyNot = first.whyNot { DeviceNote(whyNot) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !first.isOpen {
                    DeviceTextKey(title: FirmwarePageValues.Try.showKey, isOn: first.canShow, lit: true) {
                        press(.card(.showFirmwareTry))
                    }
                }
                if !first.isPassed {
                    DeviceTextKey(title: FirmwarePageValues.Try.passKey, isOn: first.canPass, lit: first.isOpen) {
                        press(.passFirmwareTry)
                    }
                    .accessibilityHint(first.canPass ? "" : "Show Me How comes first")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            if first.isOpen, !first.steps.isEmpty {
                DeviceRowLine()
                steps
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                step(first.steps[0])
                DeviceTextKey(title: "Copy the Steps") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(first.steps.joined(separator: "\n\n"), forType: .string)
                }
            }
            ForEach(first.steps.dropFirst(), id: \.self, content: step)
        }
        .padding(14)
    }

    /// The first line says what to do; what is under it is typed as it stands.
    private func step(_ text: String) -> some View {
        let lines = text.split(separator: "\n", maxSplits: 1).map(String.init)
        return VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: lines[0])
                .font(CarbonFont.sans(12))
                .foregroundStyle(theme.ink)
            if lines.count > 1 {
                Text(verbatim: lines[1])
                    .font(CarbonFont.mono(11))
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 5).fill(theme.paper))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(theme.hair, lineWidth: 1))
            }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
