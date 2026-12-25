import CrateDiggerCore
import SwiftUI

/// What a Preferences ▸ Devices section needs of the selected device, as it is
/// saved. Every change counts at once.
@MainActor
struct DeviceSectionContext {
    let model: LibraryViewModel
    let profileID: UUID
    let mountedDevice: MountedDevice?
    let plays: DevicePlaysState
    let preferences: PodBoxPreferences
    /// Changes them on the device as it is saved now.
    let change: ((inout PodBoxPreferences) -> Void) -> Void
    /// A SYNC works from its ticks and folders.
    let isSyncing: Bool

    var capabilities: DeviceCapabilities { mountedDevice.map { model.capabilities(for: $0) } ?? [] }

    func binding<Value>(_ keyPath: WritableKeyPath<PodBoxPreferences, Value>) -> Binding<Value> {
        Binding(get: { preferences[keyPath: keyPath] }, set: { value in change { $0[keyPath: keyPath] = value } })
    }

    /// The switch of a check the owner does by hand (`docs/PODBOX_CHECKS.md`).
    func passed(_ check: String) -> Binding<Bool> {
        Binding(
            get: { preferences.passedChecks.contains(check) },
            set: { passed in
                change {
                    if passed { $0.passedChecks.insert(check) } else { $0.passedChecks.remove(check) }
                }
            }
        )
    }
}

/// Plays from the iPod: import, undo, and whether SYNC does it.
struct DevicePlaysSection: View {
    let context: DeviceSectionContext

    private var state: DevicePlaysState { context.plays }

    var body: some View {
        Section("Plays from the iPod") {
            HStack {
                Button("Import Plays…") { context.model.importDevicePlays(profileID: context.profileID) }
                    .disabled(!context.capabilities.contains(.playbackLogImport))
                Button("Undo Last Import…") { context.model.undoLastPlayImport(profileID: context.profileID) }
                    .disabled(state.lastImport == nil)
            }
            caption(importCaption)
            if let last = state.lastImport {
                caption("Last import: \(last.date.formatted(date: .abbreviated, time: .shortened)), "
                    + DevicePlayText.counts(plays: last.plays, skips: last.skips) + ".")
            }

            Toggle("Bring plays back when I sync", isOn: context.binding(\.importsPlaysOnSync))
                .disabled(state.lastImport == nil && !context.preferences.importsPlaysOnSync)
            caption(state.lastImport == nil
                ? "Import plays once by hand first, so you have seen what is counted. Then this can be turned on."
                : "Every SYNC first counts the new plays and skips on the iPod, without showing the preview, and says how many in its summary.")
        }
    }

    private var importCaption: String {
        let what = "Adds what you played and skipped on the iPod to your play counts, STATS and smart crates. You see the list first; the iPod is only read."
        guard context.mountedDevice != nil else { return what + " Connect the iPod to import." }
        guard context.capabilities.contains(.playbackLogImport) else { return DevicePlayImporter.noLog }
        guard let notice = DevicePlayText.notice(newPlays: state.newPlays) else { return what }
        return "\(notice.lowercased()) waiting. " + what
    }
}

/// Playlists on the iPod: check M7, writing the ticked lists now, and the
/// ones made on the player. The ticks are in `DeviceKeepSection`.
struct DevicePlaylistsSection: View {
    let context: DeviceSectionContext
    @State private var playersOwn: [DevicePlaylistFile] = []

    private var passedM7: Bool { context.preferences.passedChecks.contains(DevicePlaylistPlanner.m7Check) }
    private var canWrite: Bool { context.capabilities.contains(.playlistCatalog) }

    var body: some View {
        Section("Playlists on the iPod") {
            caption("The playlists, crates and smart crates ticked above are also written to the iPod's own playlist folder, with the tracks that are on it. Playlists made on the iPod are never changed.")
                .task(id: context.mountedDevice?.id) { await listPlayersOwn() }
                .onReceive(NotificationCenter.default.publisher(for: LibraryViewModel.deviceFirmwareChangedNotification)) { _ in
                    Task { await listPlayersOwn() }
                }
            Toggle("Verified on this iPod (M7)", isOn: context.passed(DevicePlaylistPlanner.m7Check))
            caption(passedM7
                ? "The ticked lists are brought up to date after each transfer and SYNC, and by Write Playlists Now."
                : "Check one playlist first: until this is on, transfers write no playlists and Write Playlists Now writes just one. When it plays on the iPod, turn this on.")

            Button("Write Playlists Now") { context.model.writePlaylistsNow(profileID: context.profileID) }
                .disabled(!canWrite)
            caption(writeCaption)

            if !playersOwn.isEmpty {
                Text("Made on the iPod")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(playersOwn, id: \.self) { file in
                    LabeledContent(file.name) {
                        Button("Import to Library") {
                            context.model.importPlayersPlaylist(file, profileID: context.profileID)
                        }
                        .accessibilityLabel("Import \(file.name) to Library")
                    }
                }
                caption("Makes a new playlist here of the tracks your library has. The one on the iPod stays as it is.")
            }
        }
    }

    private var writeCaption: String {
        if context.mountedDevice == nil { return "Connect the iPod to write playlists." }
        if !canWrite { return DevicePlaylistPlanner.noCatalog }
        return "Writes and removes only playlists CrateDigger made. A copy of what it replaces is kept on this Mac."
    }

    private func listPlayersOwn() async {
        playersOwn = await context.model.playersOwnPlaylists(profileID: context.profileID)
    }
}

private func caption(_ text: String) -> some View {
    Text(text)
        .font(.caption)
        .foregroundStyle(.secondary)
}
