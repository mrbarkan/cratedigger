import AVFoundation
import Foundation

public struct PlaybackQueueItem: Hashable, Sendable {
    public let url: URL
    public let title: String
    public let artist: String
    public let album: String
    public let durationSeconds: Double

    public init(url: URL, title: String, artist: String, album: String, durationSeconds: Double) {
        self.url = url
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
    }
}

public enum PlaybackRepeatMode: String, Codable, Sendable {
    case off
    case all
    case one
}

public enum PlaybackState: Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case failed(message: String)
    case ended
}

public protocol PlaybackServiceProtocol: AnyObject {
    var state: PlaybackState { get }
    var currentIndex: Int? { get }
    var currentTimeSeconds: Double { get }
    var durationSeconds: Double { get }
    var errorMessage: String? { get }
    var queue: [PlaybackQueueItem] { get }
    var repeatMode: PlaybackRepeatMode { get set }
    /// Buffer the next track while the current one plays so the boundary has
    /// no seam. Off falls back to loading each track at its boundary.
    var gaplessEnabled: Bool { get set }

    var onStateChange: ((PlaybackState) -> Void)? { get set }
    var onCurrentIndexChange: ((Int?) -> Void)? { get set }
    var onTimeChange: ((Double, Double) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }

    func load(queue: [PlaybackQueueItem], startIndex: Int, autoPlay: Bool)
    /// Insert directly after the playing track, without disturbing playback.
    /// Returns the positions the items landed at.
    @discardableResult func insertNext(_ items: [PlaybackQueueItem]) -> Range<Int>
    /// Append to the end of the queue, without disturbing playback.
    @discardableResult func appendLast(_ items: [PlaybackQueueItem]) -> Range<Int>
    /// Drop queued items by position. The playing track is never removed; pass
    /// its index and it is ignored. Returns the indices actually removed.
    @discardableResult func removeFromQueue(at offsets: IndexSet) -> IndexSet
    /// Move a queued item. Refuses to move, or to land on, the playing track.
    func moveInQueue(from source: Int, to destination: Int)
    /// Rearrange the whole queue by a permutation of its positions
    /// (`order[i]` is the old position of the item that lands at `i`), keeping
    /// the playing track playing. Returns where the playing track landed, or
    /// nil (and changes nothing) when `order` is not a permutation.
    @discardableResult func reorderQueue(_ order: [Int]) -> Int?
    /// Follow queued files that have moved (`moves` maps a `TrackStore.key`
    /// path to the new one), without disturbing playback.
    func repointQueue(_ moves: [String: String])
    /// Everything after the playing track, in play order.
    var upNext: ArraySlice<PlaybackQueueItem> { get }
    func play()
    func pause()
    func togglePlayPause()
    func seek(toSeconds: Double)
    func next()
    func previous()
    func setVolume(_ volume: Double)
    func setOutputDeviceUID(_ uid: String?)
    /// Latest 0...1 VU meter positions per channel, from the real audio signal.
    func currentLevels() -> (left: Double, right: Double)
    /// Latest 0...1 log-spaced frequency-band magnitudes, for the spectrum meter.
    func currentSpectrum() -> [Double]
    /// Enable/disable the in-path EQ and set its 12 per-band gains (dB).
    func setEqualizer(enabled: Bool, gains: [Double])
    /// Linear makeup gain (≥1) so the volume fader can push above unity (0 dB).
    func setMasterGain(_ gain: Double)
    /// How DSD files reach the output: bit-perfect DoP when possible
    /// (.auto/.native) or always decode to PCM (.pcm).
    var dsdOutputMode: DSDOutputMode { get set }
    /// True while the current track plays through the native (DoP) engine —
    /// volume/EQ are inert there by design.
    var isNativeDSDActive: Bool { get }
}

/// The single linear-amplitude → meter-position map (-48 dBFS → 0, 0 dBFS →
/// 0.80). MeterDriver calibrates against this exact scale — every engine must
/// map through it, or the meters read differently per engine.
enum PlaybackMeterScale {
    static func position(fromLinear linear: Double) -> Double {
        guard linear > 0.000_001 else { return 0 }
        let db = 20 * log10(linear)
        return min(max((db + 48) / 48 * 0.80, 0), 1)
    }

    /// Fold the player volume into the spectrum's 0…1 bands. They are already
    /// a dB window (`SpectrumProcessor.floorDB`…`ceilDB`), so the volume comes
    /// off in dB: −5 dB on the fader lowers every bar by 5 dB of that window.
    /// Multiplying by the linear volume, as this used to, dropped the bars by
    /// 42% for the same nudge and left them near dark a little lower down.
    static func spectrum(_ bands: [Double], volume: Double) -> [Double] {
        guard volume < 1 else { return bands }
        guard volume > 0.000_001 else { return bands.map { _ in 0 } }
        let window = Double(SpectrumProcessor.ceilDB - SpectrumProcessor.floorDB)
        let drop = -20 * log10(volume) / window
        return bands.map { max($0 - drop, 0) }
    }
}

