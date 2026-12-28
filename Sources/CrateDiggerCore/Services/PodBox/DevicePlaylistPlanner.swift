import CryptoKit
import Foundation

/// What writing the kept playlists to a device would do.
public struct DevicePlaylistPlan: Sendable {
    /// Why nothing can be written at all, or nil.
    public var refusal: String?
    /// Writes first. A file that already reads as it should is not listed.
    public var operations: [DeviceFileOperation] = []
    /// For the removal of a list's old file, the writes that may take its
    /// place, by path. The old file goes only once they have all landed.
    var replacements: [String: Set<String>] = [:]
    /// Tracks left out because they are not on the device.
    public var missing: [KeptPlaylist: Int] = [:]
    /// No longer in the library under that name: what is on the device stays.
    public var notFound: [KeptPlaylist] = []
    /// Not one track on the device (or no usable name): nothing written.
    public var empty: [KeptPlaylist] = []
    /// On the device as they should be, whoever wrote the file.
    public var alreadyThere: [KeptPlaylist] = []
    /// Of those, the ones whose file CrateDigger wrote on this disk.
    public var sent: [KeptPlaylist] = []
    /// Files CrateDigger wrote that have changed since, so are left alone.
    public var changedOnDevice: [String] = []
    /// Entries past what the player loads of one playlist.
    public var overLimit: [KeptPlaylist: Int] = [:]
}

/// Turns the kept playlists into writes and removals of `.m3u8` files in the
/// device's playlist folder. Only files the journal proves ours, and unchanged,
/// are ever replaced or removed. Reads the device; writes nothing.
public enum DevicePlaylistPlanner {
    /// The manual check that has to pass before any playlist is written.
    public static let m7Check = "M7"

    public static let notAtMount = "Nothing is written to a device when it is plugged in."
    public static let noCatalog = "Playlists need a PodBox iPod that has made a playlist or played a track, "
        + "and a playlist folder outside its own. Do either on the iPod, then plug it in again."
    public static let needsVolumeID = "CrateDigger knows this device only by its name, so it writes no playlists to it. "
        + "Open Setup on its pages and choose where it is again."
    public static let waitsForM7 = "Playlists wait until you have tried one on this iPod. "
        + "The steps are on its Music page."

    public static let oneFirstFooter = "Writing one playlist first. Play it on the iPod, "
        + "then press It Plays on its Music page to write the rest."
    /// A list that is there already, word for word, and not CrateDigger's.
    public static let ownersOnlyFooter = "The list on this iPod was not written by CrateDigger, so it says nothing about "
        + "the ones it writes. Tick another list, then write that one."
    public static let checkItFooter = "Play it on the iPod, then press It Plays on its Music page, "
        + "so transfers keep your playlists up to date too."

    /// Why this session may not write playlists, or nil when it may.
    /// `pressed`: the owner pressed Write Playlists Now, which is how M7 is
    /// run, so it does not wait for M7 (`operations(of:passedM7:)` holds it
    /// to one playlist). The end of a transfer does.
    public static func refusal(capabilities: DeviceCapabilities, trigger: DeviceSessionTrigger,
                               matchedByUUID: Bool, passedM7: Bool, pressed: Bool = false) -> String? {
        if trigger == .mount { return notAtMount }
        guard capabilities.contains(.playlistCatalog) else { return noCatalog }
        guard DeviceSessionGate.allows(.writeExtras, trigger: trigger, matchedByUUID: matchedByUUID)
        else { return needsVolumeID }
        return passedM7 || pressed ? nil : waitsForM7
    }

    /// What to carry out of `plan` now. Until M7 has passed that is the first
    /// playlist, and the removals (only ever of our own files) that do not
    /// wait for one held back.
    public static func operations(of plan: DevicePlaylistPlan,
                                  passedM7: Bool) -> (operations: [DeviceFileOperation], heldBack: Int) {
        guard !passedM7 else { return (plan.operations, 0) }
        let first = plan.operations.first(where: isWrite)?.relativePath
        let now = plan.operations.filter { operation in
            if isWrite(operation) { return operation.relativePath == first }
            return (plan.replacements[operation.relativePath] ?? []).allSatisfy { $0 == first }
        }
        return (now, plan.operations.count - now.count)
    }

