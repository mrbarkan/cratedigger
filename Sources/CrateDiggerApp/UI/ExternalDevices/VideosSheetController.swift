import AppKit
import Combine
import CrateDiggerCore
import SwiftUI

/// The Convert Videos sheet: the videos with the kind and names CrateDigger
/// guessed for each, all of it correctable, the size, the language and the
/// subtitles, and where they go: an iPod that shows video, or a folder on the
/// Mac. Then the progress of each, and what became of it.
///
/// Its model outlives it (`LibraryViewModel.videosSheet`): a film takes long
/// enough that the sheet can be hidden while it works, and it comes back by
/// itself with the report.
final class VideosSheetController: ThemedSheetHostingController {
    enum Decision {
        /// Out of sight; a run goes on.
        case hide
        /// Done with these videos.
        case close
    }

    var onDecision: ((Decision) -> Void)?

    private let sheet: VideosSheetModel
    private let maxListHeight: CGFloat

    init(sheet: VideosSheetModel, maxListHeight: CGFloat) {
        self.sheet = sheet
        self.maxListHeight = maxListHeight
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        setThemedRoot(VideosSheetView(sheet: sheet, maxListHeight: maxListHeight) { [weak self] decision in
            self?.onDecision?(decision)
            self?.dismiss(nil)
        })
    }

    /// Presents `model.videosSheet` on `host`'s window, unless it is there
    /// already. One left on a window that has gone away (a switch to the
    /// compact player) moves over.
    @MainActor
    static func present(model: LibraryViewModel, from host: NSViewController) {
        guard let sheet = model.videosSheet else { return }
        if let shown = sheet.controller, let parent = shown.presentingViewController {
            guard parent.view.window?.isVisible != true else { return }
            shown.dismiss(nil)
        }
        // The sheet's fixed parts take about 70 pt more than the device review's.
        let height = max(200, DeviceReviewSheetController.maxListHeight(for: host.view.window) - 70)
        let controller = VideosSheetController(sheet: sheet, maxListHeight: height)
        controller.onDecision = { [weak model] decision in
            sheet.controller = nil
            if case .close = decision, model?.videosSheet === sheet { model?.videosSheet = nil }
        }
        sheet.controller = controller
        host.presentAsSheet(controller)
    }
}

// MARK: - Sheet state

@MainActor
final class VideosSheetModel: ObservableObject {
    enum Phase: Equatable {
        case choosing
        case running
        case finished(VideoReport)
    }

    struct Row: Identifiable {
        let id = UUID()
        let url: URL
        /// nil while the file is read, and for one that is no use (`problem`).
        var info: VideoSourceInfo?
        var problem: String?
        var details = VideoDetails(kind: .movie)
        var audioIndex: Int?
        var subtitleIndex: Int?
        /// Ticked: one of ours already there is replaced.
        var replaces = false
        var place: VideoPlace?
        /// Why this size can't be made of it (longer than fits in 4 GB).
        var sizeProblem: String?
        var bytes: Int64 = 0
        var stage: VideoJobStage?
        var result: VideoReport.Result?

        var isWritten: Bool { info != nil && sizeProblem == nil && place?.isWritten(replacing: replaces) == true }
        var needsAnswer: Bool { info != nil && (sizeProblem != nil || place?.needsAnswer == true) }

        func choices(_ size: VideoSize) -> VideoChoices {
            VideoChoices(details: details, size: size, audioIndex: audioIndex, subtitleIndex: subtitleIndex)
        }
    }

    @Published private(set) var phase = Phase.choosing
    @Published private(set) var rows: [Row] = []
    @Published var size = VideoSize.small { didSet { if size != oldValue { check() } } }
    /// The player chosen, or nil for the folder.
    @Published private(set) var deviceID: MountedDevice.ID?
    @Published private(set) var folder: URL?
    /// The players that show video, as they stand now.
    @Published private(set) var devices: [MountedDevice] = []
    /// Why the player this was opened for can't have them.
    @Published private(set) var notice: String?
    /// The whole list's room, or what is wrong with the folder.
    @Published private(set) var placeProblem: String?
    @Published private(set) var freeBytes: Int64?
    /// The rows' places are up to date with what is on screen.
    @Published private(set) var isChecked = false
    @Published private(set) var isStopping = false
    @Published private(set) var footer: String?
    @Published private(set) var nextSteps: [String] = []

