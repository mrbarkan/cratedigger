import XCTest
@testable import CrateDiggerCore

/// The three first tries as cards: when each key is on, and why not.
final class DeviceTryCardTests: XCTestCase {
    /// A connected PodBox iPod with something ticked and pictures on.
    private func facts(kind: ExternalDeviceKind = .rockboxIPod, connected: Bool = true, matched: Bool = true,
                       passed: Set<String> = []) -> DeviceOverviewFacts {
        var facts = DeviceOverviewFacts(kind: kind, deviceName: "IPOD", isConnected: connected, isMatchedByUUID: matched)
        facts.takesArtistPictures = connected
        facts.takesPlaylists = connected
        facts.preferences.artistPictures = .artworkFolder
        facts.preferences.keptPlaylists = [KeptPlaylist(kind: .crate, name: "Jazz")]
        facts.preferences.passedChecks = passed
        return facts
    }

    private func card(_ id: DeviceFirstTry, _ facts: DeviceOverviewFacts, tried: Set<DeviceFirstTry> = [],
                      unproven: Set<DeviceFirstTry> = [], artist: String? = nil) -> DeviceTryCard {
        DeviceTryCard(id, facts, tried: tried, unproven: unproven, artist: artist)
    }

    /// What is there already is the owner's own.
    func testWhatTheOwnerPutThereProvesNothing() {
        for id in [DeviceFirstTry.picture, .playlists] {
            let found = card(id, facts(), unproven: [id])
            XCTAssertFalse(found.passed.isOn)
            XCTAssertEqual(found.first?.isOn, true)
            XCTAssertEqual(found.whyNot?.contains(id == .picture ? "your own" : "not written by CrateDigger"), true, found.whyNot ?? "")
            let sent = card(id, facts(), tried: [id], unproven: [id])
            XCTAssertTrue(sent.passed.isOn, "one of CrateDigger's went since")
            XCTAssertNil(sent.whyNot)
            XCTAssertEqual(card(id, facts(connected: false), unproven: [id]).whyNot, "Connect the iPod first.")
        }
    }

    func testTheKeysAndTheirNames() {
        XCTAssertEqual(DeviceFirstTry.allCases.map { card($0, facts()).first?.title },
                       ["Send One Picture", "Write One Playlist", nil])
        XCTAssertEqual(DeviceFirstTry.allCases.map { card($0, facts()).passed.title }, ["It Shows Up", "It Plays", "Works"])
        for id in DeviceFirstTry.allCases {
            let card = card(id, facts())
            XCTAssertEqual(card.passed.action, .passTry(id))
            XCTAssertEqual(card.steps.count, 3)
            XCTAssertNil(card.again)
            XCTAssertFalse(card.isPassed)
        }
        XCTAssertEqual(card(.playlists, facts()).first?.action, .startTry(.playlists))
    }

    func testItWorkedIsOffUntilItWasDone() {
        for id in DeviceFirstTry.allCases {
            let others = Set(DeviceFirstTry.allCases).subtracting([id])
            let before = card(id, facts(), tried: others)
            XCTAssertFalse(before.passed.isOn, "\(id)")
            XCTAssertNotEqual(before.first?.isOn, false)
            XCTAssertEqual(before.whyNot?.hasPrefix(before.passed.title), true, "\(before.whyNot ?? "")")
            let after = card(id, facts(), tried: [id])
            XCTAssertTrue(after.passed.isOn, "\(id)")
            XCTAssertNil(after.whyNot)
            XCTAssertNotEqual(after.first?.isOn, false, "it can be done once more")
        }
    }

    func testBothKeysAreOffWithTheReason() {
        var held = facts()
        held.firmwareHoldLine = "Keep it plugged in."
        // The page says on top that the firmware is being changed.
        let cases = [(facts(connected: false), "Connect the iPod first."), (held, nil),
                     (facts(matched: false), "CrateDigger knows this iPod only by its name. Choose its disk first.")]
        for (facts, reason) in cases {
            for id in DeviceFirstTry.allCases {
                let card = card(id, facts, tried: [id])
                XCTAssertNotEqual(card.first?.isOn, true)
                XCTAssertFalse(card.passed.isOn)
                XCTAssertEqual(card.whyNot, reason)
            }
        }
        XCTAssertEqual(card(.removal, facts(kind: .sdCard, connected: false)).whyNot, "Connect the device first.")
    }

    func testAFirstKeyThatCannotWorkSaysWhy() {
        var off = facts()
        off.preferences.artistPictures = .off
        var picture = card(.picture, off)
        XCTAssertEqual(picture.first?.isOn, false)
        XCTAssertEqual(picture.whyNot, "Artist pictures are off. Choose where they go first.")
        picture = card(.picture, off, tried: [.picture])
        XCTAssertTrue(picture.passed.isOn, "it was sent before they were turned off")
        XCTAssertEqual(picture.whyNot, "Artist pictures are off. Choose where they go first.", "the first key is still off")

        var noCatalog = facts()
        noCatalog.takesPlaylists = false
        XCTAssertEqual(card(.playlists, noCatalog).first?.isOn, false)
        XCTAssertEqual(card(.playlists, noCatalog).whyNot, "Play one song on the iPod, then connect it again. "
                       + "CrateDigger can write playlists after that.")

        var artistsOnly = facts()
        artistsOnly.preferences.keptPlaylists = []
        artistsOnly.preferences.keptArtists = ["Air"]
        XCTAssertEqual(card(.playlists, artistsOnly).first?.isOn, false)
        XCTAssertEqual(card(.playlists, artistsOnly).whyNot,
                       "Tick a playlist or a crate first. Artists are not written as playlists.")
        XCTAssertEqual(card(.playlists, artistsOnly, tried: [.playlists]).first?.isOn, true,
                       "it also takes away the one that was written, once that is unticked")
    }

