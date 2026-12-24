import Foundation

/// What an import would do, for the preview to show. Making one changes nothing.
public struct DevicePlayImportPlan: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        /// `DevicePlayLedger.key(for:)`.
        public let key: String
        public let entry: PlayLogEntry
        /// The library track it counts for.
        public let track: LoadedTrack
        /// nil when the player's clock was not set: the play counts, but in
        /// no month and without a "last played".
        public let date: Date?
        /// The `ListeningStats.playsByMonth` bucket of `date`.
        public let month: String?
        /// A play; otherwise a skip.
        public let isPlay: Bool

        /// `ListeningStore.key(for:)`.
        public var libraryPath: String { ListeningStore.key(for: track.track.fileURL) }
    }

    public let volumeUUID: String
    /// The plays and skips to count, oldest first.
    public let items: [Item]
    /// Plays and skips left out, and offered again next time.
    public let unmatched: [PlayLogEntry]
    public let ambiguous: [PlayLogEntry]
    public let alreadyImported: Int
    /// Neither a play nor a skip (a short track heard out), or of a track
    /// whose length the player did not know.
    public let notCounted: Int
    /// Lines in the log that could not be read.
    public let malformed: Int
    /// Log files not read to their end, by name.
    public let unreadFiles: [String]

    public var playCount: Int { items.filter(\.isPlay).count }
    public var skipCount: Int { items.count - playCount }
    public var trackCount: Int { Set(items.map(\.libraryPath)).count }
}

public enum DevicePlayImportError: LocalizedError {
    /// The plays were counted, but neither the list that says so nor the
    /// counts as they were could be saved. Importing or undoing again in this
    /// session would count wrong, so the caller must refuse both until the
    /// app restarts.
    case countedButNotRecorded(String)

    public var errorDescription: String? {
        switch self {
        case .countedButNotRecorded(let reason):
            return "The play counts changed, but CrateDigger could not save its list of the plays it has imported "
                + "(\(reason)). Check that the disk with your crates folder is connected and has room, and look over "
                + "the play counts before you import again, because these plays may be counted twice."
        }
    }
}

/// Brings plays and skips back from a player's log into `ListeningStore`.
///
/// Plan, show it, then `apply`. Both `apply` and `undoLastImport` write
/// listening history, so the caller first passes
/// `guard !refuseWhileLibraryDisconnected()`.
public enum DevicePlayImporter {
    /// `calendar` carries the Mac's time zone, which the player's clock is
    /// read in, and names the months the way in-app plays do.
    public static func plan(log: PlaybackLog, resolver: DevicePlayResolver, ledger: DevicePlayLedger,
                            volumeUUID: String, calendar: Calendar = .current, now: Date = Date()) -> DevicePlayImportPlan {
        var items: [DevicePlayImportPlan.Item] = []
        var unmatched: [PlayLogEntry] = []
        var ambiguous: [PlayLogEntry] = []
        var alreadyImported = 0
        var notCounted = 0
        var seen: Set<String> = []

        for entry in log.entries {
            let key = DevicePlayLedger.key(for: entry)
            // The same line again: a log copied by hand beside itself.
            guard seen.insert(key).inserted else { continue }
            if ledger.contains(key) {
                alreadyImported += 1
                continue
            }
            // The rule for plays in the app and for Last.fm. A track of no
            // known length passes neither.
            let elapsed = Double(entry.elapsedMS) / 1000, length = Double(entry.lengthMS) / 1000
            let isPlay = PlayThreshold.isPlayed(elapsed: elapsed, duration: length)
            guard isPlay || PlayThreshold.isSkipped(elapsed: elapsed, duration: length) else {
                notCounted += 1
                continue
            }
            switch resolver.match(devicePath: entry.path, lengthMS: entry.lengthMS) {
            case .unmatched: unmatched.append(entry)
            case .ambiguous: ambiguous.append(entry)
            case .matched(let track):
                let date = PlayerClock.date(localEpoch: entry.timestamp, timeZone: calendar.timeZone, now: now)
                items.append(.init(key: key, entry: entry, track: track, date: date,
                                   month: date.map { ListeningStats.monthKey(for: $0, calendar: calendar) },
                                   isPlay: isPlay))
            }
        }
        return DevicePlayImportPlan(volumeUUID: volumeUUID, items: items, unmatched: unmatched, ambiguous: ambiguous,
                                    alreadyImported: alreadyImported, notCounted: notCounted,
                                    malformed: log.malformed, unreadFiles: log.unread)
    }