    let converter: VideoConverter
    let stagingRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("CrateDiggerVideos-\(UUID().uuidString)", isDirectory: true)
    /// While the sheet is up.
    weak var controller: VideosSheetController?
    /// The player the run was going to, once it has been unplugged.
    private(set) var lostDeviceName: String?

    /// Set by a quit that is waiting for the run to end.
    var onRunEnded: (() -> Void)?

    private weak var library: LibraryViewModel?
    private var openedFor: MountedDevice?
    private var hasChosenPlace = false
    private var checkTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private var runDevice: MountedDevice?
    private var written: [URL] = []
    private var subscriptions: Set<AnyCancellable> = []

    init(library: LibraryViewModel?, converter: VideoConverter, device: MountedDevice?) {
        self.library = library
        self.converter = converter
        openedFor = device
        folder = library?.savedVideoFolder
        guard let library else { return }
        // Both publish before they change, so read them on the next turn.
        library.$mountedDevices.map { _ in () }
            .merge(with: library.$deviceFirmware.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.devicesChanged() } }
            .store(in: &subscriptions)
        devicesChanged()
    }

    var isChoosing: Bool { phase == .choosing }
    var isRunning: Bool { phase == .running }
    var isReading: Bool { rows.contains { $0.info == nil && $0.problem == nil } }
    var device: MountedDevice? { isChoosing ? devices.first { $0.id == deviceID } : runDevice }
    var deviceName: String? { device?.name }
    var placeName: String { deviceName ?? folder?.lastPathComponent ?? "the folder" }
    var writtenBytes: Int64 { rows.filter(\.isWritten).reduce(0) { $0 + $1.bytes } }

    /// Why Start is off; nil when it is on.
    var startProblem: String? {
        if rows.isEmpty { return "Add a video to start." }
        if isReading { return "Reading the videos…" }
        if device == nil, folder == nil { return "Choose a folder for the videos." }
        let unanswered = rows.filter(\.needsAnswer).count
        if unanswered > 0 { return "\(unanswered) video\(unanswered == 1 ? " needs" : "s need") a change above." }
        if let placeProblem { return placeProblem }
        if !isChecked { return "" }
        return rows.contains(where: \.isWritten) ? nil : "Nothing new to \(device == nil ? "convert" : "send")."
    }

    // MARK: The list

    /// Videos were sent to `device` while a list was already open.
    func moveOver(to device: MountedDevice) {
        guard isChoosing else { return }
        openedFor = device
        hasChosenPlace = false
        devicesChanged()
    }

    func add(_ urls: [URL]) {
        guard isChoosing else {
            footer = isRunning ? "These videos are not done yet. Add more once they are."
                               : "Close this report, then add the new videos again."
            return
        }
        let known = Set(rows.map(\.url.standardizedFileURL))
        let new = urls.filter { !known.contains($0.standardizedFileURL) }.map { Row(url: $0) }
        guard !new.isEmpty else { return }
        rows += new
        Task {
            for row in new { await read(row) }
        }
    }

    func addMore() {
        guard let library, let picked = library.pickVideoFiles() else { return }
        Task {
            add(await Task.detached(priority: .userInitiated) { VideoFiles.split(picked).videos }.value)
        }
    }

    private func read(_ row: Row) async {
        guard rows.contains(where: { $0.id == row.id }) else { return }
        do {
            let info = try await converter.probe(row.url)
            change(row.id) {
                $0.info = info
                $0.details = VideoGuess.details(for: info)
                $0.audioIndex = info.audioTrack(preferring: nil)?.index
            }
        } catch {
            change(row.id) { $0.problem = error.localizedDescription }
        }
    }

    func remove(_ id: Row.ID) {
        rows.removeAll { $0.id == id }
        check()
    }

    func change(_ id: Row.ID, _ edit: (inout Row) -> Void) {
        guard isChoosing, let index = rows.firstIndex(where: { $0.id == id }) else { return }
        edit(&rows[index])
        check()
    }

    func setKind(_ kind: VideoKind, for id: Row.ID) {
        change(id) { row in
            guard let info = row.info, kind != row.details.kind else { return }
            row.details = row.details.changed(to: kind, for: info)
        }
    }

    var audioLanguages: [VideoLanguageChoice] { VideoLanguageChoice.audio(in: rows.compactMap(\.info)) }
    var subtitleLanguages: [VideoLanguageChoice] { VideoLanguageChoice.subtitles(in: rows.compactMap(\.info)) }

    /// A video without the language keeps its own default.
    func setAudio(_ language: String?) {
        for index in rows.indices { rows[index].audioIndex = rows[index].info?.audioTrack(preferring: language)?.index }
        check()
    }

    func setSubtitles(_ language: String?) {
        for index in rows.indices {
            rows[index].subtitleIndex = language.flatMap { rows[index].info?.subtitleTrack(in: $0)?.index }
        }
        check()
    }

    // MARK: The place

    func choose(device id: MountedDevice.ID?) {
        hasChosenPlace = true
        deviceID = id
        if id == nil, folder == nil { folder = library?.pickVideoFolder() }
        check()
    }

    func chooseFolder() {
        guard let picked = library?.pickVideoFolder() else { return }
        hasChosenPlace = true
        folder = picked
        deviceID = nil
        check()
    }

    /// A player came, went, or has just been read.
    private func devicesChanged() {
        guard let library else { return }
        if isRunning {
            if let runDevice, lostDeviceName == nil, !library.mountedDevices.contains(runDevice) {
                // Converting on would only fail at the copy, hours later.
                lostDeviceName = runDevice.name
                stop()
            }
            return
        }
        guard isChoosing else { return }
        let before = device?.name
        devices = library.mountedDevices.filter { library.capabilities(for: $0).contains(.video) }
        if !hasChosenPlace, let openedFor, devices.contains(openedFor) { deviceID = openedFor.id }
        if deviceID != nil, device == nil { deviceID = nil }
        if let before, device == nil {
            notice = "\(before) was disconnected. Connect it again, or convert to a folder on this Mac."
        } else {
            notice = playerNotice(library)
        }
        check()
    }

    /// For the player this was opened for; from the File menu, for a player
    /// that is connected when none of them can have videos.
    private func playerNotice(_ library: LibraryViewModel) -> String? {
        let asked = openedFor ?? (devices.isEmpty ? library.mountedDevices.first { library.firmware(for: $0) != nil } : nil)
        guard let asked, library.mountedDevices.contains(asked), !devices.contains(asked) else { return nil }
        return DeviceFirmware.videoNotice(for: library.firmware(for: asked)).map { "\(asked.name): \($0)." }
    }

    /// Looks again at every row's place, its size and the room, off the main
    /// actor and after a pause in the typing.
    private func check() {
        guard isChoosing else { return }
        isChecked = false
        checkTask?.cancel()
        checkTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let target: VideoTarget?
            if let device { target = await library?.videoTarget(for: device) } else { target = folder.map { .folder($0) } }
            let known = rows.filter { $0.info != nil }
            let size = size, name = placeName, folder = device == nil ? folder : nil
            let root = device?.volumeURL ?? folder, staging = stagingRoot
            let found = await Task.detached(priority: .userInitiated) { () -> Checked in
                let places = VideoPlace.places(for: known.map(\.details), in: target)
                let sizes = known.map { row in
                    Result { try VideoConversionPlan.sizes(for: row.info!, choices: row.choices(size)) }
                }
                let counted = known.indices.filter { places[$0].isWritten(replacing: known[$0].replaces) }
                    .compactMap { try? sizes[$0].get() }
                let free = root?.volumeFreeBytesNearby
                let problem = folder.flatMap(VideoTarget.folderProblem)
                    ?? VideoRoom.problem(sizes: counted.map(\.likely), largest: counted.map(\.largest).max(),
                                         freeOnMac: staging.volumeFreeBytesNearby,
                                         freeAtDestination: free, destinationName: name)
                return Checked(places: places, sizes: sizes, free: free, problem: problem)
            }.value
            guard !Task.isCancelled, isChoosing else { return }
            for (offset, row) in known.enumerated() {
                guard let index = rows.firstIndex(where: { $0.id == row.id }) else { continue }
                rows[index].place = found.places[offset]
                switch found.sizes[offset] {
                case .success(let size):
                    rows[index].bytes = size.likely
                    rows[index].sizeProblem = nil
                case .failure(let error):
                    rows[index].sizeProblem = error.localizedDescription
                }
            }
            freeBytes = found.free
            placeProblem = found.problem
            isChecked = true
        }
    }

    private struct Checked: Sendable {
        let places: [VideoPlace]
        let sizes: [Result<(likely: Int64, largest: Int64), Error>]
        let free: Int64?
        let problem: String?
    }

    // MARK: The run

    func start() {
        guard startProblem == nil, let library else { return }
        let jobs = rows.compactMap { row in
            row.info.map { VideoJob(id: row.id, source: $0, choices: row.choices(size), replacesExisting: row.replaces) }
        }
        let device = device, folder = folder
        runDevice = device
        footer = nil
        checkTask?.cancel()
        phase = .running
        runTask = Task {
            if let problem = await library.runVideos(jobs, in: self, to: device, folder: folder) {
                phase = .choosing
                isStopping = false
                devicesChanged()
                footer = problem
            }
            onRunEnded?()
        }
    }

    /// Cancel. What is done stays done.
    func stop() {
        guard isRunning, !isStopping else { return }
        isStopping = true
        runTask?.cancel()
    }

    /// The unfinished files on the Mac, once a run is over or cut off.
    func removeStagingFolder() {
        try? FileManager.default.removeItem(at: stagingRoot)
    }

    /// A late call for a video that is done changes nothing.
    func show(_ stage: VideoJobStage, for id: Row.ID) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].result == nil else { return }
        rows[index].stage = stage
    }

    func show(_ result: VideoReport.Result, for id: Row.ID) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].result = result
        rows[index].stage = nil
    }

    func finish(_ report: VideoReport, nextSteps: [String], written: [URL]) {
        self.nextSteps = nextSteps
        self.written = written
        footer = nil
        isStopping = false
        phase = .finished(report)
    }

    // MARK: After

    var canEject: Bool { runDevice.map { library?.mountedDevices.contains($0) == true } ?? false }
    var canShowInFinder: Bool { runDevice == nil && !written.isEmpty }

    func eject() {
        if let runDevice { library?.ejectDevice(runDevice) }
    }

    func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(written)
    }

    // MARK: DEBUG

    #if DEBUG
    /// `CRATEDIGGER_VIDEOS`: made-up videos in every state the sheet draws.
    /// Nothing is read, converted or written.
    static func debugSample(_ state: String) -> VideosSheetModel {
        let nowhere = URL(fileURLWithPath: "/usr/bin/false")
        let sheet = VideosSheetModel(library: nil, converter: VideoConverter(ffmpeg: nowhere, ffprobe: nowhere), device: nil)
        let iPod = MountedDevice(name: "IPOD", volumeURL: URL(fileURLWithPath: "/nowhere/IPOD"))
        sheet.devices = [iPod]
        sheet.deviceID = iPod.id
        sheet.runDevice = iPod
        func row(_ file: String, minutes: Double, _ state: VideoPlace.State, path: String? = nil,
                 stage: VideoJobStage? = nil, result: VideoReport.Result? = nil) -> Row {
            var info = VideoSourceInfo(url: URL(fileURLWithPath: "/Users/Shared/\(file)"))
            info.durationSeconds = minutes * 60
            info.audio = [VideoAudioTrack(index: 1, codec: "ac3", channels: 6, language: "eng", isDefault: true),
                          VideoAudioTrack(index: 2, codec: "aac", channels: 2, language: "por")]
            info.subtitles = [VideoSubtitleTrack(index: 3, position: 0, codec: "subrip", language: "por")]
            var row = Row(url: info.url)
            row.info = info
            row.details = VideoGuess.details(for: info)
            row.audioIndex = 1
            row.place = VideoPlace(state: state, path: path ?? (try? VideoDestination(for: row.details).videoPath))
            row.bytes = Int64(minutes * 5_000_000)
            row.stage = stage
            row.result = result
            return row
        }
        switch state {
        case "running":
            sheet.phase = .running
            sheet.rows = [
                row("Heat.1995.1080p.BluRay.mkv", minutes: 170, .free, result: .finished(.written(bytes: 851_000_000, withPoster: true))),
                row("Lost.S01E02.720p.mkv", minutes: 42, .free, stage: .converting(0.43)),
                row("Can - Halleluhwah (Official Video).mp4", minutes: 5, .free),
            ]
        case "finished":
            sheet.rows = [
                row("Heat.1995.1080p.BluRay.mkv", minutes: 170, .free, result: .finished(.written(bytes: 851_000_000, withPoster: true))),
                row("Lost.S01E02.720p.mkv", minutes: 42, .free, result: .failed(VideoError.stoppedEarly.localizedDescription)),
                row("Can - Halleluhwah (Official Video).mp4", minutes: 5, .free, result: .finished(.skipped)),
            ]
            let entries = sheet.rows.map { VideoReport.Entry(name: $0.url.lastPathComponent, result: $0.result!) }
            sheet.nextSteps = PodBoxNextSteps.after(.videos, firmware: DeviceFirmware(flavour: .podBox, layout: 5, build: nil))
            sheet.phase = .finished(VideoReport(entries: entries, placeName: "IPOD"))
        default:
            var broken = Row(url: URL(fileURLWithPath: "/Users/Shared/Rental.m4v"))
            broken.problem = VideoError.copyProtected.localizedDescription
            var missing = row("TV Shows/pilot.mkv", minutes: 42, .blocked("Fill in the show so the video gets a place on the iPod."))
            missing.place = VideoPlace(state: .blocked("Fill in the show so the video gets a place on the iPod."), path: nil)
            sheet.rows = [
                row("Heat.1995.1080p.BluRay.mkv", minutes: 170, .free), row("Lost.S01E02.720p.mkv", minutes: 42, .alreadyThere),
                row("Can - Halleluhwah (Official Video).mp4", minutes: 5, .notOurs), missing, broken,
            ]
            sheet.notice = "OLD IPOD: " + (DeviceFirmware.videoNotice(for: nil) ?? "") + "."
            sheet.freeBytes = 21_000_000_000
            sheet.isChecked = true
        }
        return sheet
    }
    #endif
}