    func testNoneIsStartedWhileAJobRuns() {
        var busy = facts()
        busy.job = .sync(of: nil, .starting)
        for id in [DeviceFirstTry.picture, .playlists] {
            XCTAssertEqual(card(id, busy).first?.isOn, false)
            XCTAssertNil(card(id, busy).whyNot, "the page says it once, on top")
            XCTAssertEqual(card(id, busy, tried: [id]).passed.isOn, true)
            XCTAssertNil(card(id, busy, tried: [id]).whyNot)
        }
        XCTAssertEqual(card(.removal, busy).whyNot, "Works can be pressed once a Sync has removed something from this iPod.")
        busy.job = .rip
        XCTAssertEqual(card(.picture, busy).whyNot, "Wait until the job in the bar below is done.")
    }

    func testAPassedOneCanBeTakenBack() {
        for id in DeviceFirstTry.allCases {
            let passed = card(id, facts(passed: [id.check]))
            XCTAssertTrue(passed.isPassed)
            XCTAssertFalse(passed.passed.isOn)
            XCTAssertEqual(passed.again, DevicePageKey(title: "Check Again", action: .tryAgain(id), isOn: true))
            XCTAssertNil(passed.whyNot)
            XCTAssertTrue(card(id, facts(connected: false, passed: [id.check])).isPassed, "also while it is away")
            var held = facts(passed: [id.check])
            held.firmwareHoldLine = "Wait."
            XCTAssertEqual(card(id, held).again?.isOn, false)
        }
    }

    func testAPassedOneSaysWhatWorks() {
        XCTAssertEqual(DeviceFirstTry.allCases.map { card($0, facts(passed: [$0.check])).title },
                       ["Artist pictures: tried and working", "Playlists: tried and working", "Removing music: tried and working"])
        XCTAssertEqual(DeviceFirstTry.allCases.map { card($0, facts(passed: [$0.check])).againSpoken },
                       ["Check pictures again", "Check playlists again", "Check removing again"])
    }

    func testCheckAgainAsksAndSaysWhatWaits() {
        for id in DeviceFirstTry.allCases {
            let card = card(id, facts(passed: [id.check]))
            XCTAssertEqual(card.againQuestion.title, card.againSpoken + "?")
            XCTAssertTrue(card.againQuestion.message.contains("until you press \(card.passed.title) again"), card.againQuestion.message)
            XCTAssertEqual(card.againQuestion.key, "Check Again")
        }
        var syncing = facts(passed: ["M7"])
        syncing.job = .sync(of: nil, .starting)
        XCTAssertEqual(card(.playlists, syncing).again?.isOn, false, "the Sync goes by it")
        syncing.job = .sync(of: "OTHER", .starting)
        XCTAssertEqual(card(.playlists, syncing).again?.isOn, true)
    }

    func testWithTheLibraryAwayNoPlaylistIsWritten() {
        let playlists = DeviceTryCard(.playlists, facts(), tried: [], isLibraryConnected: false)
        XCTAssertEqual(playlists.first?.isOn, false)
        XCTAssertEqual(playlists.whyNot, "Connect the drive with your library first.")
        XCTAssertEqual(DeviceTryCard(.picture, facts(), tried: [], isLibraryConnected: false).first?.isOn, true, "pictures are on this Mac")
    }

    /// Known by its name it may not be the one it was passed on.
    func testKnownByNameNothingIsPassed() {
        let card = card(.picture, facts(matched: false, passed: ["M5"]))
        XCTAssertFalse(card.isPassed)
        XCTAssertNil(card.again)
    }

    func testTheStepsNameTheArtistOnceKnown() {
        let named = card(.picture, facts(), artist: "Nina Simone").steps
        XCTAssertEqual(named[0].text, "CrateDigger sends the picture of Nina Simone.")
        XCTAssertEqual(named[1].menuPath, PodBoxNextSteps.artCacheMenuPath)
        XCTAssertEqual(named[2].text, "Open Nina Simone on the iPod. Is the picture there?")
        XCTAssertEqual(card(.picture, facts()).steps[0].text, "CrateDigger sends the picture of one artist.")
        let question = DeviceTryCard.sendQuestion(artist: "Nina Simone", deviceName: "IPOD")
        XCTAssertEqual(question.title, "Send the picture of Nina Simone to IPOD?")
    }

    func testTheWordsArePlain() {
        for kind in [ExternalDeviceKind.rockboxIPod, .sdCard] {
            for id in DeviceFirstTry.allCases {
                let card = card(id, facts(kind: kind))
                let words = ([card.title, card.text, card.whyNot ?? ""] + card.steps.map(\.text)).joined(separator: " ")
                XCTAssertFalse(words.contains(id.check))
                XCTAssertFalse(words.contains("Preferences"))
                if kind == .sdCard { XCTAssertFalse(words.contains("iPod"), words) }
            }
        }
    }
}
