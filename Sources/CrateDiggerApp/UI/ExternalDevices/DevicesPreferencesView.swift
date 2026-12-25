import AppKit
import CrateDiggerCore
import SwiftUI

/// The saved devices and their settings. Every change counts at once, on the
/// device as it is saved then.
struct DevicesPreferencesView: View {
    /// The running app's view of mounted devices. Read, never observed: the
    /// model publishes far more than this pane needs, so the pane refreshes
    /// on `deviceFirmwareChangedNotification` instead.
    let model: LibraryViewModel?

    @State private var profiles: [ExternalDeviceProfile] = []
    @State private var selectedID: UUID?
    @StateObject private var textFields = DeviceTextFields()
    @FocusState private var focusedField: TextFieldID?
    /// A change that asks first.
    @State private var question: Question?
    /// The device a SYNC is working on. It reads the ticks, the folders and
    /// the kind, so those are off until it ends.
    @State private var syncingID: UUID?
    /// How many albums the review sheet was told to leave alone on the
    /// selected device. Read when a profile is selected; the button clears it.
    @State private var leftAloneCount = 0
    /// What the selected profile's mounted device runs, when it has `.rockbox`.
    @State private var firmware: DeviceFirmware?
    /// Its firmware folders and the last update check.
    @State private var firmwareState: FirmwareState?
    /// The selected profile's device, while it is mounted.
    @State private var mountedDevice: MountedDevice?
    /// It is FAT or exFAT, where macOS leaves `._` files.
    @State private var canCleanUpMacFiles = false
    /// The mounted device runs PodBox (`centralPeopleArtwork`); nil when it
    /// is not mounted, so the On the iPod rows show, disabled where they need it.
    @State private var hasPeopleArtwork: Bool?
    /// What the readiness check says about the mounted device.
    @State private var notes: [PodBoxNote] = []
    /// The plays waiting on the device, and the last import from it.
    @State private var plays = DevicePlaysState()

    private enum TextFieldID { case name, musicFolder }

    private struct Question {
        let title: String
        let message: String
        let key: String
        var isDestructive = false
        let answer: () -> Void
    }

    private var selectedProfile: ExternalDeviceProfile? { profiles.first { $0.id == selectedID } }

