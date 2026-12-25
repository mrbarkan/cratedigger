import Foundation

/// What the firmware folders on an iPod say about a run that was cut off, and
/// what can be done about it. The app only looks; the owner chooses.
public struct FirmwareSituation: Equatable, Sendable {
    public enum Offer: Equatable, Sendable {
        case removeUnfinished
        /// The update again, from its beginning.
        case startAgain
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
        var hasLive = false
        /// `.rockbox` without one: the iPod cannot start it.
        var hasDamagedLive = false
        var hasNew = false
        var hasReady = false
        var hasTrash = false
        /// The other folders that have a `rockbox.ipod`.
        var parked: [String] = []
        /// `/rockbox.ipod`, which can start when `.rockbox` cannot, and so
        /// hides a fault.
        var hasRootImage = false
    }

    /// There is something to press.
    public let isUnfinished: Bool
    /// Best first.
    public let offers: [Offer]
    public let hasRootImage: Bool
    /// The firmware is in place, so an open record means nothing any more.
    public let closesRecord: Bool

    /// Reads names only, so it may be done whenever an iPod is connected.
    public static func look(volumeRoot: URL) -> Found {
        var found = Found()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: volumeRoot.path)) ?? []
        for name in names.sorted() {
            let type = FirmwareInstallFinder.type(volumeRoot.appendingPathComponent(name))
            if type == .typeRegular, FirmwareTree.key(name) == FirmwareTree.image { found.hasRootImage = true }
            guard type == .typeDirectory, let folder = FirmwareFolderName(name) else { continue }
            let hasImage = FirmwareInstallFinder.hasImage(folderNamed: name, volumeRoot: volumeRoot)
            switch folder {
            case .live:
                found.hasLive = hasImage
                found.hasDamagedLive = !hasImage
            case .new: found.hasNew = true
            case .ready: found.hasReady = true
            case .trash: found.hasTrash = true
            default: if hasImage { found.parked.append(name) }
            }
        }
        return found
    }

    public static func decide(_ found: Found, record: FirmwareRunRecord?) -> FirmwareSituation {
        let offers = found.hasLive ? offersBesideALiveOne(found) : offersWithoutALiveOne(found, record: record)
        return FirmwareSituation(isUnfinished: !offers.isEmpty, offers: offers, hasRootImage: found.hasRootImage,
                                 closesRecord: found.hasLive && record != nil)
    }

    /// Never Finish: the iPod may have been used since.
    private static func offersBesideALiveOne(_ found: Found) -> [Offer] {
        if found.hasNew || found.hasReady { return [.removeUnfinished, .startAgain] }
        return found.hasTrash ? [.finishRemoving] : []
    }

    /// Whether a folder passes its checks is only known once it is read, so a
    /// copy from the Mac is always the last thing offered.
    private static func offersWithoutALiveOne(_ found: Found, record: FirmwareRunRecord?) -> [Offer] {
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
        offers.append(.putBackCopy)
        if found.hasTrash { offers.append(.finishRemoving) }
        return offers
    }
}