    /// Counts the plan's plays and skips, saves them, then saves the ledger.
    /// That order on purpose: a crash in between counts one import twice,
    /// which shows, where the other order would lose it without a word. When
    /// a save fails, both are put back as they were and the error is thrown.
    /// Applying a plan again adds nothing; nil means there was nothing to add.
    @discardableResult
    public static func apply(_ plan: DevicePlayImportPlan, to store: ListeningStore, ledger: inout DevicePlayLedger,
                             now: Date = Date()) throws -> DevicePlayBatch? {
        guard !ledger.isUnreadable else { throw DevicePlayLedgerError.unreadable(path: ledger.fileURL.path) }
        let fresh = plan.items.filter { !ledger.contains($0.key) }
        guard !fresh.isEmpty else { return nil }

        let batch = DevicePlayBatch(importedAt: now, items: fresh.map { item in
            let path = item.libraryPath
            let previous = store.stats(path: path)?.lastPlayed
            if item.isPlay {
                store.importPlay(path: path, at: item.date, month: item.month, now: now)
            } else {
                store.recordSkip(path: path)
            }
            return .init(key: item.key, libraryPath: path, date: item.date, month: item.month,
                         isPlay: item.isPlay, previousLastPlayed: previous)
        })
        do {
            try store.save()
        } catch {
            takeBack(batch, from: store)
            throw error
        }

        let before = ledger
        ledger.record(batch: batch, volumeUUID: plan.volumeUUID)
        do {
            try ledger.save()
        } catch {
            ledger = before
            takeBack(batch, from: store)
            do { try store.save() } catch {
                throw DevicePlayImportError.countedButNotRecorded(error.localizedDescription)
            }
            throw error
        }
        return batch
    }

    /// Takes back the last import from this volume: its counts, its months,
    /// and "last played" where nothing has played the track since. Its plays
    /// then read as new again. nil when there is none to take back.
    @discardableResult
    public static func undoLastImport(volumeUUID: String, from store: ListeningStore,
                                      ledger: inout DevicePlayLedger) throws -> DevicePlayBatch? {
        let before = ledger
        guard let batch = ledger.removeLastBatch(volumeUUID: volumeUUID) else { return nil }
        do {
            try ledger.save()
        } catch {
            ledger = before
            throw error
        }
        takeBack(batch, from: store)
        do {
            try store.save()
        } catch {
            putBack(batch, into: store)
            ledger = before
            do { try ledger.save() } catch {
                throw DevicePlayImportError.countedButNotRecorded(error.localizedDescription)
            }
            throw error
        }
        return batch
    }

    /// Newest first, so each "last played" steps back through the ones before it.
    private static func takeBack(_ batch: DevicePlayBatch, from store: ListeningStore) {
        for item in batch.items.reversed() {
            if item.isPlay {
                store.removeImportedPlay(path: item.libraryPath, at: item.date, month: item.month,
                                         restoringLastPlayed: item.previousLastPlayed)
            } else {
                store.removeImportedSkip(path: item.libraryPath)
            }
        }
    }

    private static func putBack(_ batch: DevicePlayBatch, into store: ListeningStore) {
        for item in batch.items where store.stats(path: item.libraryPath) != nil {
            if item.isPlay {
                store.importPlay(path: item.libraryPath, at: item.date, month: item.month)
            } else {
                store.recordSkip(path: item.libraryPath)
            }
        }
    }
}
