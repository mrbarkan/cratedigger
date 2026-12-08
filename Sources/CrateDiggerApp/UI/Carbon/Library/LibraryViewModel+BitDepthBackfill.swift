import CrateDiggerCore
import Foundation

/// What the bit depth backfill keeps between files. Held by the view model
/// and touched only from this file, on the main actor.
@MainActor
final class BitDepthBackfillState {
    /// Set once the launch wait is over; a library change before that only
    /// waits for it.
    fileprivate var isArmed = false
    fileprivate var isQuitting = false
    fileprivate var run: Task<Void, Never>?
    /// A library change arrived while a pass was running: look again after it.
    fileprivate var wantsAnotherPass = false
    /// Store paths whose probe failed or gave no depth. Not asked again this
    /// session; a relaunch tries them once more.
    fileprivate var tried: Set<String> = []
    /// Depths found and not yet written into the track store, by store path.
    fileprivate var found: [String: Int] = [:]
}

/// The bit depth backfill: tracks scanned before a scan recorded the bit
/// depth have none, and nothing re-probes an unchanged file, so a 24-bit
/// 44.1 kHz album reads as Lossless and "Bit Depth is at least 24" misses it.
/// This asks each such file for its depth, quietly, once.
///
/// - **When.** By itself, 90 s after launch, and again when the library
///   changes or a drive mounts. One file at a time, off the main actor at
///   utility priority. It waits while a scan, a conversion or a device
///   transfer runs and while the library is disconnected, and stops at quit.
/// - **What it reads.** The depth and nothing else (`BitDepthProbe`). A file
///   that is not there (an unplugged music drive) is skipped without a probe
///   and asked again on a later pass; one whose probe fails or gives no depth
///   is not asked again this session.
/// - **What it writes.** Only `bitDepth`, on the track as the store holds it
///   when the batch lands (`BitDepthBackfill.apply`), so an edit made
///   meanwhile is kept. Every 500 depths, at the end of a pass and at quit:
///   one `persistTrackStore()` a batch. Never into the offline copy.
/// - **How it lands.** As a tag edit does: the crate caches are dropped and
///   the local source is selected again in place, which keeps the browser's
///   anchors. No alert, no busy signal, no notice: one log line a pass.
///
/// Which tracks, and what an answer may change, are Core's (`BitDepthBackfill`,
/// `AudioQuality.wantsBitDepth`).
@MainActor
extension LibraryViewModel {

    /// DEBUG `CRATEDIGGER_BITDEPTH_WAIT=<seconds>` shortens the wait, so a
    /// scratch library can be checked without sitting through it.
    private static var bitDepthLaunchWait: Duration {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["CRATEDIGGER_BITDEPTH_WAIT"], let seconds = Int(raw) {
            return .seconds(max(seconds, 0))
        }
        #endif
        return .seconds(90)
    }
    private static let bitDepthChangeWait: Duration = .seconds(5)
    private static let bitDepthPauseNap: Duration = .seconds(15)
    private static let bitDepthBatchSize = 500