    /// Carries out `operations` of `plan`: the writes, then the removals,
    /// without those of old files whose replacement did not land. One outcome
    /// for each operation tried.
    public static func apply(_ operations: [DeviceFileOperation], of plan: DevicePlaylistPlan,
                             through executor: DeviceFileExecutor, sessionID: UUID) -> [DeviceFileOutcome] {
        let writes = operations.filter(isWrite)
        let outcomes = executor.apply(writes, sessionID: sessionID)
        let landed = Set(zip(writes, outcomes).filter { [.written, .unchanged].contains($0.1) }.map(\.0.relativePath))
        let removals = operations.filter { operation in
            !isWrite(operation) && (plan.replacements[operation.relativePath] ?? []).isSubset(of: landed)
        }
        return outcomes + executor.apply(removals, sessionID: sessionID)
    }

    private static func isWrite(_ operation: DeviceFileOperation) -> Bool {
        if case .write = operation { return true }
        return false
    }

    /// The playlists on the device that are not CrateDigger's: made on the
    /// player, put there by hand, or ours and changed since.
    public static func playersOwn(volumeRoot: URL, firmware: DeviceFirmware, journal: DeviceWriteJournal,
                                  volumeUUID: String?) -> [DevicePlaylistFile] {
        guard let directory = firmware.config.playlistDirectory else { return [] }
        let ours = Dictionary(journal.ownedRecords(role: .playlist, volumeUUID: volumeUUID)
            .map { ($0.relativeKey, $0.sha256) }, uniquingKeysWith: { _, last in last })
        return PodBoxPlaylistReader.files(volumeRoot: volumeRoot, playlistDirectory: directory).filter { file in
            guard let written = ours[DeviceWritePolicy.key(forRelativePath: file.relativePath)] else { return true }
            let data = PodBoxPlaylistReader.contents(of: volumeRoot.appendingPathComponent(file.relativePath))
            return data.map { SHA256.hash(data: $0).hexString } != written
        }
    }

    /// `base` with the playlist role on, in the folder this player uses.
    public static func policy(from base: DeviceWritePolicy, firmware: DeviceFirmware) -> DeviceWritePolicy {
        DeviceWritePolicy(musicSubpath: base.musicSubpath,
                          playlistDirectory: firmware.config.playlistDirectory ?? base.playlistDirectory,
                          audioExtensions: base.audioExtensions,
                          enabledRoles: base.enabledRoles.union([.playlist]))
    }

    /// The player's "max files in playlist": its own setting, else the
    /// default of its build. It loads no more than this from one file.
    public static func entryLimit(_ firmware: DeviceFirmware) -> Int {
        if let set = firmware.config.value("max files in playlist").flatMap(Int.init), (1000...32000).contains(set) {
            return set
        }
        return ["ipod6g", "erosqnative"].contains(firmware.build?.target ?? "") ? 10000 : 2000
    }