protocol PlaybackEngineProtocol: AnyObject {
    var onItemReady: (() -> Void)? { get set }
    var onItemFailed: ((String) -> Void)? { get set }
    var onItemEnded: (() -> Void)? { get set }
    var onPeriodicTime: ((Double, Double) -> Void)? { get set }

    var currentTimeSeconds: Double { get }
    var durationSeconds: Double { get }

    func replaceCurrentItem(url: URL)
    /// Stops and closes the file: an open one keeps its disk from unmounting.
    func unload()
    func play()
    func pause()
    func seek(toSeconds: Double)
    func setVolume(_ volume: Double)
    func setOutputDeviceUID(_ uid: String?)
    var currentLevels: (left: Double, right: Double) { get }
    var currentSpectrum: [Double] { get }
    func setEqualizer(enabled: Bool, gains: [Double])
    func setMasterGain(_ gain: Double)
    /// Pre-buffer the item that will follow the current one so the boundary is
    /// gapless; nil clears whatever was prepared. An engine that cannot look
    /// ahead ignores this and the service reloads at the boundary as before.
    func prepareNextItem(url: URL?)
    /// True when the item that just ended handed straight over to the prepared
    /// item, with no reload. Only meaningful read from inside `onItemEnded`.
    var didAdvanceGaplessly: Bool { get }
}

extension PlaybackEngineProtocol {
    func unload() { pause() }
    var currentLevels: (left: Double, right: Double) { (0, 0) }
    var currentSpectrum: [Double] { [] }
    func setEqualizer(enabled: Bool, gains: [Double]) {}
    func setMasterGain(_ gain: Double) {}
    func prepareNextItem(url: URL?) {}
    var didAdvanceGaplessly: Bool { false }
}

final class AVPlayerEngine: PlaybackEngineProtocol {
    var onItemReady: (() -> Void)?
    var onItemFailed: ((String) -> Void)?
    var onItemEnded: (() -> Void)?
    var onPeriodicTime: ((Double, Double) -> Void)?

    var currentTimeSeconds: Double {
        seconds(for: player.currentTime())
    }

    var durationSeconds: Double {
        guard let item = player.currentItem else {
            return 0
        }
        return seconds(for: item.duration)
    }

    /// An `AVQueuePlayer` so the next track can sit behind the playing one and
    /// take over with no gap. It never holds more than those two items — the
    /// rest of the queue is the service's business, not the player's.
    private let player = AVQueuePlayer()
    private let levelTap = AudioLevelTap()

    /// The item currently playing and the one buffered behind it. Held as
    /// fields rather than read back off the player so end-of-item handling
    /// never has to guess whether the player has advanced yet.
    private var playingItem: AVPlayerItem?
    private var preparedItem: AVPlayerItem?
    private var preparedItemURL: URL?

    /// Kept alive per item — `AVAssetResourceLoader` holds its delegate
    /// weakly, and a released loader silently stalls playback. There are two
    /// because a wrapped stream can be playing while a plain file is buffered
    /// behind it; one shared field would free the playing item's loader.
    private var chunkedLoader: ChunkedStreamLoader?
    private var preparedLoader: ChunkedStreamLoader?

    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var preparedStatusObservation: NSKeyValueObservation?
    private var playingEndObserver: NSObjectProtocol?
    private var preparedEndObserver: NSObjectProtocol?

    private(set) var didAdvanceGaplessly = false

