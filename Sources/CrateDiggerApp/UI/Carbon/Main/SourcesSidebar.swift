import CrateDiggerCore
import SwiftUI

struct SourcesSidebar: View {
    @Environment(\.carbon) private var theme
    @EnvironmentObject private var model: LibraryViewModel
    /// Smart crates and their counts. Its own object, so a count landing
    /// after a play redraws this sidebar and nothing else.
    @EnvironmentObject private var smartCrates: SmartCratesModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showingPlaylistSheet = false
    @State private var newPlaylistName = ""
    @State private var showingCrateSheet = false
    @State private var newCrateName = ""
    @State private var targetedCrate: String? = nil
    @State private var targetedPlaylist: String? = nil
    @State private var targetedDevice: MountedDevice.ID? = nil
    @State private var editTarget: SidebarEditTarget? = nil
    @State private var editText: String = ""
    @FocusState private var editFieldFocused: Bool
    @State private var collapsedSections: Set<String> = Set(PreferencesStore.shared.collapsedSourceSections)

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    sectionHeader("Prep Crate", trailing: "")
                    sectionRows("Prep Crate") {
                    sidebarItem(
                        icon: Image(systemName: "tray.and.arrow.down"),
                        title: "Prep Crate",
                        count: "\(model.prepCrateTracks.count)",
                        selected: model.currentSource == .prepCrate,
                        action: { model.selectSource(.prepCrate) }
                    )
                    // Lazy: resolving the selection is a pass over the whole source.
                    .lazyContextMenu {
                        let selected = model.selectedTracksForCrateAdd()
                        if !selected.isEmpty {
                            Button("Add \(selected.count) selected to \(model.targetCrateName)") {
                                model.addSelectionToCrate(crateName: model.targetCrateName)
                            }
                            Divider()
                        }
                        if !model.prepCrateTracks.isEmpty {
                            ForEach(model.availableCrates, id: \.self) { crateName in
                                Button("Add all to \(crateName)") {
                                    model.addItemsToCrate(model.prepCrateTracks.map { "track::" + $0.track.id.uuidString }, crateName: crateName)
                                }
                            }
                            Divider()
                            Button("Clear Prep Crate", role: .destructive) {
                                model.clearPrepCrate()
                            }
                        }
                    }
                    }

