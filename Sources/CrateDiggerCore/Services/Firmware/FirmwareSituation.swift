import Foundation

/// What the firmware folders on an iPod say about a run that was cut off, and
/// what can be done about it. The app only looks; the owner chooses.
public struct FirmwareSituation: Equatable, Sendable {
    public enum Offer: Equatable, Sendable {
        case removeUnfinished
        /// The update again, from its beginning. Also when nothing on this Mac
        /// says what was being done.
        case startAgain
        /// Opens Try Another: a firmware was being added.
        case tryAgain
        /// Put Back a Copy again, with the copy of this `info.folderName`. This
        /// Mac may not have it: another one may have begun.
        case putBackAgain(copy: String)
        /// `switchTo` the folder that was about to go live.
        case finish(String)
        /// `switchTo` the folder that was live before.
        case putBack(String)
        /// `switchTo` one of these; nothing says which was meant.
        case choose([String])
        /// Put Back a Copy from this Mac.
        case putBackCopy
        /// `removeUnfinished`, for a removal that was cut off.
        case finishRemoving
    }

    /// The firmware folders by name.
    public struct Found: Equatable, Sendable {
        /// `.rockbox` with a `rockbox.ipod` in it.
        public internal(set) var hasLive = false
        /// `.rockbox` without one: the iPod cannot start it.
        public internal(set) var hasDamagedLive = false
        /// One that was being built.
        public internal(set) var hasNew = false
        /// The `info.folderName` of the copy that is put back in it.
        public internal(set) var newIsOfCopy: String?
        /// One that was built and checked.
        public internal(set) var hasReady = false
        /// One that was being removed.
        public internal(set) var hasTrash = false
        /// The other folders that have a `rockbox.ipod`.
        public internal(set) var parked: [String] = []
        /// `/rockbox.ipod`, which can start when `.rockbox` cannot, and so
        /// hides a fault.
        public internal(set) var hasRootImage = false
    }

    /// There is something to press.
    public let isUnfinished: Bool
    /// Best first.
    public let offers: [Offer]
    public let hasRootImage: Bool
    /// The firmware is in place and nothing is unfinished, so an open record
    /// means nothing any more: close it.
    public let closesRecord: Bool
    /// The switch whose end the iPod did not confirm was made all the same, and
    /// nobody has told the owner yet.
    public let hasSwitched: Bool
    /// There is a `.rockbox`, and the iPod cannot start it.
    public let hasDamagedLive: Bool
    /// The owner is in the middle of the first try: the firmware folder has the
    /// name its steps give it, and no run of the installer left anything.
    public let isInFirstTry: Bool

    /// Reads names and one small note, so it may be done whenever an iPod is
    /// connected. Throws when the iPod cannot be listed: one that has just gone
    /// is not one without a firmware.
    public static func look(volumeRoot: URL) throws -> Found {
        var found = Found()
        for name in try FileManager.default.contentsOfDirectory(atPath: volumeRoot.path).sorted() {
            let type = FirmwareInstallFinder.type(volumeRoot.appendingPathComponent(name))
            if type == .typeRegular, FirmwareTree.key(name) == FirmwareTree.image { found.hasRootImage = true }
            guard type == .typeDirectory, let folder = FirmwareFolderName(name) else { continue }
            let hasImage = FirmwareInstallFinder.hasImage(folderNamed: name, volumeRoot: volumeRoot)
            switch folder {
            case .live:
                found.hasLive = hasImage
                found.hasDamagedLive = !hasImage
            case .new:
                found.hasNew = true
                found.newIsOfCopy = FirmwareInstaller.copyBegun(inFolder: volumeRoot.appendingPathComponent(name))
            case .ready: found.hasReady = true
            case .trash: found.hasTrash = true
            default: if hasImage { found.parked.append(name) }
            }
        }
        return found
    }

    public static func decide(_ found: Found, record: FirmwareRunRecord?) -> FirmwareSituation {
        guard !isFirstTry(found, record: record) else {
            return FirmwareSituation(isUnfinished: false, offers: [], hasRootImage: found.hasRootImage,
                                     closesRecord: false, hasSwitched: false, hasDamagedLive: false, isInFirstTry: true)
        }
        // The disk first; the Mac may know of a run that did not get that far.
        let begun = found.newIsOfCopy ?? (record?.kind == .putBack ? record?.copy : nil)
        let offers = found.hasLive ? offersBesideALiveOne(found, begun: begun, wasAdding: record?.kind == .add)
            : offersWithoutALiveOne(found, record: record, begun: begun)
        let closesRecord = found.hasLive && !found.hasNew && !found.hasReady && record != nil
        // It is live now, so it no longer has the name it had.
        let hasSwitched = closesRecord && record?.isSwitching == true
            && !found.parked.contains { $0 == record?.goesLive }
            && record?.livesOnAs.map(found.parked.contains) ?? true
        return FirmwareSituation(isUnfinished: !offers.isEmpty, offers: offers, hasRootImage: found.hasRootImage,
                                 closesRecord: closesRecord, hasSwitched: hasSwitched,
                                 hasDamagedLive: found.hasDamagedLive, isInFirstTry: false)
    }

    /// Only the steps of the try use that name, and a run leaves a record on
    /// this Mac or a folder of its own. One case reads as the try and is none: a
    /// switch away from a folder of that name, cut off on another Mac, whose
    /// record is there. The steps put a firmware back in place then too.
    private static func isFirstTry(_ found: Found, record: FirmwareRunRecord?) -> Bool {
        record == nil && !found.hasLive && !found.hasDamagedLive && !found.hasNew && !found.hasReady && !found.hasTrash
            && found.parked.contains { FirmwareFolderName($0) == .away }
    }

    /// Never Finish: the iPod may have been used since.
    private static func offersBesideALiveOne(_ found: Found, begun: String?, wasAdding: Bool) -> [Offer] {
        if found.hasNew || found.hasReady {
            return [.removeUnfinished, begun.map(Offer.putBackAgain) ?? (wasAdding ? .tryAgain : .startAgain)]
        }
        return found.hasTrash ? [.finishRemoving] : []
    }

    /// Whether a folder passes its checks is only known once it is read, so a
    /// copy from the Mac is always the last thing offered.
    private static func offersWithoutALiveOne(_ found: Found, record: FirmwareRunRecord?, begun: String?) -> [Offer] {
        let hasFolders = found.hasDamagedLive || found.hasNew || found.hasReady || found.hasTrash
            || !found.parked.isEmpty
        // An iPod that never had such a firmware is not unfinished.
        guard hasFolders || record != nil else { return [] }

        let ready = found.hasReady ? [FirmwareFolderName.ready.name] : []
        var offers: [Offer] = []
        // The one that was meant, or else the one that was built and checked.
        let next = (ready + found.parked).first { $0 == record?.goesLive } ?? ready.first
        if let next { offers.append(.finish(next)) }
        let others = found.parked.filter { $0 != next }
        if let previous = others.first(where: { $0 == record?.livesOnAs }) {
            offers.append(.putBack(previous))
        } else if next != nil, others.count == 1 {
            offers.append(.putBack(others[0]))
        } else if !others.isEmpty {
            offers.append(.choose(others))
        }
        // Goes on with what is in `-new`, where another copy would begin anew.
        if let begun { offers.append(.putBackAgain(copy: begun)) }
        offers.append(.putBackCopy)
        if found.hasTrash { offers.append(.finishRemoving) }
        return offers
    }
}
