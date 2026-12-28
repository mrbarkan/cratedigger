import Foundation

/// A first try on the page it is about: what waits for it, the steps, and the
/// owner's word that it worked.
public struct DeviceTryCard: Identifiable, Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public let text: String
        /// Where on the iPod.
        public let menuPath: String?
    }

    public let id: DeviceFirstTry
    public let title: String
    public let text: String
    public let steps: [Step]
    /// Send One Picture or Write One Playlist. nil for the removal, which a Sync does.
    public let first: DevicePageKey?
    /// It Shows Up, It Plays or Works.
    public let passed: DevicePageKey
    /// Why `first` is off or, while that is on, why `passed` is. nil too when
    /// the page says it on top.
    public let whyNot: String?
    public let isPassed: Bool
    /// Check Again. nil until it is passed.
    public let again: DevicePageKey?
    /// `again`, for VoiceOver.
    public let againSpoken: String
    /// `again` asks this first.
    public let againQuestion: DevicePageQuestion

    /// `tried`: `DeviceFirstTry.done` of the disk that is connected now.
    /// `unproven`: `DeviceTriesUnproven.tries` of it. `artist`: whose picture
    /// goes first, or went.
    public init(_ id: DeviceFirstTry, _ facts: DeviceOverviewFacts, tried: Set<DeviceFirstTry>,
                unproven: Set<DeviceFirstTry> = [], artist: String? = nil, isLibraryConnected: Bool = true) {
        self.id = id
        let noun = facts.noun, words = Words(id, noun: noun, artist: artist)
        // Known by its name it may be another one than it was passed on.
        isPassed = facts.preferences.passedChecks.contains(id.check) && (!facts.isConnected || facts.isMatchedByUUID)
        title = isPassed ? "\(id.subject): tried and working" : words.title
        text = isPassed ? words.passedText : words.text
        steps = words.steps

        let cannotStart = facts.whyNotNow
            ?? (id == .playlists && !isLibraryConnected ? MusicPageValues.libraryAway : nil)
            ?? (words.firstKey == nil ? nil : facts.whyBusy)
            ?? Self.whyNotStart(id, facts, wasDone: tried.contains(id))
        first = words.firstKey.map { DevicePageKey(title: $0, action: .startTry(id), isOn: cannotStart == nil) }
        passed = DevicePageKey(title: words.passKey, action: .passTry(id),
                               isOn: !isPassed && facts.whyNotNow == nil && tried.contains(id))
        if isPassed || (passed.isOn && first?.isOn != false) {
            whyNot = nil
        } else {
            whyNot = facts.besideKey(cannotStart ?? (unproven.contains(id) ? words.unproven : nil)
                ?? "\(words.passKey) can be pressed once \(words.whenDone).")
        }
        // A Sync that runs goes by it.
        again = isPassed ? DevicePageKey(title: "Check Again", action: .tryAgain(id),
                                         isOn: facts.firmwareHoldLine == nil && !facts.isSyncing) : nil
        againSpoken = words.again
        againQuestion = DevicePageQuestion(title: words.again + "?", message: words.whatWaits, key: "Check Again")
    }

    /// What keeps this one from being started, where nothing else does.
    private static func whyNotStart(_ id: DeviceFirstTry, _ facts: DeviceOverviewFacts, wasDone: Bool) -> String? {
        switch id {
        case .picture:
            return facts.preferences.artistPictures == .off ? "Artist pictures are off. Choose where they go first." : nil
        case .playlists:
            guard facts.takesPlaylists else { return playFirst }
            // Done before, the key also takes away the one of a list that is unticked now.
            return facts.preferences.keptPlaylists.isEmpty && !wasDone
                ? "Tick a playlist or a crate first. Artists are not written as playlists." : nil
        case .removal:
            return nil
        }
    }

    /// PodBox makes the list CrateDigger goes by with the first song it plays.
    static let playFirst = "Play one song on the iPod, then connect it again. CrateDigger can write playlists after that."

    /// Asked before Send One Picture. The key is `sendKey`.
    public static func sendQuestion(artist: String, deviceName: String) -> (title: String, message: String) {
        ("Send the picture of \(artist) to \(deviceName)?",
         "It goes where PodBox looks for it. A picture that is already on the iPod is never covered.")
    }

    public static let sendKey = "Send One Picture"

    /// Why Send One Picture sent nothing, and what to do.
    public static func nothingSent(_ plan: ArtistPicturePlan, deviceName: String) -> (title: String, message: String) {
        if let refusal = plan.refusal { return ("No picture was sent", refusal) }
        if let there = plan.sent.first {
            return ("The picture is there already", "CrateDigger sent the picture of \(there) before, and there is no new one to send. "
                + "Open \(there) on the iPod. If the picture is there, press It Shows Up.")
        }
        func why(_ artists: [String], _ sentence: (String) -> String) -> String? {
            guard let first = artists.first else { return nil }
            return sentence(artists.count == 1 ? first : "\(first) and \((artists.count - 1).formatted()) more")
        }
        let causes = [
            why(plan.alreadyHasPicture) {
                "\(deviceName) already shows a picture of your own for \($0). It stays, and says nothing about "
                    + "the ones CrateDigger sends. This needs an artist who has no picture there yet."
            },
            why(plan.unprepared) {
                "The picture of \($0) could not be made ready for the iPod. Press Open Pictures… and choose another one."
            },
            why(plan.overBudget) { "\(deviceName) has no room for more artist pictures, so there is none for \($0)." },
            why(plan.unnameable) { "The iPod cannot find a picture by the name of \($0), so none is sent." },
            why(plan.foreign) {
                "The picture of \($0) was changed on the iPod after CrateDigger sent it. It is your own now and stays."
            },
            why(plan.uncertain) {
                "CrateDigger cannot tell which picture the iPod shows for \($0), so it sends none that could hide one of yours."
            },
            why(plan.noPictureYet.filter { !plan.unprepared.contains($0) }) {
                "CrateDigger has no picture yet for \($0). Press Open Pictures… to find or choose one."
            },
        ].compactMap { $0 }
        return ("No picture was sent", causes.isEmpty ? "There is no artist on \(deviceName) to send one for."
            : causes.joined(separator: " "))
    }

    private struct Words {
        let title, text, passedText: String
        let steps: [Step]
        let firstKey: String?
        let passKey, whenDone: String
        /// Why what is there already says nothing.
        let unproven: String?
        /// Check Again for VoiceOver, and what waits once it is pressed.
        let again, whatWaits: String

        init(_ id: DeviceFirstTry, noun: String, artist: String?) {
            func step(_ text: String, _ menuPath: String? = nil) -> Step { Step(text: text, menuPath: menuPath) }
            switch id {
            case .picture:
                title = "Try one picture first"
                text = "The others wait until you say it shows up."
                passedText = "It showed up, so new pictures go with each transfer and Sync."
                steps = [
                    step("CrateDigger sends the picture of \(artist ?? "one artist")."),
                    step("Eject the \(noun). Let it draw its pictures again: on the \(noun), choose:", PodBoxNextSteps.artCacheMenuPath),
                    step("Open \(artist ?? "that artist") on the \(noun). Is the picture there?"),
                ]
                firstKey = DeviceTryCard.sendKey
                passKey = "It Shows Up"
                whenDone = "a picture was sent to this \(noun)"
                unproven = "The pictures on this \(noun) are your own, so they say nothing about the ones CrateDigger sends. "
                    + "Find a picture for an artist who has none there yet, then send that one."
                again = "Check pictures again"
                whatWaits = "New artist pictures then wait until you press It Shows Up again. Those on the \(noun) stay."
            case .playlists:
                title = "Try one playlist first"
                text = "The others wait until you say it plays."
                passedText = "It played, so your ticked lists are brought up to date after each transfer and Sync."
                steps = [
                    step("CrateDigger writes one of your ticked lists to the \(noun)."),
                    step("Eject the \(noun). Open Playlists on it and play the list."),
                    step("Do the right songs play, in the right order?"),
                ]
                firstKey = "Write One Playlist"
                passKey = "It Plays"
                whenDone = "a playlist was written to this \(noun)"
                unproven = DevicePlaylistPlanner.ownersOnlyFooter
                again = "Check playlists again"
                whatWaits = "Your ticked lists then wait until you press It Plays again. The playlists on the \(noun) stay as they are."
            case .removal:
                title = "Try removing one album first"
                text = "A Sync removes one album at most until you say it works."
                passedText = "It worked, so a Sync removes all that is no longer ticked, after it shows you the list and asks."
                steps = [
                    step("Untick something small that a Sync copied, or take one album out of a ticked crate."),
                    step("Press Sync. It shows what goes and asks first."),
                    step("Eject the \(noun) and look. Is only that album gone, and does the rest still play?"),
                ]
                firstKey = nil
                passKey = "Works"
                whenDone = "a Sync has removed something from this \(noun)"
                unproven = nil
                again = "Check removing again"
                whatWaits = "A Sync then removes one album at most until you press Works again."
            }
        }
    }
}
