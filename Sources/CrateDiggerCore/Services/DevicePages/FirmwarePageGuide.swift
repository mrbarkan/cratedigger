import Foundation

/// The firmwares there are to try on this device.
extension FirmwarePageValues {
    public struct GuideRow: Identifiable, Equatable, Sendable {
        /// `FirmwareGuide.Entry.id`.
        public let id: String
        public let isInUse: Bool
        /// It is on the device, beside the one in use.
        public let isOnIt: Bool
        /// Try… or Choose a Zip….
        public let key: Key?
        /// Where to read about it.
        public let page: URL
    }

    /// A key that opens a page in the browser.
    public struct Link: Equatable, Sendable {
        public let title: String
        public let page: URL
    }

    /// Those that are not on the device: the others have their keys above.
    public var toTry: [GuideRow] { guide.filter { !$0.isInUse && !$0.isOnIt } }

    static func guide(_ facts: FirmwarePageFacts) -> [GuideRow] {
        FirmwareGuide.entries.map { entry in
            let isInUse = isInUse(entry, facts), isOnIt = !isInUse && isOnIt(entry, facts)
            let title = FirmwareCatalogue.source(id: entry.id) == nil ? "Choose a Zip…" : "Try…"
            return GuideRow(id: entry.id, isInUse: isInUse, isOnIt: isOnIt,
                            key: isInUse || isOnIt ? nil : key(facts.actions?.tryAnother, facts, title: title),
                            page: page(of: entry, facts))
        }
    }

    /// Quitanda is about iPods only.
    static func page(of entry: FirmwareGuide.Entry, _ facts: FirmwarePageFacts) -> URL {
        facts.isIPod ? Quitanda.page(ofFirmware: entry.id) : entry.homepage
    }

    /// Beside the heading over those to try: why there is no key, unless
    /// something above says it already.
    static func toTryNote(_ facts: FirmwarePageFacts, _ state: State, canChange: Bool) -> String? {
        guard state == .ready || state == .notStarted, facts.holdLine == nil else { return nil }
        guard facts.actions?.tryAnother != nil else {
            return "CrateDigger cannot add another firmware to this \(facts.noun) model yet."
        }
        guard facts.isIPod else { return FirmwareText.neverChanged }
        return canChange ? "Your music stays." : nil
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
}
