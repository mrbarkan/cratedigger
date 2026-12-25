import XCTest
@testable import CrateDiggerCore

/// What the sheet of an unfinished iPod offers, best first.
final class FirmwareFinishStepTests: XCTestCase {
    private let ready = ".rockbox-cd-ready"
    private let nov = ".rockbox-cd-podbox-20261113"
    private let dec = ".rockbox-cd-podbox-20261223"

    private func steps(_ found: FirmwareSituation.Found, record: FirmwareRunRecord? = nil, copies: [FirmwareCopy] = [],
                       mayInstall: Bool = true, installs: [FirmwareInstall]? = nil) -> [FirmwareFinishStep] {
        FirmwareFinishStep.steps(
            for: .decide(found, record: record),
            installs: installs ?? (found.hasLive ? [.make()] : [])
                + found.parked.map { .make($0, $0 == nov ? "-261113" : "-261223") },
            copies: copies, mayInstall: mayInstall, deviceName: "IPOD")
    }

    private func assert(_ steps: [FirmwareFinishStep], _ expected: [(String, FirmwareFinishStep.Press?)],
                        line: UInt = #line) {
        XCTAssertEqual(steps.map(\.title), expected.map(\.0), line: line)
        XCTAssertEqual(steps.map(\.press), expected.map(\.1), line: line)
        for step in steps { XCTAssertTrue(step.text.hasSuffix("."), step.text, line: line) }
        XCTAssertEqual(Set(steps.map(\.id)).count, steps.count, line: line)
    }

    func testBesideAFirmwareThatWorks() {
        assert(steps(.init(hasLive: true, hasNew: true)),
               [("Remove the Unfinished One", .run(.removeUnfinished)), ("Start the Update Again…", .open(.update))])
        assert(steps(.init(hasLive: true, hasTrash: true)), [("Finish Removing", .run(.removeUnfinished))])
    }

    /// An update needs a maker to ask, and the check on this iPod.
    func testTheUpdateIsNotOfferedWhereItCannotRun() {
        assert(steps(.init(hasLive: true, hasNew: true), mayInstall: false),
               [("Remove the Unfinished One", .run(.removeUnfinished))])
        assert(steps(.init(hasLive: true, hasNew: true),
                     installs: [.make(".rockbox", "-260811", flavour: .unknownRockbox)]),
               [("Remove the Unfinished One", .run(.removeUnfinished))])
        assert(steps(.init(hasLive: true, hasNew: true, newIsOfCopy: "a"), copies: [.make("a")], mayInstall: false),
               [("Remove the Unfinished One", .run(.removeUnfinished))])
    }

