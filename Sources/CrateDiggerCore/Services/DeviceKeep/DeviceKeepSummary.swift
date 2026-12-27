import Foundation

/// One album in the lists a sync shows before it starts.
public struct DeviceKeepAlbum: Identifiable, Equatable, Sendable {
    public let id: DeviceAlbumIdentity
    public let artist: String
    public let album: String
    /// How many of its tracks this is about, and how many it has in all:
    /// on the device for a removal, in the library for an addition.
    public let trackCount: Int
    public let albumTrackCount: Int
    /// An estimate for an addition.
    public let bytes: Int64

    public var isWhole: Bool { trackCount >= albumTrackCount }

    /// "10 tracks", or "3 of 12 tracks" for a part of an album.
    public var countText: String {
        isWhole ? DevicePlayText.amount(trackCount, "track") : "\(trackCount) of \(albumTrackCount) tracks"
    }

    public var sizeText: String { DeviceSyncQueueSummary.byteLabel(bytes) }
}

/// What a `DeviceKeepPlan` would do, album by album, and the words around it.
/// Call off the main actor: it reads the sizes of the files to send.
public struct DeviceKeepSummary: Equatable, Sendable {
    /// Which half of a sync has to go first.
    public enum Order: Equatable, Sendable {
        case additionsFirst
        /// The additions fit only in the room the removals make.
        case removalsFirst
        /// Not even then: `short` more bytes are needed.
        case doesNotFit(short: Int64)
    }

    public let adding: [DeviceKeepAlbum]
    public let removing: [DeviceKeepAlbum]
    public let tracksToAdd: Int
    public let tracksToRemove: Int
    public let bytesToAdd: Int64
    public let bytesToRemove: Int64

    /// `catalog` and `library`: all the tracks of each side, to say how much
    /// of an album is meant.
    public init(plan: DeviceKeepPlan, catalog: [LoadedTrack], library: [LoadedTrack],
                settings: ExternalDeviceTransferSettings,
                libraryFile: (String) -> DeviceKeepLibraryFile = DeviceKeepLibraryFile.read) {
        adding = Self.albums(of: plan.toAdd.map { track in
            var bytes: Int64 = 0
            if case .readable(let size) = libraryFile(ListeningStore.key(for: track.track.fileURL)) {
                bytes = Self.estimatedBytes(track, sourceBytes: size, settings: settings)
            }
            return (track, bytes)
        }, among: library)
        removing = Self.albums(of: plan.toRemove.map { ($0.track, $0.bytes) }, among: catalog)
        tracksToAdd = plan.toAdd.count
        tracksToRemove = plan.toRemove.count
        bytesToAdd = adding.reduce(0) { $0 + $1.bytes }
        bytesToRemove = removing.reduce(0) { $0 + $1.bytes }
    }

    /// Removals alone, already gathered: what the removal window shows.
    init(removing files: [(track: LoadedTrack, bytes: Int64)], among catalog: [LoadedTrack]) {
        adding = []
        removing = Self.albums(of: files, among: catalog)
        tracksToAdd = 0
        tracksToRemove = files.count
        bytesToAdd = 0
        bytesToRemove = files.reduce(0) { $0 + $1.bytes }
    }

    /// Additions first, as an interrupted sync then has only added. `freeBytes`
    /// nil: the device would not say, and the transfer's own check decides.
    public func order(freeBytes: Int64?) -> Order {
        Self.order(bytesToAdd: bytesToAdd, bytesToRemove: bytesToRemove, freeBytes: freeBytes)
    }

    /// The same for a whole sync, whose copies are more than the plan's: the
    /// device's own queue goes too.
    public static func order(bytesToAdd: Int64, bytesToRemove: Int64, freeBytes: Int64?) -> Order {
        guard let freeBytes, bytesToAdd > 0 else { return .additionsFirst }
        let short = bytesToAdd + DeviceFileExecutor.freeSpaceMargin - freeBytes
        if short <= 0 { return .additionsFirst }
        return short <= bytesToRemove ? .removalsFirst : .doesNotFit(short: short - bytesToRemove)
    }

