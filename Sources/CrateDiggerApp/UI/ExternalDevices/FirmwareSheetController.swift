import AppKit
import Combine
import CrateDiggerCore
import SwiftUI
import UniformTypeIdentifiers

/// The firmware sheet: what a press of a firmware button would do, asked
/// first; then the run, its questions and its end; and what is left to do when
/// a run was cut off.
final class FirmwareSheetController: ThemedSheetHostingController {
    var onClose: (() -> Void)?

    private let sheet: FirmwareSheetModel
    private let maxContentHeight: CGFloat

    init(sheet: FirmwareSheetModel, maxContentHeight: CGFloat) {
        self.sheet = sheet
        self.maxContentHeight = maxContentHeight
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        setThemedRoot(FirmwareSheetView(sheet: sheet, maxContentHeight: maxContentHeight) { [weak self] in
            self?.close()
        })
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // A window refuses Quit while it has a sheet. This one lets it through:
        // `applicationShouldTerminate` stops the run, or waits for the switch.
        view.window?.preventsApplicationTerminationWhenModal = false
    }

    func close() {
        onClose?()
        dismiss(nil)
    }

    /// What may scroll, as high as the screen allows: Preferences is a small
    /// window, and a sheet may reach below the one it hangs from.
    static func maxContentHeight(windowTop: CGFloat, screenBottom: CGFloat) -> CGFloat {
        min(max(windowTop - screenBottom - 300, 240), 620)
    }

    @MainActor
    private static func maxContentHeight(for window: NSWindow?) -> CGFloat {
        guard let window, let screen = window.screen ?? NSScreen.main else { return 420 }
        return maxContentHeight(windowTop: window.convertToScreen(window.contentLayoutRect).maxY,
                                screenBottom: screen.visibleFrame.minY)
    }

    @MainActor
    static func present(model: LibraryViewModel, from host: NSViewController) {
        guard let sheet = model.firmwareSheet else { return }
        let controller = FirmwareSheetController(sheet: sheet, maxContentHeight: maxContentHeight(for: host.view.window))
        controller.onClose = { [weak model] in
            sheet.closed()
            if model?.firmwareSheet === sheet { model?.firmwareSheet = nil }
        }
        sheet.controller = controller
        host.presentAsSheet(controller)
        sheet.load()
    }
}

// MARK: - Sheet state

/// What the sheet shows. The moves are Core's (`FirmwareRunFlow`), the run is
/// `LibraryViewModel+FirmwareInstall`'s; this joins the two.
@MainActor
final class FirmwareSheetModel: ObservableObject {
    struct Theme: Identifiable {
        let name: String
        let asset: FirmwareAsset
        var getsNewest = true

        var id: String { name }
    }

    enum Loading: Equatable {
        case done, reading
        case failed(String)
    }

    let profileID: UUID
    let deviceName: String
    @Published private(set) var action: FirmwareAction
    @Published private(set) var flow = FirmwareRunFlow()
    /// The run that is on, or was last.
    @Published private(set) var job: FirmwareJob?
    /// As last read. It stays as it was while a run is on.
    @Published private(set) var state: FirmwareState
    /// What an update would do, once that has been read.
    @Published private(set) var offer: FirmwareOffer?
    @Published private(set) var loading = Loading.done
    /// Why the sheet asks again, or asks something else than was pressed.
    @Published private(set) var notice: String?
    @Published var keepsDefaults = true
    @Published var themes: [Theme] = []
    /// The copy to put back, by its `info.folderName`.
    @Published var chosenCopy: String?
    /// The newest releases of the other firmwares, by the source's id.
    @Published private(set) var answers: [String: FirmwareTryList.Answer] = [:]
    @Published private(set) var zip: FirmwareTryList.PickedZip?
    /// The other firmware to add.
    @Published var choice: FirmwareTryList.Choice?
    /// While the owner restarts the iPod between the halves of a switch.
    @Published private(set) var wait: FirmwareDiskModeWait?

