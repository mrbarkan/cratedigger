import XCTest
@testable import CrateDiggerCore

/// Which buttons the Firmware section shows, and why they are off.
final class FirmwareActionsTests: XCTestCase {
    private let nov = ".rockbox-cd-podbox-20261113"
    private let dec = ".rockbox-cd-podbox-20261223"
    private typealias Button = FirmwareActions.Button

    private func available(_ installs: [FirmwareInstall], answer: FirmwareUpdateAnswer? = nil,
                           release: FirmwareRelease = FirmwareFixtures.release(), previous: [String] = [],
                           copies: [FirmwareCopy] = [], situation: FirmwareSituation? = .calm,
                           passed: Set<String> = ["M16a"], isMatchedByUUID: Bool = true,
                           isIPod: Bool = true) -> FirmwareActions {
        let record = answer.map {
            FirmwareCheckRecord(checkedAt: Date(), installKey: installs.first?.installKey ?? "", answer: $0,
                                release: release)
        }
        return FirmwareActions.available(installs: installs, record: record, previous: previous, copies: copies,
                                         situation: situation, passed: passed, isMatchedByUUID: isMatchedByUUID,
                                         isIPod: isIPod)
    }

    // MARK: Update

    func testUpdateIsOfferedForANewerOrAnIncompleteOne() {
        for answer: FirmwareUpdateAnswer in [.newer, .incomplete] {
            XCTAssertEqual(available([.make()], answer: answer).main,
                           Button(action: .update, title: "Update…", isOn: true))
        }
        for answer: FirmwareUpdateAnswer in [.upToDate, .ahead, .cannotTell, .failed("No.")] {
            XCTAssertNil(available([.make()], answer: answer).main)
        }
        XCTAssertNil(available([.make()]).main)
    }

    /// Else the owner would get a second 23 Dec without what was done in the first.
    func testAReleaseThatIsParkedAlreadyIsSwitchedTo() {
        let parked = FirmwareInstall.make(dec, "-261223", receipt: .make(package: "AA11"))
        XCTAssertEqual(available([.make(), parked], answer: .newer).main,
                       Button(action: .switchTo(dec), title: "Switch to 23 Dec 2026…", isOn: true))
        let damaged = FirmwareInstall.make(dec, "-261223", receipt: .make(package: "aa11"), hasImage: false)
        XCTAssertEqual(available([.make(), damaged], answer: .newer).main?.action, .update)
        let another = FirmwareInstall.make(dec, "-261223", receipt: .make(package: "bb22"))
        XCTAssertEqual(available([.make(), another], answer: .newer).main?.action, .update)
        XCTAssertEqual(available([.make(), another], answer: .newer, release: FirmwareFixtures.release(sha256: nil))
            .main?.action, .update)
    }

    // MARK: Go Back, Switch To, Remove

    func testGoBackNeedsTheOneItWasBuiltFrom() {
        let installs = [FirmwareInstall.make(), .make(nov)]
        XCTAssertEqual(available(installs, previous: [nov]).goBack,
                       Button(action: .goBack(nov), title: "Go Back…", isOn: true))
        XCTAssertNil(available(installs).goBack)
        XCTAssertNil(available(installs, previous: [nov, dec]).goBack, "the owner chooses among the rows")
    }

    /// Whoever made it: another firmware goes live by way of disk mode.
    func testEveryParkedOneThatCanStartIsSwitchedTo() {
        let august = FirmwareInstall.make(".rockbox_old", "-260811", flavour: .unknownRockbox)
        let actions = available([.make(), .make(nov), august])
        XCTAssertEqual(actions.parked[nov], [Button(action: .switchTo(nov), title: "Switch To…", isOn: true),
                                             Button(action: .remove([nov]), title: "Remove…", isOn: true)])
        XCTAssertEqual(actions.parked[august.folderName]?.map(\.action),
                       [.switchTo(august.folderName), .remove([august.folderName])])
        let unknown = FirmwareInstall.make(".rockbox", "-260811", flavour: .unknownRockbox)
        XCTAssertEqual(available([unknown, august]).parked[august.folderName]?.map(\.action),
                       [.switchTo(august.folderName), .remove([august.folderName])])
    }

    // MARK: Try Another

    func testTryAnotherNeedsAFirmwareInUseAndOthersForTheModel() {
        let button = Button(action: .tryAnother, title: "Try Another Firmware…", isOn: true)
        XCTAssertEqual(available([.make()]).tryAnother, button)
        XCTAssertEqual(available([.make(".rockbox", "-260811", flavour: .unknownRockbox)]).tryAnother, button)
        XCTAssertNil(available([.make(target: "ipod6g")]).tryAnother, "nobody CrateDigger knows makes one")
        XCTAssertNil(available([], situation: .empty).tryAnother)
        XCTAssertNil(available([.make()], situation: .decide(.init(hasLive: true, hasNew: true), record: nil)).tryAnother)
        XCTAssertNil(available([.make()], situation: nil).tryAnother)
        XCTAssertEqual(available([.make()], passed: []).tryAnother?.isOn, false)
        XCTAssertEqual(available([.make()], isMatchedByUUID: false).tryAnother?.isOn, false)
    }

