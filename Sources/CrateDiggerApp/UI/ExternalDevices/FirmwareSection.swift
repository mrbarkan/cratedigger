import AppKit
import CrateDiggerCore
import SwiftUI

/// Preferences ▸ Devices ▸ Firmware: what the iPod runs, whether a newer build
/// exists, what else is parked beside it, and the buttons that open the
/// firmware sheet. Which of them show, and why one is off, is Core's
/// (`FirmwareActions`). Nothing here writes to the iPod.
struct FirmwareSection: View {
    let context: DeviceSectionContext
    let state: FirmwareState
    @Binding var preferences: PodBoxPreferences

    @State private var checksDaily = PreferencesStore.shared.checksForFirmware

    private var parked: [FirmwareInstall] { state.installs.filter { !$0.isLive } }
    private var isVerified: Bool { preferences.passedChecks.contains(FirmwareActions.m16aCheck) }
    /// The saved tick counts, not the one on screen.
    private var isVerifiedAndSaved: Bool { context.model.mayInstallFirmware(profileID: context.profileID) }

    private var actions: FirmwareActions {
        let profile = context.mountedDevice.flatMap(context.model.deviceProfile(for:))
        let isKnown = context.mountedDevice.flatMap { device in
            profile.map { context.model.isMatchedByUUID(device, $0) }
        } ?? false
        return FirmwareActions.available(
            installs: state.installs, record: state.currentRecord, previous: state.previous, copies: state.copies,
            situation: state.situation, passed: isVerifiedAndSaved ? [FirmwareActions.m16aCheck] : [],
            isMatchedByUUID: isKnown, isIPod: profile?.kind == .rockboxIPod)
    }

    var body: some View {
        let actions = actions
        Section("Firmware") {
            if let finish = actions.finish {
                LabeledContent(actions.caption ?? "") { button(finish) }
            }
            if let live = state.live {
                liveRows(live, actions: actions)
            } else if let empty = actions.emptyLine {
                caption(empty)
            }
            if actions.finish == nil, let reason = actions.caption {
                caption(reason)
            }
            if state.live != nil {
                Toggle("Verified on this iPod (M16a)", isOn: Binding(
                    get: { isVerified },
                    set: { passed in
                        if passed {
                            preferences.passedChecks.insert(FirmwareActions.m16aCheck)
                        } else {
                            preferences.passedChecks.remove(FirmwareActions.m16aCheck)
                        }
                    }
                ))
                if let unsaved = FirmwareSheetText.checkCaption(isTicked: isVerified, isSaved: isVerifiedAndSaved) {
                    caption(unsaved)
                }
            }
            // Also while the folder is away, which is in the middle of the steps.
            if !isVerifiedAndSaved, let device = context.mountedDevice {
                DisclosureGroup("How to check it") {
                    Text(verbatim: FirmwareSheetText.checkSteps(volume: device.volumeURL, deviceName: device.name)
                        .joined(separator: "\n\n"))
                        .font(.caption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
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
                let marks = FirmwareText.marks(state.installs, copies: state.copies)
                ForEach(parked) { install in
                    LabeledContent([FirmwareText.installLine(install), marks[install.folderName]].compactMap { $0 }
                        .joined(separator: " · ")) {
                        HStack {
                            Text(state.sizes[install.folderName].map {
                                ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                            } ?? "—")
                            ForEach(actions.parked[install.folderName] ?? [], id: \.title) { button($0) }
                        }
                    }
                }
            }
            if !state.copies.isEmpty || actions.putBackACopy != nil {
                LabeledContent(FirmwareSheetText.copiesLine(state.copies)) {
                    HStack {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting(state.copies.map(\.folder))
                        }
                        if let putBack = actions.putBackACopy { button(putBack) }
                    }
                }
            }
            if let tryAnother = actions.tryAnother {
                LabeledContent("Other firmwares") { button(tryAnother) }
            }
        }
        // Folder sizes are walked only while the section is on screen.
        .task(id: state.installs.map(\.installKey) + ["\(state.sizes.count)"]) {
            context.model.loadFirmwareSizes(profileID: context.profileID)
        }
    }

    private func button(_ button: FirmwareActions.Button) -> some View {
        Button(button.title) { context.model.openFirmwareSheet(button.action, profileID: context.profileID) }
            .disabled(!button.isOn)
    }

    @ViewBuilder
    private func liveRows(_ live: FirmwareInstall, actions: FirmwareActions) -> some View {
        LabeledContent(FirmwareText.installLine(live)) {
            HStack {
                if let goBack = actions.goBack { button(goBack) }
                if live.updateSource != nil {
                    Button("Check for Updates") {
                        context.model.checkFirmware(profileID: context.profileID)
                    }
                    .disabled(state.isChecking)
                }
            }
        }
        if let reason = FirmwareText.notCheckedLine(live) {
            caption(reason)
        }
        if state.isChecking {
            caption("Checking…")
        } else if let source = live.updateSource, let record = state.currentRecord {
            LabeledContent {
                if let main = actions.main { button(main) }
            } label: {
                Text(verbatim: FirmwareText.answerLine(record.answer, sourceName: source.name, release: record.release))
            }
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
                caption(FirmwareSheetText.onlyTheNewestNotes)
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