    /// - `tracks`: each kept list's tracks, in its order. A list with no entry
    ///   is one the library no longer has; an empty array is an empty list.
    /// - `keptIsIncomplete`: some ticks were lost, so a file of a list that is
    ///   not in `kept` may still be wanted, and stays.
    /// - `catalog`: the device's tracks. `library`: every track in the library.
    ///
    /// Call off the main actor.
    public static func plan(kept: [KeptPlaylist], keptIsIncomplete: Bool = false,
                            tracks: [KeptPlaylist: [LoadedTrack]],
                            catalog: [LoadedTrack], library: [LoadedTrack], volumeRoot: URL,
                            firmware: DeviceFirmware, journal: DeviceWriteJournal,
                            volumeUUID: String?) -> DevicePlaylistPlan {
        var plan = DevicePlaylistPlan()
        guard let prefix = firmware.playerPathPrefix, let directory = firmware.config.playlistDirectory else {
            plan.refusal = noCatalog
            return plan
        }
        func path(_ file: String) -> String { directory.isEmpty ? file : directory + "/" + file }
        func key(_ path: String) -> String { DeviceWritePolicy.key(forRelativePath: path) }
        func onDevice(_ relative: String) -> Bool {
            FileManager.default.fileExists(atPath: volumeRoot.appendingPathComponent(relative).path)
        }

        // Ours, unchanged, by key; and ours but changed since.
        var ours: [String: (record: DeviceFileRecord, data: Data)] = [:]
        for record in journal.ownedRecords(role: .playlist, volumeUUID: volumeUUID) {
            let parent = record.relativeKey.split(separator: "/").dropLast().joined(separator: "/")
            let url = volumeRoot.appendingPathComponent(record.relativePath)
            guard parent == key(directory), onDevice(record.relativePath) else { continue }
            if let data = PodBoxPlaylistReader.contents(of: url),
               SHA256.hash(data: data).hexString == record.sha256 {
                ours[record.relativeKey] = (record, data)
            } else {
                plan.changedOnDevice.append(url.lastPathComponent)
            }
        }
        plan.changedOnDevice.sort()

        let files = (try? FileManager.default.contentsOfDirectory(
            atPath: volumeRoot.appendingPathComponent(directory).path)) ?? []
        let keptSubjects = Set(kept.map(subject))
        let locator = DeviceTrackLocator(catalog: catalog, library: library + tracks.values.joined(),
                                         mountRoot: volumeRoot, hints: journal.libraryPathHints(volumeUUID: volumeUUID))
        let owners = Set(ours.values.compactMap(\.record.subject))
        var writes: [(list: KeptPlaylist, path: String, entries: [String])] = []
        var planned = Set<String>() // file names
        var written = Set<String>()
        var emptied = Set<String>()
        var seen = Set<KeptPlaylist>()

        for list in kept where seen.insert(list).inserted {
            guard let wanted = tracks[list] else {
                plan.notFound.append(list)
                continue
            }
            // A line break in a name would split the entry in two.
            let found = wanted.compactMap { locator.path(for: $0) }.filter {
                FATName.fitsPlayerPath($0, prefix: prefix) && onDevice($0) && !$0.contains(where: \.isNewline)
            }
            if found.count < wanted.count { plan.missing[list] = wanted.count - found.count }

            let data = PodBoxPlaylistWriter.render(relativePaths: found, prefix: prefix)
            // Names planned above, another list's file, or one not ours that
            // says something else.
            let occupied = files.filter { file in
                let fileKey = key(path(file))
                if let owned = ours[fileKey] {
                    let owner = owned.record.subject ?? ""
                    return owner != subject(list) && (keptSubjects.contains(owner) || keptIsIncomplete)
                }
                return PodBoxPlaylistReader.contents(of: volumeRoot.appendingPathComponent(path(file))) != data
            }
            guard !found.isEmpty, let name = PodBoxPlaylistWriter.fileName(
                for: list.name, taken: planned.union(occupied), directory: directory, prefix: prefix)
            else {
                plan.empty.append(list)
                emptied.insert(subject(list))
                continue
            }
            planned.insert(name)
            written.insert(subject(list))
            if PodBoxPlaylistReader.contents(of: volumeRoot.appendingPathComponent(path(name))) != data {
                plan.operations.append(.write(relativePath: path(name), role: .playlist, contents: .data(data),
                                              subject: subject(list)))
                writes.append((list, path(name), PodBoxPlaylistReader.paths(in: data)))
            } else {
                plan.alreadyThere.append(list)
                if ours[key(path(name))]?.record.volumeUUID != nil { plan.sent.append(list) }
            }
            if found.count > entryLimit(firmware) { plan.overLimit[list] = found.count - entryLimit(firmware) }
        }

        let targets = Set(planned.map { key(path($0)) })
        for (fileKey, owned) in ours.sorted(by: { $0.key < $1.key }) where !targets.contains(fileKey) {
            guard let owner = owned.record.subject, keptSubjects.contains(owner) || !keptIsIncomplete else { continue }
            // An emptied list's file stays while any of it still plays.
            let entries = PodBoxPlaylistReader.paths(in: owned.data)
            let dead = emptied.contains(owner) && !entries.contains {
                $0.hasPrefix(prefix + "/") && onDevice(String($0.dropFirst(prefix.count + 1)))
            }
            if !keptSubjects.contains(owner) || written.contains(owner) || dead {
                plan.operations.append(.delete(relativePath: owned.record.relativePath, reason: .ownedByCrateDigger))
                // Its own list's, or that of a list with no file yet that it
                // may be the old name of: a rename leaves nothing else to tell by.
                plan.replacements[owned.record.relativePath] = Set(writes.filter { write in
                    subject(write.list) == owner
                        || (!keptSubjects.contains(owner) && !owners.contains(subject(write.list))
                            && owner.hasPrefix(write.list.kind.rawValue + ":")
                            && !Set(write.entries).isDisjoint(with: entries))
                }.map(\.path))
            }
        }
        return plan
    }

