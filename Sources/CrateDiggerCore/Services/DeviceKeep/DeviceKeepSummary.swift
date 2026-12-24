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

    /// Additions first, as an interrupted sync then has only added. `freeBytes`
    /// nil: the device would not say, and the transfer's own check decides.
    public func order(freeBytes: Int64?) -> Order {
        guard let freeBytes else { return .additionsFirst }
        let short = bytesToAdd + DeviceFileExecutor.freeSpaceMargin - freeBytes
        if tracksToAdd == 0 || short <= 0 { return .additionsFirst }
        return short <= bytesToRemove ? .removalsFirst : .doesNotFit(short: short - bytesToRemove)
    }

    /// What a transfer with `settings` would write for `track`.
    static func estimatedBytes(_ track: LoadedTrack, sourceBytes: Int64, settings: ExternalDeviceTransferSettings) -> Int64 {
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

    public static let listHeading = "These are no longer ticked for this device:"
    public static let consequence = "They will be deleted from the device. Your library on this Mac is not touched."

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
                + "Set it up again in Preferences ▸ Devices."
        case .ticksIncomplete:
            return nothing + "some of what was ticked for it was written by another version of CrateDigger. "
                + "Check the ticks in Preferences ▸ Devices."
        case .memoryDamaged:
            return nothing + "the list of what was synced before could not be read. "
                + "This sync starts a new one, and what it covers can be removed from the next sync on."
        case .memoryFromNewerVersion:
            return nothing + "a newer version of CrateDigger has synced it. Update CrateDigger to go on."
        case .catalogOutOfDate:
            return nothing + "its files have changed since CrateDigger last read it. Press RESCAN, then sync again."
        case .sourceNotFound(let source):
            return nothing + "“\(source.name)” is ticked and could not be found in your library, or could not be read. "
                + "If it is gone or has a new name, change the ticks for this device."
        case .sourceEmptied(let source):
            return nothing + "“\(source.name)” is ticked and has no tracks now. Untick it if that is right."
        }
    }

    /// One line for what a run of `DeviceKeepRemover` did. nil when it did nothing.
    public static func summary(_ outcome: DeviceKeepRemover.Outcome) -> String? {
        var parts: [String] = []
        if !outcome.removed.isEmpty { parts.append("\(DevicePlayText.amount(outcome.removed.count, "track")) removed") }
        if !outcome.failed.isEmpty {
            parts.append("\(DevicePlayText.amount(outcome.failed.count, "track")) not removed (\(outcome.failed[0].reason))")
        }
        if outcome.wasCancelled { parts.append("stopped before the rest") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ") + "."
    }
}
