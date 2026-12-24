import Darwin
import Foundation

/// A library file as it is on the Mac at this moment.
public enum DeviceKeepLibraryFile: Equatable, Sendable {
    case missing
    /// There, but it cannot be sent (`CopyProtection`).
    case copyProtected
    case readable(bytes: Int64)

    /// Off the main actor: it opens an MP4 file to look for protection.
    public static func read(_ path: String) -> DeviceKeepLibraryFile {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0, access(path, R_OK) == 0
        else { return .missing }
        return CopyProtection.isProtected(URL(fileURLWithPath: path)) ? .copyProtected : .readable(bytes: Int64(info.st_size))
    }
}

/// Why a sync removes nothing at all this time.
public enum DeviceKeepRemovalStop: Hashable, Sendable {
    case libraryDisconnected
    /// The device was not matched by its volume ID, so it could be another one.
    case notMatchedByVolumeID
    /// Some of the ticks could not be read.
    case ticksIncomplete
    /// What the ticks have covered so far could not be read.
    case memoryDamaged, memoryFromNewerVersion
    /// The device's files are not the ones in its catalog.
    case catalogOutOfDate
    /// A ticked list or artist that is gone from the library, or cannot be read.
    case sourceNotFound(DeviceKeepSource)
    /// A ticked list with no tracks that was not empty at the last sync.
    case sourceEmptied(DeviceKeepSource)
}

/// Why a file the ticks once covered stays on the device.
public enum DeviceKeepReason: Hashable, Sendable {
    /// The journal does not prove CrateDigger wrote it on this volume.
    case notSentByCrateDigger
    /// Its size is not the one CrateDigger wrote, or two files share its name.
    case changedOnDevice
    /// Sent again since the ticks covered it.
    case replacedSince
    /// The library itself lists this very file.
    case isTheLibraryFile
    /// The library track it is a copy of is gone from the library or the
    /// Mac, or is another recording now.
    case libraryTrackGone
}

/// One file a sync would delete from the device.
public struct DeviceKeepRemoval: Hashable, Sendable {
    /// From the volume root, spelled as on the disk.
    public let relativePath: String
    public let bytes: Int64
    /// The library files it is a copy of, all proven again before it goes.
    public let libraryPaths: [String]
    /// The journal session that wrote it.
    public let sentIn: UUID
    /// Its record in the device's catalog.
    public let track: LoadedTrack
}

public struct DeviceKeepPlan: Sendable {
    /// Nothing is ticked: the feature is off, and nothing else here is set.
    public var isOff = false
    /// How many tracks the ticks ask for, each file once.
    public var wantedCount = 0
    /// For the normal transfer review. One copy of a track the library holds twice.
    public var toAdd: [LoadedTrack] = []
    /// Asked for, not on the device, and not to be sent: the file is not on
    /// the Mac now, or is copy protected.
    public var missingOnMac: [LoadedTrack] = []
    public var copyProtected: [LoadedTrack] = []
    /// Empty whenever `stops` is not.
    public var toRemove: [DeviceKeepRemoval] = []
    /// How many more would go, held back until the owner has checked that one
    /// album went as it should (`DeviceKeepPlanner.m15Check`).
    public var heldBack = 0
    public var stops: [DeviceKeepRemovalStop] = []
    /// Files once covered that no tick wants now and that stay anyway, by path.
    public var kept: [String: DeviceKeepReason] = [:]
    /// What to save once this plan's device has been brought in step. Plan
    /// again after the transfer, with the patched catalog, and save that
    /// plan's: a file is covered only once it is seen on the device.
    public var memory = DeviceKeepMemory()
    /// `memory` says something the saved one does not, so a sync has something
    /// to note even when it copies and removes nothing.
    public var changesMemory = false

    /// What the owner confirmed and this newer plan still asks for: a file is
    /// deleted only when both agree.
    public func removals(confirmed: [DeviceKeepRemoval]) -> [DeviceKeepRemoval] {
        let agreed = Set(confirmed.map { [$0.relativePath, $0.sentIn.uuidString, String($0.bytes)] })
        return toRemove.filter { agreed.contains([$0.relativePath, $0.sentIn.uuidString, String($0.bytes)]) }
    }
}

