import AppKit
import CrateDiggerCore
import SwiftUI

/// The Import Plays preview: what a device's play log would add to the
/// listening history, line by line, and what is left out and why. Nothing is
/// counted until Import. The words and rows are Core's (`DevicePlayText`,
/// `DevicePlayRow`); this only draws them.
final class DevicePlayImportSheetController: ThemedSheetHostingController {
    private let request: DevicePlayImportRequest
    private let maxListHeight: CGFloat
    private let onImport: () -> Void

    init(request: DevicePlayImportRequest, maxListHeight: CGFloat, onImport: @escaping () -> Void) {
        self.request = request
        self.maxListHeight = maxListHeight
        self.onImport = onImport
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        setThemedRoot(DevicePlayImportSheetView(request: request, maxListHeight: maxListHeight) { [weak self] accepted in
            guard let self else { return }
            dismiss(nil)
            // After the sheet has gone, so the result's alert has a window to show on.
            if accepted { DispatchQueue.main.async(execute: onImport) }
        })
    }

    @MainActor
    static func present(_ request: DevicePlayImportRequest, model: LibraryViewModel, from host: NSViewController) {
        host.presentAsSheet(DevicePlayImportSheetController(
            request: request, maxListHeight: DeviceReviewSheetController.maxListHeight(for: host.view.window)
        ) { [weak model] in
            model?.applyDevicePlayImport(request)
        })
    }
}

struct DevicePlayImportSheetView: View {
    @Environment(\.carbon) private var theme
    @Environment(\.carbonGeometry) private var geometry

    private let request: DevicePlayImportRequest
    private let maxListHeight: CGFloat
    /// true for Import, false for Cancel.
    private let onDecision: (Bool) -> Void
    private let sections: [(title: String, note: String?, rows: [DevicePlayRow])]

    private static let rowHeight: CGFloat = 44
    private static let headerHeight: CGFloat = 46

    init(request: DevicePlayImportRequest, maxListHeight: CGFloat, onDecision: @escaping (Bool) -> Void) {
        self.request = request
        self.maxListHeight = maxListHeight
        self.onDecision = onDecision
        let plan = request.plan
        sections = [
            ("MATCHED", nil, DevicePlayRow.counted(in: plan)),
            ("NOT MATCHED", "No track in your library has these files' tags, or they have left the device.",
             DevicePlayRow.leftOut(plan.unmatched)),
            ("MORE THAN ONE MATCH", "Several tracks in your library fit equally well.",
             DevicePlayRow.leftOut(plan.ambiguous)),
        ].filter { !$0.2.isEmpty }
    }

    private var canImport: Bool { !request.plan.items.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Plays from \(request.deviceName)")
                    .font(CarbonFont.sans(22, weight: .bold))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(DevicePlayText.summary(request.plan))
                    .font(CarbonFont.sans(13))
                    .foregroundStyle(theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 14)

            list
                .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 3) {
                ForEach(DevicePlayText.notes(request.plan) + [Self.caveat], id: \.self) { note in
                    Text(note)
                        .font(CarbonFont.sans(11))
                        .foregroundStyle(theme.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 14)

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                KeyButton(style: .normal, action: { onDecision(false) }) { Text("CANCEL") }
                    .frame(width: 104, height: geometry.keyHeight)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityHint("Closes the preview. Nothing is counted.")
                KeyButton(style: canImport ? .glowingFilled : .disabled, action: { onDecision(true) }) { Text("IMPORT") }
                    .frame(width: 104, height: geometry.keyHeight)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canImport)
                    .accessibilityHint("Adds the matched plays and skips to your listening history.")
            }
        }
        .padding(20)
        .frame(width: 640)
        .background(theme.chassis)
    }

    private static let caveat = "The iPod logs how far into a track you were when it ended, not how long you listened, "
        + "so a track you skipped through can read as played."

    // MARK: List

    /// As tall as its rows up to `maxListHeight`, then it scrolls. The rows
    /// have one height, so a log of thousands is drawn lazily.
    private var list: some View {
        let content = sections.reduce(0) { $0 + Self.headerHeight + CGFloat($1.rows.count) * Self.rowHeight }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(section.title)  \(section.rows.count)")
                            .font(CarbonFont.mono(8.5, weight: .bold))
                            .tracking(1.8)
                            .foregroundStyle(theme.ink3)
                        if let note = section.note {
                            Text(note)
                                .font(CarbonFont.sans(10.5))
                                .foregroundStyle(theme.ink3)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: Self.headerHeight, maxHeight: Self.headerHeight, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    ForEach(section.rows) { row in
                        DevicePlayRowView(row: row, isCounted: section.note == nil)
                            .frame(height: Self.rowHeight)
                    }
                }
            }
        }
        .frame(height: min(content, maxListHeight))
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.paper))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.hair.opacity(0.5), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct DevicePlayRowView: View {
    @Environment(\.carbon) private var theme
    let row: DevicePlayRow
    /// Import would add it.
    let isCounted: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(CarbonFont.sans(12.5, weight: .semibold))
                    .foregroundStyle(isCounted ? theme.ink : theme.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(row.detail)
                    .font(CarbonFont.sans(11))
                    .foregroundStyle(theme.ink3)
                    .lineLimit(1)
                    .truncationMode(isCounted ? .tail : .head)
            }
            .help(isCounted ? row.title : row.detail + "/" + row.title)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "No date")
                Text(row.heard)
            }
            .font(CarbonFont.mono(10))
            .foregroundStyle(theme.ink3)
            Text(row.isPlay ? "PLAY" : "SKIP")
                .font(CarbonFont.mono(8.5, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(row.isPlay && isCounted ? theme.orange : theme.ink3)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }
}
