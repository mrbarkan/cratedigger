/// The wait between CrateDigger's eject and Continue, while the owner restarts
/// the iPod into Apple's disk mode. Folders of another firmware are only
/// renamed there, so Continue asks for proof: the iPod left the USB bus after
/// the eject and came back as a new connection that gives no firmware's name.
/// That proves nothing of a firmware that never gives one, such as RockWheel:
/// then the owner has to say that it did not start.
///
/// The app tells it what it sees, about once a second.
public struct FirmwareDiskModeWait: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case ejecting
        /// Ejected; the owner has the iPod in their hands.
        case restarting
        /// This firmware has the disk again: it has to be ejected once more.
        case stillFirmware(String)
        case ready
        /// It came back as a new connection, but this firmware gives Apple's name
        /// too, so only the owner can say whether it started.
        case unsure
        /// The eject was refused, with why.
        case gaveUpEject(String)
    }

    public private(set) var step = Step.ejecting
    /// The connection that has to be left behind: that of the firmware.
    private var before: FirmwareUSBSighting?
    private var wasAway = false
    /// The firmware in use gave its name, now or before a restart, so a
    /// connection without one is not that firmware.
    private var givesItsName = false
    private var now: UInt64?
    /// The connection of which the owner said that the firmware did not start.
    private var confirmed: UInt64?

    /// `before` is what was on the bus before the eject; nil when that could
    /// not be seen, and then it takes one restart more to be certain.
    public init(before: FirmwareUSBSighting?) {
        self.before = before
        givesItsName = before?.isFirmware == true
    }

    /// The eject was made.
    public mutating func ejected() {
        step = .restarting
    }

    public mutating func ejectFailed(_ problem: String) {
        step = .gaveUpEject(problem)
    }

    /// What is on the bus now; nil when the iPod is not there. Nothing counts
    /// while the eject is still going on. After a refused one it does: the
    /// owner may eject in Finder and go on.
    public mutating func see(_ sighting: FirmwareUSBSighting?) {
        guard step != .ejecting else { return }
        now = sighting?.device
        guard let sighting else {
            wasAway = true
            step = .restarting
            return
        }
        // Without a sighting from before the eject, the first one after it may
        // be the same connection: that one has to be left behind.
        let isNew = before.map { $0.device != sighting.device } ?? false
        if let name = sighting.firmwareName, before == nil || wasAway || isNew {
            // The wait begins anew, with this connection to be left behind.
            step = .stillFirmware(name)
            givesItsName = true
            before = sighting
            wasAway = false
        } else if before == nil {
            before = sighting
            wasAway = false
        } else if wasAway, isNew {
            step = givesItsName || confirmed == sighting.device ? .ready : .unsure
        }
    }

    /// The owner says that the firmware did not start.
    public mutating func confirm() {
        guard step == .unsure else { return }
        confirmed = now
        step = .ready
    }

    public var canContinue: Bool { step == .ready }
}