    /// While the sheet is up.
    weak var controller: FirmwareSheetController?
    private weak var library: LibraryViewModel?
    /// Reads what an update would do; a test hands in its own.
    private let readOffer: ((FirmwareRelease?) async throws -> FirmwareOffer)?
    /// Reads a project's newest release for this model; the same.
    private let readRelease: (FirmwareSource, String) async throws -> FirmwareRelease
    private var loadTask: Task<Void, Never>?
    private var zipTask: Task<Void, Never>?
    /// The iPod was not connected at the last look, or the run ended for that.
    private var isAway = false
    /// The last run ended with "connect it again". Any other reason stays to be
    /// read, whatever the owner does with the cable.
    private var asksForIPod = false
    private var subscription: AnyCancellable?

    init(library: LibraryViewModel?, profileID: UUID, deviceName: String, state: FirmwareState, action: FirmwareAction,
         readOffer: ((FirmwareRelease?) async throws -> FirmwareOffer)? = nil,
         readRelease: ((FirmwareSource, String) async throws -> FirmwareRelease)? = nil) {
        self.library = library
        self.readRelease = readRelease ?? { source, target in
            try await LibraryViewModel.firmwareFetcher.release(for: source, target: target)
        }
        self.readOffer = readOffer ?? library.map { library in
            { [weak library] known in
                guard let library else { throw CancellationError() }
                return try await library.firmwareOffer(profileID: profileID, known: known)
            }
        }
        self.profileID = profileID
        self.deviceName = deviceName
        self.state = state
        self.action = action
        chosenCopy = copies.count == 1 ? copies[0].info.folderName : nil
        // Published before it changes, so read on the next turn.
        subscription = library?.$firmwareStates.receive(on: DispatchQueue.main).sink { [weak self] states in
            MainActor.assumeIsolated {
                guard let self, !self.flow.isRunning, let new = states[self.profileID], new != self.state else { return }
                self.state = new
            }
        }
    }

    var chosenThemes: [Theme] { themes.filter(\.getsNewest) }
    var copies: [FirmwareCopy] { FirmwareActions.putBackable(state.copies) }
    private var copyToPutBack: FirmwareCopy? { copies.first { $0.info.folderName == chosenCopy } }

    var asking: FirmwareSheetText.Asking {
        FirmwareSheetText.asking(action, installs: state.installs, copies: state.copies, situation: state.situation,
                                 chosenCopy: copyToPutBack, deviceName: deviceName)
    }

    var steps: [FirmwareFinishStep] {
        guard let situation = state.situation else { return [] }
        return FirmwareFinishStep.steps(for: situation, installs: state.installs, copies: copies,
                                        mayInstall: library?.mayInstallFirmware(profileID: profileID) ?? false,
                                        deviceName: deviceName)
    }

    /// The other firmwares there are for this iPod. Only beside one in use.
    var tryList: FirmwareTryList? {
        state.live.map {
            FirmwareTryList(live: $0, installs: state.installs, copies: state.copies, answers: answers, zip: zip)
        }
    }

    /// Offered before another firmware, with a play log of its own, takes over.
    var playsLine: String? {
        switch action {
        case .goBack, .switchTo, .putBackACopy, .tryAnother:
            return FirmwareSheetText.playsLine(library?.devicePlays[profileID]?.newPlays ?? 0)
        case .update, .remove, .finish:
            return nil
        }
    }

    /// The button that starts the run can be pressed.
    var canStart: Bool {
        guard flow.stage == .asking else { return false }
        switch action {
        case .update: return offer != nil && loading == .done
        case .putBackACopy: return copyToPutBack != nil
        case .goBack, .switchTo, .remove: return true
        case .tryAnother: return tryList?.canAdd(choice) ?? false
        case .finish: return false
        }
    }

    // MARK: What the buttons do

    /// Another question in the same sheet.
    func open(_ action: FirmwareAction) {
        guard flow.canClose else { return }
        flow.askAgain()
        self.action = action
        notice = nil
        load()
    }

    /// Reads what an update, or Try Another, has to know first.
    func load() { load(known: nil) }

