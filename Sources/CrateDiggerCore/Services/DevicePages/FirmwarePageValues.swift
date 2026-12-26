import Foundation

/// What the Firmware page shows. Which keys there are and why one is off is
/// decided by `FirmwareActions` and `FirmwareTryList`; here each gets its place.
public struct FirmwarePageValues: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Connected, and its folders were not listed yet.
        case looking
        case couldNotLook
        /// Neither Rockbox nor PodBox is on it.
        case none
        /// PodBox is on it and was never started.
        case notStarted
        /// A change of firmware was cut off.
        case cutOff
        /// The owner took its folder away, as the steps of the try say.
        case inFirstTry
        case ready
        case unplugged
        /// Away, and nothing was ever noted of it.
        case neverSeen
    }

    public struct Key: Equatable, Sendable {
        public let title: String
        /// `.firmware` or `.chooseRoot`.
        public let action: DeviceCard.Action
        public let isOn: Bool
    }

    /// One line on top of the page, with the key that sees to it.
    public struct Message: Equatable, Sendable {
        public let text: String
        public let key: Key?
    }

    public struct InUse: Equatable, Sendable {
        /// "PodBox".
        public let name: String
        /// "of 13 Nov 2026" or "3.0.1".
        public let mark: String?
        public let isDamaged: Bool
        /// The newest there is, or why that is not known. nil while it is away.
        public let line: String?
        /// "Looked today".
        public let lookedLine: String?
        /// nil when there is nowhere to look.
        public let look: Look?
        /// Update, or a switch to that very release when it is on it already.
        public let main: Key?
        /// "Go Back to 13 Nov 2026…".
        public let goBack: Key?
        public let whatsNew: WhatsNew?
        /// What an update does and leaves alone. Empty without one.
        public let promises: [String]
        /// "24.8 MB to download."
        public let downloadLine: String?
        /// Of its maker, from the catalogue.
        public let homepage: URL?
    }

    /// Look Again, which is `checkFirmware`.
    public struct Look: Equatable, Sendable {
        public let title: String
        public let isOn: Bool
    }

    public struct WhatsNew: Equatable, Sendable {
        /// Other people's words: show them verbatim, or a link in them works.
        public let notes: String
        public let caption: String
    }

    /// Another firmware on the device.
    public struct Other: Identifiable, Equatable, Sendable {
        /// Its folder's name; while it is away, its place in the list.
        public let id: String
        public let line: String
        /// What tells it from another of the same name.
        public let mark: String?
        /// nil until it was counted.
        public let size: String?
        public let isDamaged: Bool
        public let keys: [Key]
    }

    /// What the guide says of one firmware for this device; its words are in
    /// `FirmwareGuide`.
    public struct GuideRow: Identifiable, Equatable, Sendable {
        /// `FirmwareGuide.Entry.id`.
        public let id: String
        public let isInUse: Bool
        /// nil until its newest release was read once.
        public let version: Version?
        /// Whether CrateDigger has seen it start on this model. nil when the
        /// model is not known.
        public let triedHere: String?
        /// Try…, Switch To… or Choose a Zip….
        public let key: Key?
        /// Why there is no key, or why it is off.
        public let whyNot: String?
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

    /// The first try before CrateDigger changes the firmware.
    public struct Try: Equatable, Sendable {
        /// What Show Me How shows. Empty while it is not connected.
        public let steps: [String]
        public let isPassed: Bool
        /// It has a place on the page: there is a folder to try it with, or it
        /// is under way.
        public let isShown: Bool
        /// The steps are on the page.
        public let isOpen: Bool
        /// Try Again is on.
        public let canTakeBack: Bool
        /// It Came Back is on, once the steps were opened: ask `question`, and pass it only on a yes.
        public let canPass: Bool
        /// Show Me How is on.
        public let canShow: Bool
        /// Why it is not.
        public let whyNot: String?

        public static let title = "Try it once first"
        public static let text = "Before CrateDigger changes the firmware, check that this iPod still connects to your "
            + "Mac without its firmware folder."
        public static let showKey = "Show Me How"
        public static let passKey = "It Came Back"
        public static let againKey = "Try Again"
        public static let question = "Did the iPod start again and show up here without its firmware folder?"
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

    public let state: State
    /// Firmware work has the device to itself.
    public let isHeld: Bool
    /// The hold line first, then what is the matter.
    public let messages: [Message]
    public let inUse: InUse?
    public let others: [Other]
    /// In the order of `FirmwareGuide.entries`.
    public let guide: [GuideRow]
    /// nil for a player that is not an iPod, and one that was never seen.
    public let firstTry: Try?
    /// nil without any.
    public let copies: Copies?

    public init(_ facts: FirmwarePageFacts, now: Date = Date(), timeZone: TimeZone = .current) {
        let days = FirmwarePageDays(now: now, timeZone: timeZone)
        state = Self.state(facts)
        isHeld = facts.holdLine != nil
        messages = Self.messages(facts, state, days)
        inUse = Self.inUse(facts, days)
        others = Self.others(facts, timeZone)
        guide = Self.guide(facts, state, days)
        firstTry = Self.firstTry(facts, state)
        copies = Self.copies(facts, timeZone)
    }

    /// Off while firmware work holds the iPod, whatever else is decided.
    private static func key(_ button: FirmwareActions.Button?, _ facts: FirmwarePageFacts, title: String? = nil) -> Key? {
        guard facts.isConnected, let button else { return nil }
        return Key(title: title ?? button.title, action: .firmware(button.action),
                   isOn: button.isOn && facts.holdLine == nil)
    }

    // MARK: How it is

    private static func state(_ facts: FirmwarePageFacts) -> State {
        guard facts.isConnected else { return facts.lastSeen.connected == nil ? .neverSeen : .unplugged }
        guard let actions = facts.actions else { return .looking }
        if !actions.wasLookedAt { return .couldNotLook }
        if actions.finish != nil { return .cutOff }
        if facts.situation?.isInFirstTry == true { return .inFirstTry }
        if facts.live == nil { return .none }
        return facts.notes.contains { $0.kind == .notBooted } ? .notStarted : .ready
    }

    private static func messages(_ facts: FirmwarePageFacts, _ state: State, _ days: FirmwarePageDays) -> [Message] {
        func plain(_ text: String) -> Message { Message(text: text, key: nil) }
        var messages = [facts.holdLine].compactMap { $0 }.map(plain)
        switch state {
        case .neverSeen:
            messages.append(plain("Your \(facts.noun) is not connected. Connect it to see this."))
        case .unplugged:
            let seen = facts.lastSeen.connected
            messages.append(plain("Your \(facts.noun) is not connected."
                                  + (seen.map { " Last seen \(days.day($0.at))." } ?? "")))
            if seen?.value.hasUnfinishedFirmware == true {
                messages.append(plain("Its firmware was not finished then. Connect it to see what is left to do."))
            }
        case .looking:
            // Firmware work has the iPod to itself, so nobody is looking.
            if facts.holdLine == nil { messages.append(plain("CrateDigger is still looking at your \(facts.noun).")) }
        case .couldNotLook, .none, .notStarted, .cutOff, .inFirstTry, .ready:
            if let empty = facts.actions?.emptyLine { messages.append(plain(empty)) }
            // The card of the try says it as well.
            if let reason = reason(facts), !isTryShown(facts, state) || state == .inFirstTry { messages.append(reason) }
        }
        let notes = facts.isConnected ? facts.notes : facts.lastSeen.connected?.value.notes ?? []
        messages += notes.filter { DeviceNotePlaces.pages($0.kind).contains(.firmware) }.map { plain($0.text) }
        if facts.isConnected, facts.situation?.hasRootImage == true { messages.append(plain(FirmwareText.rootImageNote)) }
        return messages
    }

    /// `FirmwareActions.caption`, with what can be done about it.
    private static func reason(_ facts: FirmwarePageFacts) -> Message? {
        guard let actions = facts.actions, let caption = actions.caption else { return nil }
        if !actions.wasLookedAt { return Message(text: caption, key: nil) }
        let isFree = facts.holdLine == nil
        guard facts.isMatchedByUUID else {
            // Its own words name a place in Preferences.
            return Message(text: (actions.finish == nil ? "" : "The firmware on this \(facts.noun) is not finished. ")
                               + "CrateDigger knows this \(facts.noun) only by its name, so it does not change its "
                               + "firmware. Choose where it is again.",
                           key: Key(title: "Choose…", action: .chooseRoot, isOn: isFree))
        }
        return Message(text: caption, key: key(actions.finish, facts))
    }

    // MARK: In use

    private static func inUse(_ facts: FirmwarePageFacts, _ days: FirmwarePageDays) -> InUse? {
        guard facts.isConnected else { return lastInUse(facts) }
        guard let live = facts.live else {
            // The iPod cannot start it, so it is no install.
            guard facts.situation?.hasDamagedLive == true, let firmware = facts.firmware else { return nil }
            return named(firmware.flavour == .podBox ? "PodBox" : "Rockbox", mark: nil, isDamaged: true)
        }
        let actions = facts.actions, record = facts.record, source = live.updateSource
        let hasNotes = record?.answer == .newer || record?.answer == .cannotTell
        let notes = hasNotes ? FirmwareText.readableNotes(record?.release?.notes ?? "", sourceID: live.sourceID ?? "") : ""
        let isUpdate = actions?.main?.action == .update
        let isSilent = isSilentFailure(facts)
        let line: String?
        if facts.isChecking {
            line = "Looking for a newer one…"
        } else if let source {
            line = isSilent ? "CrateDigger does not know yet whether there is a newer one."
                : record.map { FirmwareText.answerLine($0.answer, sourceName: source.name, release: $0.release) }
                ?? "CrateDigger has not looked for a newer one yet."
        } else {
            line = FirmwareText.notCheckedLine(live, isIPod: facts.isIPod)
        }
        return InUse(
            name: live.title, mark: mark(of: live), isDamaged: !live.hasImage, line: line,
            lookedLine: source == nil || facts.isChecking || isSilent ? nil : record.map { days.lookedLine($0) },
            look: source.map { _ in
                Look(title: record == nil || isSilent ? "Look Now" : "Look Again",
                     isOn: actions?.wasLookedAt == true && !facts.isChecking && facts.holdLine == nil)
            },
            main: key(actions?.main, facts), goBack: goBack(facts),
            whatsNew: notes.isEmpty ? nil : WhatsNew(notes: notes, caption: FirmwareSheetText.onlyTheNewestNotes),
            promises: isUpdate ? ["Your music, settings, plays and themes come along", "A copy is kept on this Mac first",
                                  "You can go back to the one you have now"] : [],
            downloadLine: isUpdate ? record?.release.map { "\(size(Int64($0.size))) to download." } : nil,
            homepage: live.sourceID.flatMap(FirmwareCatalogue.source(id:))?.homepage)
    }

    /// CrateDigger looked by itself and it failed: nobody waited for that.
    private static func isSilentFailure(_ facts: FirmwarePageFacts) -> Bool {
        guard case .failed? = facts.record?.answer else { return false }
        return !facts.wasLookAskedFor
    }

    private static func lastInUse(_ facts: FirmwarePageFacts) -> InUse? {
        guard let seen = facts.lastSeen.connected?.value, let name = seen.firmwareName else { return nil }
        let day = seen.firmwareBuildDay.flatMap(FirmwareText.day(ofISO:))
        return named(name, mark: day.map { "of " + FirmwareText.day($0, "d MMM yyyy") }, isDamaged: false)
    }

    private static func named(_ name: String, mark: String?, isDamaged: Bool) -> InUse {
        InUse(name: name, mark: mark, isDamaged: isDamaged, line: nil, lookedLine: nil, look: nil, main: nil, goBack: nil,
              whatsNew: nil, promises: [], downloadLine: nil, homepage: nil)
    }

    private static func mark(of install: FirmwareInstall) -> String? {
        FirmwareText.mark(of: install).map { hasDay(install) ? "of \($0)" : $0 }
    }

    private static func hasDay(_ install: FirmwareInstall) -> Bool { install.firmware.build?.buildDate != nil }

    private static func goBack(_ facts: FirmwarePageFacts) -> Key? {
        guard let button = facts.actions?.goBack, case .goBack(let folder) = button.action else { return nil }
        let previous = facts.installs.first { $0.folderName == folder && hasDay($0) }
        return key(button, facts, title: previous.flatMap(FirmwareText.mark(of:)).map { "Go Back to \($0)…" })
    }

    // MARK: The others and the copies

    private static func others(_ facts: FirmwarePageFacts, _ timeZone: TimeZone) -> [Other] {
        guard facts.isConnected else {
            return (facts.lastSeen.connected?.value.otherFirmwares ?? []).enumerated().map { index, name in
                Other(id: "\(index)", line: name, mark: nil, size: nil, isDamaged: false, keys: [])
            }
        }
        let marks = FirmwareText.marks(facts.installs, copies: facts.copies, timeZone: timeZone)
        return facts.installs.filter { !$0.isLive }.map { install in
            Other(id: install.folderName, line: FirmwareText.installLine(install), mark: marks[install.folderName],
                  size: facts.sizes[install.folderName].map(size), isDamaged: !install.hasImage,
                  keys: (facts.actions?.parked[install.folderName] ?? []).compactMap { key($0, facts) })
        }
    }

    private static func copies(_ facts: FirmwarePageFacts, _ timeZone: TimeZone) -> Copies? {
        guard !facts.copies.isEmpty else { return nil }
        return Copies(line: FirmwareSheetText.copiesLine(facts.copies),
                      rows: facts.copies.map {
                          .init(id: $0.folder, name: FirmwareText.name(of: $0),
                                line: FirmwareSheetText.copyLine($0, timeZone: timeZone))
                      },
                      putBack: key(facts.actions?.putBackACopy, facts))
    }

    // MARK: The guide

    private static func guide(_ facts: FirmwarePageFacts, _ state: State, _ days: FirmwarePageDays) -> [GuideRow] {
        let tryAnother = key(facts.actions?.tryAnother, facts)
        let list = facts.live.map {
            FirmwareTryList(live: $0, installs: facts.installs, copies: facts.copies,
                            answers: facts.releases.read.mapValues { .read($0.release) })
        }
        return FirmwareGuide.entries.map { entry in
            let isInUse = isInUse(entry, facts)
            var key: Key?
            if let tryAnother, !isInUse {
                if entry.handWritten != nil {
                    key = Key(title: "Choose a Zip…", action: tryAnother.action, isOn: tryAnother.isOn)
                } else if let row = list?.rows.first(where: { $0.choice == .source(entry.id) }) {
                    if case .switchTo(let folder)? = row.press {
                        key = Self.key(facts.actions?.parked[folder]?.first { $0.action == .switchTo(folder) }, facts)
                    } else {
                        // The window reads its release again, and says what is wrong with it.
                        key = Key(title: "Try \(entry.name)…", action: tryAnother.action, isOn: tryAnother.isOn)
                    }
                }
            }
            return GuideRow(id: entry.id, isInUse: isInUse, version: version(of: entry, facts, days),
                            triedHere: triedHere(entry, facts), key: key,
                            whyNot: isInUse || key?.isOn == true ? nil : whyNot(facts, state))
        }
    }

    private static func isInUse(_ entry: FirmwareGuide.Entry, _ facts: FirmwarePageFacts) -> Bool {
        if facts.isConnected { return facts.live?.sourceID == entry.id }
        // All that was noted is its name, with a version behind it when there was no day.
        guard let name = facts.lastSeen.connected?.value.firmwareName else { return false }
        return name == entry.name || name.hasPrefix(entry.name + " ")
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

    private static func whyNot(_ facts: FirmwarePageFacts, _ state: State) -> String? {
        if let held = facts.holdLine { return held }
        switch state {
        case .unplugged, .neverSeen: return "Connect your \(facts.noun) to try it."
        case .looking: return "CrateDigger is still looking at your \(facts.noun)."
        case .couldNotLook: return facts.actions?.caption
        case .cutOff: return "The firmware on this \(facts.noun) is not finished. See to that first."
        case .inFirstTry: return "Finish the check of this \(facts.noun) first."
        case .none:
            return "CrateDigger adds a firmware beside one that is in place. Its page says how to put the first one on."
        case .notStarted, .ready:
            return facts.actions?.tryAnother == nil
                ? "CrateDigger cannot add another firmware to this \(facts.noun) model yet." : reason(facts)?.text
        }
    }

    // MARK: The try

    private static func firstTry(_ facts: FirmwarePageFacts, _ state: State) -> Try? {
        guard facts.isIPod, state != .neverSeen else { return nil }
        let isPassed = isTryPassed(facts)
        let isUnderWay = state == .inFirstTry
        let whyNot: String?
        if let held = facts.holdLine {
            whyNot = held
        } else if !facts.isConnected {
            whyNot = "Connect your iPod to try it."
        } else if !facts.isMatchedByUUID {
            whyNot = "CrateDigger knows this iPod only by its name. Choose where it is again first."
        } else {
            whyNot = nil
        }
        return Try(steps: facts.isConnected ? facts.volume.map {
                       FirmwareSheetText.checkSteps(volume: $0, deviceName: facts.deviceName, passKey: Try.passKey)
                   } ?? [] : [],
                   isPassed: isPassed, isShown: isTryShown(facts, state), isOpen: facts.hasOpenedTry || isUnderWay,
                   canTakeBack: isPassed && facts.holdLine == nil && !isUnderWay,
                   canPass: whyNot == nil && (facts.hasOpenedTry || isUnderWay) && !isPassed,
                   canShow: whyNot == nil, whyNot: whyNot)
    }

    /// Known by name alone, it may not be the one it was passed on.
    private static func isTryPassed(_ facts: FirmwarePageFacts) -> Bool {
        facts.passed.contains(FirmwareActions.m16aCheck) && (!facts.isConnected || facts.isMatchedByUUID)
    }

    /// Only while it holds a key back. When its folder is away the steps stay,
    /// also once it is passed: they say how to put the folder back.
    private static func isTryShown(_ facts: FirmwarePageFacts, _ state: State) -> Bool {
        guard facts.isIPod, facts.isConnected, facts.isMatchedByUUID else { return false }
        if state == .inFirstTry { return true }
        return !isTryPassed(facts) && facts.live != nil && facts.actions?.finish == nil && facts.actions?.caption != nil
    }

    /// The day the guide's pages were read, "26 Dec 2026".
    public static let guideReadOn = day(FirmwareGuide.readOn)

    private static func day(_ iso: String) -> String {
        FirmwareText.day(ofISO: iso).map { FirmwareText.day($0, "d MMM yyyy") } ?? iso
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Days as the owner counts them, seen from now.
private struct FirmwarePageDays {
    let now: Date
    let timeZone: TimeZone

    func day(_ date: Date) -> String { FirmwareText.day(date, "d MMM yyyy", timeZone: timeZone) }

    /// "today", "yesterday" or "on 24 Dec 2026".
    func when(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
        return yesterday.map { calendar.isDate(date, inSameDayAs: $0) } == true ? "yesterday" : "on \(day(date))"
    }

    func lookedLine(_ record: FirmwareCheckRecord) -> String {
        if case .failed = record.answer { return "Tried \(when(record.checkedAt))" }
        return "Looked \(when(record.checkedAt))"
    }
}
