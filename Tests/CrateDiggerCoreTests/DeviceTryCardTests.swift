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
        let cases = [(facts(connected: false), "Connect the iPod first."), (held, "Keep it plugged in."),
                     (facts(matched: false), "CrateDigger knows this iPod only by its name. Choose where it is again first.")]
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
        XCTAssertEqual(card(.playlists, noCatalog).whyNot, DevicePlaylistPlanner.noCatalog)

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
        XCTAssertEqual(busy.whyBusy, "Wait until the Sync is done.")
        for id in [DeviceFirstTry.picture, .playlists] {
            XCTAssertEqual(card(id, busy).first?.isOn, false)
            XCTAssertEqual(card(id, busy).whyNot, busy.whyBusy)
            XCTAssertEqual(card(id, busy, tried: [id]).passed.isOn, true)
            XCTAssertEqual(card(id, busy, tried: [id]).whyNot, busy.whyBusy)
        }
        XCTAssertEqual(card(.removal, busy).whyNot, "Works can be pressed once a Sync has removed something from this iPod.")
        busy.job = .rip
        XCTAssertEqual(busy.whyBusy, "Wait until the job in the bar below is done.")
        busy.job = nil
        XCTAssertNil(busy.whyBusy)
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