                    HStack {
                        sectionHeader("Local Library", trailing: "")
                        Spacer()
                        // A crate you fill, or one that fills itself from rules.
                        Menu {
                            Button("New Crate…") { showingCrateSheet = true }
                            Button("New Smart Crate…") { model.newSmartCrate() }
                                .disabled(!model.canEditSmartCrates)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(theme.ink2)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .padding(.trailing, 12)
                        .padding(.top, 10)
                    }
                    
                    sectionRows("Local Library") {
                    sidebarItem(
                        icon: Image(systemName: "square.stack"),
                        title: "All Records",
                        count: "\(model.allRecordsMatchCount ?? model.allRecordsCount)",
                        selected: model.currentSource == .localAll,
                        matching: model.allRecordsMatchCount,
                        action: { model.selectSource(.localAll) }
                    )
                    }

                    // Outside sectionRows on purpose: collapsing Local Library
                    // folds the crates away *except* the one you're listening
                    // to, so the record playing never disappears from the list.
                    ForEach(visibleCrateEntries) { entry in
                        if case .smart(let name) = entry {
                            smartCrateRow(name)
                        } else {
                        let crateName = entry.name
                        HStack {
                            crateLabel(crateName)
                        }
                        // Removal lives in the right-click menu (below), not an
                        // always-visible trash button.
                        .contextMenu {
                            Button("Set as Target Crate") {
                                model.targetCrateName = crateName
                            }
                            if crateName != LibraryViewModel.personalCrateName {
                                Button("Rename") {
                                    beginRename(.crate(crateName), current: crateName)
                                }
                                Button("Delete Crate…", role: .destructive) {
                                    model.deleteCrate(name: crateName)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(targetedCrate == crateName ? theme.cyan : Color.clear, lineWidth: 1.5)
                        )
                        // A cursor-driven highlight, like every hover ring.
                        .animation(CarbonMotion.hover, value: targetedCrate == crateName)
                        .draggable("crate::" + crateName)
                        .dropDestination(for: String.self) { items, _ in
                            // A crate dragged onto another reorders the list; any other
                            // payload (track/artist/album) adds those tracks to this crate.
                            if let dragged = items.first(where: { $0.hasPrefix("crate::") }) {
                                model.moveCrate(String(dragged.dropFirst("crate::".count)), before: crateName)
                            } else {
                                model.addItemsToCrate(items, crateName: crateName)
                            }
                            return true
                        } isTargeted: { targeted in
                            if targeted {
                                targetedCrate = crateName
                            } else if targetedCrate == crateName {
                                targetedCrate = nil
                            }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            model.addURLsToCrate(urls, crateName: crateName)
                            return true
                        } isTargeted: { targeted in
                            if targeted {
                                targetedCrate = crateName
                            } else if targetedCrate == crateName {
                                targetedCrate = nil
                            }
                        }
                        }
                    }

                    sectionHeader("Remote Library", trailing: "")
                    sectionRows("Remote Library") {
                    sidebarItem(
                        icon: Image(systemName: "cloud"),
                        title: "Subsonic / Navidrome",
                        count: "\(model.currentSource == .remote ? model.index.allTracks.count : 0)",
                        selected: model.currentSource == .remote,
                        action: { model.selectSource(.remote) }
                    )
                    }

                    HStack {
                        sectionHeader("Radio / Streams", trailing: "")
                        Spacer()
                        Button(action: { model.showingAddStreamSheet = true }) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(theme.ink2)
                        }
                        .buttonStyle(.carbonHover)
                        .padding(.trailing, 12)
                        .padding(.top, 10)
                        .carbonTip("Add a YouTube stream source")
                    }

                    sectionRows("Radio / Streams") {
                    sidebarItem(
                        icon: Image(systemName: "dot.radiowaves.left.and.right"),
                        title: "All Streams",
                        count: "\(model.streams.count)",
                        selected: isSelectedRadio(nil),
                        action: { model.enterRadio(category: nil) }
                    )

                    ForEach(model.streamCategories, id: \.self) { category in
                        sidebarItem(
                            icon: Image(systemName: category.iconName),
                            title: category.title,
                            count: category == .youtubeLive
                                ? "LIVE" : "\(model.streamCount(in: category))",
                            selected: isSelectedRadio(category),
                            action: { model.enterRadio(category: category) }
                        )
                    }
                    }

                    if !model.mountedCDs.isEmpty {
                        sectionHeader("CD Drives", trailing: "")
                        sectionRows("CD Drives") {
                        // RIP lives in the disc bar above the CD's tracks,
                        // beside the identity it depends on.
                        ForEach(model.mountedCDs) { cd in
                            sidebarItem(
                                icon: Image(systemName: "opticaldisc"),
                                title: cd.name,
                                count: "\(cd.tracks.count)",
                                selected: isSelectedCD(cd.volumeURL.path),
                                action: { model.selectSource(.cd(volumePath: cd.volumeURL.path)) }
                            )
                        }
                        }
                    }

                    HStack {
                        sectionHeader("Devices", trailing: "")
                        Spacer()
                        AddDeviceMenu(find: model.devicesToAdd, add: { profile in
                            if isCollapsed("Devices") { toggleSection("Devices") }
                            model.addDevice(profile)
                        }) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(theme.ink2)
                        }
                        .buttonStyle(.carbonHover)
                        .padding(.trailing, 12)
                        .padding(.top, 10)
                        .carbonTip("Add a device")
                    }

                    sectionRows("Devices") {
                        ForEach(model.mountedDevices) { device in
                            VStack(alignment: .leading, spacing: 4) {
                                sidebarItem(
                                    icon: deviceIcon(for: device),
                                    title: device.name,
                                    count: isSelectedDevice(device.volumeURL.path) ? "\(model.index.allTracks.count)" : "—",
                                    selected: isSelectedDevice(device.volumeURL.path),
                                    action: { model.selectSource(.device(volumePath: device.volumeURL.path)) }
                                )
                                .lazyContextMenu {
                                    if model.firmware(for: device) != nil {
                                        Button("Send Videos…") { model.sendVideos(to: device) }
                                        Divider()
                                    }
                                    Button("Clean Up Mac Files…") { model.cleanUpMacFiles(device: device, scope: nil) }
                                        .disabled(!model.capabilities(for: device).contains(.appleDoubleSweep)
                                                  || model.isDeviceBusy)
                                    if model.capabilities(for: device).contains(.centralPeopleArtwork),
                                       let profile = model.deviceProfile(for: device) {
                                        Button("Artist Pictures…") { model.showArtistPictures(profileID: profile.id) }
                                    }
                                    if model.capabilities(for: device).contains(.playbackLogImport),
                                       let profile = model.deviceProfile(for: device) {
                                        Button("Import Plays…") { model.importDevicePlays(profileID: profile.id) }
                                            .disabled(model.isDeviceBusy)
                                        Button("Undo Last Import…") { model.undoLastPlayImport(profileID: profile.id) }
                                            .disabled(model.devicePlays[profile.id]?.lastImport == nil)
                                    }
                                    Divider()
                                    Button("Eject") { model.ejectDevice(device) }
                                        .disabled(model.isDeviceBusy)
                                }
                                if let profile = model.deviceProfile(for: device),
                                   case let work = model.syncWork(for: profile), work.isLive {
                                    Button(action: { model.syncDevice(profileID: profile.id) }) {
                                        Text(work.trackCount > 0 ? "SYNC \(work.trackCount)" : "SYNC")
                                            .font(CarbonFont.mono(8, weight: .bold))
                                            .foregroundColor(theme.accentInk)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(theme.orange)
                                            .cornerRadius(4)
                                    }
                                    .buttonStyle(.carbonHover)
                                    .padding(.leading, 36)
                                    .padding(.bottom, 6)
                                    .carbonTip(work.hasMoreThanQueue
                                               ? "Bring \(device.name) in step with what is ticked for it"
                                               : "Copy \(work.queued) queued track\(work.queued == 1 ? "" : "s") onto \(device.name)")
                                }
                            }
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(targetedDevice == device.id ? theme.cyan : Color.clear, lineWidth: 1.5)
                            )
                            .animation(CarbonMotion.hover, value: targetedDevice == device.id)
                            // Videos open the videos sheet; anything else goes
                            // to the Prep Crate, as a drop on the window does.
                            .dropDestination(for: URL.self) { urls, _ in
                                model.dropFiles(urls, on: device)
                                return true
                            } isTargeted: { targeted in
                                if targeted {
                                    targetedDevice = device.id
                                } else if targetedDevice == device.id {
                                    targetedDevice = nil
                                }
                            }
                        }
                        ForEach(model.offlineDeviceProfiles) { profile in
                            sidebarItem(
                                icon: offlineDeviceIcon(for: profile),
                                title: profile.name,
                                count: model.syncQueueCounts[profile.id].map { "\($0) queued" } ?? "—",
                                selected: isSelectedOfflineDevice(profile.id),
                                action: { model.selectSource(.offlineDevice(profileID: profile.id)) }
                            )
                            .opacity(0.55)
                        }
                    }