    /// Which list a written file is for, kept in its journal record.
    private static func subject(_ list: KeptPlaylist) -> String {
        "\(list.kind.rawValue):\(list.name)"
    }
}

/// The reverse of `DevicePlayResolver`, by the same rules: the file on the
/// device that is a library track.
struct DeviceTrackLocator {
    private struct Song: Hashable {
        let album: DeviceAlbumIdentity
        let title: String
    }

    private struct DeviceFile {
        let path: String
        let title: String
        let slot: DeviceTrackSlot
        let seconds: TimeInterval
    }

    private var deviceSongs: [Song: [DeviceFile]] = [:]
    /// The device files the journal says came from each library file.
    private var sentFrom: [String: [DeviceFile]] = [:]
    private var albums: [String: DeviceAlbumIdentity] = [:]
    private let hints: [String: String]

    init(catalog: [LoadedTrack], library: [LoadedTrack], mountRoot: URL, hints: [String: String]) {
        self.hints = hints
        let onDevice = DeviceTrackIdentity.uniqueByPath(catalog)
        let deviceAlbums = DeviceAlbumIdentity.identities(for: onDevice)
        let root = DevicePlayResolver.plainPath(mountRoot) + "/"
        for track in onDevice {
            let path = DevicePlayResolver.plainPath(track.track.fileURL)
            guard path.hasPrefix(root), let album = deviceAlbums[track.track.id] else { continue }
            let file = DeviceFile(path: String(path.dropFirst(root.count)), title: DeviceTrackIdentity.foldedTitle(track),
                                  slot: DeviceTrackSlot(track), seconds: track.track.durationSeconds)
            deviceSongs[Song(album: album, title: file.title), default: []].append(file)
            if let source = hints[DeviceWritePolicy.key(forRelativePath: file.path)] {
                sentFrom[source, default: []].append(file)
            }
        }

        let inLibrary = DeviceTrackIdentity.uniqueByPath(library.filter { $0.track.fileURL.isFileURL })
        let libraryAlbums = DeviceAlbumIdentity.identities(for: inLibrary)
        for track in inLibrary {
            albums[ListeningStore.key(for: track.track.fileURL)] = libraryAlbums[track.track.id]
        }
    }

    /// From the volume root. Of several copies of one song, the one closest
    /// to it in length, then the one that was sent from this very file.
    func path(for track: LoadedTrack) -> String? {
        let libraryKey = ListeningStore.key(for: track.track.fileURL)
        guard let album = albums[libraryKey] else { return nil }
        let title = DeviceTrackIdentity.foldedTitle(track), slot = DeviceTrackSlot(track)
        let seconds = track.track.durationSeconds
        var candidates = (deviceSongs[Song(album: album, title: title)] ?? []).filter {
            album.isUnknownAlbum ? !DevicePlayResolver.lengthsConflict($0.seconds, seconds)
                : DeviceTrackIdentity.slotsAgree($0.slot, slot)
        }
        if candidates.isEmpty {
            candidates = (sentFrom[libraryKey] ?? []).filter {
                $0.title == title && DeviceTrackIdentity.slotsAgree($0.slot, slot)
            }.filter { DevicePlayResolver.lengthsAgree($0.seconds, seconds) }
        }
        let close = candidates.filter { DevicePlayResolver.lengthsAgree($0.seconds, seconds) }
        if !close.isEmpty { candidates = close }
        return candidates.first { hints[DeviceWritePolicy.key(forRelativePath: $0.path)] == libraryKey }?.path
            ?? candidates.map(\.path).min()
    }
}