    func testADamagedParkedOneCanOnlyBeRemoved() {
        XCTAssertEqual(available([.make(), .make(nov, hasImage: false)]).parked[nov]?.map(\.action), [.remove([nov])])
    }

    // MARK: Put Back a Copy

    func testOnlyACopyThatCanStartIsPutBack() {
        XCTAssertNil(available([.make()]).putBackACopy)
        XCTAssertNil(available([.make()], copies: [.make(image: "")]).putBackACopy)
        XCTAssertNotNil(available([.make()], copies: [.make(source: "rockpod")]).putBackACopy,
                        "also of another firmware than the one in use")
        XCTAssertEqual(available([.make()], copies: [.make()]).putBackACopy,
                       Button(action: .putBackACopy, title: "Put Back a Copy…", isOn: true))
    }

    /// The row the settings show in place of a firmware.
    func testOnlyAnIPodThatWasLookedAtHasNoFirmware() {
        XCTAssertNil(available([], situation: nil).emptyLine)
        XCTAssertNil(available([.make()]).emptyLine)
        XCTAssertNil(available([.make(nov)], situation: .decide(.init(parked: [nov]), record: nil)).emptyLine)
        XCTAssertEqual(available([], situation: .empty).emptyLine, "This iPod has no Rockbox or PodBox in place.")
    }

    /// The live one is no "parked" one, also when it is the release itself.
    func testTheLiveOneIsNeverTheParkedOne() {
        let live = FirmwareInstall.make(".rockbox", "-261223", receipt: .make(package: "aa11"))
        XCTAssertNil(FirmwareActions.parked(FirmwareFixtures.release(), in: [live], copies: []))
    }

    /// Put Back a Copy can leave two of the release. The name of a folder does
    /// not say which has the newest settings and plays.
    func testOfTwoParkedOnesTheOneUsedLastIsSwitchedTo() {
        let two = [dec, dec + "-2"].map { FirmwareInstall.make($0, "-261223", receipt: .make(package: "aa11")) }
        func copy(of folder: String, at time: TimeInterval) -> FirmwareCopy {
            .make(folder, createdAt: Date(timeIntervalSince1970: time), parkedAs: folder)
        }
        func chosen(_ copies: [FirmwareCopy]) -> FirmwareAction? {
            available([.make()] + two, answer: .newer, copies: copies).main?.action
        }
        XCTAssertEqual(chosen([copy(of: dec, at: 200), copy(of: dec + "-2", at: 100)]), .switchTo(dec))
        XCTAssertEqual(chosen([copy(of: dec, at: 100), copy(of: dec + "-2", at: 200)]), .switchTo(dec + "-2"))
        XCTAssertEqual(chosen([copy(of: dec, at: 100)]), .switchTo(dec), "nothing tells when the other was used")
        XCTAssertEqual(chosen([]), .switchTo(dec + "-2"))
    }

    /// No firmware folder at all is not an unfinished run, and exactly when a
    /// copy is needed.
    func testACopyCanBePutBackOnAnIPodWithoutAnyFirmware() {
        let actions = available([], copies: [.make(source: "rockpod")], situation: .empty, passed: [])
        XCTAssertEqual(actions.putBackACopy?.isOn, true)
        XCTAssertNil(actions.finish)
        XCTAssertNil(actions.caption)
    }

    // MARK: Why they are off

    func testNothingIsInstalledBeforeTheCheck() {
        let actions = available([.make(), .make(nov)], answer: .newer, previous: [nov], copies: [.make()], passed: ["M5"])
        XCTAssertEqual([actions.main, actions.goBack, actions.putBackACopy].map { $0?.isOn }, [false, false, false])
        XCTAssertEqual(actions.parked[nov]?.map(\.isOn), [false, true], "nothing goes live when one is removed")
        XCTAssertEqual(actions.caption, "CrateDigger can only install once you have checked that this iPod still "
                       + "connects to the Mac without its firmware folder.")
        XCTAssertNil(available([.make(target: "ipod6g")], passed: []).caption, "there is no button to explain")
    }

    func testAnIPodThatIsNotKnownForCertainIsLeftAlone() {
        let actions = available([.make(), .make(nov)], answer: .newer, previous: [nov], copies: [.make()],
                                isMatchedByUUID: false)
        XCTAssertEqual([actions.main, actions.goBack, actions.putBackACopy].map { $0?.isOn }, [false, false, false])
        XCTAssertEqual(actions.parked[nov]?.map(\.isOn), [false, false])
        XCTAssertEqual(actions.caption, "CrateDigger knows this iPod only by its name, so it does not change its "
                       + "firmware. Choose its mounted root again under Device, then press Save.")
    }

