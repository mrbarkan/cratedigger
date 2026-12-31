import Foundation

/// The firmware in use, the others on the device, and the copies on this Mac.
extension FirmwarePageValues {
    public struct InUse: Equatable, Sendable {
        /// "PodBox".
        public let name: String
        /// "13 Nov 2026" or "3.0.1".
        public let mark: String?
        public let isDamaged: Bool
        /// "Running on this iPod".
        public let status: String
        /// The newest there is, or why that is not known. nil while it is away.
        public internal(set) var line: String?
        /// The look failed, and `line` says why.
        public internal(set) var hasFailed = false
        /// It is looking right now.
        public internal(set) var isLooking = false
        /// "Checked today".
        public internal(set) var lookedLine: String?
        /// nil when there is nowhere to look.
        public internal(set) var look: Look?
        /// Update, or a switch to that very release when it is on it already.
        public internal(set) var main: Key?
        /// It is what to do next.
        public internal(set) var isMainLit = false
        /// "Go Back to PodBox of 13 Nov 2026…".
        public internal(set) var goBack: Key?
        /// Why `main` or `goBack` is off.
        public internal(set) var whyNot: WhyNot?
        public internal(set) var whatsNew: WhatsNew?
        /// Where to read about it.
        public internal(set) var page: Link?
    }

    public struct WhatsNew: Equatable, Sendable {
        /// Other people's words: show them verbatim, or a link in them works.
        public let notes: [FirmwareText.NoteLine]
        public let caption: String
    }

    /// Another firmware on the device.
    public struct Other: Identifiable, Equatable, Sendable {
        /// Its folder's name; while it is away, its place in the list.
        public let id: String
        /// "RockPod 5.5".
        public let name: String
        /// What tells it from another of the same name.
        public let mark: String?
        /// nil until it was counted.
        public let size: String?
        public let isDamaged: Bool
        public let keys: [Key]
    }

    /// The copies on this Mac.
    public struct Copies: Equatable, Sendable {
        public struct Row: Identifiable, Equatable, Sendable {
            /// For Show in Finder, which never needs the iPod.
            public let id: URL
            public let name, line: String
        }

        public let line: String
        public let rows: [Row]
        public let putBack: Key?
    }

    // MARK: In use

    static func inUseWord(_ state: State) -> String {
        switch state {
        case .unplugged, .neverSeen: return "Last in use"
        case .notStarted: return "Not started yet"
        case .cutOff: return "In its place"
        default: return "In use"
        }
    }

    private static func status(_ state: State, _ facts: FirmwarePageFacts) -> String {
        switch state {
        case .unplugged, .neverSeen: return "Last seen on this \(facts.noun)"
        case .notStarted: return "On this \(facts.noun), not started yet"
        case .cutOff: return "In its place on this \(facts.noun)"
        default: return "Running on this \(facts.noun)"
        }
    }

    static func inUse(_ facts: FirmwarePageFacts, _ state: State, _ days: FirmwarePageDays) -> InUse? {
        let status = status(state, facts)
        guard facts.isConnected else {
            guard let seen = facts.lastSeen.connected?.value, let name = seen.firmwareName else { return nil }
            return InUse(name: name, mark: seen.firmwareBuildDay.map(day), isDamaged: false, status: status)
        }
        guard let live = facts.live else {
            // The iPod cannot start it, so it is no install.
            guard facts.situation?.hasDamagedLive == true, let firmware = facts.firmware else { return nil }
            return InUse(name: firmware.flavour == .podBox ? "PodBox" : "Rockbox", mark: nil, isDamaged: true, status: status)
        }
        var inUse = InUse(name: live.title, mark: FirmwareText.mark(of: live), isDamaged: !live.hasImage, status: status)
        inUse.page = live.sourceID.flatMap(FirmwareGuide.entry(id:)).map {
            Link(title: facts.isIPod ? "See It on Quitanda" : "Open Its Page", page: page(of: $0, facts))
        }
        // First what is left to do.
        guard state != .cutOff else { return inUse }
        addLook(to: &inUse, live, facts, days)
        inUse.main = mainKey(facts)
        inUse.isMainLit = inUse.main?.isOn == true && state == .ready
        inUse.goBack = goBack(facts)
        if [inUse.main, inUse.goBack].contains(where: { $0?.isOn == false }) { inUse.whyNot = whyOff(facts) }
        inUse.whatsNew = whatsNew(live, facts.record)
        return inUse
    }

