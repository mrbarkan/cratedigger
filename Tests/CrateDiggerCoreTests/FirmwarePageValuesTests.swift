import XCTest
@testable import CrateDiggerCore

/// What the Firmware page shows, in each state a device can be in.
final class FirmwarePageValuesTests: XCTestCase {
    private typealias Values = FirmwarePageValues
    private let nov = ".rockbox-cd-podbox-20261113"
    private let rockPod = ".rockbox-cd-rockpod-5.5"
    private let utc = TimeZone(identifier: "UTC")!
    /// 24 Dec 2026, 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_798_113_600)

    /// A connected iPod, its firmware actions worked out as the app does.
    private func facts(_ installs: [FirmwareInstall] = [.make()], answer: FirmwareUpdateAnswer? = nil,
                       release: FirmwareRelease = FirmwareFixtures.release(), previous: [String] = [],
                       copies: [FirmwareCopy] = [], situation: FirmwareSituation? = .calm,
                       passed: Set<String> = ["M16a"], isMatchedByUUID: Bool = true,
                       isIPod: Bool = true) -> FirmwarePageFacts {
        var facts = FirmwarePageFacts(deviceName: "IPOD", isIPod: isIPod, isConnected: true, isMatchedByUUID: isMatchedByUUID)
        facts.volume = URL(fileURLWithPath: "/Volumes/TEST")
        facts.record = answer.map {
            FirmwareCheckRecord(checkedAt: now, installKey: installs.first?.installKey ?? "", answer: $0, release: release)
        }
        facts.actions = .available(installs: installs, record: facts.record, previous: previous, copies: copies,
                                   situation: situation, passed: passed, isMatchedByUUID: isMatchedByUUID, isIPod: isIPod)
        facts.installs = installs
        facts.firmware = installs.first(where: \.isLive)?.firmware
        facts.situation = situation
        facts.copies = copies
        facts.passed = passed
        return facts
    }

    private func values(_ facts: FirmwarePageFacts) -> Values { Values(facts, now: now, timeZone: utc) }

    private func away(_ connection: DeviceLastSeen.Connection?) -> FirmwarePageFacts {
        var facts = FirmwarePageFacts(deviceName: "IPOD", isIPod: true, isConnected: false, isMatchedByUUID: false)
        facts.lastSeen.connected = connection.map { .init($0, at: now, volumeUUID: "UUID-1") }
        facts.passed = ["M16a"]
        return facts
    }

    private func seen(unfinished: Bool = false, notes: [PodBoxNote] = []) -> DeviceLastSeen.Connection {
        .init(model: "iPod Video", firmwareName: "PodBox", firmwareBuildDay: "2026-12-23",
              otherFirmwares: ["RockPod 5.5"], hasRockboxFolder: true, hasFirmwareCopy: true,
              hasUnfinishedFirmware: unfinished, videoLimit: nil, notes: notes)
    }

    /// Every key on the page.
    private func keys(_ values: Values) -> [Values.Key] {
        values.messages.compactMap(\.key) + [values.inUse?.main, values.inUse?.goBack, values.copies?.putBack].compactMap { $0 }
            + values.others.flatMap(\.keys) + values.guide.compactMap(\.key)
    }

    private func actions(_ values: Values) -> [FirmwareAction] {
        keys(values).compactMap {
            if case .firmware(let action) = $0.action { return action }
            return nil
        }
    }

    private func row(_ id: String, _ values: Values) throws -> Values.GuideRow {
        try XCTUnwrap(values.guide.first { $0.id == id })
    }

    // MARK: The states

    func testEachState() {
        var looking = facts()
        looking.actions = nil
        XCTAssertEqual(values(looking).state, .looking)
        XCTAssertEqual(values(facts(situation: nil)).state, .couldNotLook)
        XCTAssertEqual(values(facts([], situation: .empty)).state, .none)
        var fresh = facts()
        fresh.notes = [PodBoxNote(kind: .notBooted, text: "Start the player once")]
        XCTAssertEqual(values(fresh).state, .notStarted)
        XCTAssertEqual(values(facts([.make(nov)], situation: .decide(.init(parked: [nov]), record: nil))).state, .cutOff)
        XCTAssertEqual(values(facts()).state, .ready)
        XCTAssertEqual(values(away(seen())).state, .unplugged)
        XCTAssertEqual(values(away(nil)).state, .neverSeen)
    }