                    HStack {
                        sectionHeader("Playlists", trailing: "")
                        Spacer()
                        Button(action: { showingPlaylistSheet = true }) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(theme.ink2)
                        }
                        .buttonStyle(.carbonHover)
                        .padding(.trailing, 12)
                        .padding(.top, 10)
                    }
                    
                    sectionRows("Playlists") {
                    ForEach(model.playlists) { pl in
                        HStack {
                            playlistLabel(pl)
                        }
                        // Removal lives in the right-click menu (below), not an
                        // always-visible trash button.
                        .contextMenu {
                            Button("Rename") {
                                beginRename(.playlist(pl.name), current: pl.name)
                            }
                            Button("Delete Playlist…", role: .destructive) {
                                model.deletePlaylist(name: pl.name)
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(targetedPlaylist == pl.name ? theme.cyan : Color.clear, lineWidth: 1.5)
                        )
                        .animation(CarbonMotion.hover, value: targetedPlaylist == pl.name)
                        .dropDestination(for: String.self) { items, _ in
                            model.addItemsToPlaylist(items, playlistName: pl.name)
                            return true
                        } isTargeted: { targeted in
                            if targeted {
                                targetedPlaylist = pl.name
                            } else if targetedPlaylist == pl.name {
                                targetedPlaylist = nil
                            }
                        }
                    }
                    }
                }
            }
        }
        .sheet(isPresented: $showingPlaylistSheet) {
            playlistCreationSheet
        }
        .sheet(isPresented: $showingCrateSheet) {
            crateCreationSheet
        }
        .onAppear {
            model.refreshCDs()
            model.refreshDevices()
        }
    }

    private func isSelectedPlaylist(_ name: String) -> Bool {
        if case .playlist(let currentName) = model.currentSource {
            return currentName == name
        }
        return false
    }

    private func isSelectedCrate(_ name: String) -> Bool {
        if case .localCrate(let currentName) = model.currentSource {
            return currentName == name
        }
        return false
    }

    private func isSelectedCD(_ path: String) -> Bool {
        if case .cd(let currentPath) = model.currentSource {
            return currentPath == path
        }
        return false
    }

    private func isSelectedDevice(_ path: String) -> Bool {
        if case .device(let currentPath) = model.currentSource {
            return currentPath == path
        }
        return false
    }

    private func isSelectedOfflineDevice(_ id: UUID) -> Bool {
        if case .offlineDevice(let current) = model.currentSource {
            return current == id
        }
        return false
    }

    private func isSelectedRadio(_ category: RadioCategory?) -> Bool {
        if case .radio(let current) = model.currentSource {
            return current == category
        }
        return false
    }

    private var playlistCreationSheet: some View {
        VStack(spacing: 20) {
            Text("Create Playlist".uppercased())
                .font(CarbonFont.mono(11, weight: .bold))
                .tracking(2)
            TextField("Playlist Name", text: $newPlaylistName)
                .textFieldStyle(.roundedBorder)
            nameProblem(newPlaylistName, existing: model.playlists.map(\.name))
            HStack {
                Button("Cancel") {
                    showingPlaylistSheet = false
                    newPlaylistName = ""
                }
                Spacer()
                Button("Create") {
                    if model.createPlaylist(name: newPlaylistName) {
                        showingPlaylistSheet = false
                        newPlaylistName = ""
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!CrateNameValidator.validate(newPlaylistName, existing: model.playlists.map(\.name)).isValid)
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    /// Why Create is disabled, once there is something typed to judge.
    @ViewBuilder
    private func nameProblem(_ name: String, existing: [String]) -> some View {
        if !name.isEmpty, case .invalid(let reason) = CrateNameValidator.validate(name, existing: existing) {
            Text(reason)
                .font(.caption)
                .foregroundStyle(theme.red)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var crateCreationSheet: some View {
        VStack(spacing: 20) {
            Text("Create Crate".uppercased())
                .font(CarbonFont.mono(11, weight: .bold))
                .tracking(2)
            TextField("Crate Name", text: $newCrateName)
                .textFieldStyle(.roundedBorder)
            nameProblem(newCrateName, existing: model.availableCrates)
            if let clash = smartCrateClash {
                Text(clash)
                    .font(.caption)
                    .foregroundStyle(theme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") {
                    showingCrateSheet = false
                    newCrateName = ""
                }
                Spacer()
                Button("Create") {
                    if model.createCrate(name: newCrateName) {
                        showingCrateSheet = false
                        newCrateName = ""
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!CrateNameValidator.validate(newCrateName, existing: model.availableCrates).isValid
                          || smartCrateClash != nil)
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    /// A crate may not take a smart crate's name: they share this list.
    private var smartCrateClash: String? {
        guard case .ok(let name) = CrateNameValidator.validate(newCrateName, existing: model.availableCrates)
        else { return nil }
        return model.smartCrateNameClash(name)
    }

    private func isCollapsed(_ title: String) -> Bool { collapsedSections.contains(title) }

    /// Every crate and smart crate as one list (`SmartCrateSidebar.entries`),
    /// or, when Local Library is collapsed, just the one the current queue is
    /// playing from.
    private var visibleCrateEntries: [SidebarCrateEntry] {
        guard isCollapsed("Local Library") else {
            return SmartCrateSidebar.entries(crates: model.availableCrates,
                                             smartCrates: smartCrates.crates.map(\.name))
        }
        if let crate = model.playingCrateName { return [.crate(crate)] }
        if let smart = model.playingSmartCrateName { return [.smart(smart)] }
        return []
    }

    /// A section's rows, hidden while its header is collapsed.
    @ViewBuilder
    private func sectionRows<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        if !isCollapsed(title) { content() }
    }

    private func toggleSection(_ title: String) {
        if !collapsedSections.insert(title).inserted { collapsedSections.remove(title) }
        PreferencesStore.shared.collapsedSourceSections = Array(collapsedSections).sorted()
    }

    private func sectionHeader(_ title: String, trailing: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "chevron.down")
                .font(.system(size: 7, weight: .bold))
                .rotationEffect(.degrees(isCollapsed(title) ? -90 : 0))
            Text(title.uppercased())
            Spacer()
            Text(trailing)
        }
        .font(CarbonFont.mono(8.5, weight: .semibold))
        .tracking(2.2)
        .foregroundStyle(theme.ink4)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 3)
        .contentShape(Rectangle())
        .onTapGesture {
            // Rows below slide to make room or close the gap: a movement,
            // on the same spring as the panes around the sidebar.
            withAnimation(CarbonMotion.movement(CarbonMotion.panel, reduceMotion: reduceMotion)) {
                toggleSection(title)
            }
        }
    }

    /// Device rows show the real thing: the picture on the device's own page,
    /// else the volume's Finder icon.
    @ViewBuilder
    private func deviceIcon(for device: MountedDevice) -> some View {
        if let picture = model.deviceProfile(for: device)?.pictureID {
            devicePicture(picture)
        } else {
            DeviceSystemIcons.sidebarImage(NSWorkspace.shared.icon(forFile: device.volumeURL.path), points: 16)
        }
    }

    /// Offline profiles have no mounted volume to ask Finder about — use the
    /// profile's picture, else a symbol of its kind.
    @ViewBuilder
    private func offlineDeviceIcon(for profile: ExternalDeviceProfile) -> some View {
        if let picture = profile.pictureID {
            devicePicture(picture)
        } else {
            Image(systemName: profile.symbolName)
        }
    }

    @ViewBuilder
    private func devicePicture(_ id: String) -> some View {
        if let portrait = DeviceSystemIcons.image(for: id) {
            DeviceSystemIcons.sidebarImage(portrait, points: 16)
        } else {
            IPodIcon(id: id, height: 16)
        }
    }

    /// True for a crate the live search found nothing in.
    private func emptyOfMatches(_ matching: Int?) -> Bool {
        matching.map { $0 == 0 } ?? false
    }

    private func sidebarItem(
        icon: some View,
        title: String,
        count: String,
        selected: Bool,
        disabled: Bool = false,
        /// A match count rather than a crate size: shown in the search's own
        /// colour, and greyed to half when it is zero so a crate holding
        /// nothing recedes instead of vanishing. The list must not reshuffle
        /// under the cursor while you type.
        matching: Int? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: { if !disabled { action() } }) {
            HStack(spacing: 8) {
                icon
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(iconColor(selected: selected, disabled: disabled))
                    .frame(width: 16, height: 16)
                Text(title)
                    .font(CarbonFont.sans(12.5, weight: .medium))
                    .foregroundStyle(textColor(selected: selected, disabled: disabled))
                Spacer()
                Text(count)
                    .font(CarbonFont.mono(9.5))
                    .foregroundStyle(matching.map { $0 > 0 ? theme.orange : theme.ink4 }
                        ?? countColor(selected: selected, disabled: disabled))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(rowBackground(selected: selected))
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.carbonHover)
        .opacity(emptyOfMatches(matching) ? 0.45 : (disabled ? 0.5 : 1))
        .allowsHitTesting(!disabled)
    }

    private func textColor(selected: Bool, disabled: Bool) -> Color {
        if disabled { return theme.ink3 }
        if selected { return theme.slotInk }
        return theme.ink
    }

    private func iconColor(selected: Bool, disabled: Bool) -> Color {
        if disabled { return theme.ink4 }
        if selected { return theme.slotInk }
        return theme.ink3
    }

    private func countColor(selected: Bool, disabled: Bool) -> Color {
        if selected {
            return theme.slotInk.opacity(0.72)
        }
        return theme.ink3
    }

    @ViewBuilder
    private func rowBackground(selected: Bool) -> some View {
        if selected {
            CarbonSelectionSlot(cornerRadius: 6)
        } else {
            Color.clear
        }
    }

    // MARK: - Renamable crate / playlist rows

    @ViewBuilder
    private func crateLabel(_ crateName: String) -> some View {
        if editTarget == .crate(crateName) {
            renameField { commitRename(.crate(crateName)) }
        } else {
            let matches = model.crateMatchCounts?[crateName]
            sidebarItem(
                icon: Image(systemName: crateName == model.targetCrateName ? "shippingbox.fill" : "shippingbox"),
                title: crateName,
                count: "\(matches ?? model.crateTrackCounts[crateName] ?? 0)",
                selected: isSelectedCrate(crateName),
                matching: matches,
                action: {
                    model.selectSource(.localCrate(name: crateName))
                    model.targetCrateName = crateName
                }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                guard crateName != LibraryViewModel.personalCrateName else { return }
                beginRename(.crate(crateName), current: crateName)
            })
        }
    }

    /// A smart crate: a gear where a crate has its box, and no drop target,
    /// since what it holds is decided by its rules.
    @ViewBuilder
    private func smartCrateRow(_ name: String) -> some View {
        if editTarget == .smartCrate(name) {
            renameField { commitRename(.smartCrate(name)) }
        } else {
            let matches = smartCrates.matchCounts?[name]
            sidebarItem(
                icon: Image(systemName: "gearshape"),
                title: name,
                // Not counted yet reads as unknown, never as empty.
                count: (matches ?? smartCrates.summaries[name]?.tracks).map { "\($0)" } ?? "—",
                selected: model.currentSource == .smartCrate(name: name),
                matching: matches,
                action: { model.selectSource(.smartCrate(name: name)) }
            )
            .contextMenu {
                Button("Edit Rules…") { model.editSmartCrate(named: name) }
                Button("Rename") { beginRename(.smartCrate(name), current: name) }
                Button("Delete Smart Crate…", role: .destructive) { model.deleteSmartCrate(named: name) }
            }
        }
    }

    @ViewBuilder
    private func playlistLabel(_ pl: Playlist) -> some View {
        if editTarget == .playlist(pl.name) {
            renameField { commitRename(.playlist(pl.name)) }
        } else {
            sidebarItem(
                icon: Image(systemName: "music.note.list"),
                title: pl.name,
                count: "\(pl.trackURLs.count)",
                selected: isSelectedPlaylist(pl.name),
                action: { model.selectSource(.playlist(name: pl.name)) }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                beginRename(.playlist(pl.name), current: pl.name)
            })
        }
    }

    /// Inline rename field, padded to line up with `sidebarItem`.
    private func renameField(commit: @escaping () -> Void) -> some View {
        TextField("", text: $editText)
            .textFieldStyle(.plain)
            .font(CarbonFont.sans(12.5, weight: .medium))
            .foregroundStyle(theme.ink)
            .focused($editFieldFocused)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.well.opacity(theme.isDark ? 0.7 : 0.5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(theme.cyan.opacity(0.7), lineWidth: 1)
                    )
            )
            .padding(.horizontal, 4)
            .onSubmit(commit)
            .onExitCommand { cancelRename() }
            .onAppear { editFieldFocused = true }
            .onChange(of: editFieldFocused) { focused in
                if !focused { cancelRename() }
            }
    }

    private func beginRename(_ target: SidebarEditTarget, current: String) {
        editText = current
        editTarget = target
        editFieldFocused = true
    }

    private func commitRename(_ target: SidebarEditTarget) {
        let proposed = editText
        editTarget = nil
        switch target {
        case .crate(let old): _ = model.renameCrate(old, to: proposed)
        case .smartCrate(let old): _ = model.renameSmartCrate(old, to: proposed)
        case .playlist(let old): _ = model.renamePlaylist(old, to: proposed)
        }
    }

    private func cancelRename() {
        editTarget = nil
    }
}

/// Which sidebar item is being renamed inline.
private enum SidebarEditTarget: Equatable {
    case crate(String)
    case smartCrate(String)
    case playlist(String)
}