    private static func addLook(to inUse: inout InUse, _ live: FirmwareInstall, _ facts: FirmwarePageFacts,
                                _ days: FirmwarePageDays) {
        guard let source = live.updateSource else {
            inUse.line = FirmwareText.notCheckedLine(live, isIPod: facts.isIPod)
            return
        }
        let canLook = facts.actions?.wasLookedAt == true && facts.holdLine == nil
        guard !facts.isChecking else {
            inUse.isLooking = true
            inUse.line = "Looking for a newer one…"
            inUse.look = Look(title: facts.record == nil ? "Look Now" : "Look Again", isOn: false)
            return
        }
        guard let record = facts.record else {
            inUse.line = "Not checked for a newer one yet."
            inUse.look = Look(title: "Look Now", isOn: canLook)
            return
        }
        let when = days.when(record.checkedAt)
        if case .failed = record.answer {
            // CrateDigger looked by itself and it failed: nobody waited for that.
            guard facts.wasLookAskedFor else {
                inUse.line = "Not checked for a newer one yet."
                inUse.look = Look(title: "Look Now", isOn: canLook)
                return
            }
            inUse.hasFailed = true
            inUse.lookedLine = "Last tried \(when)"
        } else {
            inUse.lookedLine = "Checked \(when)"
        }
        if record.answer == .newer, let release = record.release {
            inUse.line = "\(FirmwareText.mark(of: release)) is available."
        } else {
            inUse.line = FirmwareText.answerLine(record.answer, sourceName: source.name, release: record.release)
        }
        inUse.look = Look(title: "Look Again", isOn: canLook)
    }

    private static func whatsNew(_ live: FirmwareInstall, _ record: FirmwareCheckRecord?) -> WhatsNew? {
        guard record?.answer == .newer || record?.answer == .cannotTell else { return nil }
        let notes = FirmwareText.noteLines(record?.release?.notes ?? "", sourceID: live.sourceID ?? "")
            .filter { !$0.text.isEmpty }
        return notes.isEmpty ? nil : WhatsNew(notes: notes, caption: FirmwareSheetText.onlyTheNewestNotes)
    }

    /// Beside the keys under the firmware's name.
    private static func whyOff(_ facts: FirmwarePageFacts) -> WhyNot? {
        // Both are said on top of the page.
        guard facts.holdLine == nil, facts.isMatchedByUUID else { return nil }
        guard facts.isIPod else { return WhyNot(text: FirmwareText.neverChanged, key: nil) }
        return WhyNot(text: "Off until you have tried one thing with this iPod.", key: showTry(facts))
    }

    // MARK: How a build is named

    private static func mainKey(_ facts: FirmwarePageFacts) -> Key? {
        guard let main = facts.actions?.main else { return nil }
        guard case .switchTo = main.action, let release = facts.record?.release else { return key(main, facts) }
        return key(main, facts, title: "Switch to \(FirmwareText.name(of: release))…")
    }

    private static func goBack(_ facts: FirmwarePageFacts) -> Key? {
        guard let button = facts.actions?.goBack, case .goBack(let folder) = button.action else { return nil }
        let previous = facts.installs.first { $0.folderName == folder && $0.firmware.build?.buildDate != nil }
        return key(button, facts, title: previous.map { "Go Back to \(FirmwareText.name(of: $0))…" })
    }

    // MARK: The others and the copies

    static func others(_ facts: FirmwarePageFacts, _ timeZone: TimeZone) -> [Other] {
        guard facts.isConnected else {
            let seen = facts.lastSeen.connected?.value
            return (seen?.otherFirmwares ?? []).enumerated().map { index, name in
                Other(id: "\(index)", name: name, mark: nil, size: nil,
                      isDamaged: seen?.damagedFirmwares.contains(index) == true, keys: [])
            }
        }
        let marks = FirmwareText.marks(facts.installs, copies: facts.copies, timeZone: timeZone)
        return facts.installs.filter { !$0.isLive }.map { install in
            Other(id: install.folderName, name: FirmwareText.name(of: install), mark: marks[install.folderName],
                  size: facts.sizes[install.folderName].map(size), isDamaged: !install.hasImage,
                  keys: (facts.actions?.parked[install.folderName] ?? []).compactMap { key($0, facts) })
        }
    }

    static func copies(_ facts: FirmwarePageFacts, _ timeZone: TimeZone) -> Copies? {
        guard !facts.copies.isEmpty else { return nil }
        return Copies(line: FirmwareSheetText.copiesLine(facts.copies),
                      rows: facts.copies.map {
                          .init(id: $0.folder, name: FirmwareText.name(of: $0),
                                line: FirmwareSheetText.copyLine($0, timeZone: timeZone))
                      },
                      putBack: key(facts.actions?.putBackACopy, facts))
    }

    static func noCopiesLine(_ facts: FirmwarePageFacts, _ state: State, canChange: Bool) -> String {
        switch state {
        case .none: return "There is no firmware to copy on this \(facts.noun)."
        case .notStarted where !canChange, .ready where !canChange:
            return "CrateDigger does not change the firmware of this \(facts.noun) model yet."
        default: return "No copies yet."
        }
    }
}