    func testAnUpdate() throws {
        let page = values(facts(answer: .newer, release: FirmwareFixtures.release(size: 24_768_738)))
        let inUse = try XCTUnwrap(page.inUse)
        XCTAssertEqual(inUse.name, "PodBox")
        XCTAssertEqual(inUse.mark, "of 13 Nov 2026")
        XCTAssertEqual(inUse.line, "PodBox of 23 Dec 2026 is out. It is newer than this one.")
        XCTAssertEqual(inUse.lookedLine, "Looked for a newer one today")
        XCTAssertEqual(inUse.status, "Running on this iPod")
        XCTAssertTrue(inUse.isMainLit)
        XCTAssertNil(inUse.whyNot)
        XCTAssertEqual(inUse.look, .init(title: "Look Again", isOn: true))
        XCTAssertEqual(inUse.main, .init(title: "Update…", action: .firmware(.update), isOn: true))
        XCTAssertEqual(inUse.promises.count, 3)
        XCTAssertEqual(inUse.downloadLine,
                       ByteCountFormatter.string(fromByteCount: 24_768_738, countStyle: .file) + " to download.")
        XCTAssertEqual(inUse.homepage, FirmwareFixtures.source("podbox").homepage)
        XCTAssertEqual(page.messages, [])
    }

    func testWhatsNewIsPlainText() throws {
        let release = try FirmwareRelease.parse(FirmwareFixtures.releaseJSON("rockwheel"),
                                                source: FirmwareFixtures.source("rockwheel"), target: "ipodvideo")
        let install = FirmwareInstall.make(".rockbox", "3.0", flavour: .stockRockbox,
                                           receipt: .make(package: nil, source: "rockwheel"))
        let notes = try XCTUnwrap(values(facts([install], answer: .newer, release: release)).inUse?.whatsNew)
        let readable = FirmwareText.readableNotes(release.notes, sourceID: "rockwheel")
        XCTAssertEqual(notes.notes.map(\.text), readable.components(separatedBy: "\n").filter { !$0.isEmpty })
        let rockPod = try FirmwareRelease.parse(FirmwareFixtures.releaseJSON("rockpod"),
                                                source: FirmwareFixtures.source("rockpod"), target: "ipodvideo")
        let lines = FirmwareText.noteLines(rockPod.notes, sourceID: "rockpod")
        XCTAssertTrue(lines.contains(where: \.isHeading))
        XCTAssertFalse(lines.contains { $0.isHeading && $0.text.hasPrefix("•") })
        XCTAssertEqual(notes.caption, "These notes cover only the newest release.")
        XCTAssertNil(values(facts([install], answer: .upToDate, release: release)).inUse?.whatsNew)
    }

    func testWhenItLooked() {
        func looked(hoursAgo: Double, _ answer: FirmwareUpdateAnswer = .upToDate) -> String? {
            var facts = facts(answer: answer)
            facts.record = FirmwareCheckRecord(checkedAt: now.addingTimeInterval(-hoursAgo * 3600), installKey: "",
                                               answer: answer, release: nil)
            facts.wasLookAskedFor = true
            return values(facts).inUse?.lookedLine
        }
        XCTAssertEqual(looked(hoursAgo: 11), "Looked for a newer one today")
        XCTAssertEqual(looked(hoursAgo: 13), "Looked for a newer one yesterday")
        XCTAssertEqual(looked(hoursAgo: 48), "Looked for a newer one on 22 Dec 2026")
        XCTAssertEqual(looked(hoursAgo: 1, .failed("This Mac is offline.")), "Tried to look for a newer one today")

        let never = values(facts()).inUse
        XCTAssertNil(never?.lookedLine)
        XCTAssertEqual(never?.look, .init(title: "Look Now", isOn: true))
        XCTAssertEqual(never?.line, "CrateDigger has not looked for a newer one yet.")
    }

    func testWhileItLooks() {
        var facts = facts(answer: .upToDate)
        facts.isChecking = true
        let inUse = values(facts).inUse
        XCTAssertEqual(inUse?.line, "Looking for a newer one…")
        XCTAssertEqual(inUse?.isLooking, true)
        XCTAssertEqual(inUse?.look?.isOn, false)
        XCTAssertNil(inUse?.lookedLine)
    }