/// Works out what a device's ticks ask for: what to send, and what may go.
///
/// A file goes only when all of this holds, and stays when any of it is in
/// doubt: the journal proves CrateDigger wrote it on this volume, and its size
/// is unchanged; the ticks covered that very write at an earlier sync; the
/// library track it is a copy of is still in the library and on the Mac; and
/// no ticked source wants it, by file or by song. Decides only; reads nothing
/// but what `Input.libraryFile` reads. Call off the main actor.
public enum DeviceKeepPlanner {
    /// The manual check a device has to pass before a sync removes more than
    /// one album from it at a time (`docs/PODBOX_CHECKS.md`).
    public static let m15Check = "M15"

    public struct Input: Sendable {
        public var rules = DeviceKeepRules()
        /// What each ticked source resolves to. A source with no entry could
        /// not be found or read; an empty array is an empty list.
        public var tracks: [DeviceKeepSource: [LoadedTrack]] = [:]
        /// Waiting in the device's own queue: the owner sent these by hand,
        /// so they are kept whatever is ticked.
        public var queued: [LoadedTrack] = []
        /// Every track in the library.
        public var library: [LoadedTrack] = []
        public var isLibraryConnected = true
        public var leftAlone: Set<DeviceAlbumIdentity> = []

        public var volumeRoot: URL
        public var musicFolder: URL
        /// The mounted volume's, and only when the profile was matched by it.
        public var volumeUUID: String?
        public var settings = ExternalDeviceTransferSettings()
        public var catalog: [LoadedTrack] = []
        /// nil when the music folder could not be listed.
        public var listing: DeviceMusicListing?
        /// `DeviceWriteJournal.ownedAudioRecords(volumeUUID:)`.
        public var sent: [DeviceFileRecord] = []
        public var memory: DeviceKeepMemoryStore.Reading = .memory(DeviceKeepMemory())
        /// The owner has passed `m15Check` on this device.
        public var passedM15 = false
        public var libraryFile: @Sendable (String) -> DeviceKeepLibraryFile = DeviceKeepLibraryFile.read

        public init(volumeRoot: URL, musicFolder: URL) {
            self.volumeRoot = volumeRoot
            self.musicFolder = musicFolder
        }
    }

    public static func plan(_ input: Input) -> DeviceKeepPlan {
        var plan = DeviceKeepPlan()
        var memory = DeviceKeepMemory()
        if case .memory(let saved) = input.memory { memory = saved }
        plan.memory = memory
        guard !input.rules.isEmpty else {
            plan.isOff = true
            return plan
        }

        let library = Library(input)
        let device = Device(input)
        plan.wantedCount = library.wanted.count
        addTracks(to: &plan, input, library, device)

        plan.stops = stops(input, memory: memory, device: device)
        if plan.stops.isEmpty { removeTracks(in: &plan, input, memory, library, device) }

        plan.memory.covered = memory.covered.filter { key, file in
            input.listing == nil || device.sentFile(at: key)?.record.sessionID == file.sentIn
        }.merging(coverage(input, library, device)) { _, new in new }
        plan.memory.sources = sourceCounts(input, memory)
        // Never saved over a newer version's file, or for a volume with no
        // proven ID, so then nothing is waiting.
        plan.changesMemory = input.volumeUUID != nil && input.memory != .newer && input.memory != .memory(plan.memory)
        return plan
    }

    // MARK: - The two sides

    private struct Song: Hashable {
        let album: String
        let title: String

        /// Without the artist: a track sent alone from a compilation is filed
        /// under its own artist on the device and Various Artists in the library.
        init(_ track: LoadedTrack, in identities: [UUID: DeviceAlbumIdentity]) {
            album = identities[track.track.id]?.album ?? DeviceAlbumIdentity.fold(track.track.album)
            title = DeviceTrackIdentity.foldedTitle(track)
        }
    }

    private struct Library {
        let byPath: [String: LoadedTrack]
        /// What the ticks ask for, each file once, in their order.
        let wanted: [LoadedTrack]
        /// Files and songs no removal may touch: what is ticked or queued.
        let keptPaths: Set<String>
        let keptSongs: Set<Song>

