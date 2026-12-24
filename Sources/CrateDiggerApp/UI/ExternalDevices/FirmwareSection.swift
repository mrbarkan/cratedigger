import AppKit
import CrateDiggerCore
import SwiftUI

/// Preferences ▸ Devices ▸ Firmware: what the iPod runs, whether a newer build
/// exists, and what else is parked beside it. Reads only.
struct FirmwareSection: View {
    let context: DeviceSectionContext
    let state: FirmwareState

    @State private var checksDaily = PreferencesStore.shared.checksForFirmware

    private var parked: [FirmwareInstall] { state.installs.filter { !$0.isLive } }

    var body: some View {
        Section("Firmware") {
            if let live = state.live {
                liveRows(live)
            }
            Toggle("Look for new firmware once a day when an iPod is connected", isOn: $checksDaily)
                .onChange(of: checksDaily) { isOn in
                    PreferencesStore.shared.checksForFirmware = isOn
                    if isOn { context.model.checkDueFirmware() }
                }
            caption("For every iPod. Takes effect at once, without Save.")

            if !parked.isEmpty {
                Text("Also on this iPod")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(parked) { install in
                    LabeledContent(FirmwareText.installLine(install)) {
                        Text(state.sizes[install.folderName].map {
                            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                        } ?? "—")
                    }
                }
            }
        }
        // Folder sizes are walked only while the section is on screen.
        .task(id: state.installs.map(\.installKey) + ["\(state.sizes.count)"]) {
            context.model.loadFirmwareSizes(profileID: context.profileID)
        }
    }

    @ViewBuilder
    private func liveRows(_ live: FirmwareInstall) -> some View {
        LabeledContent(FirmwareText.installLine(live)) {
            if live.updateSource != nil {
                Button("Check for Updates") {
                    context.model.checkFirmware(profileID: context.profileID)
                }
                .disabled(state.isChecking)
            }
        }
        if let reason = FirmwareText.notCheckedLine(live) {
            caption(reason)
        }
        if state.isChecking {
            caption("Checking…")
        } else if let source = live.updateSource, let record = state.currentRecord {
            Text(FirmwareText.answerLine(record.answer, sourceName: source.name, release: record.release))
            if record.answer == .newer || record.answer == .cannotTell {
                whatsNew(source: source,
                         notes: FirmwareText.readableNotes(record.release?.notes ?? "", sourceID: source.id))
            }
        }
    }

    @ViewBuilder
    private func whatsNew(source: FirmwareSource, notes: String) -> some View {
        if !notes.isEmpty {
            DisclosureGroup("What's New") {
                // Other people's text: verbatim, so nothing in it becomes a link.
                ScrollView {
                    Text(verbatim: notes)
                        .font(.caption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 140)
                caption("These notes cover only the newest release.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // The catalogue's address, never one from the answer.
        Button("Open \(source.name)'s Page") { NSWorkspace.shared.open(source.homepage) }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