    /// One it made by itself; nobody waited for that.
    func testALookThatFailedIsToldOnlyWhenItWasAskedFor() throws {
        var facts = facts(answer: .failed("GitHub is busy."))
        var inUse = try XCTUnwrap(values(facts).inUse)
        XCTAssertEqual(inUse.line, "CrateDigger does not know yet whether there is a newer one.")
        XCTAssertNil(inUse.lookedLine)
        XCTAssertEqual(inUse.look, .init(title: "Look Now", isOn: true))
        facts.wasLookAskedFor = true
        inUse = try XCTUnwrap(values(facts).inUse)
        XCTAssertEqual(inUse.line, "Could not check. GitHub is busy.")
        XCTAssertEqual(inUse.lookedLine, "Tried to look for a newer one today")
        XCTAssertTrue(inUse.hasFailed)
    }

    func testGoBackSaysToWhichDay() {
        XCTAssertEqual(values(facts([.make(".rockbox", "-261223"), .make(nov)], previous: [nov])).inUse?.goBack,
                       .init(title: "Go Back to PodBox of 13 Nov 2026…", action: .firmware(.goBack(nov)), isOn: true))
        XCTAssertEqual(values(facts([.make(), .make(nov, nil)], previous: [nov])).inUse?.goBack?.title, "Go Back…")
        XCTAssertEqual(values(facts([.make(), .make(nov, "v4.0")], previous: [nov])).inUse?.goBack?.title, "Go Back…")
    }

    // MARK: Every key has a place

    func testEveryKeyHasAPlace() {
        let installs = [FirmwareInstall.make(), .make(nov),
                        .make(rockPod, "v5.5", flavour: .stockRockbox, receipt: .make(package: "x", source: "rockpod"))]
        let left = FirmwareSituation.decide(.init(parked: [nov]), record: nil)
        for one in [facts(installs, answer: .newer, previous: [nov], copies: [.make()]),
                    facts([], copies: [.make()], situation: .empty), facts([.make(nov)], situation: left)] {
            let decided = one.actions!
            let buttons = [decided.main, decided.goBack, decided.putBackACopy, decided.tryAnother, decided.finish]
                .compactMap { $0 } + decided.parked.values.flatMap { $0 }
            XCTAssertFalse(buttons.isEmpty)
            let page = values(one)
            XCTAssertEqual(Set(actions(page)), Set(buttons.map(\.action)))
            XCTAssertTrue(keys(page).allSatisfy(\.isOn))
        }
    }

    /// Every key that reads or writes the iPod; Show in Finder does not.
    func testWhileFirmwareWorkHoldsIt() throws {
        var held = facts([.make(), .make(nov)], answer: .newer, previous: [nov], copies: [.make()])
        held.holdLine = "Keep it plugged in."
        held.hasOpenedTry = true
        let page = values(held)
        XCTAssertTrue(page.isHeld)
        XCTAssertFalse(values(facts()).isHeld)
        XCTAssertEqual(page.messages.first?.text, "Keep it plugged in.")
        XCTAssertFalse(keys(page).isEmpty)
        XCTAssertTrue(keys(page).allSatisfy { !$0.isOn })
        XCTAssertEqual(page.inUse?.look?.isOn, false)
        XCTAssertEqual(try row("rockpod", page).whyNot, .init(text: "Off until CrateDigger is done with the firmware.", key: nil))
        XCTAssertNil(page.inUse?.whyNot, "it is said once")
        XCTAssertEqual(page.firstTry?.canShow, false)
        XCTAssertEqual(page.copies?.rows.count, 1)

        held.actions = nil
        XCTAssertEqual(values(held).messages.map(\.text), ["Keep it plugged in."], "nobody is looking at it")
    }

    // MARK: The others

    func testTheOthers() {
        let damaged = ".rockbox-cd-podbox-20261001"
        var facts = facts([.make(), .make(nov), .make(damaged, "-261001", hasImage: false)])
        facts.sizes = [nov: 166_000_000]
        let others = values(facts).others
        XCTAssertEqual(others.map(\.id), [nov, damaged])
        XCTAssertEqual(others.map(\.isDamaged), [false, true])
        XCTAssertEqual(others.map(\.size), [ByteCountFormatter.string(fromByteCount: 166_000_000, countStyle: .file), nil])
        XCTAssertEqual(others.map(\.name), ["PodBox of 13 Nov 2026", "PodBox of 1 Oct 2026"])
        XCTAssertEqual(others.map { $0.keys.map(\.title) }, [["Switch To…", "Remove…"], ["Remove…"]])
        // The one in use has the name of the first.
        XCTAssertEqual(others.map(\.mark), ["1", nil])
    }