extension VideoSize {
    var title: String { self == .small ? "Small" : "Large" }
    var pixels: String { "\(box.width) × \(box.height)" }
}

private extension VideoKind {
    var title: String {
        switch self {
        case .movie: return "Movie"
        case .tvShow: return "TV Show"
        case .musicVideo: return "Music Video"
        }
    }
}

// MARK: - SwiftUI body

struct VideosSheetView: View {
    @Environment(\.carbon) private var theme
    @ObservedObject var sheet: VideosSheetModel
    let maxListHeight: CGFloat
    let onDecision: (VideosSheetController.Decision) -> Void

    private static let sheetWidth: CGFloat = 760
    private static let keyWidth: CGFloat = 74

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sheet.rows) { row in
                        VideoRowView(row: row, sheet: sheet)
                    }
                }
                .padding(.trailing, 2)
            }
            .frame(maxHeight: maxListHeight)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 12)
            if sheet.isChoosing { settings }
            Divider()
                .padding(.vertical, 14)
            actionBar
        }
        .padding(20)
        .frame(width: Self.sheetWidth)
        .background(theme.chassis)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(CarbonFont.sans(22, weight: .bold))
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(subtitle)
                .font(CarbonFont.sans(13))
                .foregroundStyle(theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if sheet.isChoosing, let notice = sheet.notice {
                VideoNote(notice, lit: true)
            }
        }
    }

    private var title: String {
        switch sheet.phase {
        case .choosing: return sheet.deviceName.map { "Send Videos to \($0)" } ?? "Convert Videos"
        case .running: return sheet.deviceName.map { "Sending Videos to \($0)" } ?? "Converting Videos"
        case .finished(let report): return report.title
        }
    }

    private var subtitle: String {
        switch sheet.phase {
        case .choosing:
            return "CrateDigger converts each video to the form PodBox plays. Check the names: they decide the shelf it goes on and what it is called there. The originals are not touched, and nothing is added to your library."
        case .running:
            return "One at a time. You can hide this and go on using CrateDigger; it comes back when they are done."
        case .finished(let report):
            return ([report.summary] + sheet.nextSteps).joined(separator: " ")
        }
    }

    // MARK: Settings for all of them

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                key("Size")
                Picker("Size", selection: $sheet.size) {
                    ForEach(VideoSize.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                VideoNote(sheet.size == .small
                          ? "Fits the iPod's own screen (\(sheet.size.pixels)). Best for watching on the iPod."
                          : "Up to \(sheet.size.pixels), for watching on a TV. The files are much larger.", lit: false)
                Spacer(minLength: 0)
            }
            if !sheet.audioLanguages.isEmpty || !sheet.subtitleLanguages.isEmpty {
                HStack(spacing: 10) {
                    key("For all")
                    languageMenu("Audio language", off: "Each video's own", sheet.audioLanguages) { sheet.setAudio($0) }
                    languageMenu("Subtitles", off: "Off", sheet.subtitleLanguages) { sheet.setSubtitles($0) }
                    VideoNote("Subtitles become part of the picture.", lit: false)
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 10) {
                key("Goes to")
                Picker("Goes to", selection: Binding(get: { sheet.deviceID }, set: { sheet.choose(device: $0) })) {
                    ForEach(sheet.devices) { Text($0.name).tag(MountedDevice.ID?.some($0.id)) }
                    Text("A folder on this Mac").tag(MountedDevice.ID?.none)
                }
                .labelsHidden()
                .fixedSize()
                if sheet.deviceID == nil {
                    Button(sheet.folder == nil ? "Choose Folder…" : "Change…") { sheet.chooseFolder() }
                    if let folder = sheet.folder {
                        Text(folder.path)
                            .font(CarbonFont.mono(10.5))
                            .foregroundStyle(theme.ink2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(folder.path)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func languageMenu(_ title: String, off: String, _ languages: [VideoLanguageChoice],
                              choose: @escaping (String?) -> Void) -> some View {
        if !languages.isEmpty {
            Menu(title) {
                Button(off) { choose(nil) }
                Divider()
                ForEach(languages) { language in
                    Button(language.name) { choose(language.code) }
                }
            }
            .fixedSize()
            .accessibilityHint("Sets every video in the list that has the language.")
        }
    }

    private func key(_ label: String) -> some View {
        Text(label.uppercased())
            .font(CarbonFont.mono(9, weight: .semibold))
            .tracking(1.6)
            .foregroundStyle(theme.ink3)
            .frame(width: Self.keyWidth, alignment: .leading)
    }

    // MARK: Buttons

    private var actionBar: some View {
        HStack(spacing: 12) {
            if sheet.isChoosing {
                Button("Add Videos…") { sheet.addMore() }
            }
            Text(footer)
                .font(CarbonFont.mono(10.5))
                .foregroundStyle(footerIsLit ? theme.orange : theme.ink3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            switch sheet.phase {
            case .choosing:
                Button("Cancel") { onDecision(.close) }
                    .keyboardShortcut(.cancelAction)
                Button(sheet.deviceName.map { "Send to \($0)" } ?? "Convert") { sheet.start() }
                    .keyboardShortcut(.defaultAction)
                    .tint(theme.orange)
                    .disabled(sheet.startProblem != nil)
            case .running:
                Button(sheet.isStopping ? "Stopping…" : "Cancel") { sheet.stop() }
                    .disabled(sheet.isStopping)
                    .accessibilityHint("Stops the conversion. Videos that are done stay.")
                // Escape hides: it must never throw away an hour of work.
                Button("Hide") { onDecision(.hide) }
                    .keyboardShortcut(.cancelAction)
            case .finished:
                if sheet.canShowInFinder {
                    Button("Show in Finder") { sheet.showInFinder() }
                }
                if sheet.canEject, let name = sheet.deviceName {
                    Button("Eject \(name)") {
                        onDecision(.close)
                        sheet.eject()
                    }
                }
                Button("Done") { onDecision(.close) }
                    .keyboardShortcut(.defaultAction)
                    .tint(theme.orange)
                    // A button takes one shortcut, and Escape closes this too.
                    .background {
                        Button("") { onDecision(.close) }
                            .keyboardShortcut(.cancelAction)
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
            }
        }
    }

    private var footer: String {
        if let footer = sheet.footer { return footer }
        switch sheet.phase {
        case .choosing:
            let count = sheet.rows.filter(\.isWritten).count
            if let problem = sheet.startProblem, !problem.isEmpty { return problem }
            let free = sheet.freeBytes.map { " · \($0.asFileSize) free" } ?? ""
            return "\(count) video\(count == 1 ? "" : "s") · about \(sheet.writtenBytes.asFileSize)\(free)"
        case .running:
            guard sheet.isStopping else {
                let done = sheet.rows.filter { $0.result != nil }.count
                return "\(done) of \(sheet.rows.filter { $0.info != nil }.count) done"
            }
            return sheet.rows.contains { $0.stage == .copying } ? "Finishing the copy that has begun, so nothing is cut short." : ""
        case .finished:
            return ""
        }
    }

    private var footerIsLit: Bool {
        sheet.footer != nil || (sheet.isChoosing && sheet.placeProblem != nil && !sheet.isReading)
    }
}

/// One video: its details to correct, then how it is doing, then its end.
private struct VideoRowView: View {
    @Environment(\.carbon) private var theme
    let row: VideosSheetModel.Row
    /// For its actions; the sheet's view does the observing.
    let sheet: VideosSheetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(row.url.lastPathComponent)
                    .font(CarbonFont.sans(13, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.url.path)
                if let seconds = row.info?.durationSeconds {
                    Text(seconds.asClockHMS)
                        .font(CarbonFont.mono(10.5))
                        .foregroundStyle(theme.ink3)
                }
                Spacer(minLength: 8)
                if sheet.isChoosing {
                    if row.info != nil { kindPicker }
                    Button { sheet.remove(row.id) } label: {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 14))
                            .foregroundStyle(theme.ink3)
                    }
                    .buttonStyle(.plain)
                    .help("Take this video off the list")
                    .accessibilityLabel("Take \(row.url.lastPathComponent) off the list")
                }
            }
            if let problem = row.problem {
                VideoNote(problem, lit: true)
            } else if row.info == nil {
                VideoNote("Reading…", lit: false)
            } else if sheet.isChoosing {
                fields
                if hasTracks { tracks }
                placeLine
            } else {
                progress
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.paper))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.hair.opacity(0.5), lineWidth: 1))
    }

    // MARK: Details

    private var kindPicker: some View {
        Picker("Kind", selection: Binding(get: { row.details.kind }, set: { sheet.setKind($0, for: row.id) })) {
            ForEach(VideoKind.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var fields: some View {
        HStack(alignment: .top, spacing: 8) {
            switch row.details.kind {
            case .movie:
                textField("Title", \.title)
                numberField("Year", \.year)
            case .tvShow:
                textField("Show", \.show)
                numberField("Season", \.season)
                numberField("Episode", \.episode)
                textField("Title", \.title)
                numberField("Year", \.year)
            case .musicVideo:
                textField("Artist", \.artist)
                textField("Title", \.title)
                numberField("Year", \.year)
            }
        }
    }

    private func textField(_ label: String, _ field: WritableKeyPath<VideoDetails, String>) -> some View {
        labelled(label) {
            TextField(label, text: Binding(
                get: { row.details[keyPath: field] },
                set: { value in sheet.change(row.id) { $0.details[keyPath: field] = value } }))
        }
    }

    private func numberField(_ label: String, _ field: WritableKeyPath<VideoDetails, Int?>) -> some View {
        labelled(label) {
            TextField("", text: Binding(
                get: { row.details[keyPath: field].map(String.init) ?? "" },
                set: { value in
                    let number = Int(value.filter(\.isNumber).prefix(4))
                    sheet.change(row.id) { $0.details[keyPath: field] = number }
                }))
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(label)
        }
        .frame(width: 60)
    }

    private func labelled(_ label: String, @ViewBuilder field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(CarbonFont.mono(8.5, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(theme.ink3)
                .lineLimit(1)
                .accessibilityHidden(true)
            field()
                .textFieldStyle(.roundedBorder)
                .font(CarbonFont.sans(12.5))
        }
    }

    // MARK: Sound and subtitles

    private var audio: [VideoAudioTrack] { row.info?.audio ?? [] }
    private var subtitles: [VideoSubtitleTrack] { row.info?.subtitles ?? [] }
    private var hasTracks: Bool { audio.count > 1 || !subtitles.isEmpty }

    private var tracks: some View {
        HStack(spacing: 14) {
            if audio.count > 1 {
                Picker("Audio", selection: Binding(
                    get: { row.audioIndex }, set: { index in sheet.change(row.id) { $0.audioIndex = index } })) {
                    ForEach(audio) { Text($0.label).tag(Int?.some($0.index)) }
                }
            }
            if !subtitles.isEmpty {
                Picker("Subtitles", selection: Binding(
                    get: { row.subtitleIndex }, set: { index in sheet.change(row.id) { $0.subtitleIndex = index } })) {
                    Text("Off").tag(Int?.none)
                    ForEach(subtitles) { Text($0.label).tag(Int?.some($0.index)) }
                }
            }
        }
        .controlSize(.small)
        .font(CarbonFont.sans(11.5))
        .foregroundStyle(theme.ink2)
    }

    // MARK: Where it goes

    private var placeLine: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let path = row.place?.path {
                Text(path)
                    .font(CarbonFont.mono(10.5))
                    .foregroundStyle(theme.ink3)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
            if let problem = row.sizeProblem { VideoNote(problem, lit: true) }
            switch row.place?.state {
            case .blocked(let reason): VideoNote(reason, lit: true)
            case .clash: VideoNote("Another video in this list has the same name. Change one of them.", lit: true)
            case .notOurs:
                VideoNote("A file CrateDigger did not put there has this name on \(sheet.placeName), so it is left alone. Change the title to send this one too.", lit: true)
            case .alreadyThere:
                HStack(spacing: 10) {
                    VideoNote(row.replaces ? replaceEffect : "Already \(sheet.deviceID == nil ? "in" : "on") \(sheet.placeName), so it is skipped.",
                              lit: true)
                    Toggle("Replace it", isOn: Binding(
                        get: { row.replaces }, set: { on in sheet.change(row.id) { $0.replaces = on } }))
                        .toggleStyle(.checkbox)
                        .font(CarbonFont.sans(11.5))
                        .foregroundStyle(theme.ink2)
                }
            case .free, nil: EmptyView()
            }
        }
    }

    private var replaceEffect: String {
        sheet.deviceID == nil ? "The file there now goes to the Trash." : "The one on \(sheet.placeName) is replaced."
    }

    // MARK: Progress and result

    @ViewBuilder
    private var progress: some View {
        if let result = row.result {
            HStack(spacing: 6) {
                Image(systemName: Self.symbol(for: result))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Self.isGood(result) ? theme.cyan : theme.orange)
                    .accessibilityHidden(true)
                VideoNote(VideoReport.Entry(name: "", result: result).line, lit: !Self.isGood(result))
            }
        } else if case .converting(let part) = row.stage {
            HStack(spacing: 10) {
                ProgressView(value: min(max(part, 0), 1))
                    .tint(theme.orange)
                Text("\(Int(part * 100))%")
                    .font(CarbonFont.mono(10.5))
                    .foregroundStyle(theme.ink2)
                    .frame(width: 36, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
        } else {
            VideoNote(stageText, lit: false)
        }
    }

    private var stageText: String {
        switch row.stage {
        case .preparing: return "Looking at the video…"
        case .checking: return "Checking that the iPod can play it…"
        case .copying: return "Copying to \(sheet.placeName)…"
        case .converting, nil: return "Waiting"
        }
    }

    private static func isGood(_ result: VideoReport.Result) -> Bool {
        switch result {
        case .finished(.written), .finished(.skipped): return true
        case .finished(.leftAlone), .failed, .stopped: return false
        }
    }

    private static func symbol(for result: VideoReport.Result) -> String {
        switch result {
        case .finished(.written): return "checkmark.circle.fill"
        case .finished(.skipped): return "equal.circle"
        case .finished(.leftAlone), .failed: return "exclamationmark.circle"
        case .stopped: return "stop.circle"
        }
    }
}

private struct VideoNote: View {
    @Environment(\.carbon) private var theme
    let text: String
    let lit: Bool

    init(_ text: String, lit: Bool) {
        self.text = text
        self.lit = lit
    }

    var body: some View {
        Text(text)
            .font(CarbonFont.sans(11.5))
            .foregroundStyle(lit ? theme.orange : theme.ink3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension Int64 {
    var asFileSize: String { ByteCountFormatter.string(fromByteCount: Swift.max(0, self), countStyle: .file) }
}