        init(_ input: Input) {
            byPath = Dictionary(input.library.filter { $0.track.fileURL.isFileURL }.map { (path(of: $0), $0) },
                                uniquingKeysWith: { first, _ in first })
            wanted = DeviceTrackIdentity.uniqueByPath(input.rules.sources.flatMap { input.tracks[$0] ?? [] })
            let kept = wanted + input.queued
            keptPaths = Set(kept.map(path))
            // As the whole library files them, and as they are filed on their own.
            let inLibrary = DeviceAlbumIdentity.identities(for: input.library)
            let alone = DeviceAlbumIdentity.identities(for: kept)
            keptSongs = Set(kept.map { Song($0, in: inLibrary) } + kept.map { Song($0, in: alone) })
        }
    }

    private struct Device {
        /// The catalog's tracks in the music folder, with their keys.
        let music: [(key: String, track: LoadedTrack)]
        let identities: [UUID: DeviceAlbumIdentity]
        /// Every catalog track there has a path on this volume.
        let isWhollyOnVolume: Bool
        private let listing: DeviceMusicListing?
        private let records: [String: DeviceFileRecord]

        init(_ input: Input) {
            let tracks = DeviceTrackIdentity.uniqueByPath(input.catalog).filter {
                DeviceTransferResolver.isMusic($0.track.fileURL, in: input.musicFolder, mountedAt: input.volumeRoot)
            }
            music = tracks.compactMap { track in
                DeviceMusicListing.relativePath(of: track.track.fileURL, under: input.volumeRoot)
                    .map { (DeviceWritePolicy.key(forRelativePath: $0), track) }
            }
            isWhollyOnVolume = music.count == tracks.count
                && DeviceCatalogStore.describes(input.catalog, deviceAt: input.volumeRoot)
            identities = DeviceAlbumIdentity.identities(for: tracks)
            listing = input.listing
            // Only a record that names this very volume: one with no volume
            // ID could be of another device the profile matched.
            records = Dictionary(input.sent.filter {
                $0.role == DeviceFileRole.audio.rawValue && [.created, .replaced].contains($0.kind)
                    && $0.volumeUUID != nil && $0.volumeUUID == input.volumeUUID
            }.map { ($0.relativeKey, $0) }, uniquingKeysWith: { $0.date > $1.date ? $0 : $1 })
        }

        func record(at key: String) -> DeviceFileRecord? { records[key] }

        /// The file at `key` when it is still the one CrateDigger wrote.
        func sentFile(at key: String) -> (file: DeviceMusicListing.File, record: DeviceFileRecord)? {
            guard let record = records[key], let size = record.size, let file = listing?.file(at: key), file.size == size
            else { return nil }
            return (file, record)
        }
    }

    private static func path(of track: LoadedTrack) -> String {
        ListeningStore.key(for: track.track.fileURL)
    }

    // MARK: - To add

    private static func addTracks(to plan: inout DeviceKeepPlan, _ input: Input, _ library: Library, _ device: Device) {
        // A playlist can name files the library does not have, and a library
        // can list files on the device itself: neither is sent.
        let wanted = library.wanted.compactMap { library.byPath[path(of: $0)] }
            .filter { DeviceMusicListing.relativePath(of: $0.track.fileURL, under: input.volumeRoot) == nil }
        // Sent from this very file and still there: on the device, whatever
        // either side's tags have become since. Sending it again would leave two.
        let sentPaths = Set(origins(library, device).values)

        let albums = DeviceTransferMatcher().compare(sending: wanted, catalog: device.music.map(\.track),
                                                     settings: input.settings, leftAlone: input.leftAlone)
        var missing: [(track: LoadedTrack, album: DeviceAlbumIdentity)] = []
        var present: [Song: [LoadedTrack]] = [:]
        let identities = DeviceAlbumIdentity.identities(for: wanted)
        for album in albums where !(album.isLeftAlone && album.status == .differs) {
            let missingPaths = Set(album.missing.map(path)).subtracting(sentPaths)
            for track in album.sent {
                if missingPaths.contains(path(of: track)) {
                    missing.append((track, album.identity))
                } else {
                    present[Song(track, in: identities), default: []].append(track)
                }
            }
        }

        // One of two library copies is enough: the one already there, else
        // the best that can be sent.
        var files: [String: DeviceKeepLibraryFile] = [:]
        for item in missing { files[path(of: item.track)] = input.libraryFile(path(of: item.track)) }
        func rank(_ item: (track: LoadedTrack, album: DeviceAlbumIdentity)) -> Int {
            guard case .readable? = files[path(of: item.track)] else { return .max }
            return AudioQuality.of(item.track.track).rank
        }
        let best = missing.indices.sorted { (rank(missing[$0]), $0) < (rank(missing[$1]), $1) }
        var chosen = Set<Int>()
        for index in best {
            let (track, album) = missing[index]
            let song = Song(track, in: identities)
            let isThere = (present[song] ?? []).contains { other in
                isSameTrack(track, other, isLoose: album.isUnknownAlbum) && identities[other.track.id] == album
            }
            guard !isThere else { continue }
            present[song, default: []].append(track)
            chosen.insert(index)
        }
        for index in missing.indices where chosen.contains(index) {
            let track = missing[index].track
            switch files[path(of: track)] ?? .missing {
            case .readable: plan.toAdd.append(track)
            case .copyProtected: plan.copyProtected.append(track)
            case .missing: plan.missingOnMac.append(track)
            }
        }
    }