    // MARK: Something unfinished

    /// Also before the check has passed: an iPod must be brought back.
    func testAnUnfinishedRunComesFirst() {
        let situation = FirmwareSituation.decide(.init(parked: [nov]), record: nil)
        let actions = available([.make(nov)], copies: [.make()], situation: situation, passed: [])
        XCTAssertEqual(actions.finish, Button(action: .finish, title: "See What Is Left to Do…", isOn: true))
        XCTAssertNil(actions.main)
        XCTAssertNil(actions.putBackACopy, "the sheet offers it")
        XCTAssertEqual(actions.parked, [:])
        XCTAssertEqual(actions.caption, "The firmware on this iPod is not finished.")
        XCTAssertEqual(available([.make(nov)], situation: situation, isMatchedByUUID: false).finish?.isOn, false)
    }

    /// An iPod that could not be looked at is not one without a firmware.
    func testWithoutALookThereIsNothingToPress() {
        let actions = available([.make()], answer: .newer, copies: [.make()], situation: nil)
        XCTAssertNil(actions.main)
        XCTAssertNil(actions.putBackACopy)
        XCTAssertEqual(actions.caption, "CrateDigger could not look at the firmware folders on this iPod. "
                       + "Disconnect it and connect it again.")
        XCTAssertFalse(actions.wasLookedAt)
        XCTAssertTrue(available([.make()]).wasLookedAt)
    }

    /// PodBox also runs on other players.
    func testAnotherPlayerIsNotCalledAnIPod() {
        let unfinished = FirmwareSituation.decide(.init(parked: [nov]), record: nil)
        let texts = [
            available([.make()], situation: nil, isIPod: false).caption,
            available([.make(nov)], situation: unfinished, isIPod: false).caption,
            available([.make(nov)], situation: unfinished, isMatchedByUUID: false, isIPod: false).caption,
            available([.make()], answer: .newer, passed: [], isIPod: false).caption,
            available([], situation: .empty, isIPod: false).emptyLine,
        ]
        for text in texts {
            XCTAssertEqual(text?.contains("this device") ?? false || text?.contains("This device") ?? false, true, text ?? "nil")
            XCTAssertEqual(text?.contains("iPod"), false, text ?? "nil")
        }
    }
}

// MARK: - What the tests of the sheet are made of

extension FirmwareSituation {
    /// A firmware is in place and nothing is unfinished.
    static let calm = decide(.init(hasLive: true), record: nil)
    static let empty = decide(.init(), record: nil)
}

extension FirmwareInstall {
    static func make(_ folder: String = ".rockbox", _ version: String? = "-261113", flavour: RockboxFlavour = .podBox,
                     receipt: FirmwareReceipt? = nil, hasImage: Bool = true, target: String = "ipodvideo") -> FirmwareInstall {
        FirmwareInstall(folderName: folder,
                        firmware: DeviceFirmware(flavour: flavour, layout: nil,
                                                 build: RockboxBuildInfo(target: target, version: version)),
                        receipt: receipt, hasImage: hasImage)
    }
}

extension FirmwareReceipt {
    static func make(package: String?, source: String? = "podbox") -> FirmwareReceipt {
        FirmwareReceipt(installID: UUID(), sourceID: source, build: "-261223", packageSHA256: package,
                        imageSHA256: "00", builtFrom: nil, builtFromImageSHA256: nil, files: [])
    }
}

extension FirmwareCopy {
    static func make(_ name: String = "IPOD PodBox 2026-11-13", source: String? = "podbox", title: String = "PodBox",
                     day: String? = "2026-11-13", build: String? = nil, image: String = "00", bytes: Int64 = 166_000_000,
                     createdAt: Date = Date(timeIntervalSince1970: 1_798_200_000),
                     parkedAs: String? = nil, installID: UUID? = nil,
                     files: [String] = ["rockbox.ipod"]) -> FirmwareCopy {
        let files = files.map { FirmwareTree.File(path: $0, size: bytes, modified: createdAt) }
        var info = FirmwareCopy.Info(
            folderName: name, volumeUUID: "UUID-1", deviceName: "IPOD", title: title, sourceID: source, build: build,
            buildDay: day, installID: installID, imageSHA256: image, createdAt: createdAt, isFirst: true,
            tree: FirmwareTree(files: files, folders: []))
        info.parkedAs = parkedAs
        return FirmwareCopy(folder: URL(fileURLWithPath: "/copies/\(name)", isDirectory: true), info: info)
    }
}