    func testADamagedOneInUse() {
        let situation = FirmwareSituation.decide(.init(hasDamagedLive: true), record: nil)
        var facts = facts([], situation: situation)
        facts.firmware = FirmwareInstall.make().firmware
        let page = values(facts)
        XCTAssertEqual(page.state, .cutOff)
        XCTAssertEqual(page.inUse?.name, "PodBox")
        XCTAssertEqual(page.inUse?.isDamaged, true)
        XCTAssertEqual(actions(page), [.finish])
    }

    // MARK: Why a key is off

    func testWithoutTheTry() throws {
        let page = values(facts(answer: .newer, passed: []))
        XCTAssertEqual(page.inUse?.main?.isOn, false)
        XCTAssertEqual(page.messages, [], "the card of the try says it")
        XCTAssertEqual(page.firstTry?.isShown, true)
        XCTAssertEqual(page.firstTry?.stage, .notOpened)
        let rockPod = try row("rockpod", page)
        XCTAssertEqual(rockPod.key?.isOn, false)
        XCTAssertEqual(rockPod.whyNot?.key, .init(title: "Show Me How", action: .showFirmwareTry, isOn: true))
        XCTAssertEqual(page.inUse?.whyNot, rockPod.whyNot)
        XCTAssertEqual(page.inUse?.isMainLit, false)
        XCTAssertEqual(page.inUse?.promises, [], "nothing can be updated yet")
        XCTAssertFalse(try row("rockbox", page).isPageNext, "its zip cannot be chosen yet")
    }

    func testKnownOnlyByItsName() {
        let page = values(facts(answer: .newer, isMatchedByUUID: false))
        XCTAssertEqual(page.messages.map(\.key), [.init(title: "Choose…", action: .chooseRoot, isOn: true)])
        XCTAssertTrue(page.messages[0].text.hasSuffix("Choose where it is again."), page.messages[0].text)
        XCTAssertEqual(page.inUse?.main?.isOn, false)
        XCTAssertEqual(page.firstTry?.isPassed, false, "it may not be the iPod it was passed on")
        XCTAssertEqual(page.firstTry?.canShow, false)
    }

    func testNotesAboutTheFirmwareAreSaid() {
        var facts = facts(situation: .decide(.init(hasLive: true, hasRootImage: true), record: nil))
        facts.notes = [PodBoxNote(kind: .newerLayout, text: "Newer."), PodBoxNote(kind: .playLogOff, text: "Log.")]
        XCTAssertEqual(values(facts).messages.map(\.text), ["Newer.", FirmwareText.rootImageNote])
        XCTAssertEqual(values(facts).state, .ready)
    }

    // MARK: Only what is true

    func testAnIPodWithApplesSoftwareOnlyIsLedToTheGuide() throws {
        let page = values(facts([], situation: .empty, passed: []))
        XCTAssertEqual(page.messages.map(\.lead), [.getToKnow])
        XCTAssertTrue(page.messages[0].text.hasPrefix("This iPod runs Apple's own software."))
        XCTAssertFalse(page.canChange)
        XCTAssertTrue(page.guide.allSatisfy(\.isPageNext))
        XCTAssertFalse(values(facts([], situation: .empty, isIPod: false)).messages[0].text.contains("Apple"))
    }

    func testWhileAChangeIsUnfinishedNothingElseIsOffered() throws {
        let page = values(facts(answer: .newer, situation: .decide(.init(hasLive: true, hasNew: true), record: nil)))
        XCTAssertEqual(page.state, .cutOff)
        XCTAssertEqual(page.messages.count, 1)
        XCTAssertTrue(page.messages[0].text.contains("still starts the one it had"))
        XCTAssertFalse(page.isRunning)
        XCTAssertNil(page.inUse?.line)
        XCTAssertNil(page.inUse?.look)
        XCTAssertEqual(try row("rockpod", page).whyNot?.key?.action, .firmware(.finish))
    }