    /// Two library copies of one track, the album and title already agreeing.
    /// Loose singles all carry track 1, so there the length has to tell.
    private static func isSameTrack(_ a: LoadedTrack, _ b: LoadedTrack, isLoose: Bool) -> Bool {
        !DevicePlayResolver.lengthsConflict(a.track.durationSeconds, b.track.durationSeconds)
            && (isLoose || DeviceTrackIdentity.slotsAgree(DeviceTrackSlot(a), DeviceTrackSlot(b)))
    }

    // MARK: - To remove

    private static func stops(_ input: Input, memory: DeviceKeepMemory, device: Device) -> [DeviceKeepRemovalStop] {
        var stops: [DeviceKeepRemovalStop] = []
        if !input.isLibraryConnected { stops.append(.libraryDisconnected) }
        if input.volumeUUID == nil { stops.append(.notMatchedByVolumeID) }
        if input.rules.isIncomplete { stops.append(.ticksIncomplete) }
        switch input.memory {
        case .memory: break
        case .damaged: stops.append(.memoryDamaged)
        case .newer: stops.append(.memoryFromNewerVersion)
        }
        if !device.isWhollyOnVolume || input.listing?.keys != Set(device.music.map(\.key)) { stops.append(.catalogOutOfDate) }
        for source in input.rules.sources {
            guard let tracks = input.tracks[source] else {
                stops.append(.sourceNotFound(source))
                continue
            }
            // One never seen before counts too: it may be an old one under a
            // name the app did not see it get.
            if tracks.isEmpty, memory.sources[source.memoryKey] != 0 { stops.append(.sourceEmptied(source)) }
        }
        return stops
    }

    private static func removeTracks(in plan: inout DeviceKeepPlan, _ input: Input, _ memory: DeviceKeepMemory,
                                     _ library: Library, _ device: Device) {
        for (key, track) in device.music {
            guard let covered = memory.covered[key], !isWanted(track, key: key, covered, library, device) else { continue }
            let claims = Set([covered.libraryPath, device.record(at: key)?.libraryPath].compactMap { $0 })
            if let reason = reasonToKeep(track, key: key, covered, claims, input, library, device) {
                plan.kept[track.track.fileURL.path] = reason
            } else if let (file, record) = device.sentFile(at: key) {
                plan.toRemove.append(DeviceKeepRemoval(relativePath: file.relativePath, bytes: file.size ?? 0,
                                                       libraryPaths: claims.sorted(), sentIn: record.sessionID,
                                                       track: track))
            }
        }
        plan.toRemove.sort { $0.relativePath < $1.relativePath }
        if !input.passedM15, let first = plan.toRemove.first {
            let album = device.identities[first.track.track.id]
            let all = plan.toRemove.count
            plan.toRemove.removeAll { device.identities[$0.track.track.id] != album }
            plan.heldBack = all - plan.toRemove.count
        }
    }