    /// How long the player may take to name the item it went on to.
    private static let handoverTimeout: TimeInterval = 0.5

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        // Advance only when a look-ahead is deliberately queued. Left on
        // `.advance` with an empty queue the player drops `currentItem` at the
        // end of the last track, and the finished track's duration goes with it.
        player.actionAtItemEnd = .pause
        addPeriodicTimeObserver()
    }

    deinit {
        if let timeObserverToken {
            player.removeTimeObserver(timeObserverToken)
        }
        statusObservation = nil
        preparedStatusObservation = nil
        for observer in [playingEndObserver, preparedEndObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func replaceCurrentItem(url: URL) {
        clearPrepared()
        if let playingEndObserver {
            NotificationCenter.default.removeObserver(playingEndObserver)
            self.playingEndObserver = nil
        }
        statusObservation = nil
        didAdvanceGaplessly = false

        let made = makeItem(url: url)
        chunkedLoader = made.loader
        attachLevelMetering(to: made.item, resettingMeters: true)

        player.removeAllItems()
        player.insert(made.item, after: nil)
        playingItem = made.item

        statusObservation = made.item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
            guard let self else { return }
            switch item.status {
            case .readyToPlay:
                self.onItemReady?()
            case .failed:
                self.onItemFailed?(item.error?.localizedDescription ?? "Unable to play this file.")
            case .unknown:
                break
            @unknown default:
                break
            }
        }

        playingEndObserver = endObserver(for: made.item)
    }

    func unload() {
        clearPrepared()
        if let playingEndObserver { NotificationCenter.default.removeObserver(playingEndObserver) }
        playingEndObserver = nil
        statusObservation = nil
        player.pause()
        player.removeAllItems()
        playingItem = nil
        chunkedLoader = nil
    }

    /// Queue `url` behind the playing item so the boundary costs nothing.
    /// Idempotent: re-arming with the same URL leaves the buffered item alone.
    func prepareNextItem(url: URL?) {
        guard let url else {
            clearPrepared()
            return
        }
        guard preparedItemURL != url else { return }
        clearPrepared()
        guard let playingItem else { return }

        let made = makeItem(url: url)
        guard player.canInsert(made.item, after: playingItem) else { return }
        made.item.preferredForwardBufferDuration = 5
        // No meter reset: the tap store is shared, so the meters carry straight
        // through the handover instead of dropping to zero for a frame.
        attachLevelMetering(to: made.item, resettingMeters: false)
        player.insert(made.item, after: playingItem)

        preparedItem = made.item
        preparedItemURL = url
        preparedLoader = made.loader
        preparedEndObserver = endObserver(for: made.item)
        preparedStatusObservation = made.item.observe(\.status, options: [.new]) { [weak self] item, _ in
            // A look-ahead that cannot play must not sit in the queue: drop it
            // and let the boundary fall back to a normal load, which is the
            // path that reports the failure to the listener.
            guard item.status == .failed else { return }
            DispatchQueue.main.async { self?.clearPrepared() }
        }
        player.actionAtItemEnd = .advance
    }

    private func clearPrepared() {
        // Never pull out the item the player is actually on. If a clear ever
        // races ahead of the end-of-item handler the prepared item is already
        // playing, and removing it would stop the music outright.
        if let preparedItem, player.currentItem !== preparedItem {
            player.remove(preparedItem)
        }
        if let preparedEndObserver {
            NotificationCenter.default.removeObserver(preparedEndObserver)
        }
        preparedEndObserver = nil
        preparedStatusObservation = nil
        preparedItem = nil
        preparedItemURL = nil
        preparedLoader = nil
        player.actionAtItemEnd = .pause
    }

    /// The buffered item becomes the playing one. The player has already made
    /// that move by itself; this only catches the bookkeeping up, and must not
    /// remove the item from the queue the way `clearPrepared` does.
    private func promotePrepared() {
        if let playingEndObserver {
            NotificationCenter.default.removeObserver(playingEndObserver)
        }
        playingEndObserver = preparedEndObserver
        preparedEndObserver = nil
        // The item is already playing, so there is no status left to wait on.
        // A look-ahead that could not play never gets this far: its own status
        // observation drops it while the previous track is still going, and the
        // boundary falls back to a normal load, which reports the failure.
        statusObservation = nil
        preparedStatusObservation = nil

        playingItem = preparedItem
        chunkedLoader = preparedLoader

        preparedItem = nil
        preparedItemURL = nil
        preparedLoader = nil
        player.actionAtItemEnd = .pause
    }

    private func endObserver(for item: AVPlayerItem) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.handleEnd(of: item)
        }
    }

    private func handleEnd(of item: AVPlayerItem) {
        // A stale observer, from an item replaced before it finished, has
        // nothing to say about what plays now.
        guard item === playingItem else { return }

        guard preparedItem != nil else {
            didAdvanceGaplessly = false
            onItemEnded?()
            return
        }

        // The player has not published the new `currentItem` by the time this
        // notification lands, so asking now always says it did not advance.
        // Let it settle one turn and then look. The audio has already carried
        // on; it is only the bookkeeping that lands later.
        let deadline = Date().addingTimeInterval(Self.handoverTimeout)
        DispatchQueue.main.async { [weak self] in
            self?.resolveBoundary(after: item, deadline: deadline)
        }
    }

    /// Report the boundary once the player has settled, on what it actually
    /// did rather than on what we queued. Claiming a handover that did not
    /// happen would walk the service's index forward over a stopped player,
    /// leaving the app insisting it is playing silence.
    private func resolveBoundary(after item: AVPlayerItem, deadline: Date) {
        // Already resolved, or the service loaded something else in between.
        guard item === playingItem else { return }

        // On a busy Mac one turn is not enough: the player still names the item
        // that ended. Dropping the queued one now would make the gap.
        if preparedItem != nil, player.currentItem === item, Date() < deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { [weak self] in
                self?.resolveBoundary(after: item, deadline: deadline)
            }
            return
        }

        if let preparedItem, player.currentItem === preparedItem {
            promotePrepared()
            didAdvanceGaplessly = true
        } else {
            // The player declined the item we queued. It must not linger and
            // play later out of nowhere; the service reloads the boundary.
            clearPrepared()
            didAdvanceGaplessly = false
        }
        onItemEnded?()
        didAdvanceGaplessly = false
    }

    /// A URL wrapped by `ChunkedStreamLoader` needs an `AVURLAsset` with the
    /// loader attached; everything else takes the plain path. The loader is
    /// returned rather than stored because the caller knows whether this item
    /// is the playing one or the look-ahead.
    private func makeItem(url: URL) -> (item: AVPlayerItem, loader: ChunkedStreamLoader?) {
        guard ChunkedStreamLoader.isWrapped(url) else {
            return (AVPlayerItem(url: url), nil)
        }
        let loader = ChunkedStreamLoader()
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return (AVPlayerItem(asset: asset), loader)
    }

    func play() {
        player.play()
    }

    func pause() {
        player.pause()
    }

    func seek(toSeconds seconds: Double) {
        let safe = max(0, seconds)
        let target = CMTime(seconds: safe, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setVolume(_ volume: Double) {
        player.volume = Float(max(0, min(volume, 1)))
    }

    func setOutputDeviceUID(_ uid: String?) {
        player.audioOutputDeviceUniqueID = uid
    }

    var currentLevels: (left: Double, right: Double) {
        let peaks = levelTap.currentPeaks()
        // Fold in the player volume so the meter tracks what you actually hear.
        let v = Double(player.volume)
        return (meterPosition(peaks.left * v), meterPosition(peaks.right * v))
    }

    var currentSpectrum: [Double] {
        // Bars fall when you turn it down, matching the level meter.
        PlaybackMeterScale.spectrum(levelTap.currentBands(), volume: Double(player.volume))
    }

    func setEqualizer(enabled: Bool, gains: [Double]) {
        levelTap.setEQ(enabled: enabled, gains: gains)
    }

    func setMasterGain(_ gain: Double) {
        levelTap.setMasterGain(gain)
    }

    /// Map a linear RMS level (0...1) to a meter fill position: -48 dBFS → 0
    /// and 0 dBFS → 0.80 so full scale lands on the meter's "0" tick. This is
    /// the ONLY dB mapping in the level path — consumers (MeterDriver) must
    /// take these values as-is or the scale gets compressed twice.
    private func meterPosition(_ linear: Double) -> Double {
        PlaybackMeterScale.position(fromLinear: linear)
    }

    /// Attach an audio tap so `currentLevels` reflects the real signal. The
    /// asset's audio track loads asynchronously, so wire the mix once it's ready.
    /// Every item gets its own tap; they all write the one shared store, which
    /// is what lets the meters run straight through a gapless handover.
    private func attachLevelMetering(to item: AVPlayerItem, resettingMeters: Bool) {
        if resettingMeters { levelTap.reset() }
        let tap = levelTap
        Task { [weak item] in
            guard let item,
                  let track = try? await item.asset.loadTracks(withMediaType: .audio).first
            else { return }
            let mix = tap.makeAudioMix(forTrack: track)
            await MainActor.run { item.audioMix = mix }
        }
    }

    private func addPeriodicTimeObserver() {
        let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.onPeriodicTime?(self.currentTimeSeconds, self.durationSeconds)
        }
    }

    private func seconds(for time: CMTime) -> Double {
        guard time.isNumeric, !time.isIndefinite else {
            return 0
        }
        let value = CMTimeGetSeconds(time)
        guard value.isFinite, value >= 0 else {
            return 0
        }
        return value
    }
}

