import Foundation

/// What the Mac noted about a device, to show it while it is unplugged. Each
/// part has its own date; nil is a part never noted.
public struct DeviceLastSeen: Codable, Equatable, Sendable {
    public struct Dated<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
        public var value: Value
        public var at: Date
        /// The disk it was read from.
        public var volumeUUID: String?

        public init(_ value: Value, at: Date, volumeUUID: String?) {
            self.value = value
            self.at = at
            self.volumeUUID = volumeUUID
        }
    }

    /// What was found when it was connected.
    public struct Connection: Codable, Equatable, Sendable {
        public var model: String?
        public var firmwareName: String?
        /// "2026-12-23".
        public var firmwareBuildDay: String?
        /// The names of the other firmwares on it.
        public var otherFirmwares: [String]
        /// Those of `otherFirmwares` that cannot start, by their place in it.
        public var damagedFirmwares: Set<Int>
        public var hasRockboxFolder, hasFirmwareCopy, hasUnfinishedFirmware: Bool
        public var videoLimit: String?
        public var notes: [PodBoxNote]

        public init(model: String?, firmwareName: String?, firmwareBuildDay: String?, otherFirmwares: [String],
                    damagedFirmwares: Set<Int> = [], hasRockboxFolder: Bool, hasFirmwareCopy: Bool, hasUnfinishedFirmware: Bool,
                    videoLimit: String?, notes: [PodBoxNote]) {
            self.model = model
            self.firmwareName = firmwareName
            self.firmwareBuildDay = firmwareBuildDay
            self.otherFirmwares = otherFirmwares
            self.damagedFirmwares = damagedFirmwares
            self.hasRockboxFolder = hasRockboxFolder
            self.hasFirmwareCopy = hasFirmwareCopy
            self.hasUnfinishedFirmware = hasUnfinishedFirmware
            self.videoLimit = videoLimit
            self.notes = notes
        }

        /// `installs`: all on the device. `firmware`: what the probe read, for
        /// a device whose folders are no installs.
        public init(installs: [FirmwareInstall], firmware: DeviceFirmware?, hasFirmwareCopy: Bool,
                    situation: FirmwareSituation, notes: [PodBoxNote]) {
            // Until the try is over its folder only has another name.
            let live = installs.first(where: \.isLive) ?? (situation.isInFirstTry ? installs.first(where: \.isAwayForTheTry) : nil)
            let others = installs.filter { $0 != live }
            let running = live?.firmware ?? firmware
            let day = live?.firmware.build?.buildDay
            // A `.rockbox` the iPod cannot start is no install, and still not "None".
            let damaged = situation.hasDamagedLive ? firmware.map { "\($0.flavour == .podBox ? "PodBox" : "Rockbox"), damaged" } : nil
            self.init(model: running?.modelName,
                      firmwareName: live.map { day == nil ? FirmwareText.name(of: $0) : $0.title } ?? damaged,
                      firmwareBuildDay: day, otherFirmwares: others.map(FirmwareText.name(of:)),
                      damagedFirmwares: Set(others.indices.filter { !others[$0].hasImage }),
                      hasRockboxFolder: running != nil || !installs.isEmpty, hasFirmwareCopy: hasFirmwareCopy,
                      hasUnfinishedFirmware: situation.isUnfinished,
                      // Nothing runs on it during the try, so nothing is said about videos.
                      videoLimit: situation.isInFirstTry ? nil : DeviceFirmware.videoNotice(for: running), notes: notes)
        }

        /// A model is only an "iPod" when the build does not say which.
        public var isIPod: Bool { model?.hasPrefix("iPod ") == true }

        /// A kind of note another build knows does not take the rest with it.
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            model = try container.decodeIfPresent(String.self, forKey: .model)
            firmwareName = try container.decodeIfPresent(String.self, forKey: .firmwareName)
            firmwareBuildDay = try container.decodeIfPresent(String.self, forKey: .firmwareBuildDay)
            otherFirmwares = try container.decode([String].self, forKey: .otherFirmwares)
            damagedFirmwares = try container.decodeIfPresent(Set<Int>.self, forKey: .damagedFirmwares) ?? []
            hasRockboxFolder = try container.decode(Bool.self, forKey: .hasRockboxFolder)
            hasFirmwareCopy = try container.decode(Bool.self, forKey: .hasFirmwareCopy)
            hasUnfinishedFirmware = try container.decode(Bool.self, forKey: .hasUnfinishedFirmware)
            videoLimit = try container.decodeIfPresent(String.self, forKey: .videoLimit)
            notes = try container.decode([Lossy<PodBoxNote>].self, forKey: .notes).compactMap(\.value)
        }
    }

    public struct Music: Codable, Equatable, Sendable {
        /// Videos are counted with the space they take.
        public var songs, lists: Int

        public init(songs: Int, lists: Int) {
            self.songs = songs
            self.lists = lists
        }
    }

    public typealias Space = DeviceSpaceUse

    public struct SyncEnd: Codable, Equatable, Sendable {
        public enum Outcome: String, Codable, Sendable { case finished, stopped, failed }
        public var outcome: Outcome
        public var added, removed: Int

        /// Of a sync that wrote nothing to the device.
        public static let failed = SyncEnd(outcome: .failed, added: 0, removed: 0)
        public static let nothingToDo = SyncEnd(outcome: .finished, added: 0, removed: 0)

        public init(outcome: Outcome, added: Int, removed: Int) {
            self.outcome = outcome
            self.added = added
            self.removed = removed
        }

        /// Of a sync that got as far as writing.
        public init(wasCancelled: Bool, failed: Int, added: Int, removed: Int) {
            let hasFailed = failed > 0 && added + removed == 0
            self.init(outcome: wasCancelled ? .stopped : hasFailed ? .failed : .finished, added: added, removed: removed)
        }
    }

    public var connected: Dated<Connection>?
    /// With the firmware they belong to, which `connected` need not be.
    public var settings: Dated<PlayerSettings>?
    public var music: Dated<Music>?
    public var space: Dated<Space>?
    public var lastSync: Dated<SyncEnd>?

    public init() {}

    /// One part this build cannot read does not take the others with it.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        connected = try? container.decodeIfPresent(Dated<Connection>.self, forKey: .connected)
        settings = try? container.decodeIfPresent(Dated<PlayerSettings>.self, forKey: .settings)
        music = try? container.decodeIfPresent(Dated<Music>.self, forKey: .music)
        space = try? container.decodeIfPresent(Dated<Space>.self, forKey: .space)
        lastSync = try? container.decodeIfPresent(Dated<SyncEnd>.self, forKey: .lastSync)
    }

    /// `firmware`: what the probe read now. When its settings could not be read,
    /// those of an earlier day stay as long as it is the same firmware.
    public mutating func noteSettings(of firmware: DeviceFirmware, at date: Date, volumeUUID: String?) {
        if let read = PlayerSettings(firmware) {
            settings = .init(read, at: date, volumeUUID: volumeUUID)
        } else if firmware.hasPodBoxNotStarted || settings?.value.isOf(firmware) == false {
            settings = nil
        }
    }

    /// What was read from another disk is not this one's. A disk with no ID
    /// cannot be told from any other, so then nothing stays.
    mutating func forget(exceptVolume uuid: String?) {
        func isOfIt<Value>(_ part: Dated<Value>?) -> Bool { uuid != nil && part?.volumeUUID == uuid }
        if !isOfIt(connected) { connected = nil }
        if !isOfIt(settings) { settings = nil }
        if !isOfIt(music) { music = nil }
        if !isOfIt(space) { space = nil }
        if !isOfIt(lastSync) { lastSync = nil }
    }
}

