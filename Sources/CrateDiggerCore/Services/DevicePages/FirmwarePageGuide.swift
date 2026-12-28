import Foundation

/// What the guide says of each firmware for this device; its words are in
/// `FirmwareGuide`.
extension FirmwarePageValues {
    public struct GuideRow: Identifiable, Equatable, Sendable {
        /// `FirmwareGuide.Entry.id`.
        public let id: String
        public let isInUse: Bool
        /// It is on the device, beside the one in use.
        public let isOnIt: Bool
        /// nil until its newest release was read once.
        public let version: Version?
        /// Whether CrateDigger has seen it start on this model. nil when the
        /// model is not known.
        public let triedHere: String?
        /// Try…, Switch to… or Choose a Zip….
        public let key: Key?
        /// Its project's page is what to open next.
        public let isPageNext: Bool
        /// Why there is no key, or why it is off.
        public let whyNot: WhyNot?
    }

    public struct Version: Equatable, Sendable {
        /// "5.5", or "Newest build" of a project without numbers.
        public let name: String
        /// "1 Aug 2026".
        public let released: String
        /// Of the file for this model.
        public let size: String?
        /// "Looked up today", or the day it was read by hand.
        public let readLine: String
    }

    /// The day the guide's pages were read, "26 Dec 2026".
    public static let guideReadOn = day(FirmwareGuide.readOn)

    static func guide(_ facts: FirmwarePageFacts, _ state: State, _ days: FirmwarePageDays) -> [GuideRow] {
        FirmwareGuide.entries.map { entry in
            let isInUse = isInUse(entry, facts)
            let key = isInUse ? nil : guideKey(entry, facts)
            return GuideRow(id: entry.id, isInUse: isInUse, isOnIt: !isInUse && isOnIt(entry, facts),
                            version: version(of: entry, facts, days), triedHere: triedHere(entry, facts), key: key,
                            isPageNext: state == .none || (entry.handWritten != nil && key?.isOn == true),
                            whyNot: isInUse || key?.isOn == true ? nil : whyNot(facts, state))
        }
    }

    /// One that is on it already is switched to, so that its settings and
    /// plays go on; an update of it comes after that.
    private static func guideKey(_ entry: FirmwareGuide.Entry, _ facts: FirmwarePageFacts) -> Key? {
        guard let another = key(facts.actions?.tryAnother, facts) else { return nil }
        if let there = parked(entry, facts),
           let button = facts.actions?.parked[there.folderName]?.first(where: { $0.action == .switchTo(there.folderName) }) {
            return key(button, facts, title: "Switch to \(FirmwareText.name(of: there))…")
        }
        return Key(title: entry.handWritten == nil ? "Try \(entry.name)…" : "Choose a Zip…", action: another.action,
                   isOn: another.isOn)
    }

    /// Its newest release, or else the newest there is on the device.
    private static func parked(_ entry: FirmwareGuide.Entry, _ facts: FirmwarePageFacts) -> FirmwareInstall? {
        if let release = facts.releases.read[entry.id]?.release,
           let there = FirmwareActions.parked(release, in: facts.installs, copies: facts.copies) { return there }
        return facts.installs.filter { !$0.isLive && $0.hasImage && $0.sourceID == entry.id }
            .max { ($0.firmware.build?.buildDay ?? "", $0.folderName) < ($1.firmware.build?.buildDay ?? "", $1.folderName) }
    }

    private static func isInUse(_ entry: FirmwareGuide.Entry, _ facts: FirmwarePageFacts) -> Bool {
        if facts.isConnected { return facts.live?.sourceID == entry.id }
        // All that was noted is its name, with a version behind it when there was no day.
        return facts.lastSeen.connected?.value.firmwareName.map { isNamed($0, entry) } ?? false
    }

    private static func isOnIt(_ entry: FirmwareGuide.Entry, _ facts: FirmwarePageFacts) -> Bool {
        if facts.isConnected { return facts.installs.contains { !$0.isLive && $0.sourceID == entry.id } }
        return facts.lastSeen.connected?.value.otherFirmwares.contains { isNamed($0, entry) } ?? false
    }

    private static func isNamed(_ name: String, _ entry: FirmwareGuide.Entry) -> Bool {
        name == entry.name || name.hasPrefix(entry.name + " ")
    }

    private static func version(of entry: FirmwareGuide.Entry, _ facts: FirmwarePageFacts,
                                _ days: FirmwarePageDays) -> Version? {
        if let release = entry.handWritten {
            return Version(name: release.version, released: day(release.day), size: release.size,
                           readLine: "Read on \(day(FirmwareGuide.readOn))")
        }
        guard let read = facts.releases.read[entry.id] else { return nil }
        let isForThisModel = facts.target.map {
            FirmwareCatalogue.source(id: entry.id)?.assetNames[$0] != nil
        } ?? false
        return Version(name: FirmwareText.version(of: read.release) ?? "Newest build",
                       released: FirmwareText.day(read.release.fileDate, "d MMM yyyy"),
                       size: isForThisModel ? size(Int64(read.release.size)) : nil,
                       readLine: "Looked up \(days.when(read.at))")
    }

    private static func triedHere(_ entry: FirmwareGuide.Entry, _ facts: FirmwarePageFacts) -> String? {
        guard let target = facts.target else { return nil }
        let hasStarted = FirmwareCatalogue.source(id: entry.id)?.startsOn.contains(target) == true
        return hasStarted ? "CrateDigger has seen \(entry.name) start on this \(facts.noun) model."
            : FirmwareTryList.notSeen(entry.name, noun: facts.noun)
    }

    private static func whyNot(_ facts: FirmwarePageFacts, _ state: State) -> WhyNot? {
        func plain(_ text: String) -> WhyNot { WhyNot(text: text, key: nil) }
        // The top of the page says more.
        if facts.holdLine != nil { return plain("Off until CrateDigger is done with the firmware.") }
        switch state {
        case .unplugged, .neverSeen: return plain("Connect your \(facts.noun) to try it.")
        case .looking: return plain("CrateDigger is still looking at your \(facts.noun).")
        case .couldNotLook: return facts.actions?.caption.map(plain)
        case .cutOff:
            return WhyNot(text: "First see what the last change left to do.",
                          key: facts.isMatchedByUUID ? key(facts.actions?.finish, facts) : chooseRoot(facts))
        case .inFirstTry:
            return WhyNot(text: "Put the firmware folder back first.", key: facts.isIPod ? showTry(facts) : nil)
        case .none:
            return plain("The first one is put on by hand. Its page shows how.")
        case .notStarted, .ready:
            guard facts.actions?.tryAnother != nil else {
                return plain("CrateDigger cannot add another firmware to this \(facts.noun) model yet.")
            }
            guard facts.isMatchedByUUID else {
                return WhyNot(text: "CrateDigger knows this \(facts.noun) only by its name.", key: chooseRoot(facts))
            }
            guard facts.isIPod else { return plain(FirmwareText.neverChanged) }
            return WhyNot(text: "Off until you have tried one thing with this iPod.", key: showTry(facts))
        }
    }
}