    func testAPodBoxThatNeverStartedIsEjectedFirst() {
        var facts = facts(answer: .newer)
        facts.notes = [PodBoxNote(kind: .notBooted, text: "Start the player once")]
        let page = values(facts)
        XCTAssertEqual(page.messages.map(\.lead), [.eject(isOn: true)])
        XCTAssertEqual(page.inUse?.status, "On this iPod, not started yet")
        XCTAssertFalse(page.isRunning)
        XCTAssertEqual(page.inUse?.main?.isOn, true)
        XCTAssertEqual(page.inUse?.isMainLit, false)
    }

    func testAModelItDoesNothingForIsPromisedNothing() {
        XCTAssertFalse(values(facts([.make(target: "ipod6g")])).canChange)
        XCTAssertTrue(values(facts([.make(target: "ipod6g"), .make(nov)])).canChange)
        XCTAssertTrue(values(facts()).canChange)
        XCTAssertTrue(values(away(seen())).canChange)
        // Another player has no try, so nothing of it is ever switched on.
        XCTAssertFalse(values(facts(passed: [], isIPod: false)).canChange)
        XCTAssertFalse(values(FirmwarePageSample.notAnIPod.facts).canChange)
        XCTAssertTrue(values(facts(passed: [])).canChange, "the try is all that is missing")
    }

    func testADamagedOtherIsCalledSoWhileItIsAway() {
        var seen = seen()
        seen.damagedFirmwares = [0]
        XCTAssertEqual(values(away(seen)).others.map(\.isDamaged), [true])
        XCTAssertEqual(values(away(self.seen())).others.map(\.isDamaged), [false])
    }

    // MARK: Unplugged

    func testUnpluggedItShowsWhatWasSeen() throws {
        var facts = away(seen(notes: [PodBoxNote(kind: .notBooted, text: "Start it once.")]))
        facts.copies = [.make()]
        let page = values(facts)
        XCTAssertEqual(page.messages.map(\.text), ["Your iPod is not connected. Last seen 24 Dec 2026.", "Start it once."])
        XCTAssertEqual(page.inUse?.name, "PodBox")
        XCTAssertEqual(page.inUse?.mark, "of 23 Dec 2026")
        XCTAssertNil(page.inUse?.line)
        XCTAssertNil(page.inUse?.look)
        XCTAssertEqual(page.others.map(\.name), ["RockPod 5.5"])
        XCTAssertEqual(keys(page), [])
        XCTAssertEqual(page.copies?.rows.count, 1)
        XCTAssertTrue(try row("podbox", page).isInUse)
        XCTAssertTrue(try row("rockpod", page).isOnIt)
        XCTAssertEqual(try row("rockpod", page).whyNot?.text, "Connect your iPod to try it.")
        XCTAssertEqual(page.firstTry?.isPassed, true)
        XCTAssertEqual(page.firstTry?.canShow, false)
        XCTAssertEqual(page.firstTry?.steps, [])

        XCTAssertEqual(values(away(seen(unfinished: true))).messages.last?.text,
                       "Its firmware was not finished then. Connect it to see what is left to do.")
    }

    func testNeverSeen() {
        let page = values(away(nil))
        XCTAssertNil(page.inUse)
        XCTAssertNil(page.firstTry)
        XCTAssertEqual(page.messages.map(\.text), ["Your iPod is not connected. Connect it to see which firmware it runs and "
            + "whether there is a newer one."])
        XCTAssertEqual(page.guide.count, 4)
        XCTAssertEqual(keys(page), [])
    }

    // MARK: The guide

    func testTheGuideOffersTheOthers() throws {
        let page = values(facts())
        XCTAssertEqual(page.guide.map(\.id), FirmwareGuide.entries.map(\.id))
        XCTAssertEqual(page.guide.map(\.isInUse), [true, false, false, false])
        XCTAssertEqual(page.guide.map { $0.key?.title }, [nil, "Try RockPod…", "Try RockWheel…", "Choose a Zip…"])
        XCTAssertEqual(page.guide.map(\.whyNot?.text), [nil, nil, nil, nil])
        XCTAssertTrue(try row("rockbox", page).isPageNext, "its zip is fetched there first")
        XCTAssertEqual(try row("podbox", page).triedHere, "CrateDigger has seen PodBox start on this iPod model.")
        XCTAssertEqual(try row("rockbox", page).triedHere, "CrateDigger has not seen Rockbox start on this iPod model.")
    }