/// `<Application Support>/CrateDigger/DeviceLastSeen/<profileID>.json`.
public struct DeviceLastSeenStore: Sendable {
    private struct Stored: Codable {
        var version: Int
        var seen: DeviceLastSeen
    }

    /// Read first: the rest of a newer file may have another shape.
    private struct Header: Decodable {
        var version: Int
    }

    private static let version = 1
    /// Two notes made at once would each write over the other's part.
    private static let lock = NSLock()

    private let directory: URL

    public init(directory: URL? = nil) {
        self.directory = directory ?? (FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent("CrateDigger/DeviceLastSeen", isDirectory: true)
    }

    /// What was noted of the disk the device is saved with. Empty when there
    /// is no file, or it is damaged or from a newer build.
    public func load(profileID: UUID, volumeUUID: String?) -> DeviceLastSeen {
        guard let data = try? Data(contentsOf: file(profileID)), !isNewer(data),
              var seen = (try? JSONDecoder().decode(Stored.self, from: data))?.seen else { return DeviceLastSeen() }
        seen.forget(exceptVolume: volumeUUID)
        return seen
    }

    /// Drops the notes of any other disk, and never writes over the file of a
    /// newer build. A failure to write is logged, not thrown: these are only
    /// notes.
    @discardableResult
    public func update(profileID: UUID, volumeUUID: String?, _ change: (inout DeviceLastSeen) -> Void) -> DeviceLastSeen {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let before = load(profileID: profileID, volumeUUID: volumeUUID)
        var seen = before
        change(&seen)
        guard seen != before else { return seen }
        if let data = try? Data(contentsOf: file(profileID)), isNewer(data) { return seen }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(Stored(version: Self.version, seen: seen))
                .write(to: file(profileID), options: .atomic)
        } catch {
            AppLog.library.warning(
                "Could not note what was seen on \(profileID, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
        return seen
    }

    public func remove(profileID: UUID) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        try? FileManager.default.removeItem(at: file(profileID))
    }

    private func isNewer(_ data: Data) -> Bool {
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { return false }
        return header.version > Self.version
    }

    private func file(_ profileID: UUID) -> URL {
        directory.appendingPathComponent("\(profileID.uuidString).json")
    }
}
