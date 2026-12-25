import CrateDiggerCore
import SwiftUI

/// Preferences ▸ Devices ▸ Keep on this iPod: what SYNC keeps on the device,
/// and how its space is used. One tick asks once: a ticked list's music is
/// kept, and on an iPod that takes playlists the list is written there too.
struct DeviceKeepSection: View {
    let context: DeviceSectionContext
    let isIPod: Bool
    @Binding var preferences: PodBoxPreferences

    /// The library's lists, followed one by one: this pane never observes the model.
    @State private var playlists: [String] = []
    @State private var crates: [String] = []
    @State private var smartCrates: [String] = []
    @State private var artists: [String]?
    @State private var space: DeviceSpaceUse?
    @State private var work = DeviceSyncWork()

    var body: some View {
        Section("Keep on this \(noun)") {
            DeviceKeepList(playlists: playlists, crates: crates, smartCrates: smartCrates, artists: artists,
                           noun: noun, preferences: $preferences)
                .onReceive(context.model.$playlists) { playlists = $0.map(\.name) }
                .onReceive(context.model.$availableCrates) { crates = $0 }
                .onReceive(context.model.smartCratesModel.$crates) { smartCrates = $0.map(\.name) }
                .task { artists = await context.model.libraryArtistNames() }
                .task(id: context.mountedDevice?.id) { await refresh() }
                .onReceive(NotificationCenter.default.publisher(for: LibraryViewModel.deviceFirmwareChangedNotification)) { _ in
                    Task { await refresh() }
                }

            Toggle("Verified on this \(noun) (M15)", isOn: passedM15)
            Text(preferences.passedChecks.contains(DeviceKeepPlanner.m15Check)
                ? "SYNC removes everything no longer ticked, after showing you the list."
                : "Check one album first: until this is on, a SYNC removes one album at most. When the right album is gone and the rest still plays, turn this on.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let space {
                DeviceSpaceBar(space: space)
            }
            Text(syncCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var noun: String { isIPod ? "iPod" : "device" }

    private var passedM15: Binding<Bool> {
        Binding(
            get: { preferences.passedChecks.contains(DeviceKeepPlanner.m15Check) },
            set: { passed in
                if passed {
                    preferences.passedChecks.insert(DeviceKeepPlanner.m15Check)
                } else {
                    preferences.passedChecks.remove(DeviceKeepPlanner.m15Check)
                }
            }
        )
    }

    /// What the saved ticks would have SYNC do.
    private var syncCaption: String {
        guard context.mountedDevice != nil else { return "Connect the \(noun) to see its space and what SYNC would do." }
        if context.hasUnsavedChanges { return "Press Save to see what these choices would add and remove." }
        return DeviceKeepText.preview(work, rules: preferences.keepRules, deviceName: context.mountedDevice?.name ?? "It")
    }

    /// The space is measured again only when it has changed: it asks the size
    /// of every file on the device.
    private func refresh() async {
        guard let device = context.model.mountedDevice(forProfileID: context.profileID) else {
            space = nil
            return
        }
        // A run of the firmware installer has the iPod to itself.
        guard context.model.iPodHeldByFirmware == nil else { return }
        if let profile = context.model.deviceProfile(for: device) { work = context.model.syncWork(for: profile) }
        guard space == nil || space?.free != device.volumeURL.volumeFreeBytes else { return }
        if let measured = await context.model.deviceSpaceUse(profileID: context.profileID) { space = measured }
    }
}

/// The ticks, with a filter for long lists.
struct DeviceKeepList: View {
    let playlists: [String]
    let crates: [String]
    let smartCrates: [String]
    /// nil while they are being read.
    let artists: [String]?
    let noun: String
    @Binding var preferences: PodBoxPreferences

    @State private var filter = ""

    private var rules: DeviceKeepRules { preferences.keepRules }

    var body: some View {
        let groups = DeviceKeepChoices(playlists: playlists, crates: crates, smartCrates: smartCrates,
                                       artists: artists, rules: rules, filter: filter).groups
        VStack(alignment: .leading, spacing: 10) {
            Text("SYNC copies the music of everything ticked here and offers to remove what it copied for a tick once no tick wants it. It shows the list and asks each time. What you put on the \(noun) yourself, by hand or with a transfer, always stays. With nothing ticked at all, nothing is removed.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if preferences.keptListsAreIncomplete {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Some ticks were saved or dropped by another version of CrateDigger. Nothing is removed from the \(noun) until you have checked the list below.",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("The Ticks Are Right") { preferences.keptListsAreIncomplete = false }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter", text: $filter, prompt: Text("Filter crates, playlists and artists"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                Text(rules.isEmpty ? "Nothing ticked" : "\(rules.sources.count) ticked")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(groups) { group in
                        Text(group.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(group.sources, id: \.self) { source in
                            Toggle(source.name, isOn: keeps(source))
                                .toggleStyle(.checkbox)
                                .lineLimit(1)
                        }
                    }
                    if groups.isEmpty {
                        Text(filter.isEmpty ? "No crates, playlists or artists yet." : "Nothing matches “\(filter)”.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 220)
        }
    }

    private func keeps(_ source: DeviceKeepSource) -> Binding<Bool> {
        Binding(get: { preferences.keeps(source) }, set: { preferences.setKeeps(source, $0) })
    }
}

/// One bar of the device's space by kind, with its key below.
struct DeviceSpaceBar: View {
    @Environment(\.colorScheme) private var colorScheme

    let space: DeviceSpaceUse

    /// Preferences is a stock window without a Carbon theme of its own.
    private var theme: CarbonTheme { colorScheme == .dark ? .carbon : .linen }

    private struct Part: Identifiable {
        let name: String
        let bytes: Int64
        let color: Color
        var id: String { name }
    }

    private var parts: [Part] {
        [
            Part(name: "Music", bytes: space.music, color: theme.orange),
            Part(name: "Spoken word", bytes: space.spokenWord, color: theme.sun),
            Part(name: "Video", bytes: space.video, color: theme.cyan),
            Part(name: "Other", bytes: space.other, color: theme.ink3),
            Part(name: "Free", bytes: space.free, color: .primary.opacity(0.12)),
        ].filter { $0.bytes > 0 || $0.name == "Free" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                HStack(spacing: 1) {
                    ForEach(parts) { part in
                        Rectangle()
                            .fill(part.color)
                            .frame(width: width(of: part, in: proxy.size.width))
                    }
                }
            }
            .frame(height: 12)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .accessibilityHidden(true)

            // As many lines as the names and sizes need: five do not fit on one.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .leading)],
                      alignment: .leading, spacing: 4) {
                ForEach(parts) { part in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(part.color).frame(width: 9, height: 9)
                        Text("\(part.name) \(DeviceSyncQueueSummary.byteLabel(part.bytes))")
                            .font(.caption)
                            .monospacedDigit()
                            .fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func width(of part: Part, in width: CGFloat) -> CGFloat {
        guard space.total > 0 else { return 0 }
        return max(0, width - CGFloat(parts.count - 1)) * CGFloat(part.bytes) / CGFloat(space.total)
    }
}