    /// By the library file it came from, or by song: another copy of the
    /// track may be the ticked one (a FLAC and an MP3), and its tags may have
    /// changed on either side.
    private static func isWanted(_ track: LoadedTrack, key: String, _ covered: DeviceKeepMemory.Covered,
                                 _ library: Library, _ device: Device) -> Bool {
        if let path = device.record(at: key)?.libraryPath, library.keptPaths.contains(path) { return true }
        return library.keptPaths.contains(covered.libraryPath)
            || library.keptPaths.contains(path(of: track))
            || library.keptSongs.contains(Song(track, in: device.identities))
    }

    private static func reasonToKeep(_ track: LoadedTrack, key: String, _ covered: DeviceKeepMemory.Covered,
                                     _ claims: Set<String>, _ input: Input, _ library: Library,
                                     _ device: Device) -> DeviceKeepReason? {
        guard let record = device.record(at: key) else { return .notSentByCrateDigger }
        guard device.sentFile(at: key) != nil else { return .changedOnDevice }
        guard record.sessionID == covered.sentIn else { return .replacedSince }
        guard library.byPath[path(of: track)] == nil else { return .isTheLibraryFile }
        for claim in claims {
            guard let original = library.byPath[claim],
                  DeviceMusicListing.relativePath(of: original.track.fileURL, under: input.volumeRoot) == nil,
                  isSameRecording(original, track),
                  case .readable = input.libraryFile(claim)
            else { return .libraryTrackGone }
        }
        return nil
    }

    /// The library may hold another recording at the same path by now. Tags
    /// may have been corrected since, so the length decides, and the title
    /// only where a length is not known.
    private static func isSameRecording(_ a: LoadedTrack, _ b: LoadedTrack) -> Bool {
        let lengths = (a.track.durationSeconds, b.track.durationSeconds)
        if lengths.0 > 0, lengths.1 > 0 { return DevicePlayResolver.lengthsAgree(lengths.0, lengths.1) }
        return DeviceTrackIdentity.foldedTitle(a) == DeviceTrackIdentity.foldedTitle(b)
    }

    /// The library track each file on the device was sent from, by device
    /// key, where both are still the same recording.
    private static func origins(_ library: Library, _ device: Device) -> [String: String] {
        var origins: [String: String] = [:]
        for (key, track) in device.music {
            guard let origin = device.sentFile(at: key)?.record.libraryPath, let original = library.byPath[origin],
                  isSameRecording(original, track) else { continue }
            origins[key] = origin
        }
        return origins
    }

    // MARK: - What to remember

    /// The files on the device now that the ticks ask for and CrateDigger wrote.
    private static func coverage(_ input: Input, _ library: Library,
                                 _ device: Device) -> [String: DeviceKeepMemory.Covered] {
        let hints = origins(library, device)
        let keysByOrigin = Dictionary(grouping: hints.keys) { hints[$0]! }
        let locator = DeviceTrackLocator(catalog: device.music.map(\.track), library: input.library + library.wanted,
                                         mountRoot: input.volumeRoot, hints: hints)
        var covered: [String: DeviceKeepMemory.Covered] = [:]
        for track in library.wanted {
            let path = path(of: track)
            guard library.byPath[path] != nil else { continue }
            let located = locator.path(for: track).map { DeviceWritePolicy.key(forRelativePath: $0) }
            for key in (keysByOrigin[path] ?? []) + [located].compactMap({ $0 }) {
                guard let sent = device.sentFile(at: key) else { continue }
                // Two copies can point at one file: the one it was sent from names it.
                if covered[key] != nil, sent.record.libraryPath != path { continue }
                covered[key] = DeviceKeepMemory.Covered(libraryPath: path, sentIn: sent.record.sessionID)
            }
        }
        return covered
    }

    /// A list that had tracks and is empty now keeps its old count, so
    /// removal stays off until it has some again or is unticked.
    private static func sourceCounts(_ input: Input, _ memory: DeviceKeepMemory) -> [String: Int] {
        var counts: [String: Int] = [:]
        for source in input.rules.sources {
            let key = source.memoryKey
            let count = input.tracks[source]?.count ?? 0
            let known = count > 0 ? count : memory.sources[key] ?? (input.tracks[source] == nil ? nil : 0)
            if let known { counts[key] = max(known, counts[key] ?? 0) }
        }
        return counts
    }
}