public final class PlaybackService: PlaybackServiceProtocol {
    public private(set) var state: PlaybackState = .idle {
        didSet {
            notify {
                self.onStateChange?(self.state)
            }
        }
    }
    public private(set) var currentIndex: Int? {
        didSet {
            // Suppressed while the index is only being re-pointed at the same
            // track after a queue edit — see `reindexCurrent(to:)`.
            guard !suppressIndexNotification else { return }
            notify {
                self.onCurrentIndexChange?(self.currentIndex)
            }
        }
    }
    private var suppressIndexNotification = false
    /// Both guard on a real change: the periodic observer re-assigns duration
    /// every tick, and an unguarded `didSet` fires on assignment, not on change
    /// — which doubled the published updates driving the OLED and seek rail.
    public private(set) var currentTimeSeconds: Double = 0 {
        didSet {
            guard currentTimeSeconds != oldValue else { return }
            notifyTimeChange()
        }
    }
    public private(set) var durationSeconds: Double = 0 {
        didSet {
            guard durationSeconds != oldValue else { return }
            notifyTimeChange()
        }
    }
    public private(set) var errorMessage: String?
    public private(set) var queue: [PlaybackQueueItem] = []
    public var repeatMode: PlaybackRepeatMode = .off {
        didSet {
            // What plays next just changed, so what is buffered has to change
            // with it — otherwise Repeat One would still glide into track 2.
            guard repeatMode != oldValue else { return }
            prepareNext()
        }
    }
    /// Off-switch for the gapless look-ahead. On by default; a device that
    /// misbehaves at a boundary can fall back to the reload path.
    public var gaplessEnabled = true {
        didSet {
            guard gaplessEnabled != oldValue else { return }
            prepareNext()
        }
    }

    public var onStateChange: ((PlaybackState) -> Void)?
    public var onCurrentIndexChange: ((Int?) -> Void)?
    public var onTimeChange: ((Double, Double) -> Void)?
    public var onError: ((String) -> Void)?