    /// Never as an update of the firmware in use.
    func testAnUnfinishedAddCanBeRemovedOrBegunAnew() {
        let record = FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: Date(), kind: .add, isSwitching: false,
                                       goesLive: ready, livesOnAs: nil)
        let found = steps(.init(hasLive: true, hasNew: true), record: record)
        assert(found, [("Remove the Unfinished One", .run(.removeUnfinished)),
                       ("Add the Other Firmware Again…", .open(.tryAnother))])
        XCTAssertEqual(found[1].text, "From its beginning. What the last run left is removed first.")
        // Where there is no Try Another either.
        for steps in [steps(.init(hasLive: true, hasNew: true), record: record, mayInstall: false),
                      steps(.init(hasLive: true, hasNew: true), record: record, installs: [.make(target: "ipod6g")])] {
            assert(steps, [("Remove the Unfinished One", .run(.removeUnfinished))])
        }
    }

    func testWithoutAFirmwareInPlace() {
        let record = FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: Date(), kind: .update, goesLive: ready,
                                       livesOnAs: nov)
        assert(steps(.init(hasReady: true, parked: [nov]), record: record, copies: [.make("a")], mayInstall: false),
               [("Finish", .run(.switchTo(ready))),
                ("Put Back PodBox of 13 Nov 2026", .run(.switchTo(nov))),
                ("Put Back a Copy…", .open(.putBackACopy))])
        assert(steps(.init(parked: [nov, dec])),
               [("Use PodBox of 13 Nov 2026", .run(.switchTo(nov))),
                ("Use PodBox of 23 Dec 2026", .run(.switchTo(dec))),
                ("No Copy on This Mac", nil)])
    }

    func testTheSwitchThatWasMeantIsNamed() {
        let record = FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: Date(), kind: .switchTo, goesLive: nov,
                                       livesOnAs: dec)
        assert(steps(.init(parked: [nov, dec]), record: record, copies: [.make()]),
               [("Finish the Switch to PodBox of 13 Nov 2026", .run(.switchTo(nov))),
                ("Put Back PodBox of 23 Dec 2026", .run(.switchTo(dec))),
                ("Put Back a Copy…", .open(.putBackACopy))])
    }

    /// Two of one build: each row starts its own, and says which it is.
    func testTwoOfOneBuildAreTwoRows() {
        let two = [nov, nov + "-2"]
        let copy = FirmwareCopy.make("a", parkedAs: nov)
        let found = steps(.init(parked: two), copies: [copy], installs: two.map { .make($0, "-261113") })
        XCTAssertEqual(found.compactMap(\.press).prefix(2), [.run(.switchTo(two[0])), .run(.switchTo(two[1]))])
        XCTAssertEqual(Set(found.map(\.id)).count, found.count, "\(found.map(\.id))")
        XCTAssertEqual(Set(found.map(\.title)).count, found.count, "\(found.map(\.title))")
    }

    // MARK: Putting back a copy

    func testTheSameCopyAgain() {
        assert(steps(.init(hasNew: true, newIsOfCopy: "a"), copies: [.make("a"), .make("b")]),
               [("Go On with PodBox of 13 Nov 2026", .run(.putBack("a"))),
                ("Put Back Another Copy…", .open(.putBackACopy))])
        assert(steps(.init(hasNew: true, newIsOfCopy: "a"), copies: [.make("a")]),
               [("Go On with PodBox of 13 Nov 2026", .run(.putBack("a")))])
        assert(steps(.init(hasLive: true, hasNew: true, newIsOfCopy: "a"), copies: [.make("a")]),
               [("Remove the Unfinished One", .run(.removeUnfinished)),
                ("Put Back PodBox of 13 Nov 2026 Again", .run(.putBack("a")))])
    }

    /// It replaces the firmware in use, so it says what becomes of that one.
    func testPuttingBackBesideAFirmwareSaysWhatStays() {
        let again = steps(.init(hasLive: true, hasNew: true, newIsOfCopy: "a"), copies: [.make("a")]).last
        XCTAssertEqual(again?.press, .run(.putBack("a")))
        XCTAssertTrue(again?.text.contains("What is in use now is copied to this Mac first and stays on the iPod "
                                           + "beside it, with its settings and plays.") == true, again?.text ?? "")
        let on = steps(.init(hasNew: true, newIsOfCopy: "a"), copies: [.make("a")])[0]
        XCTAssertFalse(on.text.contains("in use now"))
    }

    /// The copy that was begun can be of another firmware than the one that was
    /// chosen since. It is on this Mac all the same.
    func testACopyOfAnotherFirmwareIsNotCalledMissing() {
        let found = steps(.init(hasLive: true, hasNew: true, newIsOfCopy: "a"),
                          copies: [.make("a", source: "rockpod", title: "RockPod")])
        assert(found, [("Remove the Unfinished One", .run(.removeUnfinished)),
                       ("Put Back RockPod of 13 Nov 2026 Again", .run(.putBackBeside("a")))])
        XCTAssertTrue(found[1].text.hasSuffix("Then CrateDigger ejects the iPod, and this sheet shows how to restart it for "
                                              + "the switch."), found[1].text)
    }

    /// Nothing on the iPod and nothing on this Mac: there is still a way.
    func testWithNothingToPutBackTheMakersPagesAreOffered() {
        let found = steps(.init(hasDamagedLive: true))
        XCTAssertEqual(found.first?.title, "No Copy on This Mac")
        XCTAssertTrue(found[0].text.contains("Connect it to the Mac that made one"), found[0].text)
        XCTAssertEqual(found.dropFirst().map(\.press), FirmwareCatalogue.sources.map { .openPage($0.homepage) })
        XCTAssertEqual(found.dropFirst().first?.title, "Get PodBox…")
        // With something else to press they would only be in the way.
        XCTAssertFalse(steps(.init(parked: [nov])).contains { $0.title.hasPrefix("Get ") })
    }

    /// Another Mac may have begun, or somebody removed the copy.
    func testACopyThisMacDoesNotHave() {
        let found = steps(.init(hasNew: true, newIsOfCopy: "gone"), copies: [.make("b")])
        assert(found, [("Put Back Another Copy…", .open(.putBackACopy))])
        XCTAssertEqual(found[0].text, "The copy that was being put back is not on this Mac. Use the Mac that began, "
                       + "or choose another copy here.")
        let none = steps(.init(hasNew: true, newIsOfCopy: "gone"))
        assert(Array(none.prefix(1)), [("No Copy on This Mac", nil)])
        XCTAssertEqual(none[0].text, "The copy that was being put back is not on this Mac, nor is any other of this "
                       + "iPod. Connect the iPod to the Mac that began.")
        let beside = steps(.init(hasLive: true, hasNew: true, newIsOfCopy: "gone"), copies: [.make("b")])
        assert(beside, [("Remove the Unfinished One", .run(.removeUnfinished)),
                        ("Put Back Another Copy…", .open(.putBackACopy))])
    }

    func testNothingUnfinishedOffersNothing() {
        XCTAssertEqual(FirmwareFinishStep.steps(for: .calm, installs: [], copies: [], mayInstall: true,
                                                deviceName: "IPOD"), [])
    }
}