    /// What a transfer with `settings` would write for `track`.
    public static func estimatedBytes(_ track: LoadedTrack, sourceBytes: Int64, settings: ExternalDeviceTransferSettings) -> Int64 {
        guard let preset = settings.conversionPreset else { return sourceBytes }
        if let kbps = preset.bitrateKbps, track.track.durationSeconds > 0 {
            return Int64(track.track.durationSeconds * Double(kbps) * 125)
        }
        return DeviceTransferExecutor.estimatedConvertedBytes(sourceBytes: sourceBytes, format: preset.outputFormat)
    }

    private static func albums(of files: [(track: LoadedTrack, bytes: Int64)], among all: [LoadedTrack]) -> [DeviceKeepAlbum] {
        guard !files.isEmpty else { return [] }
        let identities = DeviceAlbumIdentity.identities(for: all)
        let totals = Dictionary(grouping: DeviceTrackIdentity.uniqueByPath(all)) { identities[$0.track.id] }.mapValues(\.count)
        let grouped = Dictionary(grouping: files) { file in
            identities[file.track.track.id]
                ?? DeviceAlbumIdentity(artist: file.track.track.artist, album: file.track.track.album)
        }
        return grouped.map { identity, files in
            let names = names(of: files.map(\.track), identity)
            return DeviceKeepAlbum(id: identity, artist: names.artist, album: names.album, trackCount: files.count,
                                   albumTrackCount: max(totals[identity] ?? 0, files.count),
                                   bytes: files.reduce(0) { $0 + $1.bytes })
        }.sorted {
            let order = $0.artist.localizedStandardCompare($1.artist)
            return order == .orderedSame ? $0.album.localizedStandardCompare($1.album) == .orderedAscending
                : order == .orderedAscending
        }
    }

    /// As the tags spell them. Several artists on one album are Various Artists.
    private static func names(of tracks: [LoadedTrack], _ identity: DeviceAlbumIdentity) -> (artist: String, album: String) {
        func spelled(_ values: [String?]) -> String? {
            values.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        }
        let artists = tracks.compactMap { spelled([$0.metadata.albumArtist, $0.track.artist]) }
        let isOneArtist = Set(artists.map(DeviceAlbumIdentity.fold)).count == 1
        let album = tracks.lazy.compactMap { spelled([$0.metadata.album, $0.track.album]) }.first
        return (isOneArtist ? artists[0] : artists.isEmpty ? "Unknown Artist" : "Various Artists",
                album.map(OutputPathPlanner.strippingDiscSuffix) ?? OutputPathPlanner.defaultUnknownAlbum)
    }
}