    private let engine: PlaybackEngineProtocol
    private var pendingAutoPlay = false
    /// True from the moment a track is asked for until the engine holds it
    /// ready. Until then the engine may still hold the previous item: nothing
    /// may start it, and its end and time ticks are not this track's.
    private var isItemPending = false
    /// A DSD decode is running, so a ready or failed item is the previous one.
    private var isDecoding = false
    private let decoder: DSDPlaybackDecoding?
    /// Bumped on every load/track change; a decode completion is applied only if
    /// its generation still matches, so a superseded decode is dropped.
    private var loadGeneration = 0
    /// The temp file the current item is playing from (nil for a native file).
    /// Deleted when replaced so decodes don't accumulate in the temp dir.
    private var currentTempURL: URL?
    /// Second engine for the bit-perfect DoP path; DSD tracks route here when
    /// DSDOutputPolicy allows. All transport goes through `activeEngine`.
    private let nativeDSDEngine: PlaybackEngineProtocol?
    private let deviceRatesProvider: (String?) -> [Double]
    private var activeEngine: PlaybackEngineProtocol
    private var lastOutputDeviceUID: String?
    /// One PCM fallback per generation when the native engine fails, so a bad
    /// DoP handshake can't ping-pong.
    private var nativeFallbackGeneration = -1
    public var dsdOutputMode: DSDOutputMode = .auto
    public private(set) var isNativeDSDActive = false

    public convenience init() {
        self.init(engine: AVPlayerEngine(), decoder: FFmpegDSDDecoder(),
                  nativeDSDEngine: DoPPlaybackEngine())
    }

    init(engine: PlaybackEngineProtocol,
         decoder: DSDPlaybackDecoding? = nil,
         nativeDSDEngine: PlaybackEngineProtocol? = nil,
         deviceRatesProvider: ((String?) -> [Double])? = nil) {
        self.engine = engine
        self.decoder = decoder
        self.nativeDSDEngine = nativeDSDEngine
        self.activeEngine = engine
        self.deviceRatesProvider = deviceRatesProvider ?? { uid in
            let manager = AudioOutputManager()
            guard let id = manager.deviceID(forUID: uid) else { return [] }
            return manager.availableSampleRates(deviceID: id)
        }
        bindEngineCallbacks(to: engine)
        if let nativeDSDEngine { bindEngineCallbacks(to: nativeDSDEngine) }
    }

    deinit {
        if let currentTempURL { try? FileManager.default.removeItem(at: currentTempURL) }
    }

    public func load(queue: [PlaybackQueueItem], startIndex: Int, autoPlay: Bool) {
        self.queue = queue
        pendingAutoPlay = autoPlay
        errorMessage = nil
        // Whatever was buffered was buffered to follow a track we are about to
        // stop playing. Drop it before the engine takes a new item, or the old
        // look-ahead plays after it.
        engine.prepareNextItem(url: nil)

        guard !queue.isEmpty else {
            loadGeneration += 1
            isItemPending = false
            isDecoding = false
            replaceTemp(with: nil)
            // Both: the one that is not active may still hold the last file it played.
            engine.unload()
            nativeDSDEngine?.unload()
            currentIndex = nil
            currentTimeSeconds = 0
            durationSeconds = 0
            state = .idle
            return
        }

        let clampedIndex = max(0, min(startIndex, queue.count - 1))
        currentIndex = clampedIndex
        currentTimeSeconds = 0
        durationSeconds = 0
        state = .loading
        loadGeneration += 1
        isItemPending = true
        startItem(url: queue[clampedIndex].url, generation: loadGeneration)
    }

    /// Route `url` to the right engine: a DSF the policy clears for DoP goes to
    /// the native engine untouched; everything else takes the AVPlayer path
    /// (decoding DSD to temp PCM first when needed).
    private func startItem(url: URL, generation: Int) {
        isDecoding = false
        if let native = nativeDSDEngine,
           url.pathExtension.lowercased() == "dsf",
           dsdOutputMode != .pcm,
           nativeFallbackGeneration != generation,
           let dsfInfo = try? DSFFile.readInfo(url: url),
           case .native = DSDOutputPolicy.route(mode: dsdOutputMode,
                                                dsdRateHz: dsfInfo.dsdSampleRateHz,
                                                channelCount: dsfInfo.channelCount,
                                                deviceSampleRates: deviceRatesProvider(lastOutputDeviceUID)) {
            switchActiveEngine(to: native)
            replaceTemp(with: nil)
            native.replaceCurrentItem(url: url)
            return
        }
        switchActiveEngine(to: engine)
        startPCMItem(url: url, generation: generation)
    }

    private func switchActiveEngine(to newEngine: PlaybackEngineProtocol) {
        if newEngine !== activeEngine {
            activeEngine.pause()
            activeEngine = newEngine
        }
        isNativeDSDActive = newEngine === nativeDSDEngine && nativeDSDEngine != nil
    }