    func testAReleaseThatIsOnItAlreadyIsSwitchedTo() throws {
        let release = FirmwareFixtures.release(sourceID: "rockpod", tag: "v5.5")
        let sha = try XCTUnwrap(release.sha256)
        var facts = facts([.make(), .make(rockPod, "v5.5", flavour: .stockRockbox,
                                          receipt: .make(package: sha, source: "rockpod"))])
        // Also before its newest release is known, and when that is another one.
        XCTAssertEqual(try row("rockpod", values(facts)).key?.action, .firmware(.switchTo(rockPod)))
        facts.releases.add(release, at: now)
        XCTAssertTrue(try row("rockpod", values(facts)).isOnIt)
        XCTAssertEqual(try row("rockpod", values(facts)).key,
                       .init(title: "Switch to RockPod 5.5…", action: .firmware(.switchTo(rockPod)), isOn: true))
    }

    /// Without a network the last ones known stay, with their day.
    func testTheVersions() throws {
        var facts = facts()
        facts.releases.add(FirmwareFixtures.release(sourceID: "rockpod", tag: "v5.5", size: 18_817_731),
                           at: now.addingTimeInterval(-3 * 86_400))
        facts.releases.failed("rockpod", FirmwareFetchError.limited, at: now)
        let page = values(facts)
        XCTAssertNil(try row("rockwheel", page).version)
        XCTAssertEqual(try row("rockpod", page).version,
                       .init(name: "5.5", released: "23 Dec 2026",
                             size: ByteCountFormatter.string(fromByteCount: 18_817_731, countStyle: .file),
                             readLine: "Looked up on 21 Dec 2026"))
        XCTAssertEqual(try row("rockbox", page).version,
                       .init(name: "4.0", released: "1 Apr 2025", size: nil, readLine: "Read on 26 Dec 2026"))
        XCTAssertEqual(page.messages, [], "a look that failed is not told")

        facts.releases.add(FirmwareFixtures.release(), at: now)
        XCTAssertEqual(try row("podbox", values(facts)).version?.name, "Newest build")
    }

    func testAModelWithoutPackages() throws {
        var facts = facts([.make(target: "ipod6g")])
        facts.releases.add(FirmwareFixtures.release(sourceID: "rockpod", tag: "v5.5"), at: now)
        let page = values(facts)
        XCTAssertEqual(page.guide.compactMap(\.key), [])
        XCTAssertEqual(page.guide.map(\.whyNot?.text),
                       [nil] + Array(repeating: "CrateDigger cannot add another firmware to this iPod model yet.", count: 3))
        XCTAssertNil(try row("rockpod", page).version?.size, "that file is for another model")
        XCTAssertNil(page.inUse?.look)
        XCTAssertEqual(page.inUse?.line, "CrateDigger cannot look for new firmware for this iPod model yet.")
    }

    func testAnotherPlayerIsNotCalledAnIPod() {
        let left = FirmwareSituation.decide(.init(parked: [nov]), record: nil)
        var pages = [facts([.make(target: "erosqnative")], isIPod: false), facts([], situation: .empty, isIPod: false),
                     facts([.make(target: "erosqnative")], situation: nil, isIPod: false),
                     facts([.make(nov)], situation: left, isIPod: false),
                     facts([.make(), .make(nov)], previous: [nov], passed: [], isMatchedByUUID: false, isIPod: false),
                     facts([.make(), .make(nov)], previous: [nov], passed: [], isIPod: false)]
        pages[0].actions = nil
        pages += [facts([.make(target: "erosqnative")], isIPod: false), away(seen()), away(nil)]
        for var facts in pages {
            facts.isIPod = false
            let page = values(facts)
            XCTAssertNil(page.firstTry, "its steps are for an iPod's keys")
            XCTAssertFalse(keys(page).contains { $0.action == .showFirmwareTry })
            for text in page.messages.map(\.text) + page.guide.flatMap({ [$0.triedHere, $0.whyNot?.text].compactMap { $0 } })
                + [page.inUse?.line, page.inUse?.status, page.inUse?.whyNot?.text, page.noCopiesLine, page.othersTitle].compactMap({ $0 }) {
                XCTAssertFalse(text.contains("iPod"), text)
            }
        }
    }

    // MARK: The try

