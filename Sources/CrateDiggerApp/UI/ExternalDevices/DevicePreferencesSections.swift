import CrateDiggerCore
import SwiftUI

/// What a Preferences ▸ Devices section needs of the selected profile. The
/// section edits `preferences`, which Save writes; its buttons act on the
/// saved profile, so the ones that read a choice above them wait for Save.
@MainActor
struct DeviceSectionContext {
    let model: LibraryViewModel
    let profileID: UUID
    let mountedDevice: MountedDevice?
    let plays: DevicePlaysState
    /// The preferences on screen are not the saved ones.
    let hasUnsavedChanges: Bool

    var capabilities: DeviceCapabilities { mountedDevice.map { model.capabilities(for: $0) } ?? [] }
}

/// Plays from the iPod: import, undo, and whether SYNC does it.
struct DevicePlaysSection: View {
    let context: DeviceSectionContext
    @Binding var preferences: PodBoxPreferences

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

            Toggle("Bring plays back when I sync", isOn: $preferences.importsPlaysOnSync)
                .disabled(state.lastImport == nil && !preferences.importsPlaysOnSync)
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

/// Playlists on the iPod: which lists are kept there, check M7, writing them
/// now, and the ones made on the player.
struct DevicePlaylistsSection: View {
    let context: DeviceSectionContext
    @Binding var preferences: PodBoxPreferences
    @State private var playersOwn: [DevicePlaylistFile] = []
    /// The library's lists, followed one by one: this pane never observes the model.
    @State private var playlists: [Playlist] = []
    @State private var crates: [String] = []
    @State private var smartCrates: [SmartCrate] = []

    private struct Group: Identifiable {
        let title: String
        let lists: [KeptPlaylist]
        var id: String { title }
    }

    private var groups: [Group] {
        let groups = [
            Group(title: "Playlists", lists: playlists.map { KeptPlaylist(kind: .playlist, name: $0.name) }),
            Group(title: "Crates", lists: crates.map { KeptPlaylist(kind: .crate, name: $0) }),
            Group(title: "Smart crates", lists: smartCrates.map { KeptPlaylist(kind: .smartCrate, name: $0.name) }),
        ]
        // Still ticked, so they can be unticked.
        let known = Set(groups.flatMap(\.lists))
        let gone = Group(title: "Not in the library", lists: preferences.keptPlaylists.filter { !known.contains($0) })
        return (groups + [gone]).filter { !$0.lists.isEmpty }
    }

    private var passedM7: Bool { preferences.passedChecks.contains(DevicePlaylistPlanner.m7Check) }
    private var canWrite: Bool { context.capabilities.contains(.playlistCatalog) }

    var body: some View {
        Section("Playlists on the iPod") {
            caption("Ticked lists are written to the iPod's own playlist folder, with the tracks that are on it. Playlists made on the iPod are never changed.")
                .onReceive(context.model.$playlists) { playlists = $0 }
                .onReceive(context.model.$availableCrates) { crates = $0 }
                .onReceive(context.model.smartCratesModel.$crates) { smartCrates = $0 }
                .task(id: context.mountedDevice?.id) { await listPlayersOwn() }
                .onReceive(NotificationCenter.default.publisher(for: LibraryViewModel.deviceFirmwareChangedNotification)) { _ in
                    Task { await listPlayersOwn() }
                }
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(groups) { group in
                        Text(group.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(group.lists, id: \.self) { list in
                            Toggle(list.name, isOn: keeps(list))
                                .toggleStyle(.checkbox)
                                .lineLimit(1)
                        }
                    }
                    if groups.isEmpty { caption("No playlists or crates yet.") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)

            Toggle("Verified on this iPod (M7)", isOn: Binding(
                get: { passedM7 },
                set: { passed in
                    if passed {
                        preferences.passedChecks.insert(DevicePlaylistPlanner.m7Check)
                    } else {
                        preferences.passedChecks.remove(DevicePlaylistPlanner.m7Check)
                    }
                }
            ))
            caption(passedM7
                ? "The ticked lists are brought up to date after each transfer and SYNC, and by Write Playlists Now."
                : "Check one playlist first: until this is on, transfers write no playlists and Write Playlists Now writes just one. When it plays on the iPod, turn this on.")

            Button("Write Playlists Now") { context.model.writePlaylistsNow(profileID: context.profileID) }
                .disabled(!canWrite || context.hasUnsavedChanges)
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
        if context.hasUnsavedChanges { return "Press Save first; this writes the saved choices." }
        return "Writes and removes only playlists CrateDigger made. A copy of what it replaces is kept on this Mac."
    }

    private func keeps(_ list: KeptPlaylist) -> Binding<Bool> {
        Binding(
            get: { preferences.keptPlaylists.contains(list) },
            set: { isKept in
                preferences.keptPlaylists.removeAll { $0 == list }
                if isKept { preferences.keptPlaylists.append(list) }
            }
        )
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