    /// Called once at launch. Costs nothing until the wait is over.
    func startBitDepthBackfill() {
        let state = bitDepthBackfill
        guard state.run == nil, !state.isArmed else { return }
        state.run = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: Self.bitDepthLaunchWait)
            guard !Task.isCancelled, let self else { return }
            state.isArmed = true
            await self.runBitDepthPasses()
        }
    }

    /// The local library changed, or a drive mounted: there may be new files
    /// to ask, or old ones in reach again.
    func wakeBitDepthBackfill() {
        let state = bitDepthBackfill
        guard state.isArmed, !state.isQuitting else { return }
        guard state.run == nil else {
            state.wantsAnotherPass = true
            return
        }
        state.run = Task(priority: .utility) { [weak self] in
            // A scan or a batch edit changes the library more than once.
            try? await Task.sleep(for: Self.bitDepthChangeWait)
            guard !Task.isCancelled, let self else { return }
            await self.runBitDepthPasses()
        }
    }

    /// At quit: stop asking, and write what was found. Does not wait for the
    /// probe in flight, whose answer is simply asked for again next launch.
    func finishBitDepthBackfillNow() {
        let state = bitDepthBackfill
        state.isQuitting = true
        state.run?.cancel()
        state.run = nil
        landBitDepths()
    }

    // MARK: - A pass

    /// Whether the backfill should hold off. A disconnected library is read
    /// from its offline copy, which nothing may write; checked here rather
    /// than through `refuseWhileLibraryDisconnected`, whose notice is for
    /// something the owner asked for.
    private var bitDepthBackfillIsPaused: Bool {
        if case .disconnected = libraryLocation { return true }
        return scanProgress.isRunning || isDeviceBusy || isConversionRunning
    }

    private func runBitDepthPasses() async {
        let state = bitDepthBackfill
        repeat {
            state.wantsAnotherPass = false
            await runOneBitDepthPass()
        } while state.wantsAnotherPass && !Task.isCancelled && !state.isQuitting
        if !Task.isCancelled { state.run = nil }
    }

    private func runOneBitDepthPass() async {
        let state = bitDepthBackfill
        guard await waitWhileBitDepthBackfillIsPaused() else { return }

        // The same list All Records shows, read once; which of it to ask is
        // worked out off the main actor.
        var library: [LoadedTrack] = []
        for name in availableCrates { library.append(contentsOf: loadCrateTracks(name: name)) }
        let tried = state.tried
        let files = await Task.detached(priority: .utility) {
            BitDepthBackfill.candidates(in: library, excluding: tried)
        }.value
        guard !files.isEmpty else { return }

        let ffprobe = ExternalToolLocator().resolveOptional(.ffprobe)?.url
        let probe = await Task.detached(priority: .utility) {
            BitDepthProbe(ffprobe: ffprobe.flatMap { try? MetadataProbeService(ffprobeExecutableURL: $0) })
        }.value

        var filled = 0, missing = 0, noDepth = 0
        for file in files {
            guard await waitWhileBitDepthBackfillIsPaused() else { break }
            let answer = await Task.detached(priority: .utility) { () -> Int?? in
                // Not there (the music drive is out): no probe, and no mark
                // against the file, which a later pass asks again.
                guard FileManager.default.fileExists(atPath: file.path) else { return nil }
                return .some(await probe.bitDepth(of: file))
            }.value
            guard !Task.isCancelled, !state.isQuitting else { break }

            let key = TrackStore.key(for: file)
            switch answer {
            case .none:
                missing += 1
            case .some(.some(let depth)) where depth > 0:
                state.found[key] = depth
                filled += 1
                if state.found.count >= Self.bitDepthBatchSize { landBitDepths() }
            case .some:
                state.tried.insert(key)
                noDepth += 1
            }
        }
        landBitDepths()
        AppLog.library.info("Bit depth backfill pass: \(files.count, privacy: .public) asked, \(filled, privacy: .public) filled, \(noDepth, privacy: .public) without a depth, \(missing, privacy: .public) not in reach")
    }

    /// False when the task was cancelled or the app is quitting.
    private func waitWhileBitDepthBackfillIsPaused() async -> Bool {
        let state = bitDepthBackfill
        while !Task.isCancelled, !state.isQuitting, bitDepthBackfillIsPaused {
            try? await Task.sleep(for: Self.bitDepthPauseNap)
        }
        return !Task.isCancelled && !state.isQuitting
    }

    // MARK: - Landing a batch

    /// Write the depths found into the track store, save it once, and let the
    /// indexes see it. Keeps them for later while the library is disconnected.
    private func landBitDepths() {
        let state = bitDepthBackfill
        guard !state.found.isEmpty else { return }
        if case .disconnected = libraryLocation { return }
        let found = state.found
        state.found = [:]
        let changed = BitDepthBackfill.apply(found, to: currentTrackStore())
        guard changed > 0 else { return }
        // Its own failure is logged and alerted by the save, as for any
        // writer: the store is dirty and the owner's next edit would say so.
        persistTrackStore()
        guard !state.isQuitting else { return }
        trackStoreChangedInPlace()
    }
}