    private func load(known: FirmwareRelease?) {
        loadTask?.cancel()
        offer = nil
        loading = .done
        if action == .tryAnother { return loadReleases() }
        guard action == .update, let readOffer else { return }
        loading = .reading
        loadTask = Task {
            do {
                let offer = try await readOffer(known)
                guard !Task.isCancelled else { return }
                loading = .done
                if let there = offer.parkedAs {
                    // Installing it anew would leave its settings and plays behind.
                    notice = "\(FirmwareText.name(of: offer.release)) is on the iPod already."
                    action = .switchTo(there)
                } else {
                    self.offer = offer
                    themes = offer.themes.map { Theme(name: $0.name, asset: $0.asset) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                loading = .failed(FirmwareText.failure(error, deviceName: deviceName))
            }
        }
    }

    /// Asks each project that has not answered yet. One that fails says so in
    /// its row, and the others are there to choose from.
    private func loadReleases() {
        guard let live = state.live, let target = live.firmware.build?.target else { return }
        let missing = FirmwareTryList.sources(for: live).filter {
            if case .read = answers[$0.id] { return false }
            return true
        }
        for source in missing { answers[source.id] = .reading }
        loadTask = Task { [readRelease] in
            await withTaskGroup(of: Void.self) { group in
                for source in missing {
                    group.addTask { @MainActor [weak self] in
                        let answer: FirmwareTryList.Answer
                        do {
                            answer = .read(try await readRelease(source, target))
                        } catch {
                            answer = .failed(error.localizedDescription)
                        }
                        if !Task.isCancelled { self?.answers[source.id] = answer }
                    }
                }
            }
        }
    }

    /// Choose a Zip…
    func chooseZip() {
        guard flow.stage == .asking, let window = controller?.view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.message = "Choose the zip of a Rockbox firmware for this iPod."
        panel.prompt = "Choose"
        panel.beginSheetModal(for: window) { [weak self] answer in
            if answer == .OK, let file = panel.url { self?.pick(file) }
        }
    }

    /// Checks the zip before anything is asked about it. It is checked again
    /// when the run begins (`FirmwarePickedZip.readAgain`).
    func pick(_ file: URL) {
        guard flow.stage == .asking, let target = state.live?.firmware.build?.target else { return }
        zipTask?.cancel()
        let name = file.lastPathComponent
        zip = .reading(name)
        choice = .zip
        zipTask = Task {
            let read = await Task.detached(priority: .userInitiated) {
                Result { try FirmwarePickedZip(contentsOf: file, target: target) }
            }.value
            guard !Task.isCancelled else { return }
            switch read {
            case .success(let picked): zip = .read(picked)
            case .failure(let error): zip = .failed(name, error.localizedDescription)
            }
        }
    }

    func start() {
        guard canStart else { return }
        switch action {
        case .update: start(.update)
        case .goBack(let folder), .switchTo(let folder): start(.switching(to: folder, installs: state.installs))
        case .remove(let folders):
            if let first = folders.first { start(.remove(first, then: Array(folders.dropFirst()))) }
        case .putBackACopy:
            if let copyToPutBack { start(.puttingBack(copyToPutBack, live: state.live)) }
        case .tryAnother:
            if let choice { start(choice.job) }
        case .finish: break
        }
    }

    func press(_ step: FirmwareFinishStep) {
        // A double click presses twice, and the first may have started a run.
        guard flow.stage == .asking else { return }
        switch step.press {
        case .run(let job): start(job)
        case .open(let action): open(action)
        case .openPage(let page): NSWorkspace.shared.open(page)
        case nil: break
        }
    }

    /// The answer to a question. No is the end of it, except where there is
    /// more to choose from.
    func answer(goesOn: Bool) {
        guard case .question = flow.stage else { return } // as in `press`
        if let job = flow.answer(goesOn: goesOn) {
            start(job)
        } else if action != .finish {
            controller?.close()
        }
    }

    func cancelRun() { library?.stopFirmwareRun(.owner) }

    /// Close on an iPod that hangs.
    func giveUp() {
        library?.giveUpFirmwareRun()
        controller?.close()
    }

    func tryAgain() {
        guard flow.canClose else { return }
        action = flow.again(action, installs: state.installs)
        flow.askAgain()
        load()
    }

    /// The sheet stays when it says how to come back from a firmware that does
    /// not start.
    func eject() {
        guard case .done(let ending) = flow.stage else { return }
        if ending.afterEject.isEmpty { controller?.close() }
        // It may have gone by itself.
        guard let library, let device = library.mountedDevice(forProfileID: profileID) else { return flow.ejected() }
        library.ejectDevice(device) { [weak self] in self?.flow.ejected() }
    }

    func importPlays() {
        controller?.close()
        library?.importDevicePlays(profileID: profileID)
    }

    private func start(_ job: FirmwareJob) { library?.startFirmwareRun(job, for: self) }

    /// The buttons between the halves of a switch.
    func press(_ press: FirmwareSheetText.DiskMode.Press) {
        guard case .diskMode = flow.stage else { return }
        switch press {
        case .goOn: library?.goOnInDiskMode(self)
        case .didNotStart:
            wait?.confirm()
            library?.goOnInDiskMode(self)
        case .ejectAgain: library?.ejectAgainForDiskMode(self)
        }
    }

    // MARK: What is seen of an iPod that is restarted

    /// Begins with each eject.
    func waits(_ wait: FirmwareDiskModeWait) { self.wait = wait }

    /// `problem` nil: it was ejected.
    func ejected(_ problem: String?) {
        if let problem { wait?.ejectFailed(problem) } else { wait?.ejected() }
    }

    /// Every second; nil when the iPod is not there.
    func sees(_ sighting: FirmwareUSBSighting?) {
        var next = wait
        next?.see(sighting)
        if next != wait { wait = next }
    }

    // MARK: What happens to the run

    func started(_ job: FirmwareJob) {
        self.job = job
        notice = nil
        flow.start(job)
    }

    func refuse(_ problem: String) { flow.refuse(problem) }
    func stopping(_ reason: FirmwareRunFlow.StopReason) { flow.stop(reason) }

    func show(_ phase: FirmwarePhase, _ fraction: Double?) {
        var next = flow
        next.show(phase, fraction)
        if next != flow { flow = next }
    }

    /// Looked at every second.
    func answers(_ isAnswering: Bool) {
        guard isAnswering == flow.isWithoutAnswer else { return }
        if isAnswering, case .running(let phase?, let fraction) = flow.stage {
            flow.show(phase, fraction)
        } else if !isAnswering {
            flow.noAnswer()
        }
    }

    /// Gives the run that follows at once.
    func ended(_ result: Result<FirmwareRunFlow.Outcome, Error>, before: String?) -> FirmwareJob? {
        let next = flow.end(result, on: deviceName, before: before)
        if case .failure(let error) = result, let changed = error as? FirmwareReleaseChanged {
            notice = FirmwareSheetText.releaseChanged(changed.release)
            answers[changed.release.sourceID] = .read(changed.release)
            load(known: changed.release)
        }
        // What was read of that project no longer holds, so Try Again asks it anew.
        if case .add(let sourceID?) = job, case .failure(let error) = result,
           error is FirmwareFetchError || error is FirmwareDownloadError { answers[sourceID] = nil }
        isAway = false
        asksForIPod = false
        if case .failure(let error) = result {
            isAway = [.gone, .notMounted, .otherVolume].contains(error as? FirmwareVolumeError)
            asksForIPod = isAway || (error as? FirmwareInstallError)?.mayHaveChangedTheFirmware == true
        }
        return next
    }

    /// After each look at the connected iPods; nil when this one is not among
    /// them. A sheet that says to connect it goes on once it is back: with what
    /// is left to do, as it promised, else with what it was about to ask.
    /// Nothing starts by itself.
    func looked(_ new: FirmwareState?) {
        guard !flow.isRunning else { return }
        guard let new else { return isAway = true }
        guard isAway, let situation = new.situation else { return }
        isAway = false
        state = new
        let couldNotAsk: Bool
        if case .failed = loading { couldNotAsk = flow.stage == .asking } else { couldNotAsk = false }
        var hasFailed = false
        if case .failed = flow.stage { hasFailed = asksForIPod }
        guard couldNotAsk || hasFailed else { return }
        if situation.isUnfinished {
            open(.finish)
            notice = "\(deviceName) is connected again."
        } else if couldNotAsk {
            load()
        } else {
            flow.cameBack(on: deviceName, hasFirmware: new.live != nil)
        }
    }

    func wasSwitched(_ line: String) -> Bool { flow.wasSwitched(line) }

    func closed() {
        loadTask?.cancel()
        zipTask?.cancel()
        library?.stopWaitingForDiskMode(of: self)
        subscription = nil
        controller = nil
    }

    #if DEBUG
    /// For the layout tests: `flow` as given.
    func debugShow(_ flow: FirmwareRunFlow, job: FirmwareJob? = nil, offer: FirmwareOffer? = nil,
                   wait: FirmwareDiskModeWait? = nil) {
        self.flow = flow
        self.wait = wait
        self.job = job
        self.offer = offer
        themes = offer?.themes.map { Theme(name: $0.name, asset: $0.asset) } ?? []
    }
    #endif
}

// MARK: - View

struct FirmwareSheetView: View {
    @Environment(\.carbon) private var theme
    @ObservedObject var sheet: FirmwareSheetModel
    let maxContentHeight: CGFloat
    let onClose: () -> Void

    static let sheetWidth: CGFloat = 620
    private static let keyWidth: CGFloat = 104

    @State private var showsAllNotes = false
    /// The safe button of a question, which Return presses.
    @FocusState private var isSafeButtonFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title)
                .font(CarbonFont.sans(22, weight: .bold))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 12)
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 2)
            }
            .frame(maxHeight: maxContentHeight)
            .fixedSize(horizontal: false, vertical: true)
            if sheet.flow.stage == .asking, hasLongContent {
                VStack(alignment: .leading, spacing: 12) { promises }
                    .padding(.top, 12)
            }
            Divider()
                .padding(.vertical, 14)
            HStack(spacing: 12) { buttons }
        }
        .padding(20)
        .frame(width: Self.sheetWidth)
        .background(theme.chassis)
    }

    /// What may be long enough to scroll. What is promised then stands below it,
    /// where nobody has to scroll to see it before the button.
    private var hasLongContent: Bool { [.update, .putBackACopy, .tryAnother].contains(sheet.action) }

    @ViewBuilder
    private var promises: some View {
        if let offer = sheet.offer, let preview = offer.preview, sheet.action == .update {
            row("First") { text(FirmwareSheetText.firstRow(bytes: preview.bytes, download: offer.release.size)) }
        }
        lines(sheet.asking.lines)
        if let plays = sheet.playsLine { note(plays, isLit: true) }
    }

    private var title: String {
        switch sheet.flow.stage {
        case .asking: return sheet.asking.title
        case .running: return sheet.job.map { FirmwareSheetText.runningTitle($0, deviceName: sheet.deviceName) } ?? ""
        case .question(let question): return words(question).title
        case .diskMode: return diskModeWords.title
        case .done(let ending): return ending.title
        case .failed: return "The firmware run has ended"
        }
    }

    private func words(_ question: FirmwareQuestion) -> FirmwareSheetText.Question {
        FirmwareSheetText.question(question, installs: sheet.state.installs, copies: sheet.state.copies,
                                   deviceName: sheet.deviceName)
    }

    private var diskModeWords: FirmwareSheetText.DiskMode {
        FirmwareSheetText.diskMode(sheet.wait?.step ?? .ejecting, live: sheet.state.live, deviceName: sheet.deviceName)
    }

    @ViewBuilder
    private var content: some View {
        switch sheet.flow.stage {
        case .asking: asking
        case .running: running
        case .question(let question): lines(words(question).lines)
        case .diskMode: diskMode(diskModeWords)
        case .done(let ending):
            VStack(alignment: .leading, spacing: 12) {
                lines(ending.lines)
                ForEach(ending.notes, id: \.self) { note($0) }
            }
        case .failed(let problem): lines([problem])
        }
    }

    // MARK: Asking

    private var asking: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let notice = sheet.notice { note(notice, isLit: true) }
            switch sheet.action {
            case .update: updateRows
            case .putBackACopy: copyList
            case .tryAnother: tryRows
            default: EmptyView()
            }
            if !hasLongContent { promises }
            if sheet.action == .finish {
                ForEach(sheet.steps) { step in stepRow(step) }
            }
        }
    }

    @ViewBuilder
    private var updateRows: some View {
        switch sheet.loading {
        case .reading: note("Reading what is new and what is yours on the iPod…")
        case .failed(let problem): note(problem, isLit: true)
        case .done:
            if let offer = sheet.offer { rows(offer) }
        }
    }

    private func rows(_ offer: FirmwareOffer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: [sheet.state.live.flatMap(FirmwareText.mark(of:)), FirmwareText.mark(of: offer.release)]
                .compactMap { $0 }.joined(separator: " → "))
                .font(CarbonFont.mono(13, weight: .semibold))
                .foregroundStyle(theme.orange)
            releaseNotes(offer)
            if let preview = offer.preview {
                row("Stays yours") {
                    text(FirmwareSheetText.staysYours)
                    ForEach(preview.sentences, id: \.self) { note($0) }
                }
                if !preview.changedDefaults.isEmpty {
                    row("New defaults") {
                        ForEach(preview.changedDefaults, id: \.setting) { text($0.sentence) }
                        Toggle(FirmwareSheetText.keepDefaults, isOn: $sheet.keepsDefaults)
                            .toggleStyle(.checkbox)
                    }
                }
                if !preview.ownThemes.isEmpty { themeRow(offer, preview) }
                row("Replaced") {
                    text(FirmwareSheetText.replacedRow(offer.source.name))
                    if let edited = FirmwareSheetText.editedLine(preview.editedFiles, sourceName: offer.source.name) {
                        note(edited)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func releaseNotes(_ offer: FirmwareOffer) -> some View {
        let notes = FirmwareText.readableNotes(offer.release.notes, sourceID: offer.source.id)
        let opening = FirmwareText.opening(ofNotes: notes)
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                key("What \(offer.source.name) says about it")
                // Other people's text: verbatim, so nothing in it becomes a link.
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: showsAllNotes ? notes : opening ?? notes)
                        .font(CarbonFont.sans(11.5))
                        .foregroundStyle(theme.ink2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if opening != nil {
                        Button(showsAllNotes ? "Show Less" : "Show All") { showsAllNotes.toggle() }
                            .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.paper))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.hair.opacity(0.5), lineWidth: 1))
                note(FirmwareSheetText.onlyTheNewestNotes)
            }
        }
    }

    /// A box for each theme the collection has a newer file of.
    private func themeRow(_ offer: FirmwareOffer, _ preview: FirmwareUpdatePreview) -> some View {
        row("Themes") {
            if sheet.themes.isEmpty { text(FirmwareSheetText.themesStay) }
            ForEach($sheet.themes) { $theme in
                Toggle(isOn: $theme.getsNewest) { text(FirmwareSheetText.newestTheme(theme.name)) }
                    .toggleStyle(.checkbox)
            }
            if !sheet.chosenThemes.isEmpty, let edited = FirmwareSheetText.editedThemesLine(preview.editedThemeFiles) {
                note(edited)
            }
            if let line = FirmwareSheetText.otherThemesLine(offer.themesFromElsewhere, source: offer.source) { note(line) }
        }
    }

    private var copyList: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sheet.copies.isEmpty { note("This Mac has no copy of this iPod's firmware to put back.") }
            ForEach(sheet.copies) { copy in
                choiceRow(FirmwareText.name(of: copy), FirmwareSheetText.copyLine(copy),
                          isChosen: sheet.chosenCopy == copy.info.folderName) {
                    sheet.chosenCopy = copy.info.folderName
                }
            }
        }
    }

    /// The other firmwares, and the zip the owner picked.
    @ViewBuilder
    private var tryRows: some View {
        if let live = sheet.state.live, let list = sheet.tryList {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(list.rows) { row in tryRow(row) }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button("Choose a Zip…") { sheet.chooseZip() }
                    Button("Open rockbox.org") { NSWorkspace.shared.open(FirmwareTryList.rockboxPage) }
                }
                note(FirmwareSheetText.officialRockbox(for: live))
            }
        }
    }

    @ViewBuilder
    private func tryRow(_ row: FirmwareTryList.Row) -> some View {
        switch row.press {
        case .add:
            choiceRow(row.title, row.text, notes: row.notes, isChosen: sheet.choice == row.choice) {
                sheet.choice = row.choice
            }
        case .switchTo(let folder):
            card {
                rowText(row.title, row.text, notes: row.notes)
                Button("Switch To…") { sheet.open(.switchTo(folder)) }
                    .accessibilityLabel("Switch to \(row.title)…")
            }
        case nil:
            card { rowText(row.title, row.text, notes: row.notes) }
        }
    }

    /// One of several of which one is chosen.
    private func choiceRow(_ title: String, _ text: String, notes: [String] = [], isChosen: Bool,
                           choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            card(isChosen: isChosen) {
                Image(systemName: isChosen ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isChosen ? theme.orange : theme.ink3)
                    .accessibilityHidden(true)
                rowText(title, text, notes: notes)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func card(isChosen: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10, content: content)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.paper))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isChosen ? theme.orange : theme.hair.opacity(0.5), lineWidth: 1))
    }

    private func rowText(_ title: String, _ text: String, notes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(CarbonFont.sans(13, weight: .semibold))
                .foregroundStyle(theme.ink)
            Text(verbatim: text)
                .font(CarbonFont.mono(10.5))
                .foregroundStyle(theme.ink3)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(notes, id: \.self) { note($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stepRow(_ step: FirmwareFinishStep) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: step.press == nil ? step.title : step.title.replacingOccurrences(of: "…", with: ""))
                    .font(CarbonFont.sans(13, weight: .semibold))
                    .foregroundStyle(theme.ink)
                note(step.text)
            }
            Spacer(minLength: 0)
            if let press = step.press {
                Button(press.word) { sheet.press(step) }
                    .accessibilityLabel(step.title)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.paper))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.hair.opacity(0.5), lineWidth: 1))
    }

    // MARK: Restarting the iPod

    /// What is seen of the iPod comes first: the owner looks up from it to know
    /// whether to go on.
    private func diskMode(_ words: FirmwareSheetText.DiskMode) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(words.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    stateDot(isDone: step.state == .done, isCurrent: step.state == .now)
                    text("\(index + 1). \(step.text)")
                        .opacity(step.state == .now ? 1 : 0.65)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(step.state == .done ? "Done" : step.state == .now ? "Now" : "Waiting")
            }
            note(words.line, isLit: true)
            if let refusal = sheet.flow.refusal { note(refusal, isLit: true) }
            note(words.closing)
        }
    }

    /// Before each thing that is gone through one after the other.
    private func stateDot(isDone: Bool, isCurrent: Bool) -> some View {
        Image(systemName: isDone ? "checkmark.circle.fill" : isCurrent ? "circle.inset.filled" : "circle")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isDone ? theme.cyan : isCurrent ? theme.orange : theme.ink3)
            .accessibilityHidden(true)
    }

    // MARK: Running

    private var running: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(sheet.flow.rows, id: \.phase) { row in
                phaseRow(row.phase, isDone: row.state == .done, isCurrent: row.state == .now)
            }
            if sheet.flow.isWithoutAnswer {
                note(sheet.flow.noAnswerLine(on: sheet.deviceName), isLit: true)
            } else if let stop = sheet.flow.stopLine {
                note(stop, isLit: true)
            } else {
                note(sheet.flow.phase.map {
                    FirmwareSheetText.sentence($0, hasLive: sheet.state.live != nil, withThemes: !sheet.chosenThemes.isEmpty,
                                               of: sheet.job)
                } ?? "Letting go of the iPod first.")
            }
            // An iPod that hangs has to be unplugged, which is said above.
            if !sheet.flow.isWithoutAnswer { note("Keep the iPod plugged in.") }
        }
    }

    private func phaseRow(_ phase: FirmwarePhase, isDone: Bool, isCurrent: Bool) -> some View {
        HStack(spacing: 10) {
            stateDot(isDone: isDone, isCurrent: isCurrent)
            Text(FirmwareSheetText.word(phase))
                .font(CarbonFont.mono(10.5, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(isCurrent ? theme.ink : theme.ink3)
                .frame(width: Self.keyWidth, alignment: .leading)
            if isCurrent, case .running(_, let fraction?) = sheet.flow.stage {
                ProgressView(value: min(max(fraction, 0), 1))
                    .tint(theme.orange)
                Text("\(Int(fraction * 100))%")
                    .font(CarbonFont.mono(10.5))
                    .foregroundStyle(theme.ink2)
                    .frame(width: 36, alignment: .trailing)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(height: 18)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isDone ? "Done" : isCurrent ? "Now" : "Waiting")
    }

    // MARK: Buttons

    @ViewBuilder
    private var buttons: some View {
        switch sheet.flow.stage {
        case .asking: askingButtons
        case .running:
            Spacer(minLength: 0)
            if sheet.flow.isWithoutAnswer {
                Button("Close") { sheet.giveUp() }
                    .keyboardShortcut(.cancelAction)
            } else {
                // No Escape: one key must not throw away minutes of copying.
                Button("Cancel") { sheet.cancelRun() }
                    .disabled(!sheet.flow.canStop)
            }
        case .question(let question):
            let words = words(question)
            Spacer(minLength: 0)
            Button(words.yes) { sheet.answer(goesOn: true) }
            safeButton(words.no) { sheet.answer(goesOn: false) }
        case .diskMode:
            let words = diskModeWords
            Spacer(minLength: 0)
            Button("Close", action: onClose)
                .keyboardShortcut(.cancelAction)
            if let didNotStart = words.didNotStart { Button(didNotStart) { sheet.press(.didNotStart) } }
            Button(words.button) { sheet.press(words.press) }
                .keyboardShortcut(.defaultAction)
                .tint(theme.orange)
                .disabled(!words.isOn)
        case .done(let ending):
            if !ending.removable.isEmpty {
                Button("Remove Older Ones…") { sheet.open(.remove(ending.removable)) }
            }
            Spacer(minLength: 0)
            if ending.offersEject {
                Button("Done", action: onClose)
                    .keyboardShortcut(.cancelAction)
                Button("Eject") { sheet.eject() }
                    .keyboardShortcut(.defaultAction)
                    .tint(theme.orange)
            } else {
                safeButton("Done", action: onClose)
            }
        case .failed:
            if sheet.state.situation?.isUnfinished == true {
                Button("What Is Left to Do…") { sheet.open(.finish) }
            }
            Spacer(minLength: 0)
            Button("Try Again") { sheet.tryAgain() }
            safeButton("Close", action: onClose)
        }
    }

    @ViewBuilder
    private var askingButtons: some View {
        if sheet.playsLine != nil { Button("Import Plays First") { sheet.importPlays() } }
        if canReadAgain { Button("Try Again") { sheet.load() } }
        Spacer(minLength: 0)
        if case .remove = sheet.action {
            Button(sheet.asking.button ?? "") { sheet.start() }
            safeButton("Cancel", action: onClose)
        } else if let start = sheet.asking.button {
            Button("Cancel", action: onClose)
                .keyboardShortcut(.cancelAction)
            Button(start) { sheet.start() }
                .keyboardShortcut(.defaultAction)
                .tint(theme.orange)
                .disabled(!sheet.canStart)
        } else {
            safeButton("Close", action: onClose)
        }
    }

    private var canReadAgain: Bool {
        if case .failed = sheet.loading { return true }
        return sheet.action == .tryAnother && sheet.tryList?.canReadAgain == true
    }

    /// The one that changes nothing: Return and Escape both press it.
    private func safeButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .keyboardShortcut(.defaultAction)
            .tint(theme.orange)
            .focused($isSafeButtonFocused)
            .onAppear { isSafeButtonFocused = true }
            // A button takes one shortcut.
            .background {
                Button("", action: action)
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
    }

    // MARK: Parts

    private func row(_ label: String, @ViewBuilder _ value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            key(label)
                .frame(width: Self.keyWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 5, content: value)
                .font(CarbonFont.sans(13))
                .foregroundStyle(theme.ink)
            Spacer(minLength: 0)
        }
    }

    private func key(_ label: String) -> some View {
        Text(verbatim: label.uppercased())
            .font(CarbonFont.mono(9, weight: .semibold))
            .tracking(1.6)
            .foregroundStyle(theme.ink3)
            .lineLimit(2)
    }

    private func lines(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines, id: \.self) { text($0) }
        }
    }

    /// Verbatim: a name in it may be anyone's, and must not become markdown.
    private func text(_ text: String) -> some View {
        Text(verbatim: text)
            .font(CarbonFont.sans(13))
            .foregroundStyle(theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String, isLit: Bool = false) -> some View {
        Text(verbatim: text)
            .font(CarbonFont.sans(11.5))
            .foregroundStyle(isLit ? theme.orange : theme.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension FirmwareFinishStep.Press {
    /// On the button beside what it does.
    var word: String {
        switch self {
        case .run: return "Start"
        case .open: return "See…"
        case .openPage: return "Open Page"
        }
    }
}