    /// The AVPlayer path: decode DSD to a temp file first when the URL is a
    /// format AVFoundation can't play. `generation` guards against a decode
    /// that finishes after the user has already moved to another track.
    private func startPCMItem(url: URL, generation: Int) {
        if let decoder, decoder.canDecode(url) {
            // A decode takes a while; the previous track must not play on
            // under the new one's name meanwhile.
            isDecoding = true
            engine.pause()
            decoder.decode(url) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.loadGeneration == generation else {
                        // Superseded: drop the result and clean up its temp file.
                        if case .success(let stale) = result {
                            try? FileManager.default.removeItem(at: stale)
                        }
                        return
                    }
                    self.isDecoding = false
                    switch result {
                    case .success(let tempURL):
                        self.replaceTemp(with: tempURL)
                        self.engine.replaceCurrentItem(url: tempURL)
                    case .failure(let error):
                        self.onItemFailedFromDecode(error.localizedDescription)
                    }
                }
            }
        } else {
            replaceTemp(with: nil)
            engine.replaceCurrentItem(url: url)
        }
    }

    private func replaceTemp(with newTemp: URL?) {
        if let currentTempURL, currentTempURL != newTemp {
            try? FileManager.default.removeItem(at: currentTempURL)
        }
        currentTempURL = newTemp
    }

    /// Route a decode failure through the same fallback path AVPlayer failures
    /// use (skip to the next track, or surface the error).
    private func onItemFailedFromDecode(_ message: String) {
        isItemPending = false
        errorMessage = message
        notify { self.onError?(message) }
        if let currentIndex, queue.indices.contains(currentIndex + 1) {
            load(queue: queue, startIndex: currentIndex + 1, autoPlay: pendingAutoPlay)
            return
        }
        state = .failed(message: message)
    }

    // MARK: - Gapless look-ahead
    //
    // The engine is told what follows the playing track while that track is
    // still going, so the boundary costs nothing. `indexAfterCurrentEnds()` is
    // the single answer to "what plays when this ends" — both the look-ahead
    // and `onItemEnded` read it, and they must agree or the engine glides into
    // a track the service does not think is playing.

    private func indexAfterCurrentEnds() -> Int? {
        guard !queue.isEmpty else { return nil }
        if let currentIndex {
            if repeatMode == .one { return currentIndex }
            if queue.indices.contains(currentIndex + 1) { return currentIndex + 1 }
        }
        if repeatMode == .all { return 0 }
        return nil
    }

    /// Re-arm the look-ahead. Cheap and idempotent, so anything that changes
    /// the queue, the index or the repeat mode can just call it.
    private func prepareNext() {
        engine.prepareNextItem(url: lookAheadURL())
    }

    private func lookAheadURL() -> URL? {
        guard gaplessEnabled, state == .playing, activeEngine === engine else { return nil }
        guard let index = indexAfterCurrentEnds(), queue.indices.contains(index) else { return nil }
        let url = queue[index].url
        return canLookAhead(url) ? url : nil
    }

    /// Only a plain local file can be buffered ahead. A stream keeps the reload
    /// path (radio resolves a fresh URL every time it plays), and DSD is either
    /// decoded to a temp file first or handed to the native DoP engine —
    /// neither exists yet at the moment we would have to queue it.
    private func canLookAhead(_ url: URL) -> Bool {
        url.isFileURL
            && !FFmpegDSDDecoder.decodableExtensions.contains(url.pathExtension.lowercased())
    }

    /// The engine handed over to the item it had buffered, so audio never
    /// stopped. Move the bookkeeping and touch nothing else: reloading here is
    /// precisely the gap this exists to remove.
    private func adoptGaplessAdvance(to index: Int) {
        loadGeneration += 1
        replaceTemp(with: nil)
        pendingAutoPlay = true
        currentTimeSeconds = 0
        let reported = activeEngine.durationSeconds
        durationSeconds = reported > 0 ? reported : queue[index].durationSeconds
        currentIndex = index
        prepareNext()
    }

    // MARK: - Queue editing
    //
    // All of these mutate `queue` around the playing track without touching the
    // engine: the currently loaded item keeps playing, and `currentIndex` is
    // adjusted so it still points at it. Nothing here can restart or interrupt
    // audio — that is the whole contract of Play Next / Play Last.

    @discardableResult
    public func insertNext(_ items: [PlaybackQueueItem]) -> Range<Int> {
        guard !items.isEmpty else { return 0..<0 }
        // With nothing playing there is no "next" — the front of the queue is.
        let at = currentIndex.map { $0 + 1 } ?? 0
        queue.insert(contentsOf: items, at: min(at, queue.count))
        prepareNext()
        return at..<(at + items.count)
    }

    @discardableResult
    public func appendLast(_ items: [PlaybackQueueItem]) -> Range<Int> {
        guard !items.isEmpty else { return 0..<0 }
        let at = queue.count
        queue.append(contentsOf: items)
        prepareNext()
        return at..<(at + items.count)
    }

    @discardableResult
    public func removeFromQueue(at offsets: IndexSet) -> IndexSet {
        // Removing the playing track would mean stopping or skipping — neither
        // is what "remove from queue" means, so it is silently kept.
        let removable = IndexSet(offsets.filter { $0 >= 0 && $0 < queue.count && $0 != currentIndex })
        guard !removable.isEmpty else { return [] }

        if let current = currentIndex {
            // Every removal before the playing track shifts it left by one.
            let removedBefore = removable.count(in: 0..<current)
            if removedBefore > 0 { reindexCurrent(to: current - removedBefore) }
        }
        for index in removable.sorted(by: >) { queue.remove(at: index) }
        prepareNext()
        return removable
    }

    public func moveInQueue(from source: Int, to destination: Int) {
        guard queue.indices.contains(source), source != currentIndex else { return }
        let clamped = min(max(destination, 0), queue.count)

        let item = queue.remove(at: source)
        // Removing shifted everything after `source` left by one.
        let target = min(clamped > source ? clamped - 1 : clamped, queue.count)
        queue.insert(item, at: target)

        // Keep currentIndex pointing at the same track across the reshuffle.
        if let current = currentIndex {
            var updated = current
            if source < current { updated -= 1 }
            if target <= updated { updated += 1 }
            reindexCurrent(to: updated)
        }
        prepareNext()
    }

    @discardableResult
    public func reorderQueue(_ order: [Int]) -> Int? {
        guard order.count == queue.count, order.sorted() == Array(queue.indices) else { return nil }
        queue = order.map { queue[$0] }
        if let current = currentIndex, let landed = order.firstIndex(of: current) {
            reindexCurrent(to: landed)
        }
        prepareNext()
        return currentIndex
    }

    public func repointQueue(_ moves: [String: String]) {
        queue = queue.map { item in
            guard item.url.isFileURL, let path = moves[TrackStore.key(for: item.url)] else { return item }
            return PlaybackQueueItem(url: URL(fileURLWithPath: path), title: item.title, artist: item.artist,
                                     album: item.album, durationSeconds: item.durationSeconds)
        }
        // The look-ahead may hold the old location.
        prepareNext()
    }

    /// Move `currentIndex` because the queue around it changed, NOT because the
    /// track changed. Suppresses `onCurrentIndexChange` — subscribers treat that
    /// as "a new track started" and reset scrobble progress, which would wipe
    /// the playing track's listened time every time you queued something.
    private func reindexCurrent(to newIndex: Int) {
        guard newIndex != currentIndex else { return }
        suppressIndexNotification = true
        currentIndex = newIndex
        suppressIndexNotification = false
    }

    public var upNext: ArraySlice<PlaybackQueueItem> {
        guard let current = currentIndex else { return queue[...] }
        return queue[min(current + 1, queue.count)...]
    }

    public func play() {
        guard !queue.isEmpty else { return }

        // A failed track is loaded again too: the engine may still hold the
        // track before it.
        var needsReload = state == .ended
        if case .failed = state { needsReload = true }
        if needsReload, let currentIndex {
            load(queue: queue, startIndex: currentIndex, autoPlay: true)
            return
        }

        if currentIndex == nil {
            load(queue: queue, startIndex: 0, autoPlay: true)
            return
        }

        pendingAutoPlay = true
        // `onItemReady` starts it; the engine may still hold the previous track.
        if isItemPending {
            state = .loading
            return
        }
        activeEngine.play()
        state = .playing
        prepareNext()
    }

    public func pause() {
        // Or a track still loading would start by itself once ready.
        pendingAutoPlay = false
        activeEngine.pause()
        if case .failed = state {
            return
        }
        if state != .idle {
            state = .paused
        }
    }

    public func togglePlayPause() {
        switch state {
        case .playing:
            pause()
        // Loading and set to start by itself: the press means don't.
        case .loading where pendingAutoPlay:
            pause()
        default:
            play()
        }
    }

    public func seek(toSeconds: Double) {
        let upperBound = durationSeconds > 0 ? durationSeconds : toSeconds
        let clamped = max(0, min(toSeconds, upperBound))
        activeEngine.seek(toSeconds: clamped)
        currentTimeSeconds = clamped
    }

    public func next() {
        guard !queue.isEmpty else { return }
        guard let currentIndex else {
            load(queue: queue, startIndex: 0, autoPlay: true)
            return
        }

        let shouldPlay = state == .playing || state == .loading
        let nextIndex = currentIndex + 1
        guard queue.indices.contains(nextIndex) else {
            // Repeat All wraps on the button too, not just when a track plays
            // out — the two paths must agree or ⏭ silently stops the music.
            if repeatMode == .all {
                load(queue: queue, startIndex: 0, autoPlay: shouldPlay)
                return
            }
            activeEngine.pause()
            currentTimeSeconds = durationSeconds
            state = .ended
            return
        }

        load(queue: queue, startIndex: nextIndex, autoPlay: shouldPlay)
    }

    public func previous() {
        guard !queue.isEmpty else { return }
        guard let currentIndex else {
            load(queue: queue, startIndex: 0, autoPlay: true)
            return
        }

        if currentTimeSeconds > 3 {
            seek(toSeconds: 0)
            return
        }

        let shouldPlay = state == .playing || state == .loading
        let previousIndex = currentIndex - 1
        if queue.indices.contains(previousIndex) {
            load(queue: queue, startIndex: previousIndex, autoPlay: shouldPlay)
        } else if repeatMode == .all, !queue.isEmpty {
            // Mirror of `next()`: Repeat All wraps backwards off the head too.
            load(queue: queue, startIndex: queue.count - 1, autoPlay: shouldPlay)
        } else {
            seek(toSeconds: 0)
        }
    }

    public func setVolume(_ volume: Double) {
        // The native engine ignores volume by design (bit-perfect), so this is
        // safe to forward everywhere; the AV engine is the one that scales.
        // Both must hear it: forwarding only to the active engine left the AV
        // engine at a stale level after a DoP → PCM fallback.
        engine.setVolume(volume)
        nativeDSDEngine?.setVolume(volume)
    }

    public func setMasterGain(_ gain: Double) {
        // EQ/makeup gain only exist on the AVPlayer path — never the DoP one.
        engine.setMasterGain(gain)
    }

    public func setOutputDeviceUID(_ uid: String?) {
        lastOutputDeviceUID = uid
        engine.setOutputDeviceUID(uid)
        nativeDSDEngine?.setOutputDeviceUID(uid)
    }

    public func currentSpectrum() -> [Double] {
        activeEngine.currentSpectrum
    }

    public func setEqualizer(enabled: Bool, gains: [Double]) {
        engine.setEqualizer(enabled: enabled, gains: gains)
    }

    public func currentLevels() -> (left: Double, right: Double) {
        activeEngine.currentLevels
    }

    /// Bind callbacks per engine; every body starts with an active-engine guard
    /// so the paused (inactive) engine can never drive playback state.
    private func bindEngineCallbacks(to boundEngine: PlaybackEngineProtocol) {
        boundEngine.onItemReady = { [weak self, weak boundEngine] in
            guard let self, let boundEngine, boundEngine === self.activeEngine,
                  !self.isDecoding else { return }
            self.isItemPending = false
            self.durationSeconds = boundEngine.durationSeconds
            self.currentTimeSeconds = boundEngine.currentTimeSeconds

            if self.pendingAutoPlay {
                boundEngine.play()
                self.state = .playing
                self.prepareNext()
            } else {
                // A paused deck buffers nothing; `play()` arms the look-ahead.
                self.state = .paused
            }
        }

        boundEngine.onItemFailed = { [weak self, weak boundEngine] message in
            guard let self, let boundEngine, boundEngine === self.activeEngine,
                  !self.isDecoding else { return }
            self.isItemPending = false
            // A native (DoP) failure — device refused the rate, bad handshake —
            // retries the SAME track through the PCM decode path, once per
            // generation so it can't ping-pong.
            if boundEngine === self.nativeDSDEngine,
               self.nativeFallbackGeneration != self.loadGeneration,
               let currentIndex = self.currentIndex, self.queue.indices.contains(currentIndex) {
                self.nativeFallbackGeneration = self.loadGeneration
                self.switchActiveEngine(to: self.engine)
                self.isItemPending = true
                self.startPCMItem(url: self.queue[currentIndex].url, generation: self.loadGeneration)
                return
            }
            self.errorMessage = message
            self.notify {
                self.onError?(message)
            }

            if let currentIndex, self.queue.indices.contains(currentIndex + 1) {
                // Skip past the bad file, but don't start playing on the user's
                // behalf — `pendingAutoPlay` is false when they never pressed
                // play (same rule the decode-failure path already follows).
                self.load(queue: self.queue, startIndex: currentIndex + 1,
                          autoPlay: self.pendingAutoPlay)
                return
            }

            self.state = .failed(message: message)
        }

        boundEngine.onItemEnded = { [weak self, weak boundEngine] in
            guard let self, let boundEngine, boundEngine === self.activeEngine,
                  !self.isItemPending else { return }

            // Repeat-all wraps within the queue as loaded; a shuffled queue is
            // shuffled by the caller before load, so the wrap follows that order.
            guard let target = self.indexAfterCurrentEnds() else {
                self.currentTimeSeconds = self.durationSeconds
                self.state = .ended
                return
            }

            if boundEngine.didAdvanceGaplessly {
                self.adoptGaplessAdvance(to: target)
                return
            }

            self.load(queue: self.queue, startIndex: target, autoPlay: true)
        }

        boundEngine.onPeriodicTime = { [weak self, weak boundEngine] current, duration in
            guard let self, let boundEngine, boundEngine === self.activeEngine,
                  !self.isItemPending else { return }
            self.currentTimeSeconds = max(0, current)
            if duration > 0 {
                self.durationSeconds = duration
            }
        }
    }

    private func notify(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private func notifyTimeChange() {
        notify {
            self.onTimeChange?(self.currentTimeSeconds, self.durationSeconds)
        }
    }
}
