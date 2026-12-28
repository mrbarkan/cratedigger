import AppKit
import CrateDiggerCore
import SwiftUI

/// What has to be tried once before CrateDigger changes the firmware: first
/// what it is, then its steps, those that are next on top.
struct FirmwareTryCard: View {
    @Environment(\.carbon) private var theme
    let first: FirmwarePageValues.Try
    let press: (DevicePagePress) -> Void
    @State private var showsOthers = false

    var body: some View {
        DeviceBoard {
            HStack(spacing: 12) {
                Image(systemName: first.stage == .folderAway ? "exclamationmark.circle" : "hand.raised")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.pageInks.accent)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(first.title)
                        .font(CarbonFont.sans(13, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(first.text)
                        .font(CarbonFont.sans(11.5))
                        .foregroundStyle(theme.pageInks.second)
                    if let whyNot = first.whyNot { FirmwareWhyNot(whyNot: whyNot, press: press) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                key
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            if !first.steps.isEmpty {
                DeviceRowLine()
                steps
            }
        }
    }

    /// The one that is next.
    @ViewBuilder
    private var key: some View {
        switch first.stage {
        case .notOpened:
            DeviceTextKey(title: FirmwarePageValues.Try.showKey, isOn: first.canShow, lit: true) {
                press(.card(.showFirmwareTry))
            }
        case .folderAway:
            if let look = first.look {
                DeviceTextKey(title: look.title, isOn: look.isOn, lit: true) { press(.lookForFirmware) }
                    .accessibilityHint("Press it after step 5, so that CrateDigger sees that the folder is back")
                    .carbonTip("Press it after step 5, so that CrateDigger sees that the folder is back.")
            }
        case .opened, .folderBack:
            DeviceTextKey(title: FirmwarePageValues.Try.passKey, isOn: first.canPass, lit: first.stage == .folderBack) {
                press(.passFirmwareTry)
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let copyLine = first.copyLine {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    step(copyLine)
                    DeviceTextKey(title: "Copy the Steps") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(first.copyText, forType: .string)
                    }
                }
            }
            ForEach(first.steps, id: \.self, content: step)
            if !first.otherSteps.isEmpty {
                DeviceLinkKey(title: first.otherStepsTitle, icon: showsOthers ? "chevron.up" : "chevron.down") {
                    showsOthers.toggle()
                }
                .accessibilityValue(showsOthers ? "Open" : "Closed")
                if showsOthers { ForEach(first.otherSteps, id: \.self, content: step) }
            }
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
