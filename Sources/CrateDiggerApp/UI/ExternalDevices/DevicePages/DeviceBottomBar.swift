import CrateDiggerCore
import SwiftUI

/// Along the bottom of every page of a device, Browse included: how full it
/// is, what the next Sync would do, and Sync itself.
struct DeviceBottomBar: View {
    @EnvironmentObject private var pages: DevicePagesModel

    var body: some View {
        if let bar = pages.overview?.bar {
            DeviceBottomBarContent(bar: bar, press: pages.press)
        }
    }
}

private struct DeviceBottomBarContent: View {
    @Environment(\.carbon) private var theme
    let bar: DeviceBar
    let press: (DevicePagePress) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            oneRow(legend: 14, words: 230)
            oneRow(legend: 8, words: 200)
            // Beside INSPECTOR the words and the keys get a row of their own.
            VStack(spacing: 9) {
                space(legend: 14)
                HStack(spacing: 14) {
                    words(alignment: .leading)
                    keys
                }
            }
        }
        .padding(.horizontal, DevicePageMetrics.inset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(theme.isDark ? 0.28 : 0.035))
        .overlay(alignment: .top) { DeviceRowLine() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Space and Sync")
    }

    private func oneRow(legend: CGFloat, words width: CGFloat) -> some View {
        HStack(spacing: 20) {
            space(legend: legend)
            words(alignment: bar.space == nil ? .leading : .trailing)
                .frame(width: bar.space == nil ? nil : width)
            keys
        }
    }

    @ViewBuilder
    private func space(legend: CGFloat) -> some View {
        if let space = bar.space { DeviceSpaceMeter(space: space, legendSpacing: legend) }
    }

    // MARK: - Words

    private func words(alignment: HorizontalAlignment) -> some View {
        let isTrailing = alignment == .trailing
        return VStack(alignment: alignment, spacing: 3) {
            HStack(spacing: 7) {
                if bar.isComparing { ProgressView().controlSize(.mini).accessibilityHidden(true) }
                Text(bar.headline)
                    .font(CarbonFont.sans(12, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .lineLimit(2)
            }
            if bar.note != nil || !bar.warnings.isEmpty {
                // Beside a warning only while the note keeps to one line.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        warnings
                        note.fixedSize()
                    }
                    VStack(alignment: alignment, spacing: 4) {
                        if !bar.warnings.isEmpty { HStack(spacing: 8) { warnings } }
                        note
                    }
                }
            }
        }
        .multilineTextAlignment(isTrailing ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: isTrailing ? .trailing : .leading)
        .contentShape(Rectangle())
        .carbonTip(bar.tip)
    }

    private var warnings: some View { ForEach(bar.warnings, id: \.self, content: warning) }

    @ViewBuilder
    private var note: some View {
        if let note = bar.note {
            Text(note)
                .font(CarbonFont.sans(11))
                .foregroundStyle(theme.pageInks.quiet)
                .lineLimit(2)
        }
    }

    private func warning(_ text: String) -> some View {
        Text(text)
            .font(CarbonFont.mono(8, weight: .bold))
            .tracking(1)
            .foregroundStyle(theme.pageInks.accent)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(theme.pageInks.accent.opacity(0.6), lineWidth: 0.8))
            .accessibilityLabel(text.capitalized)
    }

    // MARK: - Keys

    private var keys: some View {
        HStack(spacing: 8) {
            if bar.hasWaitingSend {
                DeviceTextKey(title: "Open CNVRT", lit: true) { press(.openConversion) }
                    .carbonTip("Show the conversion holding this send")
            } else if bar.hasQueue {
                DeviceTextKey(title: "Settings", minWidth: 76) { press(.queueSettings) }
                    .carbonTip("Open Conversion: the format and folders of this queue, and PRE-CONVERT")
                DeviceTextKey(title: "Clear", isOn: bar.canClearQueue, minWidth: 60) { press(.clearQueue) }
                    .carbonTip("Empty the queue. What was converted for it on this Mac is deleted. Nothing on the device changes.")
            }
            DeviceTextKey(title: "Sync", isOn: bar.canSync, lit: bar.isSyncLit) { press(.sync) }
                .carbonTip(bar.tip)
        }
        .fixedSize()
    }
}

/// How the device's space is used, with what each colour stands for.
private struct DeviceSpaceMeter: View {
    @Environment(\.carbon) private var theme
    let space: DeviceSpaceParts
    let legendSpacing: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                HStack(spacing: 1) {
                    ForEach(space.parts) { part in
                        Rectangle()
                            .fill(color(part.kind))
                            // `free` takes what the others leave.
                            .frame(width: part.kind == .free ? nil : width(of: part, in: proxy.size.width))
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule(style: .continuous))

            ViewThatFits(in: .horizontal) {
                legend(space.parts, spacing: legendSpacing)
                legend(space.parts, spacing: 8)
                VStack(alignment: .leading, spacing: 4) {
                    legend(space.parts.prefix(3), spacing: 14)
                    legend(space.parts.dropFirst(3), spacing: 14)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Space")
        .accessibilityValue(space.parts.map { "\($0.kind.title) \(size($0))" }.joined(separator: ", "))
    }

    private func legend(_ parts: some RandomAccessCollection<DeviceSpaceParts.Part>, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(parts) { part in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(color(part.kind)).frame(width: 7, height: 7)
                    Text(part.kind.title).font(CarbonFont.sans(10.5, weight: .medium)).foregroundStyle(theme.ink)
                    Text(size(part)).font(CarbonFont.mono(9.5)).foregroundStyle(theme.pageInks.quiet)
                }
            }
        }
        .fixedSize()
    }

    private func size(_ part: DeviceSpaceParts.Part) -> String { DeviceSyncQueueSummary.byteLabel(part.bytes) }

    /// Never too thin to see.
    private func width(of part: DeviceSpaceParts.Part, in width: CGFloat) -> CGFloat {
        max(2, width * CGFloat(part.bytes) / CGFloat(space.total))
    }

    private func color(_ kind: DeviceSpaceParts.Kind) -> Color { theme.pageInks.space[kind] ?? theme.ink4 }
}