    func testTheTry() throws {
        var facts = facts(passed: [])
        var first = try XCTUnwrap(values(facts).firstTry)
        XCTAssertTrue(first.canShow)
        XCTAssertEqual(first.stage, .notOpened)
        XCTAssertFalse(first.canPass, "the steps come first")

        facts.hasOpenedTry = true
        first = try XCTUnwrap(values(facts).firstTry)
        XCTAssertEqual(first.stage, .opened)
        XCTAssertTrue(first.canPass)
        XCTAssertFalse(first.isPassed)
        XCTAssertEqual(first.steps.count, 6)
        XCTAssertTrue(first.copyText.hasPrefix("Copy these steps first"))
        XCTAssertTrue(first.steps.last?.contains("press It Came Back") == true, first.steps.last ?? "")
        XCTAssertFalse(first.steps.joined().contains("switch"))

        facts.passed = ["M16a"]
        first = try XCTUnwrap(values(facts).firstTry)
        XCTAssertTrue(first.isPassed)
        XCTAssertFalse(first.canPass)
    }

    /// In the middle of the steps its folder has the name they give it, with
    /// another firmware beside it or not.
    func testWhileItsFolderIsAwayForTheTry() throws {
        let away = FirmwareInstall.make(".rockbox-away")
        for installs in [[away], [away, .make(nov)]] {
            let situation = FirmwareSituation.decide(.init(parked: installs.map(\.folderName)), record: nil)
            // Also after the app was opened again, and once it was passed.
            for (hasOpened, passed) in [(true, []), (false, []), (true, ["M16a"])] as [(Bool, Set<String>)] {
                var facts = facts(installs, copies: [.make()], situation: situation, passed: passed)
                facts.hasOpenedTry = hasOpened
                let page = values(facts)
                XCTAssertEqual(page.state, .inFirstTry)
                XCTAssertEqual(keys(page), [], "none that changes a folder")
                XCTAssertEqual(page.messages, [], "the card of the try says it")
                XCTAssertEqual(page.othersTitle, "On this iPod, put away for now")
                XCTAssertEqual(try row("rockpod", page).whyNot?.key?.action, .showFirmwareTry)
                let first = try XCTUnwrap(page.firstTry)
                XCTAssertTrue(first.isShown)
                XCTAssertEqual(first.stage, .folderAway)
                XCTAssertEqual(first.steps.map { $0.prefix(2) }, ["5.", "6."])
                XCTAssertEqual(first.otherSteps.count, 4)
                XCTAssertNil(first.copyLine)
                XCTAssertEqual(first.look, .init(title: "Look Again", isOn: true))
                XCTAssertFalse(first.canPass)
            }
        }
    }

    /// CrateDigger saw it away, whether its steps were opened here or not.
    func testOnceTheFolderIsBackItCanBePassed() throws {
        var facts = facts(passed: [])
        facts.hasSeenAway = true
        let first = try XCTUnwrap(values(facts).firstTry)
        XCTAssertEqual(first.stage, .folderBack)
        XCTAssertTrue(first.canPass)
        XCTAssertEqual(first.steps.map { $0.prefix(2) }, ["6."])
        XCTAssertEqual(first.otherSteps.count, 5)
    }

    /// Being asked before the folder is back would leave the iPod without one.
    func testItCannotBePassedWhileTheFolderIsAway() {
        let away = FirmwareInstall.make(".rockbox-away")
        var facts = facts([away], situation: .decide(.init(parked: [away.folderName]), record: nil), passed: [])
        facts.hasOpenedTry = true
        XCTAssertEqual(values(facts).firstTry?.canPass, false)
    }

    /// They name the place it is mounted at, which nobody may ask for while
    /// firmware work has it, and nobody needs before they are shown.
    func testTheStepsAreOnlyWorkedOutToBeShown() {
        var facts = facts(passed: [])
        XCTAssertEqual(values(facts).firstTry?.steps, [], "nobody asked for them yet")
        facts.hasOpenedTry = true
        XCTAssertEqual(values(facts).firstTry?.steps.isEmpty, false)
        facts.holdLine = "Keep it plugged in."
        XCTAssertEqual(values(facts).firstTry?.steps, [])
        facts.holdLine = nil
        facts.passed = ["M16a"]
        facts.actions = self.facts().actions
        XCTAssertEqual(values(facts).firstTry?.steps, [])
    }

