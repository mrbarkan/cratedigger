import Foundation

/// The first try before CrateDigger changes the firmware.
extension FirmwarePageValues {
    public struct Try: Equatable, Sendable {
        public enum Stage: Equatable, Sendable {
            case notOpened
            /// The steps are on the page, and the folder is in its place.
            case opened
            case folderAway
            /// CrateDigger saw it away before.
            case folderBack
        }

        public let stage: Stage
        public let title, text: String
        /// What to do now, with its number.
        public let steps: [String]
        /// The others, for who wants to read them again.
        public let otherSteps: [String]
        /// "Steps 1 to 4".
        public let otherStepsTitle: String
        /// Copy the steps, before the first of them.
        public let copyLine: String?
        public let isPassed: Bool
        /// It has a place on the page: it holds a key back, or it is under way.
        public let isShown: Bool
        /// Check Again is on.
        public let canTakeBack: Bool
        /// It Came Back is on: ask `question`, and pass it only on a yes.
        public let canPass: Bool
        /// Show Me How is on.
        public let canShow: Bool
        /// While the folder is away, so that putting it back is noticed.
        public let look: Look?
        /// Why it cannot be passed.
        public let whyNot: WhyNot?

        /// Everything for the clipboard.
        public var copyText: String { ([copyLine].compactMap { $0 } + steps).joined(separator: "\n\n") }

        public static let showKey = "Show Me How"
        public static let passKey = "It Came Back"
        public static let againKey = "Check Again"
        public static let againHint = "Shows the steps again. CrateDigger changes no firmware until you have done them."
        public static let question = "Did the iPod show up on your Mac while its firmware folder was away, and does it "
            + "start as before now?"
    }

    /// The key that leads to the steps, for a place where something waits for them.
    static func showTry(_ facts: FirmwarePageFacts) -> Key {
        let isBegun = facts.hasOpenedTry || facts.hasSeenAway || facts.actions?.isInFirstTry == true
        return Key(title: isBegun ? "Show the Steps" : Try.showKey, action: .showFirmwareTry, isOn: facts.holdLine == nil)
    }

    static func firstTry(_ facts: FirmwarePageFacts, _ state: State) -> Try? {
        guard facts.isIPod, state != .neverSeen else { return nil }
        let isPassed = isTryPassed(facts), isFree = facts.holdLine == nil
        let isShown = isTryShown(facts, state)
        let stage: Try.Stage = state == .inFirstTry ? .folderAway
            : facts.hasSeenAway ? .folderBack : facts.hasOpenedTry ? .opened : .notOpened
        let canStart = facts.isConnected && isFree && facts.isMatchedByUUID
        let words = words(stage, isPassed: isPassed)
        // They name the place it is mounted at, so only for an iPod that is there
        // and that nothing else has.
        let all = isShown && isFree && stage != .notOpened ? facts.volume.map {
            FirmwareSheetText.checkSteps(volume: $0, deviceName: facts.deviceName, passKey: Try.passKey)
        } ?? [] : []
        let steps = Array(all.dropFirst())
        // Step 5 puts the folder back, step 6 starts it once more.
        let done = stage == .folderAway ? 4 : stage == .folderBack ? 5 : 0
        return Try(stage: stage, title: words.title, text: words.text, steps: Array(steps.dropFirst(done)),
                   otherSteps: Array(steps.prefix(done)), otherStepsTitle: "Steps 1 to \(done)",
                   copyLine: done == 0 ? all.first : nil, isPassed: isPassed, isShown: isShown,
                   canTakeBack: isPassed && isFree && state != .inFirstTry,
                   canPass: canStart && !isPassed && facts.live != nil && (stage == .opened || stage == .folderBack),
                   canShow: canStart, look: stage == .folderAway ? lookAgain(facts) : nil,
                   whyNot: stage == .folderAway && !facts.isMatchedByUUID
                       ? WhyNot(text: "CrateDigger knows this iPod only by its name. Once the folder is back, choose where it is "
                                   + "to finish the check.", key: chooseRoot(facts)) : nil)
    }

    private static func words(_ stage: Try.Stage, isPassed: Bool) -> (title: String, text: String) {
        switch stage {
        case .notOpened, .opened:
            return ("Try it once first",
                    "Before CrateDigger changes the firmware, check that this iPod still connects to your Mac without its "
                        + "firmware folder. If a change ever stops halfway, CrateDigger can only help an iPod that connects.")
        case .folderAway where isPassed:
            return ("Now put the firmware folder back", "Your iPod is connected without it. Step 5 puts it back. Then press Look Again.")
        case .folderAway:
            // It cannot be told from one that was not restarted yet.
            return ("Your iPod is here without its firmware folder. Now put it back",
                    "Go on with step 5, then press Look Again. If you have not restarted the iPod since step 2, do steps 3 and 4 first.")
        case .folderBack:
            return ("The firmware folder is back. One step is left",
                    "Then say whether the iPod came back while the folder was away.")
        }
    }

    /// Known by name alone, it may not be the one it was passed on.
    private static func isTryPassed(_ facts: FirmwarePageFacts) -> Bool {
        facts.passed.contains(FirmwareActions.m16aCheck) && (!facts.isConnected || facts.isMatchedByUUID)
    }

    /// Only while it holds a key back. When its folder is away the steps stay,
    /// also once it is passed or for an iPod known by its name: they say how to
    /// put the folder back.
    private static func isTryShown(_ facts: FirmwarePageFacts, _ state: State) -> Bool {
        guard facts.isIPod, facts.isConnected else { return false }
        if state == .inFirstTry { return true }
        return facts.isMatchedByUUID && !isTryPassed(facts) && facts.live != nil && facts.actions?.finish == nil
            && facts.actions?.caption != nil
    }
}
