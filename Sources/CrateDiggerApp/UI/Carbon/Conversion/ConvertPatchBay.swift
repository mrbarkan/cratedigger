import CrateDiggerCore
import SwiftUI

/// Right-column "Conversion · Patch Bay" replacement for the inspector.
/// Renders the design from `CrateDigger v4 Convert.html` — all selection
/// state lives on `LibraryViewModel.conversionSelection` so the legacy
/// sheet path and the patch bay stay in sync. Switch primitives live in
/// `PatchBayControls.swift`.
struct ConvertPatchBay: View {
    @Environment(\.carbon) private var theme
    @Environment(\.carbonGeometry) private var geometry
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A row arriving or leaving pushes the rows under it: a movement, on the
    /// surface spring the inspector itself swaps on.
    private var rowMotion: Animation {
        CarbonMotion.movement(CarbonMotion.panel, reduceMotion: reduceMotion)
    }

    /// Measured height of the scrollable settings rows, vs. the viewport, so a
    /// discrete "more below" fade appears only when a row is scrolled out of sight.
    @State private var patchContentHeight: CGFloat = 0

    /// Which face of the patch bay is showing. Mirrors the inspector's tab
    /// switcher so the two panes are operated the same way.
    private enum PatchTab: String, CaseIterable {
        case queue = "QUEUE"
        case settings = "SETTINGS"
        case options = "OPTIONS"
    }

    @State private var activeTab: PatchTab = .settings

    var body: some View {
        // The tab contents scroll; the arm block (queue readout + Cancel /
        // Convert) is pinned below the scroller so the two critical buttons
        // are always on screen — on short panels they used to scroll out of
        // view with no indicator hinting they existed.
        VStack(spacing: 0) {
            tabSwitcher
            GeometryReader { viewport in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: geometry.patchBayRowGap) {
                        tabContent
                    }
                    // A row arriving or leaving (LEVEL with the format,
                    // PATTERN with CUSTOM) pushes the rows under it. Keyed on
                    // the stack the rows are inserted into: on a `Group`, as
                    // these were, the modifier lands on each row separately,
                    // never sees an insertion, and the transition never
                    // played (measured).
                    .animation(rowMotion, value: encoding.format)
                    .animation(rowMotion, value: folderPlan.wrappedValue)
                    .padding(EdgeInsets(top: 14, leading: 14, bottom: 10, trailing: 14))
                    .frame(maxWidth: .infinity, alignment: .top)
                    .background(
                        GeometryReader { content in
                            Color.clear.preference(key: PatchContentHeightKey.self, value: content.size.height)
                        }
                    )
                }
                .onPreferenceChange(PatchContentHeightKey.self) { patchContentHeight = $0 }
                .overlay(alignment: .bottom) {
                    if patchContentHeight > viewport.size.height + 1 {
                        scrollMoreIndicator
                    }
                }
            }

