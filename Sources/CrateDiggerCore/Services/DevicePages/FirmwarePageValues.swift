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
        /// `.firmware`, `.chooseRoot` or `.showFirmwareTry`.
        public let action: DeviceCard.Action
        public let isOn: Bool
    }

    /// Why a key is off, and what leads on, when a key does.
    public struct WhyNot: Equatable, Sendable {
        public let text: String
        public let key: Key?
    }

    /// One line on top of the page, with the key that sees to it.
    public struct Message: Equatable, Sendable {
        public enum Lead: Equatable, Sendable {
            case key(Key)
            /// To a page in the browser.
            case page(Link)
            case look(Look)
            case eject(isOn: Bool)
        }

        public let text: String
        public let lead: Lead?

        public var key: Key? {
            if case .key(let key)? = lead { return key }
            return nil
        }
    }

    /// Look Again, which is `checkFirmware`.
    public struct Look: Equatable, Sendable {
        public let title: String
        public let isOn: Bool
    }

    public let state: State
    public let isIPod: Bool
    /// Firmware work has the device to itself.
    public let isHeld: Bool
    /// CrateDigger adds and switches firmwares on this model.
    public let canChange: Bool
    /// The hold line first, then what is the matter.
    public let messages: [Message]
    public let inUse: InUse?
    /// "In use", or what is true of the firmware in its place instead.
    public let inUseWord: String
    /// It can be said to run.
    public let isRunning: Bool
    public let othersTitle: String
    public let others: [Other]
    /// In the order of `FirmwareGuide.entries`.
    public let guide: [GuideRow]
    /// Beside the heading over `toTry`.
    public let toTryNote: String?
    /// To all firmwares there are. nil for a player that is not an iPod.
    public let more: Link?
    /// nil for a player that is not an iPod, and one that was never seen.
    public let firstTry: Try?
    /// nil without any.
    public let copies: Copies?
    /// What Kept safe says while there is no copy.
    public let noCopiesLine: String

    public init(_ facts: FirmwarePageFacts, now: Date = Date(), timeZone: TimeZone = .current) {
        let days = FirmwarePageDays(now: now, timeZone: timeZone)
        state = Self.state(facts)
        isIPod = facts.isIPod
        isHeld = facts.holdLine != nil
        canChange = Self.canChange(facts, state)
        messages = Self.messages(facts, state, days)
        let firstTry = Self.firstTry(facts, state)
        self.firstTry = firstTry
        var inUse = Self.inUse(facts, state, days)
        // The card of the try is right under it.
        if firstTry?.isShown == true { inUse?.whyNot = nil }
        self.inUse = inUse
        inUseWord = Self.inUseWord(state)
        isRunning = state == .ready
        othersTitle = state == .inFirstTry ? "On this \(facts.noun), put away for now" : "Also on this \(facts.noun)"
        others = Self.others(facts, timeZone)
        guide = Self.guide(facts)
        toTryNote = Self.toTryNote(facts, state, canChange: canChange)
        more = facts.isIPod ? Link(title: "More on Quitanda", page: Quitanda.shelf) : nil
        copies = Self.copies(facts, timeZone)
        noCopiesLine = Self.noCopiesLine(facts, state, canChange: canChange)
    }

    /// Off while firmware work holds the iPod, whatever else is decided.
    static func key(_ button: FirmwareActions.Button?, _ facts: FirmwarePageFacts, title: String? = nil) -> Key? {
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
        if actions.isInFirstTry { return .inFirstTry }
        if facts.live == nil { return .none }
        return facts.notes.contains { $0.kind == .notBooted } ? .notStarted : .ready
    }

    /// Nothing is promised for a model CrateDigger does nothing for, nor for a
    /// player that is no iPod: it has no try to pass.
    private static func canChange(_ facts: FirmwarePageFacts, _ state: State) -> Bool {
        guard facts.isIPod || state == .cutOff || facts.passed.contains(FirmwareActions.m16aCheck) else { return false }
        switch state {
        case .cutOff, .inFirstTry: return true
        case .looking, .couldNotLook, .none, .neverSeen: return false
        case .notStarted, .ready:
            return facts.actions.map { $0.tryAnother != nil || $0.goBack != nil || !$0.parked.isEmpty } ?? false
        case .unplugged:
            let seen = facts.lastSeen.connected?.value
            let models = FirmwareCatalogue.sources.flatMap(\.assetNames.keys)
                .map { RockboxBuildInfo(target: $0, version: nil).modelName }
            return seen?.firmwareName != nil && seen?.model.map(models.contains) == true
        }
    }

    // MARK: On top of the page

    /// While firmware work has the iPod: why everything is off, and until when.
    public static func holdLine(isSilent: Bool, isRestarting: Bool) -> String {
        if isRestarting {
            return "CrateDigger is working on the firmware. Go on with the steps in the firmware window."
        }
        return isSilent
            ? "The iPod stopped answering. Unplug it, hold Menu + Select until the logo shows, then connect it again."
            : "CrateDigger is working on the firmware. Keep the iPod plugged in until it is done."
    }

    private static func messages(_ facts: FirmwarePageFacts, _ state: State, _ days: FirmwarePageDays) -> [Message] {
        func plain(_ text: String) -> Message { Message(text: text, lead: nil) }
        let hold = facts.holdLine.map(plain)
        let isFree = hold == nil
        var messages: [Message] = []
        switch state {
        case .neverSeen:
            messages.append(plain("Connect your \(facts.noun) to see its firmware."))
        case .unplugged:
            let seen = facts.lastSeen.connected
            messages.append(plain("Your \(facts.noun) is not connected."
                                  + (seen.map { " Last seen \(days.day($0.at))." } ?? "")))
            if seen?.value.hasUnfinishedFirmware == true {
                messages.append(plain("Its firmware was not finished then. Connect it to see what is left to do."))
            }
        case .looking:
            // Firmware work has the iPod to itself, so nobody is looking.
            if isFree { messages.append(plain("CrateDigger is still looking at your \(facts.noun).")) }
        case .couldNotLook:
            messages += [facts.actions?.caption].compactMap { $0 }.map(plain)
        case .none:
            messages.append(noFirmware(facts))
            if !facts.isMatchedByUUID, facts.actions?.putBackACopy != nil { messages.append(byName(facts)) }
        case .cutOff:
            messages.append(cutOff(facts))
        case .inFirstTry:
            // On an iPod the card of the try says it all.
            if !facts.isIPod {
                messages.append(Message(text: [facts.actions?.emptyLine, facts.actions?.caption].compactMap { $0 }
                                            .joined(separator: " "), lead: .look(lookAgain(facts))))
            }
        case .notStarted, .ready:
            if state == .notStarted {
                messages.append(Message(text: "PodBox has not started on this \(facts.noun) yet. Eject the \(facts.noun) and "
                                            + "let it start once.", lead: .eject(isOn: isFree)))
            }
            if !facts.isMatchedByUUID, facts.actions?.caption != nil { messages.append(byName(facts)) }
        }
        let notes = facts.isConnected ? facts.notes : facts.lastSeen.connected?.value.notes ?? []
        messages += notes.filter {
            DeviceNotePlaces.pages($0.kind).contains(.firmware) && !(state == .notStarted && $0.kind == .notBooted)
        }.map { plain($0.text) }
        if facts.isConnected, facts.situation?.hasRootImage == true { messages.append(plain(FirmwareText.rootImageNote)) }
        return [hold].compactMap { $0 } + messages
    }

    private static func noFirmware(_ facts: FirmwarePageFacts) -> Message {
        guard facts.isIPod else {
            return Message(text: "There is no Rockbox or PodBox on this device.", lead: nil)
        }
        return Message(text: "This iPod runs Apple's own software. The first firmware is put on by hand.",
                       lead: .page(Link(title: "Get Started on Quitanda", page: Quitanda.start)))
    }

    private static func cutOff(_ facts: FirmwarePageFacts) -> Message {
        let what: String
        if facts.live != nil {
            what = "A change of the firmware stopped halfway. This \(facts.noun) still starts the one it had."
        } else if facts.situation?.hasDamagedLive == true {
            what = "The firmware on this \(facts.noun) is not complete, so it may not start."
        } else {
            what = "A change of the firmware stopped halfway, so this \(facts.noun) may not start."
        }
        let text = what + " Putting that right does not touch your music."
        guard facts.isMatchedByUUID, let key = key(facts.actions?.finish, facts) else {
            return Message(text: text + " CrateDigger knows this \(facts.noun) only by its name. Choose where it is to see "
                               + "what is left to do.",
                           lead: .key(chooseRoot(facts)))
        }
        return Message(text: text, lead: .key(key))
    }

    static func byName(_ facts: FirmwarePageFacts) -> Message {
        Message(text: "CrateDigger knows this \(facts.noun) only by its name, so its "
                    + "firmware stays as it is. Choose where it is again.", lead: .key(chooseRoot(facts)))
    }

    static func chooseRoot(_ facts: FirmwarePageFacts) -> Key {
        Key(title: "Choose…", action: .chooseRoot, isOn: facts.holdLine == nil)
    }

    static func lookAgain(_ facts: FirmwarePageFacts) -> Look {
        Look(title: "Look Again", isOn: !facts.isChecking && facts.holdLine == nil)
    }

    // MARK: Small words

    static func day(_ iso: String) -> String {
        FirmwareText.day(ofISO: iso).map { FirmwareText.day($0, "d MMM yyyy") } ?? iso
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Days as the owner counts them, seen from now.
struct FirmwarePageDays {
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
}