/// What the app says about keeping a device in sync.
public enum DeviceKeepText {
    /// DEVICES' line for a device: "12 TO ADD · 3 TO REMOVE · 48 NEW PLAYS".
    /// nil when there is nothing to do.
    public static func statusLine(toAdd: Int, toRemove: Int, newPlays: Int = 0) -> String? {
        var parts: [String] = []
        if toAdd > 0 { parts.append("\(toAdd) TO ADD") }
        if toRemove > 0 { parts.append("\(toRemove) TO REMOVE") }
        if newPlays > 0 { parts.append("\(newPlays) NEW \(newPlays == 1 ? "PLAY" : "PLAYS")") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Albums when only whole albums go, tracks as soon as part of one does.
    public static func question(_ summary: DeviceKeepSummary, deviceName: String) -> String {
        let what = summary.removing.allSatisfy(\.isWhole)
            ? DevicePlayText.amount(summary.removing.count, "album")
            : DevicePlayText.amount(summary.tracksToRemove, "track")
        return "Remove \(what) from \(deviceName)?"
    }

    public static func listHeading(isIPod: Bool) -> String {
        "These are no longer ticked for this \(isIPod ? "iPod" : "device"):"
    }

    public static func consequence(isIPod: Bool) -> String {
        "They will be deleted from the \(isIPod ? "iPod" : "device"). Your library on this Mac is not touched."
    }

    /// Under the list: "26 TRACKS · 327 MB".
    public static func total(_ summary: DeviceKeepSummary) -> String {
        "\(DevicePlayText.amount(summary.tracksToRemove, "track").uppercased()) · \(DeviceSyncQueueSummary.byteLabel(summary.bytesToRemove))"
    }

    public static func removeButton(_ summary: DeviceKeepSummary) -> String {
        "Remove \(summary.tracksToRemove) \(summary.tracksToRemove == 1 ? "Track" : "Tracks") and Sync"
    }

    /// Why nothing is removed this time, and what to do about it.
    public static func message(_ stop: DeviceKeepRemovalStop, deviceName: String) -> String {
        let nothing = "Nothing is removed from \(deviceName): "
        switch stop {
        case .libraryDisconnected:
            return nothing + "the drive with your library is not connected. Connect it and sync again."
        case .notMatchedByVolumeID:
            return nothing + "it was not recognised by its volume ID, so it could be another device. "
                + "Open Preferences ▸ Devices. Choose its mounted root again under Device."
        case .ticksIncomplete:
            return nothing + "some of what was ticked for it was written by another version of CrateDigger. "
                + "Check the ticks on its Music page."
        case .memoryDamaged:
            return nothing + "the list of what was synced before could not be read. "
                + "SYNC starts a new one: what it copies from now on can be removed again, and what is there already stays."
        case .memoryFromNewerVersion:
            return nothing + "a newer version of CrateDigger has synced it. Update CrateDigger to go on."
        case .catalogOutOfDate:
            return nothing + "its files have changed since CrateDigger last read it. Press RESCAN, then sync again."
        case .sourceNotFound(let source):
            return nothing + "“\(source.name)” is ticked and could not be found in your library, or could not be read. "
                + "If it is gone or has a new name, change the ticks for this device."
        case .sourceEmptied(let source):
            return nothing + "“\(source.name)” is ticked and has no tracks now. Untick it if that is right."
        case .sourceIncomplete(let source):
            return nothing + "“\(source.name)” is ticked and lists files that are neither in your library nor on this Mac now, "
                + "so its music may have moved. Take them out of it or add them again, then sync again."
        }
    }

    /// Under the list while the rest waits for check M15. nil when nothing does.
    public static func heldBackNote(_ heldBack: Int, deviceName: String, isIPod: Bool) -> String? {
        guard heldBack > 0 else { return nil }
        return "One album goes first. Once you have checked \(deviceName), press Works on this \(isIPod ? "iPod" : "device")'s "
            + "Music page to let a sync remove the other \(DevicePlayText.amount(heldBack, "track")) too."
    }

    /// What a sync says about ticked songs it could not send, and about why
    /// it removed nothing.
    public static func notes(_ plan: DeviceKeepPlan, deviceName: String) -> [String] {
        unsent(DeviceKeepUnsent(plan), deviceName: deviceName, "could not")
            + plan.stops.map { message($0, deviceName: deviceName) }
    }

    /// Why some of what is ticked does not come, one sentence for each cause.
    /// `verb`: "could not" once a sync is over.
    public static func unsent(_ unsent: DeviceKeepUnsent, deviceName: String, _ verb: String = "cannot") -> [String] {
        func line(_ count: Int, _ what: String, one: String, many: String, _ remedy: String) -> String? {
            count == 0 ? nil : "\(DevicePlayText.amount(count, what)) \(verb) be sent: \(count == 1 ? one : many)\(remedy)"
        }
        return [
            line(unsent.missingOnMac, "ticked song", one: "its file is", many: "their files are",
                 " not on this Mac. Connect the drive that holds your music, or look for missing tracks in CLEANUP."),
            line(unsent.copyProtected, "ticked song", one: "it is", many: "they are",
                 " copy protected and can be played only in Apple’s own apps."),
            line(unsent.notInLibrary, "song", one: "it is", many: "they are",
                 " in a ticked playlist and not in your library. Add the music to a crate, then sync again."),
            line(unsent.waiting, "ticked song", one: "", many: "",
                 "\(deviceName) holds another release of the album, and not every ticked song of it is on this Mac to take its place. "
                     + "Find the missing files in CLEANUP, or untick the album, then sync again."),
        ].compactMap { $0 }
    }

    /// When the owner chose Sync Without Removing.
    public static func leftThere(_ count: Int, deviceName: String) -> String {
        "\(DevicePlayText.amount(count, "track")) no longer ticked stayed on \(deviceName), as you chose. The next sync asks again."
    }

    /// Confirmed, and then a last look at the device or the library disagreed.
    public static func keptAfterAll(_ count: Int, deviceName: String) -> String {
        "\(DevicePlayText.amount(count, "track")) stayed on \(deviceName) after all: something ticked, or the files themselves, changed during the sync."
    }

    /// Why a sync did not start: `short` more bytes are needed. `hasTicks`:
    /// something is ticked for the device, so it is not the queue alone.
    public static func doesNotFit(short: Int64, deviceName: String, canRemove: Bool, hasTicks: Bool) -> String {
        "Nothing was changed. \(DeviceSyncQueueSummary.byteLabel(short)) more is needed on \(deviceName). "
            + (!hasTicks ? "Take tracks out of its queue, or make room on it."
                : canRemove ? "Sync again and let it remove what is no longer ticked, or untick something on its Music page."
                : "Untick something on its Music page, take tracks out of its queue, or make room on it.")
    }

    /// The line a sync ends with: what it copied (`DeviceTransferSummary`'s
    /// line, nil when it had nothing to copy) and what it removed.
    public static func result(copies: String?, removals: DeviceKeepRemover.Outcome?) -> String {
        var parts = [copies].compactMap { $0 }
        if let removed = removals?.removed.count, removed > 0 { parts.append("\(removed) removed") }
        if let failed = removals?.failed.count, failed > 0 { parts.append("\(failed) could not be removed") }
        return parts.isEmpty ? "Nothing to copy or remove" : parts.joined(separator: " · ")
    }

    /// The report's detail lines for the removals.
    public static func details(_ outcome: DeviceKeepRemover.Outcome) -> [String] {
        outcome.removed.map { "[removed] \($0.relativePath)" }
            + outcome.alreadyGone.map { "[gone] \($0.relativePath)\n    Already removed from the device" }
            + outcome.coversRemoved.map { "[removed] \($0)" }
            + outcome.failed.map { "[FAILED] could not remove \($0.removal.relativePath)\n    \($0.reason)" }
    }

    /// What the ticks (`rules`) would have a sync do, for Preferences.
    public static func preview(_ work: DeviceSyncWork, rules: DeviceKeepRules, deviceName: String) -> String {
        if rules.isEmpty {
            return "Nothing is ticked, so SYNC copies only the queue and removes nothing. "
                + "What it copied before stays; once something is ticked again, it offers to remove the rest."
        }
        guard work.comparedRules == rules else { return "\(deviceName) has not been compared with these ticks yet." }
        if work.isUnread { return "What is on it now has not been read yet. SYNC reads it first." }
        var parts: [String] = []
        if work.toAdd > 0 {
            parts.append("add \(DevicePlayText.amount(work.toAdd, "track")) (about \(DeviceSyncQueueSummary.byteLabel(work.bytesToAdd)))")
        }
        if work.toRemove > 0 {
            parts.append("offer to remove \(DevicePlayText.amount(work.toRemove, "track")) (\(DeviceSyncQueueSummary.byteLabel(work.bytesToRemove)))")
        }
        let what = !parts.isEmpty ? "SYNC would \(parts.joined(separator: " and "))."
            : work.unsent.count + work.tickedInQueue > 0 ? "SYNC would add and remove nothing for the ticks."
            : work.stops.isEmpty ? "Nothing ticked is missing, and nothing would be removed." : "Nothing ticked is missing."
        return ([what] + unsent(work.unsent, deviceName: deviceName) + work.stops.map { message($0, deviceName: deviceName) })
            .joined(separator: " ")
    }
}