            armBlock
                .padding(EdgeInsets(top: 6, leading: 14, bottom: 14, trailing: 14))
        }
        .background(panelBackground)
    }

    private var tabSwitcher: some View {
        HStack(spacing: 8) {
            ForEach(PatchTab.allCases, id: \.self) { tab in
                KeyButton(style: activeTab == tab ? .selected : .normal,
                          action: { activeTab = tab }) {
                    Text(tab.rawValue)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 22)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch activeTab {
        case .queue:
            ConversionQueueView()
                .frame(minHeight: 220)
        case .settings:
            scopeRow
            // How the disc is read, not how it's encoded, so it sits with the
            // disc rather than among the format rows.
            if model.pendingCDRip != nil {
                secureRow
            }
            presetChipRow
            mediumRow
            tierRow
            formatRow
            // Only the knobs this format has. A lossless encoder has no
            // bitrate (its size is whatever the audio compresses to), so the
            // row it would take shows the bit depth instead. LEVEL and
            // PATTERN come and go on the animations keyed on the rows'
            // stack (`body`).
            Group {
                if encoding.format.usesBitrate {
                    bitrateRow
                } else {
                    depthRow
                }
                if !encoding.format.compressionLevelOptions.isEmpty {
                    levelRow
                        .transition(CarbonMotion.slide(from: .top, reduceMotion: reduceMotion))
                }
                sampleRow
            }
            layoutRow
            // PATTERN is CUSTOM's editor. It used to sit there dimmed and dead
            // in every other mode, taking a row's height to say nothing.
            if folderPlan.wrappedValue == .custom {
                patternRow
                    .transition(CarbonMotion.slide(from: .top, reduceMotion: reduceMotion))
            }
            destRow
        case .options:
            artworkRow
            artworkSizeRow
            folderArtRow
        }
    }

    /// How album art travels into the output. This used to be inferred from
    /// whether a max dimension was set, so "keep the original art, just cap it"
    /// and "strip the art" were both unreachable.
    private var artworkRow: some View {
        cvRow("Art") {
            PatchBayBank(
                label: "Art",
                options: ArtworkMode.allCases,
                selection: $model.conversionSelection.artworkMode,
                size: .medium,
                displayText: artworkModeLabel
            )
        }
    }

    private var artworkSizeRow: some View {
        cvRow("Art Size") {
            PatchBayBank(
                label: "Art Size",
                options: artworkDimensions,
                selection: artworkDimensionBinding,
                size: .medium,
                displayText: artworkDimensionLabel
            )
            // Only a re-embed reads the size; Keep copies the cover as it is.
            .disabled(model.conversionSelection.artworkMode != .compatReembed)
            .opacity(model.conversionSelection.artworkMode != .compatReembed ? 0.5 : 1)
        }
    }

    /// A `cover.jpg` beside the tracks in every album folder, independent of
    /// the Art row: a Rockbox iPod strips the files and reads the cover, a
    /// player that shows both can have both. On a device route it is the
    /// device's switch, seeded from it and saved back with the other rows.
    private var folderArtRow: some View {
        cvRow("Folder Art", lines: 2) {
            PatchBayBank(
                label: "Folder Art",
                options: [true, false],
                selection: $model.conversionSelection.writesFolderCoverArt,
                size: .medium,
                displayText: { $0 ? "On" : "Off" },
                subText: { $0 ? "COVER.JPG" : nil }
            )
            .carbonTip("Writes a cover.jpg of \(FolderCoverArtWriter.defaultMaxDimension) px into each album folder, beside the tracks, whatever the Art row does inside the files. Players that read folder art (Rockbox among them) show it.")
        }
    }

    /// 0 stands for "original" — the bank needs a non-optional value. A size
    /// the selection already holds that isn't one of these (a device seeded
    /// at 600 or 1024) joins them, or the bank would read "Original" over a
    /// run that writes 600.
    private var artworkDimensions: [Int] {
        var sizes = [0, 500, 800, 1000, 1400]
        if let current = model.conversionSelection.artworkMaxDimension, !sizes.contains(current) {
            sizes.append(current)
            sizes.sort()
        }
        return sizes
    }

    private var artworkDimensionBinding: Binding<Int> {
        Binding(
            get: { model.conversionSelection.artworkMaxDimension ?? 0 },
            set: { model.conversionSelection.artworkMaxDimension = $0 == 0 ? nil : $0 }
        )
    }

    private func artworkModeLabel(_ mode: ArtworkMode) -> String {
        switch mode {
        case .preserve:      return "Keep"
        case .compatReembed: return "Re-embed"
        case .none:          return "Strip"
        }
    }

    private func artworkDimensionLabel(_ dimension: Int) -> String {
        dimension == 0 ? "Original" : "\(dimension)px"
    }

    /// A discrete "there's more below" cue: the last visible rows fade into the
    /// panel with a soft chevron. Never intercepts scrolling.
    private var scrollMoreIndicator: some View {
        LinearGradient(
            colors: [theme.paper.opacity(0), theme.paper.opacity(theme.isDark ? 0.92 : 0.96)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 24)
        .overlay(alignment: .bottom) {
            Image(systemName: "chevron.compact.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.ink3)
                .padding(.bottom, 2)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Background glass with horizontal scan lines

    private var panelBackground: some View {
        ZStack {
            Rectangle()
                .fill(theme.paper) // opaque, not Material — see ChassisLayer
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            theme.paper.opacity(theme.isDark ? 0.70 : 0.78),
                            theme.paper2.opacity(theme.isDark ? 0.58 : 0.66)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            // Horizontal scan-line texture (1px every 28px)
            Scanlines(opacity: theme.isDark ? 0.012 : 0.04, spacing: 28)
        }
    }

    // MARK: - Rows

    /// On a device route the queue is the hand-off list, so a live Scope bank
    /// would be a control that changes nothing — it reads as the queue's source
    /// while the queue quietly ignores it. Swap it for what's actually true.
    @ViewBuilder
    private var scopeRow: some View {
        if let disc = model.pendingCDRipTitle {
            // A rip's scope is the disc, whole; the batch scope would be a
            // dead control here for the same reason it is on a device route.
            cvRow("Disc") {
                HStack(spacing: 8) {
                    Text("\(model.conversionQueueTracks.count) TRK")
                        .font(CarbonFont.mono(12, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(theme.ink)
                    Text(disc.uppercased())
                        .font(CarbonFont.mono(8, weight: .bold))
                        .tracking(1.3)
                        .foregroundStyle(theme.ink4)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .help("Ripping \(disc) with the settings below.")
            }
        } else if let device = model.pendingDeviceConversion {
            cvRow("Queue") {
                HStack(spacing: 8) {
                    Text("\(model.conversionQueueTracks.count) TRK")
                        .font(CarbonFont.mono(12, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(theme.ink)
                    Text("SENT FROM THE BROWSER")
                        .font(CarbonFont.mono(8, weight: .bold))
                        .tracking(1.3)
                        .foregroundStyle(theme.ink4)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .help("Queued for \(device.deviceName). Send more from the browser to add to this queue.")
            }
        } else {
            cvRow("Scope") {
                PatchBayBank(
                    label: "Scope",
                    options: ConversionBatchScope.allCases,
                    selection: $model.conversionSelection.batchScope,
                    size: .medium,
                    displayText: scopeLabel,
                    subText: scopeSub
                )
            }
        }
    }

    /// Secure Mode for a routed disc. Two keys rather than a toggle, like
    /// TIER, so both choices and what each costs are on screen at once.
    private var secureRow: some View {
        cvRow("Secure") {
            HStack(spacing: 6) {
                secureKey(false, title: "OFF", sub: "FAST")
                secureKey(true, title: "ON", sub: "VERIFIED")
            }
            .carbonTip("Secure Mode reads every sector at least twice and re-reads any that disagree or report errors until they match, so a scratch can't slip into the rip unnoticed.")
        }
    }

    private func secureKey(_ on: Bool, title: String, sub: String) -> some View {
        let selected = model.secureRipEnabled == on
        return KeyButton(style: selected ? .selected : .normal,
                         action: { model.secureRipEnabled = on }) {
            VStack(spacing: 1) {
                Text(title)
                Text(sub)
                    .font(CarbonFont.mono(7, weight: .semibold))
                    .opacity(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 34)
        .disabled(model.isConversionRunning)
        .accessibilityLabel(Text(on ? "Secure Mode on" : "Secure Mode off"))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
    }

    /// The format rows below belong to the device while a route is set — they
    /// were seeded from its profile and are saved back to it. Without this the
    /// swap was invisible, and looked like the app forgetting your settings.
    @ViewBuilder
    private var presetChipRow: some View {
        if let device = model.pendingDeviceConversion {
            HStack(spacing: 7) {
                Circle()
                    .fill(theme.orange)
                    .frame(width: 6, height: 6)
                    .shadow(color: theme.orange.opacity(0.7), radius: 3)
                Text("\(device.deviceName.uppercased()) PRESET")
                    .font(CarbonFont.mono(8.5, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(theme.orange)
                Text("· EDITS SAVE TO THIS DEVICE")
                    .font(CarbonFont.mono(8, weight: .bold))
                    .tracking(1.3)
                    .foregroundStyle(theme.ink4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
        }
    }

    /// What will be encoded: the selection with every knob the format
    /// ignores cleared. Rows read this, so FLAC never shows a stale bitrate.
    private var encoding: AudioEncodingSettings {
        model.conversionSelection.encoding.normalized()
    }

    /// The physical source being ripped. It sets the resolution the TIER
    /// keys encode at: 16/44.1 for a CD, the capture's own for vinyl, DSD as
    /// 24/88.2 for an SACD.
    private var mediumRow: some View {
        cvRow("Medium") {
            Menu {
                Picker("Medium", selection: mediumBinding) {
                    ForEach(PhysicalMedium.grouped, id: \.group) { group in
                        Section(group.group.title) {
                            ForEach(group.media, id: \.self) { medium in
                                Button {} label: {
                                    Text(medium.title)
                                    Text(medium.nativeSpec)
                                }
                                .tag(medium)
                            }
                        }
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                MenuStrip(
                    name: model.conversionSelection.medium.title,
                    summary: model.conversionSelection.medium.nativeSpec
                )
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .carbonTip(mediumTip)
        }
    }

    private var mediumBinding: Binding<PhysicalMedium> {
        Binding(
            get: { model.conversionSelection.medium },
            set: { model.conversionSelection.setMedium($0) }
        )
    }

    private var mediumTip: String {
        let medium = model.conversionSelection.medium
        return [medium.nativeSpec + ".", medium.note].compactMap { $0 }.joined(separator: " ")
    }

    /// 1:1, LOSSLESS, LOSSY: how much of the medium to keep. A key writes its
    /// settings into the rows below and the lamp reads them back, so editing
    /// a row away from all three leaves none lit.
    private var tierRow: some View {
        cvRow("Tier") {
            // Three flexible keys rather than a PatchBayBank: a bank falls
            // back to one cycle key when the inspector is narrow, and the
            // point of this row is seeing all three choices at once.
            HStack(spacing: 6) {
                ForEach(RipTier.allCases, id: \.self) { tier in
                    KeyButton(style: model.conversionSelection.tier == tier ? .selected : .normal,
                              action: { model.conversionSelection.apply(tier) }) {
                        VStack(spacing: 1) {
                            Text(tier.title.uppercased())
                            if let sub = tierSub(tier) {
                                Text(sub)
                                    .font(CarbonFont.mono(7, weight: .semibold))
                                    .opacity(0.7)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .accessibilityLabel(Text(tier.title))
                    .accessibilityAddTraits(model.conversionSelection.tier == tier ? [.isSelected, .isButton] : [.isButton])
                }
            }
            .carbonTip(tierTip)
        }
    }

    /// What pressing the key would write: the codec it keeps or picks.
    private func tierSub(_ tier: RipTier) -> String? {
        let selection = model.conversionSelection
        let target = tier.settings(for: selection.medium, keeping: selection.encoding)
        if let kbps = target.bitrateKbps { return "\(target.format.displayName.uppercased()) \(kbps)" }
        return target.format.displayName.uppercased()
    }

    private var tierTip: String {
        if let tier = model.conversionSelection.tier {
            return "\(tier.title): \(tier.explanation) FORMAT and BITRATE below pick the codec within it."
        }
        return "1:1 copies the medium uncompressed, LOSSLESS compresses it without loss, LOSSY trades fidelity for size. The rows below have been edited away from all three."
    }

    private var formatRow: some View {
        cvRow("Format") {
            PatchBayBank(
                label: "Format",
                options: formatOptions,
                selection: $model.conversionSelection.outputFormat,
                size: .small,
                displayText: formatLabel
            )
        }
    }

    private var bitrateRow: some View {
        cvRow("Bitrate") {
            PatchBayBank(
                label: "Bitrate",
                options: OutputFormat.bitrateOptions,
                selection: bitrateBinding,
                size: .small,
                displayText: { "\($0)" }
            )
        }
    }

    private var depthRow: some View {
        cvRow("Depth") {
            PatchBayBank(
                label: "Depth",
                options: encoding.format.bitDepthOptions,
                selection: depthBinding,
                size: .small,
                displayText: depthLabel
            )
            .carbonTip("Bit depth. SRC keeps each file's own (16-bit for a CD, usually 24 for a vinyl or tape capture). Reducing 24 to 16 is dithered.")
        }
    }

    private var levelRow: some View {
        cvRow("Level") {
            PatchBayBank(
                label: "Level",
                options: encoding.format.compressionLevelOptions,
                selection: levelBinding,
                size: .small,
                displayText: levelLabel,
                subText: { "L\($0)" }
            )
            .carbonTip("FLAC compression. Every level is lossless: a higher one only spends more encoding time to make a smaller file.")
        }
    }

    private var sampleRow: some View {
        cvRow("Sample") {
            PatchBayBank(
                label: "Sample",
                options: encoding.format.sampleRateOptions,
                selection: sampleBinding,
                size: .small,
                displayText: sampleLabel
            )
            .carbonTip(sampleTip)
        }
    }

    private var sampleTip: String {
        if encoding.format.fixedSampleRateHz != nil {
            return "Opus always encodes at 48 kHz."
        }
        return "Sample rate. SRC keeps each file's own, which is what an archive of a hi-res capture wants."
    }

    /// The four folder plans the FOLDERS row offers.
    ///
    /// Deliberately a UI type rather than a fourth `FolderStructureMode`:
    /// CUSTOM plans paths exactly like TAGS does, so a Core case would be a
    /// duplicate in every switch that touches the planner — the kind that
    /// silently diverges the first time someone adds a fifth. What actually
    /// differs is which token order is used and whether the pattern editor is
    /// on screen, and that is already expressible.
    enum FolderPlan: Hashable, CaseIterable {
        case mirror, flat, tags, custom
    }

    /// A pattern built in CUSTOM, parked while another plan is selected.
    ///
    /// TAGS has to write the standard order into `tokenOrder` — the planner
    /// reads that, not the preset, so leaving a custom order in place would
    /// mean the output quietly disagreeing with the key that's lit. Parking it
    /// means a tap on TAGS and back doesn't cost you the pattern you built.
    @State private var parkedPattern: (tokens: [FolderToken], separators: [FolderSeparator])?

    private var folderPlan: Binding<FolderPlan> {
        Binding(
            get: {
                switch model.conversionSelection.folderStructureMode {
                case .sourceRelative: return .mirror
                case .flat:           return .flat
                case .metadataTemplate:
                    return model.conversionSelection.templatePreset == .custom ? .custom : .tags
                }
            },
            set: { plan in
                var selection = model.conversionSelection
                if selection.templatePreset == .custom, plan != .custom {
                    parkedPattern = (selection.tokenOrder, selection.separators)
                }
                switch plan {
                case .mirror:
                    selection.folderStructureMode = .sourceRelative
                case .flat:
                    selection.folderStructureMode = .flat
                case .tags:
                    // TAGS means the standard layout, so it can't inherit a
                    // pattern someone built in CUSTOM and then hid from view.
                    selection.folderStructureMode = .metadataTemplate
                    if selection.templatePreset == .custom {
                        selection.templatePreset = .artistYearAlbum
                    }
                    selection.tokenOrder = FolderTokenOrder.normalize(
                        selection.templatePreset.defaultTokenOrder
                    )
                    selection.separators = []
                case .custom:
                    selection.folderStructureMode = .metadataTemplate
                    if selection.templatePreset != .custom {
                        if let parked = parkedPattern {
                            // Back to the pattern you were building.
                            selection.tokenOrder = parked.tokens
                            selection.separators = parked.separators
                        } else {
                            // Nothing parked: open on the layout already in
                            // effect rather than on some default.
                            selection.tokenOrder = FolderTokenOrder.normalize(
                                selection.templatePreset.defaultTokenOrder
                            )
                            selection.separators = []
                        }
                        selection.templatePreset = .custom
                    }
                }
                model.conversionSelection = selection
            }
        )
    }

    private func folderPlanLabel(_ plan: FolderPlan) -> String {
        switch plan {
        case .mirror: return "MIRROR"
        case .flat:   return "FLAT"
        case .tags:   return "TAGS"
        case .custom: return "CUSTOM"
        }
    }

    private var layoutRow: some View {
        // "Layout" said nothing — layout of what? This row decides the folder
        // structure the converted files are written into, so it says so.
        cvRow("Folders") {
            PatchBayBank(
                label: "Folders",
                options: FolderPlan.allCases,
                selection: folderPlan,
                size: .small,
                displayText: folderPlanLabel
            )
            .carbonTip("How the converted files are foldered. MIRROR keeps your source tree's shape · FLAT puts everything in one folder · TAGS uses the standard Artist / Year Album layout · CUSTOM opens the pattern editor so you can shape it yourself.")
        }
    }

    private var patternRow: some View {
        cvRow("Pattern") {
            // Freeform: drag tags to reorder, toggle `/`↔`·` to shape folders.
            FolderPatternEditor(
                tokenOrder: Binding(
                    get: { model.conversionSelection.tokenOrder },
                    set: { model.conversionSelection.tokenOrder = $0 }
                ),
                separators: Binding(
                    get: { model.conversionSelection.separators },
                    set: { model.conversionSelection.separators = $0 }
                ),
                preset: Binding(
                    get: { model.conversionSelection.templatePreset },
                    set: { model.conversionSelection.templatePreset = $0 }
                )
            )
        }
    }

    private var destRow: some View {
        cvRow("Dest") {
            DestStrip(
                path: model.conversionDestinationDisplayPath,
                onChoose: { model.chooseConversionDestinationViaPanel() }
            )
        }
    }

    // MARK: - Arm block

    private var armBlock: some View {
        VStack(spacing: 8) {
            HStack {
                Text(armMetaLeft)
                    .font(CarbonFont.mono(9, weight: .bold))
                    .tracking(2.2)
                    .foregroundStyle(theme.ink3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Circle().fill(armReadyColor).frame(width: 6, height: 6)
                    Text(armReadyLabel)
                        .font(CarbonFont.mono(9, weight: .bold))
                        .tracking(2.2)
                        .foregroundStyle(armReadyColor)
                }
            }
            .padding(.horizontal, 4)

            // Where it's going, and the one number that decides whether it fits.
            // Both were only discoverable from the destination strip two tabs
            // away — and the free space not at all until the preflight failed.
            if let route = deviceRouteLine {
                HStack(spacing: 0) {
                    Text(route)
                        .font(CarbonFont.mono(9, weight: .bold))
                        .tracking(2.0)
                        .foregroundStyle(theme.orange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
            }

            HStack(spacing: 10) {
                // Dimmed once a SYNC has been told to stop: it ends after the
                // file it is on.
                ArmCancelButton(enabled: !model.isConversionRunning || model.canCancelConversion) {
                    // A device send stays running through its renames and
                    // deletions, and Cancel must stop those too, not unroute.
                    if model.isConversionRunning {
                        if model.canCancelConversion { model.cancelConversion() }
                    } else {
                        // No active job — Cancel exits convert mode back to
                        // the inspector so the user has an obvious way out. Drop
                        // any pending send-to-device hand-off (and restore the
                        // pre-device conversion selection) or disc to rip.
                        model.clearPendingDeviceConversion()
                        model.pendingCDRip = nil
                        model.oledView = .nowPlaying
                    }
                }
                .frame(maxWidth: .infinity)

                ArmGoButton(
                    enabled: armEnabled,
                    label: goLabel
                ) {
                    model.runPatchBayGo()
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: 50)
        }
    }

    private var armEnabled: Bool { model.patchBayGoEnabled }

    private var armReadyColor: Color {
        if model.isConversionRunning || model.deviceSyncProgress?.isRunning == true { return theme.cyan }
        return armEnabled ? theme.orange : theme.ink4
    }

    private var armReadyLabel: String {
        // SYNC first: it also holds the device busy (`isConversionRunning`).
        if model.deviceSyncProgress?.isRunning == true { return "● SYNCING" }
        if model.isConversionRunning { return "● RUNNING" }
        if model.pendingCDRip != nil, model.cdIdentityPending { return "● PICK RELEASE" }
        if !armEnabled { return "● EMPTY" }
        return "● READY"
    }

    /// The readout names the queue the key runs, so the two can never describe
    /// different lists — which is what "CONVERT" over a device queue did.
    private var armMetaLeft: String {
        if let profile = model.patchBayDeviceQueue {
            let summary = model.syncQueueSummary(profileID: profile.id)
            return "DEVICE QUEUE · \(summary.totalCount) TRK · \(formatBytes(summary.transferBytes))"
        }
        let count = model.conversionQueueTracks.count
        let bytes = formatBytes(model.conversionEstimatedOutputBytes)
        let dur = formatHHMMSS(model.conversionQueueDurationSeconds)
        let label = model.pendingCDRip != nil ? "AUDIO CD"
            : model.pendingDeviceConversion == nil ? "CRATE QUEUE" : "DEVICE QUEUE"
        return "\(label) · \(count) TRK · \(bytes) · \(dur)"
    }

    /// `nil` on the folder route — the destination strip already says it, and a
    /// second line for "your usual output folder" is noise.
    private var deviceRouteLine: String? {
        if let profile = model.patchBayDeviceQueue {
            let name = profile.name.uppercased()
            return model.isDeviceConnected(profileID: profile.id)
                ? "→ \(name) · CONNECTED"
                : "→ \(name) · NOT CONNECTED"
        }
        guard let device = model.pendingDeviceConversion else { return nil }
        let name = device.deviceName.uppercased()
        // A fresh device has no music folder yet: ask the folder nearest it
        // on the way down, but only while a mounted device holds it, or
        // the Mac's own disk would read as the device.
        guard MountedDevice.containing(device.destinationRoot, in: model.mountedDevices) != nil,
              let free = device.destinationRoot.volumeFreeBytesNearby else {
            return "→ \(name) · NOT CONNECTED"
        }
        return "→ \(name) · \(formatBytes(free)) FREE"
    }

    /// The key says what the press does. Same gesture, same lamp — a different
    /// word, because "CONVERT" was the only thing on screen for a send, and for
    /// a device queue it named the wrong run entirely.
    private var goLabel: String { model.patchBayGoAction.label }

    // MARK: - Row scaffolding

    @ViewBuilder
    /// `lines`: 2 lets a two-word label ("FOLDER ART") stack rather than
    /// truncate in the narrow label column.
    private func cvRow<Content: View>(_ label: String, lines: Int = 1, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            // No divider rule: the label sits close enough to its control to
            // belong to it, which is what the rule was standing in for.
            Text(label.uppercased())
                .font(CarbonFont.mono(8, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(theme.ink4)
                // One line, shrinking a hair if it must: at this width
                // "FOLDERS" wrapped to "FOLDER" over a lone "S". Widening the
                // column would take the room from the controls beside it.
                .lineLimit(lines)
                .multilineTextAlignment(.trailing)
                .minimumScaleFactor(0.8)
                .frame(width: 46, alignment: .trailing)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Bindings (Optional → required for binding)

    // Each getter reads the normalized value (what will be encoded); each
    // setter writes the raw selection, which normalizing reads back.

    private var bitrateBinding: Binding<Int> {
        Binding(
            get: { encoding.bitrateKbps ?? OutputFormat.defaultBitrateKbps },
            set: { model.conversionSelection.bitrate = $0 }
        )
    }

    private var depthBinding: Binding<Int?> {
        Binding(
            get: { encoding.bitDepth },
            set: { model.conversionSelection.bitDepth = $0 }
        )
    }

    private var levelBinding: Binding<Int> {
        Binding(
            get: { encoding.flacCompressionLevel ?? OutputFormat.defaultFLACCompressionLevel },
            set: { model.conversionSelection.flacCompressionLevel = $0 }
        )
    }

    private var sampleBinding: Binding<Int?> {
        Binding(
            get: { encoding.sampleRateHz },
            set: { model.conversionSelection.sampleRate = $0 }
        )
    }

    // MARK: - Selection options

    private let formatOptions: [OutputFormat] = [.mp3, .aac, .alac, .flac, .wav, .opus]

    // MARK: - Display strings

    private func scopeLabel(_ scope: ConversionBatchScope) -> String {
        switch scope {
        case .queue:     return "QUEUE"
        case .prep:      return "PREP"
        case .selection: return "SEL"
        }
    }

    private func scopeSub(_ scope: ConversionBatchScope) -> String? {
        switch scope {
        case .queue:     return shortCount(model.convertQueue.count)
        case .prep:      return shortCount(model.prepCrateTracks.count)
        case .selection: return shortCount(model.selectedTracksForCrateAdd().count)
        }
    }

    private func formatLabel(_ format: OutputFormat) -> String {
        switch format {
        case .mp3:  return "MP3"
        case .aac:  return "AAC"
        case .alac: return "ALAC"
        case .flac: return "FLAC"
        case .wav:  return "WAV"
        case .aiff: return "AIFF"
        case .ogg:  return "OGG"
        case .opus: return "OPUS"
        }
    }

    /// `nil` is the source's rate, except for Opus, whose only option is
    /// the 48 kHz it always encodes at.
    private func sampleLabel(_ hz: Int?) -> String {
        guard let hz = hz ?? encoding.format.fixedSampleRateHz else { return "SRC" }
        if hz % 1000 == 0 { return "\(hz / 1000)K" }
        return String(format: "%.1fK", Double(hz) / 1000.0)
    }

    private func depthLabel(_ bits: Int?) -> String {
        bits.map { "\($0)" } ?? "SRC"
    }

    private func levelLabel(_ level: Int) -> String {
        switch level {
        case 0:  return "FAST"
        case 8:  return "MAX"
        default: return "STD"
        }
    }

    private func layoutLabel(_ mode: FolderStructureMode) -> String {
        switch mode {
        case .sourceRelative:   return "MIRROR"
        case .flat:             return "FLAT"
        case .metadataTemplate: return "TAGS"
        }
    }

    private func shortCount(_ n: Int) -> String {
        if n == 0 { return "—" }
        if n >= 1000 { return String(format: "%.1fK", Double(n) / 1000.0) }
        return "\(n)"
    }

    private func formatBytes(_ b: Int64) -> String {
        if b <= 0 { return "—" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        return formatter.string(fromByteCount: b)
    }

    private func formatHHMMSS(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "—" }
        return s.asClockHMS
    }
}

private struct PatchContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Menu strip

/// A menu row's face (MEDIUM): the choice over a line about it, drawn like
/// the destination strip so the two read as the same kind of control.
private struct MenuStrip: View {
    @Environment(\.carbon) private var theme
    let name: String
    let summary: String

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name.uppercased())
                    .font(CarbonFont.mono(9.5, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(summary.uppercased())
                    .font(CarbonFont.mono(7.5, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(theme.ink4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(theme.ink4)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(theme.isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.04))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(name), \(summary)"))
    }
}

// MARK: - OLED-style "tape strip" destination

private struct DestStrip: View {
    @Environment(\.carbon) private var theme
    let path: String
    let onChoose: () -> Void

    var body: some View {
        // The whole strip is the control. A separate CHOOSE… key was a second
        // slab to say what clicking the path already says, and the forced-dark
        // screen behind it made a folder path look like an instrument readout.
        Button(action: onChoose) {
            HStack(spacing: 7) {
                Image(systemName: "folder")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.ink4)
                Text(formattedPath)
                    .font(CarbonFont.mono(10))
                    .lineLimit(1)
                    // Head truncation, not middle: the folder being written
                    // into is the part worth keeping, and it's at the end.
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(theme.ink4)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(theme.isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.04))
            )
        }
        .buttonStyle(.carbonHover)
        .carbonTip("Converted files are written to \(path). Click to choose another folder.")
    }

    /// Parent dimmed, destination folder in full ink — the leaf is what you
    /// actually check before pressing convert.
    private var formattedPath: AttributedString {
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/"), slash != trimmed.startIndex else {
            var only = AttributedString(trimmed)
            only.foregroundColor = theme.ink
            return only
        }
        var head = AttributedString(String(trimmed[...slash]))
        head.foregroundColor = theme.ink4
        var leaf = AttributedString(String(trimmed[trimmed.index(after: slash)...]))
        leaf.foregroundColor = theme.ink
        return head + leaf
    }
}

// MARK: - Cancel button

private struct ArmCancelButton: View {
    @Environment(\.carbon) private var theme
    var enabled: Bool = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text("CANCEL")
                .font(CarbonFont.mono(10, weight: .bold))
                .tracking(2.2)
                .foregroundStyle(theme.keyPrint(theme.ink2))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Flat, like every other key in the app — the pillowed
                // gradient made the two action keys the loudest thing in a
                // panel where the settings above them are the point.
                .background(KeyChrome())
        }
        .buttonStyle(.carbonHover)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)   // as the Go key dims
        .accessibilityLabel(Text("Cancel"))
    }
}

// MARK: - Illuminated CONVERT button (press & hold)

private struct ArmGoButton: View {
    @Environment(\.carbon) private var theme
    @Environment(\.interfaceStyle) private var style
    @Environment(\.softSurfaces) private var softSurfaces
    let enabled: Bool
    /// CONVERT, or SEND TO <DEVICE> when the run is routed at one.
    var label: String = "CONVERT"
    let action: () -> Void

    @State private var holdProgress: Double = 0
    /// Held down, for the style's press. Real Hardware's key has no travel:
    /// the hazard fill is its answer.
    @State private var pressing = false

    /// The key's own radius.
    private static let cornerRadius: CGFloat = 6

    /// The print on the lit key. It has always been a dark brown, not
    /// `selectionInk`, so it stays that until a theme names `accentInk`.
    private var goInk: Color { theme.accentInkOverride ?? Color(hex: 0x1A1209) }

    /// How long CONVERT must be held. The hazard fill runs on the same clock,
    /// linearly, because it is a progress bar for the hold rather than an
    /// ornament: it reaches the end exactly as the action fires. Kept under
    /// Reduce Motion for the same reason, like any progress indicator.
    private static let holdDuration: Double = 0.7
    /// Letting go early drains the fill quickly but visibly, so an aborted
    /// hold reads as aborted rather than as a glitch.
    private static let holdRelease: Double = 0.15

    /// The key as drawn: the theme's own corner in Real Hardware, the
    /// style's rounder one otherwise.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CarbonGeometry.styledRadius(Self.cornerRadius, for: style), style: .continuous)
    }

    var body: some View {
        pressedFace
            .contentShape(Rectangle())
            // A plain onLongPressGesture survives the enclosing ScrollView, unlike a
            // minimumDistance-0 DragGesture (which the scroll view swallowed, leaving
            // Convert unresponsive). Pressing fills the hazard bar over the hold;
            // releasing early resets it.
            .onLongPressGesture(minimumDuration: Self.holdDuration, maximumDistance: 80) {
                guard enabled else { return }
                holdProgress = 0
                action()
            } onPressingChanged: { pressing in
                // Only a style other than Real Hardware draws the press; Real
                // keeps the hold fill alone and writes no extra state.
                if style != .hardware { self.pressing = pressing }
                withAnimation(.linear(duration: pressing ? Self.holdDuration : Self.holdRelease)) {
                    holdProgress = (pressing && enabled) ? 1 : 0
                }
            }
            .accessibilityLabel(Text(label))
            .accessibilityHint(Text("Press and hold to start"))
    }

    /// The face under the style's press. The hit area is pinned outside it
    /// (in `body`), so the key moves and the place it takes clicks does not.
    @ViewBuilder
    private var pressedFace: some View {
        if style == .hardware {
            face
        } else {
            face.modifier(StyledPress(pressed: pressing && enabled, depth: StyledKeyMetrics.depth))
        }
    }

    private var face: some View {
        ZStack {
            plate

            // Hazard fill that grows with hold progress so the user gets
            // feedback that they're arming the convert.
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.black.opacity(0.18))
                    .frame(width: geo.size.width * holdProgress)
            }
            .clipShape(shape)
            .blendMode(.multiply)

            // At narrow widths, drop the PRESS & HOLD subtitle and the right
            // ARM cluster — the press-and-hold gesture itself stays alive.
            ViewThatFits(in: .horizontal) {
                wideContent
                compactContent
            }
            .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(enabled ? 1 : 0.55)
    }

    /// The key's body: the accent while it can run, the metal while it
    /// cannot. In a style other than Real Hardware, the style's slab.
    @ViewBuilder
    private var plate: some View {
        if style == .hardware {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(enabled ? theme.orange : theme.metal)
        } else {
            StyledSlab(shape: shape,
                       fill: enabled ? theme.orange : (softSurfaces?.metal ?? theme.metal),
                       hi: enabled ? theme.orangeHi : theme.metalHi,
                       lo: enabled ? theme.orangeLo : theme.metalLo,
                       depth: StyledKeyMetrics.depth, outline: StyledKeyMetrics.outline)
        }
    }

    @ViewBuilder
    private var wideContent: some View {
        HStack(spacing: 10) {
            playGlyph
            VStack(spacing: 2) {
                Text(label)
                    .font(CarbonFont.mono(14, weight: .black))
                    .tracking(3.2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("PRESS & HOLD")
                    .font(CarbonFont.mono(8.5, weight: .bold))
                    .tracking(3.2)
                    .foregroundStyle(goInk.opacity(0.7))
            }
            .foregroundStyle(goInk)
            .frame(maxWidth: .infinity)

            armCluster
        }
    }

    @ViewBuilder
    private var compactContent: some View {
        HStack(spacing: 10) {
            playGlyph
            Text(label)
                .font(CarbonFont.mono(13, weight: .black))
                .tracking(2.6)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(goInk)
                .frame(maxWidth: .infinity)
        }
    }

    /// The ▸ cut out of the `goInk` disc. Unset `accentInk` keeps the historic orangeHi
    /// on the dark disc. A theme that sets `accentInk` (every Simple theme) may make the
    /// disc white, where orangeHi barely shows; the accent itself is then the glyph,
    /// which reads on `accentInk` by construction (the accent-key floor is 4.5:1).
    private var playGlyphInk: Color {
        theme.accentInkOverride == nil ? theme.orangeHi : theme.orange
    }

    @ViewBuilder
    private var playGlyph: some View {
        ZStack {
            Circle().fill(goInk)
            Text("▸")
                .font(CarbonFont.mono(13, weight: .black))
                .foregroundStyle(playGlyphInk)
        }
        .frame(width: 22, height: 22)
        .depthShadow(color: Color.black.opacity(0.4), radius: 1, y: 1)
    }

    @ViewBuilder
    private var armCluster: some View {
        VStack(spacing: 2) {
            Circle()
                .fill(holdProgress > 0 ? Color(hex: 0xFFD1BD) : Color(hex: 0x1A1209))
                .frame(width: 8, height: 8)
                .shadow(color: holdProgress > 0 ? Color(hex: 0xFFD1BD) : .clear, radius: 4)
            Text("ARM")
                .font(CarbonFont.mono(9, weight: .bold))
                .tracking(1.8)
                .foregroundStyle(goInk.opacity(0.7))
        }
    }
}