    var body: some View {
        // spacing 0 and no .top alignment: the divider has to run the full
        // height of the pane, and the two columns supply their own insets.
        HStack(spacing: 0) {
            sidebar
                .frame(width: 200)
            Divider()
            editor
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 720, minHeight: 500)
        .onAppear {
            textFields.isSyncing = { model?.syncingQueueProfileID == $0 }
            syncingID = model?.syncingQueueProfileID
            reload()
        }
        .onDisappear { textFields.commit() }
        .onChange(of: selectedID) { _ in showSelected() }
        .onChange(of: focusedField) { _ in textFields.commit() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification), perform: commitText)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification), perform: commitText)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            textFields.commit()
        }
        .onReceive(NotificationCenter.default.publisher(for: PreferencesWindowController.showDeviceNotification)) { _ in
            reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: LibraryViewModel.deviceFirmwareChangedNotification)) { _ in
            refreshMountedState()
        }
        .onReceive(NotificationCenter.default.publisher(for: LibraryViewModel.syncingDeviceChangedNotification)) { _ in
            syncingID = model?.syncingQueueProfileID
        }
        .onReceive(NotificationCenter.default.publisher(for: PreferencesStore.deviceProfilesDidChange)) { _ in
            reload()
        }
        .alert(question?.title ?? "", isPresented: Binding(
            get: { question != nil },
            set: { if !$0 { question = nil } }
        ), presenting: question) { question in
            Button(question.key, role: question.isDestructive ? .destructive : nil, action: question.answer)
            Button("Cancel", role: .cancel) {}
        } message: { question in
            Text(question.message)
        }
    }

    /// Title, the list filling everything between, then the add/remove bar
    /// pinned to the bottom — where macOS puts a list's own editing controls.
    private var sidebar: some View {
        VStack(spacing: 0) {
            Text("Devices")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 16)
                .padding(.bottom, 8)

            if profiles.isEmpty {
                Text("No device profiles yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                Spacer(minLength: 0)
            } else {
                List(profiles, id: \.id, selection: $selectedID) { profile in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                            .lineLimit(1)
                        Text(profile.kind.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .tag(profile.id)
                }
                .frame(maxHeight: .infinity)
            }

            Divider()
            HStack(spacing: 2) {
                addDeviceMenu
                Button {
                    askToRemove()
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 18, height: 16)
                }
                .buttonStyle(.borderless)
                .disabled(selectedID == nil || syncingID == selectedID)
                .help("Remove selected device profile")
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    private var addDeviceMenu: some View {
        Menu {
            // Connected volumes, pre-identified (kind + mount point + music folder
            // + suggested settings) so one click adds a ready-to-use profile.
            // Finding them reads every volume, which an iPod that hangs would stop.
            let suggestions = (model?.iPodHeldByFirmware == nil ? DeviceDetectionService().detectDevices() : [])
                .map { seededForPodBox(DeviceProfileSuggester.suggestedProfile(for: $0), device: $0) }
            if !suggestions.isEmpty {
                Section("Detected") {
                    ForEach(suggestions) { profile in
                        Button("\(profile.name) — \(profile.kind.title)") { addProfile(profile) }
                    }
                }
            }

            Section("Add manually") {
                Button("External Storage") { addProfile(.genericStorage(name: "External Storage")) }
                Button("SD Card Player") { addProfile(makeSDCardProfile()) }
                Button("Rockbox iPod") { addProfile(.rockboxIPod()) }
                Button("Direct File Player") { addProfile(.directFilePlayer()) }
            }
        } label: {
            Image(systemName: "plus")
                .frame(width: 18, height: 16)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add device profile")
    }

    @ViewBuilder
    private var editor: some View {
        if let profile = selectedProfile {
            settings(of: profile)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Add or select a device profile.")
                    .font(.headline)
                Text("Profiles remember where a mounted device lives, how music should be organized there, and whether tracks should be copied or converted during transfer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
    }

    private func settings(of profile: ExternalDeviceProfile) -> some View {
        let isSyncing = syncingID == profile.id
        // Remove lives under the form, not inside it, where it would scroll
        // off the bottom of the pane with the last section.
        return VStack(spacing: 0) {
            Form {
                Section("Device") {
                    TextField("Name", text: $textFields.name)
                        .focused($focusedField, equals: .name)
                        .onSubmit { textFields.commit() }
                        .onExitCommand { textFields.restore() }
                    Picker("Type", selection: kindBinding(profile)) {
                        ForEach(ExternalDeviceKind.allCases, id: \.self) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .disabled(isSyncing)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Icon")
                            Spacer()
                            Text(iconLabel(profile))
                                .font(.caption)
                                .foregroundStyle(profile.iconID == nil ? .secondary : Color(hex: 0xFF6D3F))
                        }
                        DeviceIconPicker(selection: setting(\.iconID, of: profile))
                    }

                    LabeledContent("Mounted root") {
                        HStack {
                            Text(profile.rootDisplayPath ?? "Not set")
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(profile.rootDisplayPath == nil ? .secondary : .primary)
                            Button("Choose...") { chooseMountedRoot(of: profile.id) }
                                .disabled(isSyncing)
                        }
                    }

                    TextField("Music folder on device", text: $textFields.musicFolder)
                        .focused($focusedField, equals: .musicFolder)
                        .onSubmit { textFields.commit() }
                        .onExitCommand { textFields.restore() }
                        .disabled(isSyncing)
                    caption("Leave blank for direct-file players that expect tracks at the device root.")
                    if isSyncing {
                        caption("The type, the mounted root, the music folder and Remove are off while SYNC runs. "
                            + "What you change meanwhile counts from the next sync.")
                    }

                    firmwareRows
                }

                Section("Transfer") {
                    Toggle("Convert before transferring", isOn: Binding(
                        get: { profile.transferSettings.mode == .convertDuringTransfer },
                        set: { converts in
                            change(profile.id) {
                                $0.transferSettings.mode = converts ? .convertDuringTransfer : .copyOriginals
                            }
                        }
                    ))

                    if profile.transferSettings.mode == .convertDuringTransfer {
                        Picker("Compatibility", selection: setting(\.transferSettings.deviceProfile, of: profile)) {
                            Text("Generic").tag(DeviceProfile.generic)
                            Text("iPod legacy safe").tag(DeviceProfile.ipodLegacySafe)
                        }
                        Text("You'll choose the format and folder layout in the transfer panel each time you send tracks to this device.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if profile.kind == .rockboxIPod {
                        layoutRows(profile)
                    }
                }

                artworkSection(profile)

                if let context = sectionContext(profile) {
                    DeviceKeepSection(context: context, isIPod: profile.kind == .rockboxIPod)
                        .id("keep-\(profile.id)")
                    if let firmwareState {
                        FirmwareSection(context: context, state: firmwareState)
                            .id("firmware-\(profile.id)")
                    }
                    if profile.kind == .rockboxIPod, hasPeopleArtwork != false {
                        onTheIPodSection(context)
                        DevicePlaysSection(context: context)
                        DevicePlaylistsSection(context: context)
                            .id(profile.id)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Remove", role: .destructive) { askToRemove() }
                    .disabled(isSyncing)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// Read-only, and only while the device is mounted and has `.rockbox`:
    /// what the mount-time probe found, and sending videos to it. Then, while
    /// it is mounted, the cleanup of the Mac's `._` files, which runs only when pressed.
    @ViewBuilder
    private var firmwareRows: some View {
        if let firmware {
            LabeledContent("Firmware") {
                Text(firmware.summaryLine)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
            }
            if let notice = firmware.layoutNotice {
                Text(notice + ".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        if let mountedDevice, let model, let firmware {
            LabeledContent("Videos") {
                Button("Send Videos…") { model.sendVideos(to: mountedDevice) }
            }
            Text((firmware.videoNotice ?? "Converts videos to the form PodBox plays and puts them in Movies, TV Shows or Music Videos on the iPod") + ".")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if let mountedDevice, let model {
            LabeledContent("Mac files") {
                Button("Clean Up Mac Files…") { model.cleanUpMacFiles(device: mountedDevice, scope: nil) }
                    .disabled(!canCleanUpMacFiles)
            }
            Text(cleanUpCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if let profile = selectedProfile, let context = sectionContext(profile) {
            Toggle("Clean up after each transfer", isOn: context.binding(\.appleDoubleCleanup))
            caption("Removes the ._ files macOS left in the folders a transfer wrote to, keeping a copy on this Mac. Off until you have checked a cleanup on this device; new copies never make them either way.")
        }
    }

    // MARK: Folder layout

    /// The profile's folder layout as one of the Rockbox presets, or Custom.
    /// Choosing a preset seeds the template; Custom changes nothing here.
    @ViewBuilder
    private func layoutRows(_ profile: ExternalDeviceProfile) -> some View {
        let current = RockboxLayoutPreset.matching(profile.transferSettings.templateConfig)
        Picker("Folder layout", selection: Binding(
            get: { current },
            set: { chosen in
                guard chosen != .custom, chosen != current else { return }
                if model?.hasDeviceCatalog(forProfile: profile) == true {
                    question = Question(
                        title: "Change the folder layout?",
                        message: "New albums will use this layout. Albums already on the device stay where they are.",
                        key: "Change Layout",
                        answer: { applyLayout(chosen, to: profile.id) })
                } else {
                    applyLayout(chosen, to: profile.id)
                }
            }
        )) {
            ForEach(RockboxLayoutPreset.allCases, id: \.self) { preset in
                Text(preset.title).tag(preset)
            }
        }
        // The caption shows the folders when the title does not already say them.
        if current.caption != current.title {
            Text(current.caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The preset's template, in album folders.
    private func applyLayout(_ preset: RockboxLayoutPreset, to id: UUID) {
        guard let template = preset.template else { return }
        change(id) {
            $0.transferSettings.templateConfig = template
            $0.transferSettings.folderStructureMode = .metadataTemplate
        }
    }

    // MARK: PodBox

    /// PodBox's own extras for this iPod: what PodBox is, what the readiness
    /// check says, then artist pictures. Nothing here writes to the device
    /// except Remove (after a confirmation) and Apply in the Artist Pictures
    /// sheet.
    private func onTheIPodSection(_ context: DeviceSectionContext) -> some View {
        Section("PodBox") {
            Text(podBoxIntroCaption)
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(notes) { note in
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let menuPath = note.menuPath {
                        Text("On the player: \(menuPath)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Picker("Artist pictures", selection: context.binding(\.artistPictures)) {
                Text("Off").tag(ArtistPictureDestination.off)
                Text("In /Artwork/People").tag(ArtistPictureDestination.artworkFolder)
                Text("In artist folders").tag(ArtistPictureDestination.artistFolders)
            }
            Text(artistPicturesCaption(context.preferences.artistPictures))
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("Verified on this iPod (M5)", isOn: context.passed(ArtistPictureSession.m5Check))
            Text(verifiedCaption(passedM5: context.preferences.passedChecks.contains(ArtistPictureSession.m5Check)))
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("Find missing artist pictures automatically", isOn: context.binding(\.findsArtistPicturesAutomatically))
            Text("At the end of each transfer, looks up a picture on Deezer for artists who still have no photo in CrateDigger, sending only the artist's name. Most artists already have one from the artist lookup in Settings ▸ Integrations. Off until you turn it on.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("Artist Pictures…") { context.model.showArtistPictures(profileID: context.profileID) }
                Button("Remove artist pictures CrateDigger added") {
                    question = Question(
                        title: "Remove artist pictures CrateDigger added?",
                        message: "Only pictures CrateDigger wrote and nobody has changed since are removed. A copy of each is kept on this Mac. Your own pictures stay.",
                        key: "Remove", isDestructive: true,
                        answer: { context.model.removeArtistPicturesCrateDiggerAdded(profileID: context.profileID) })
                }
                .disabled(mountedDevice == nil)
            }
            if mountedDevice == nil {
                Text("Connect the iPod to remove pictures from it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// What PodBox is, and when this section applies. Shown for every
    /// Rockbox iPod profile while the device is unplugged, so it says the
    /// extras need PodBox rather than assuming it.
    private var podBoxIntroCaption: String {
        let what = "PodBox is a Rockbox firmware for the iPod that builds its own library from the files on the disk and can show a portrait for each artist."
        return hasPeopleArtwork == true
            ? what + " This iPod runs it, so the extras below are available."
            : what + " The extras below are used only when this iPod runs it; connect it and CrateDigger checks."
    }

    /// What the chosen destination writes, and where, in plain words.
    private func artistPicturesCaption(_ destination: ArtistPictureDestination) -> String {
        switch destination {
        case .off:
            return "No artist pictures are written. \"In /Artwork/People\" puts one portrait per artist in PodBox's central People folder; \"In artist folders\" writes a folder.jpg into each artist's folder instead."
        case .artworkFolder:
            return "One portrait per artist goes in /Artwork/People, the iPod's own folder of people pictures, named after the artist (Björk.jpg). PodBox looks there when it shows an artist, and your music folders are not touched. The picture is the artist's default photo in CrateDigger, made into a small square. An artist the iPod already shows a picture for never gets another."
        case .artistFolders:
            return "A folder.jpg goes in each artist's own folder, beside their albums. PodBox uses it when /Artwork/People has nothing for that artist. The picture is the artist's default photo in CrateDigger, made into a small square. An artist the iPod already shows a picture for never gets another."
        }
    }

    /// What marking check M5 changes. M5 is the one-picture test in
    /// `docs/PODBOX_CHECKS.md`; until it passes, Apply writes one picture
    /// and transfers write none (`ArtistPictureSession.mayWrite`).
    private func verifiedCaption(passedM5: Bool) -> String {
        passedM5
            ? "Pictures are written after each transfer, and Apply in Artist Pictures writes every ready one after asking."
            : "Check one picture first: until this is on, transfers write no pictures and Apply in Artist Pictures writes just one. When that picture shows for its artist on the iPod (Settings ▸ Library ▸ Maintenance ▸ Update Art Cache), turn this on."
    }

    private func sectionContext(_ profile: ExternalDeviceProfile) -> DeviceSectionContext? {
        guard let model else { return nil }
        return DeviceSectionContext(model: model, profileID: profile.id, mountedDevice: mountedDevice, plays: plays,
                                    preferences: profile.podBoxPreferences,
                                    change: { edit in change(profile.id) { $0.changePodBox(edit) } },
                                    isSyncing: syncingID == profile.id)
    }

    // MARK: Changes

    private func change(_ id: UUID, _ edit: (inout ExternalDeviceProfile) -> Void) {
        PreferencesStore.shared.changeExternalDeviceProfile(id, edit)
    }

    /// One setting of `profile`, saved as it is chosen.
    private func setting<Value>(_ keyPath: WritableKeyPath<ExternalDeviceProfile, Value>,
                                of profile: ExternalDeviceProfile) -> Binding<Value> {
        Binding(get: { profile[keyPath: keyPath] },
                set: { value in change(profile.id) { $0[keyPath: keyPath] = value } })
    }

    /// For what is off during a SYNC of the device `id` and asks first: the
    /// SYNC can start while the question is open.
    private func unlessSyncing(_ id: UUID, _ refused: String, _ action: () -> Void) {
        guard let model, model.syncingQueueProfileID == id else { return action() }
        model.showDeviceBusyAlert(refused)
    }

    private func commitText(_ note: Notification) {
        guard (note.object as? NSWindow)?.windowController is PreferencesWindowController else { return }
        textFields.commit()
    }

    private var cleanUpCaption: String {
        guard canCleanUpMacFiles else {
            return "Only FAT and exFAT devices collect the hidden ._ files macOS leaves beside each file."
        }
        let hint = DeviceCleanupSummary.mountHint(count: firmware?.unreadableAppleDoubleCount ?? 0)
        return (hint.map { $0 + " " } ?? "")
            + "Removes the hidden ._ files macOS leaves beside each file. A copy is kept on this Mac."
    }

    /// What a transfer does with the art: inside the files (convert mode
    /// only; copy mode writes the files as they are) and as a cover.jpg
    /// beside them. Both are stored on the device, and the review compares
    /// what is already there against them.
    private func artworkSection(_ profile: ExternalDeviceProfile) -> some View {
        let settings = profile.transferSettings
        return Section("Artwork") {
            if settings.mode == .convertDuringTransfer {
                Picker("In the files", selection: setting(\.transferSettings.artworkMode, of: profile)) {
                    Text("Keep").tag(ArtworkMode.preserve)
                    Text("Re-embed").tag(ArtworkMode.compatReembed)
                    Text("Strip").tag(ArtworkMode.none)
                }
                .pickerStyle(.segmented)

                Picker("Size", selection: setting(\.transferSettings.artworkMaxDimension, of: profile)) {
                    ForEach(artworkSizeOptions(stored: settings.artworkMaxDimension), id: \.self) { size in
                        // Verbatim: a localized interpolation groups 1024 as "1.024".
                        Text(verbatim: size.map { "\($0) px" } ?? "Original").tag(size)
                    }
                }
                .disabled(settings.artworkMode != .compatReembed)
            }

            Toggle("Folder art (cover.jpg)", isOn: setting(\.transferSettings.writesFolderCoverArt, of: profile))
            Text(folderArtCaption(converts: settings.mode == .convertDuringTransfer))
                .font(.caption)
                .foregroundStyle(.secondary)

            LabeledContent("Albums left alone") {
                HStack {
                    Text(verbatim: leftAloneCount == 0 ? "None" : "\(leftAloneCount)")
                        .foregroundStyle(.secondary)
                    Button("Forget albums left alone") { forgetLeftAlone(profile.id) }
                        .disabled(leftAloneCount == 0)
                }
            }
            Text("Albums you chose to leave alone when sending stop being asked about. Forget them to be asked again.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func folderArtCaption(converts: Bool) -> String {
        let size = FolderCoverArtWriter.defaultMaxDimension
        return converts
            ? "Writes a \(size) px cover.jpg beside the tracks in each album folder, whatever happens to the art in the files. Rockbox shows it; a large embedded cover comes out grey there."
            : "Writes a \(size) px cover.jpg beside the tracks in each album folder. The copied files keep their own art."
    }

    /// The sizes Re-embed offers, plus whatever the profile already stores
    /// (the factory default is 1024), so a stored size is never shown as
    /// another.
    private func artworkSizeOptions(stored: Int?) -> [Int?] {
        var sizes = Set([300, 500, 600, 800, 1000, 1400])
        if let stored { sizes.insert(stored) }
        return [nil] + sizes.sorted().map { Optional($0) }
    }

    /// Choosing a kind moves the art defaults with it
    /// (`ExternalDeviceTransferSettings.adjustedForKind`), so it asks first
    /// when that changes what is chosen now.
    private func kindBinding(_ profile: ExternalDeviceProfile) -> Binding<ExternalDeviceKind> {
        Binding(
            get: { profile.kind },
            set: { kind in
                guard kind != profile.kind else { return }
                guard profile.changesCovers(ifKind: kind) else { return change(profile.id) { $0.setKind(kind) } }
                question = Question(
                    title: "Change the type to \(kind.title)?",
                    message: kind == .rockboxIPod
                        ? "This also changes the covers: none inside the files, and a cover.jpg in each album folder."
                        : "This also changes the covers: inside the files, and no cover.jpg in the album folders.",
                    key: "Change Type",
                    answer: {
                        unlessSyncing(profile.id, "Change the type") { change(profile.id) { $0.setKind(kind) } }
                    })
            }
        )
    }

    private func forgetLeftAlone(_ id: UUID) {
        DeviceLeftAloneStore().clear(profileID: id)
        leftAloneCount = 0
    }

    private func iconLabel(_ profile: ExternalDeviceProfile) -> String {
        DeviceSystemIcons.displayName(for: profile.iconID)
            ?? IPodCatalog.entry(for: profile.iconID)?.displayName
            ?? "None"
    }

    private func reload() {
        profiles = PreferencesStore.shared.savedExternalDeviceProfiles
        if let requested = PreferencesWindowController.requestedDeviceID {
            PreferencesWindowController.requestedDeviceID = nil
            selectedID = requested
        }
        if !profiles.contains(where: { $0.id == selectedID }) {
            selectedID = profiles.first?.id
        }
        showSelected()
    }

    private func addProfile(_ profile: ExternalDeviceProfile) {
        PreferencesStore.shared.addExternalDeviceProfile(profile)
        selectedID = profile.id
    }

    private func askToRemove() {
        guard let profile = selectedProfile else { return }
        question = Question(
            title: "Remove \(profile.name)?",
            message: "This removes only the CrateDigger profile. Files on the device are not touched.",
            key: "Remove", isDestructive: true,
            answer: { unlessSyncing(profile.id, "Remove the device") { removeProfile(profile.id) } })
    }

    private func removeProfile(_ id: UUID) {
        PreferencesStore.shared.removeExternalDeviceProfile(id: id)
        // A deleted profile's sync queue + staged bakes are trash — drop them now,
        // and the albums it was told to leave alone with them.
        DeviceSyncQueueStore().remove(profileID: id)
        DeviceLeftAloneStore().clear(profileID: id)
    }

    /// The parts that follow the selected device and are not in its profile.
    private func showSelected() {
        textFields.show(selectedProfile)
        leftAloneCount = selectedID.map { DeviceLeftAloneStore().load(profileID: $0).count } ?? 0
        refreshMountedState()
    }

    /// The selected profile's mounted device, as the app sees it now.
    private func refreshMountedState() {
        plays = selectedID.flatMap { model?.devicePlays[$0] } ?? DevicePlaysState()
        firmwareState = selectedID.flatMap { model?.firmwareStates[$0] }
        guard let model, let selectedID, let device = model.mountedDevice(forProfileID: selectedID) else {
            firmware = nil
            mountedDevice = nil
            canCleanUpMacFiles = false
            hasPeopleArtwork = nil
            notes = []
            return
        }
        firmware = model.firmware(for: device)
        mountedDevice = device
        let capabilities = model.capabilities(for: device)
        canCleanUpMacFiles = capabilities.contains(.appleDoubleSweep)
        hasPeopleArtwork = capabilities.contains(.centralPeopleArtwork)
        notes = model.deviceNotes[device.id] ?? []
    }

    private func chooseMountedRoot(of id: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Choose mounted device root"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // As saved now: the panel was open for as long as the owner wanted.
        guard let profile = PreferencesStore.shared.savedExternalDeviceProfiles.first(where: { $0.id == id }) else { return }
        do {
            let bookmark = try PreferencesStore.makeBookmark(for: url)
            // The volume's UUID binds the profile to *this* physical device:
            // two iPods that both mount at /Volumes/IPOD stay distinct.
            let uuid = DeviceFileExecutor.systemVolumeUUID(url)
            let bind = {
                unlessSyncing(id, "Choose the mounted root") {
                    change(id) { $0.bind(bookmark: bookmark, path: url.path, volumeUUID: uuid) }
                }
            }
            guard profile.forgetsTries(ifVolume: uuid) else { return bind() }
            let ask = LibraryViewModel.newDiskQuestion(deviceName: profile.name)
            question = Question(title: ask.title, message: ask.message, key: ask.key, answer: bind)
        } catch {
            AppLog.prefs.warning("Could not bookmark device root: \(String(describing: error), privacy: .public)")
        }
    }

    /// A new Rockbox profile for a device whose probe says PodBox starts on
    /// the PodBox recommended layout. Every other new profile, and every
    /// existing one, keeps the layout it is given.
    private func seededForPodBox(_ profile: ExternalDeviceProfile, device: MountedDevice) -> ExternalDeviceProfile {
        guard profile.kind == .rockboxIPod, model?.firmware(for: device)?.flavour == .podBox,
              let template = RockboxLayoutPreset.podBoxRecommended.template else { return profile }
        var seeded = profile
        seeded.transferSettings.templateConfig = template
        seeded.transferSettings.folderStructureMode = .metadataTemplate
        return seeded
    }

    private func makeSDCardProfile() -> ExternalDeviceProfile {
        ExternalDeviceProfile(
            name: "SD Card Player",
            kind: .sdCard,
            musicDirectorySubpath: "Music",
            transferSettings: ExternalDeviceTransferSettings(
                mode: .convertDuringTransfer,
                outputFormat: .aac,
                bitrateKbps: 192,
                sampleRateHz: 44_100,
                artworkMaxDimension: 600,
                folderStructureMode: .metadataTemplate,
                templateConfig: FolderTemplateConfig(
                    preset: .artistYearAlbum,
                    tokenOrder: TemplatePreset.artistYearAlbum.defaultTokenOrder
                )
            )
        )
    }
}