    /// Its folder has to go back whoever it is.
    func testKnownOnlyByItsNameTheStepsThatPutTheFolderBackAreShown() throws {
        let away = FirmwareInstall.make(".rockbox-away")
        let page = values(facts([away], situation: .decide(.init(parked: [away.folderName]), record: nil), passed: [],
                                isMatchedByUUID: false))
        let first = try XCTUnwrap(page.firstTry)
        XCTAssertTrue(first.isShown)
        XCTAssertFalse(first.steps.isEmpty)
        XCTAssertFalse(first.canPass)
        XCTAssertEqual(first.whyNot?.key?.action, .chooseRoot)
        XCTAssertEqual(page.messages, [], "it is said once")
    }

    func testARealCutOffRunIsNotTakenForTheTry() {
        let away = ".rockbox-away"
        let record = FirmwareRunRecord(volumeUUID: "UUID-1", startedAt: now, kind: .switchTo, goesLive: nov, livesOnAs: away)
        for (installs, record) in [([.make(nov)], nil), ([.make(nov), .make(away)], record)] as [([FirmwareInstall], FirmwareRunRecord?)] {
            var facts = facts(installs, situation: .decide(.init(parked: installs.map(\.folderName)), record: record), passed: [])
            facts.hasOpenedTry = true
            let page = values(facts)
            XCTAssertEqual(page.state, .cutOff)
            XCTAssertEqual(actions(page), [.finish])
            XCTAssertEqual(page.messages.first?.text, "A change of the firmware stopped halfway, so this iPod may not start. "
                + "Putting that right does not touch your music.")
            XCTAssertEqual(page.firstTry?.isShown, false)
        }
    }

    func testWhenTheCardOfTheTryShows() {
        func isShown(_ facts: FirmwarePageFacts) -> Bool? { values(facts).firstTry?.isShown }
        XCTAssertEqual(isShown(facts()), false, "passed")
        XCTAssertEqual(isShown(facts(passed: [])), true)
        XCTAssertEqual(isShown(facts([], situation: .empty, passed: [])), false, "there is no folder to rename")
        XCTAssertEqual(isShown(facts([.make(target: "ipod6g")], passed: [])), false, "it holds nothing back")
        XCTAssertEqual(isShown(facts(passed: [], isMatchedByUUID: false)), false)
        XCTAssertEqual(isShown(away(seen())), false)
        XCTAssertEqual(values(facts()).firstTry?.canTakeBack, true)
        XCTAssertEqual(values(facts(passed: [])).firstTry?.canTakeBack, false)
    }

    func testAnotherDiskInTheSameDeviceIsNotTried() {
        var profile = ExternalDeviceProfile(name: "IPOD", kind: .rockboxIPod)
        profile.volumeUUID = "DISK-A"
        XCTAssertTrue(profile.passFirmwareTry(on: "DISK-A"))
        var opened = FirmwareTryOpened()
        opened.open(profileID: profile.id, volumeUUID: "DISK-A")
        profile.bind(bookmark: nil, path: "/Volumes/OTHER", volumeUUID: "DISK-B")

        var facts = facts(answer: .newer, passed: profile.podBoxPreferences.passedChecks)
        facts.hasOpenedTry = opened.contains(profileID: profile.id, volumeUUID: "DISK-B")
        let page = values(facts)
        XCTAssertEqual(page.firstTry?.isPassed, false)
        XCTAssertEqual(page.firstTry?.canPass, false)
        XCTAssertEqual(page.inUse?.main?.isOn, false)
    }

    #if DEBUG
    /// Each made-up state shows what its name says.
    func testTheSamples() {
        let expected: [FirmwarePageSample: Values.State] = [
            .cutOff: .cutOff, .inTry: .inFirstTry, .none: .none, .notStarted: .notStarted, .unplugged: .unplugged,
            .neverSeen: .neverSeen,
        ]
        for sample in FirmwarePageSample.allCases {
            XCTAssertEqual(values(sample.facts).state, expected[sample] ?? .ready, sample.rawValue)
        }
        XCTAssertEqual(values(FirmwarePageSample.beforeTry.facts).firstTry?.isShown, true)
        XCTAssertEqual(values(FirmwarePageSample.tryOpen.facts).firstTry?.canPass, true)
        XCTAssertEqual(values(FirmwarePageSample.update.facts).inUse?.main?.action, .firmware(.update))
        XCTAssertEqual(values(FirmwarePageSample.failed.facts).inUse?.line, "Could not check. This Mac is offline.")
    }
    #endif
}
