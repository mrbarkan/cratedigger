import XCTest
@testable import CrateDiggerCore

/// What the Artwork page shows, and what its example says lands on the device.
final class ArtworkPageValuesTests: XCTestCase {
    private typealias Values = ArtworkPageValues

    private func facts(kind: ExternalDeviceKind = .rockboxIPod, connected: Bool = true, matched: Bool = true,
                       pictures: ArtistPictureDestination = .artworkFolder, passed: Set<String> = [],
                       _ change: (inout ExternalDeviceTransferSettings) -> Void = { _ in }) -> ArtworkPageFacts {
        var device = DeviceOverviewFacts(kind: kind, deviceName: "IPOD", isConnected: connected, isMatchedByUUID: matched)
        device.takesArtistPictures = connected && kind == .rockboxIPod
        device.preferences.artistPictures = pictures
        device.preferences.passedChecks = passed
        var settings = ExternalDeviceTransferSettings(outputFormat: .mp3, artworkMaxDimension: 600, writesFolderCoverArt: true)
        change(&settings)
        return ArtworkPageFacts(device: device, settings: settings, musicFolder: "Music")
    }

    private func values(_ facts: ArtworkPageFacts) -> Values { Values(facts) }

    private let byArtistAndAlbum = FolderTemplateConfig(preset: .custom, tokenOrder: [.albumArtist, .album], separators: [.slash])

    /// Each row as "folder depth name (note)".
    private func example(_ facts: ArtworkPageFacts) -> [String] {
        values(facts).example.map { String(repeating: "  ", count: $0.depth) + $0.name + ($0.note.map { " (\($0))" } ?? "") }
    }

    // MARK: Covers

    func testTheChoices() {
        let covers = values(facts()).covers
        XCTAssertEqual(covers.choices.map(\.title), ["Keep", "Make smaller", "Leave out"])
        XCTAssertEqual(covers.choices.map(\.value), [.preserve, .compatReembed, .none])
        XCTAssertEqual(covers.chosen, .compatReembed)
        XCTAssertNil(covers.offLine)
        XCTAssertTrue(covers.coverFile.isOn)
        XCTAssertTrue(covers.coverFile.canChange)
    }

    func testSizesOnlyForMakeSmallerWithTheSavedOne() {
        XCTAssertEqual(values(facts { $0.artworkMaxDimension = 1024 }).covers.sizes.map(\.title),
                       ["Original", "300 pixels", "500 pixels", "600 pixels", "800 pixels", "1000 pixels", "1024 pixels", "1400 pixels"])
        XCTAssertEqual(values(facts { $0.artworkMaxDimension = 1024 }).covers.chosenSize, 1024)
        XCTAssertEqual(values(facts { $0.artworkMaxDimension = nil }).covers.sizes.count, 7)
        for mode in [ArtworkMode.preserve, .none] {
            XCTAssertEqual(values(facts { $0.artworkMode = mode }).covers.sizes, [])
        }
        XCTAssertEqual(values(facts { $0.mode = .copyOriginals }).covers.sizes, [])
    }

    func testCopiedAsTheyAreThereIsNothingToChoose() {
        let copying = facts { $0.mode = .copyOriginals; $0.artworkMode = ArtworkMode.none }
        let covers = values(copying).covers
        XCTAssertEqual(covers.offLine, "Songs are copied as they are, with the covers they have. "
            + "To change that, let CrateDigger convert them: that is in Setup.")
        XCTAssertEqual(covers.chosen, .preserve, "that is what happens")
        XCTAssertTrue(covers.coverFile.canChange)
        XCTAssertTrue(example(copying).contains { $0.hasSuffix(" 01 Be My Husband.flac (cover as it was)") })
    }

    func testAFormatWithoutRoomForACover() {
        let covers = values(facts { $0.outputFormat = .opus }).covers
        XCTAssertEqual(covers.offLine, "Songs are converted to OPUS, which has no room for a cover.")
        XCTAssertEqual(covers.chosen, ArtworkMode.none)
    }

    func testTheGreyCoversWarning() {
        let keep: (inout ExternalDeviceTransferSettings) -> Void = { $0.artworkMode = .preserve }
        XCTAssertEqual(values(facts(keep)).covers.warning,
                       "Large covers inside songs can come out grey on the iPod. It uses the cover.jpg first.")
        XCTAssertEqual(values(facts { $0.artworkMode = .preserve; $0.writesFolderCoverArt = false }).covers.warning,
                       "Large covers inside songs can come out grey on the iPod. A cover.jpg in each folder avoids that.")
        XCTAssertNotNil(values(facts { $0.mode = .copyOriginals }).covers.warning)
        XCTAssertNil(values(facts()).covers.warning)
        XCTAssertNil(values(facts(kind: .sdCard, keep)).covers.warning)
        var card = facts(kind: .sdCard, keep)
        card.device.found = .init(model: nil, firmwareName: "Rockbox", firmwareBuildDay: nil, otherFirmwares: [],
                                  hasRockboxFolder: true, hasFirmwareCopy: false, hasUnfinishedFirmware: false,
                                  videoLimit: nil, notes: [])
        XCTAssertNotNil(values(card).covers.warning, "it runs Rockbox too")
    }

    func testNoCoverAnywhereSaysSo() {
        XCTAssertEqual(values(facts { $0.artworkMode = ArtworkMode.none }).covers.note, "The iPod uses the cover.jpg.")
        XCTAssertEqual(values(facts { $0.artworkMode = ArtworkMode.none; $0.writesFolderCoverArt = false }).covers.note,
                       "New music then shows no covers.")
    }

    // MARK: The example

    func testWhatLandsWithTheSavedLayout() {
        XCTAssertEqual(example(facts { $0.templateConfig = self.byArtistAndAlbum }), [
            "Music",
            "  Nina Simone",
            "    Pastel Blues",
            "      01 Be My Husband.mp3 (cover inside, 600 pixels at most)",
            "      cover.jpg (400 pixels)",
            "Artwork",
            "  People",
            "    Nina Simone.jpg (one for each artist)",
        ])
    }

    func testByArtistThePictureIsInTheirFolder() {
        let byArtistAndAlbum = byArtistAndAlbum
        let layout: (inout ExternalDeviceTransferSettings) -> Void = {
            $0.templateConfig = byArtistAndAlbum
            $0.artworkMode = .none
            $0.writesFolderCoverArt = false
        }
        XCTAssertEqual(example(facts(pictures: .artistFolders, layout)), [
            "Music",
            "  Nina Simone",
            "    Pastel Blues",
            "      01 Be My Husband.mp3 (no cover inside)",
            "    folder.jpg (the artist's picture)",
        ])
        // Where an album is not right inside its artist's folder, the player finds no picture there.
        XCTAssertTrue(example(facts(pictures: .artistFolders)).contains("  People"))
        let flat = example(facts(pictures: .artistFolders) { $0.folderStructureMode = .flat })
        XCTAssertEqual(flat.suffix(3), ["Artwork", "  People", "    Nina Simone.jpg (one for each artist)"])
        XCTAssertEqual(flat.prefix(2), ["Music", "  01 Be My Husband.mp3 (cover inside, 600 pixels at most)"])
    }

    func testTheExampleWithoutPictures() {
        XCTAssertFalse(example(facts(pictures: .off)).contains("Artwork"))
        XCTAssertFalse(example(facts(kind: .sdCard)).contains("Artwork"))
        XCTAssertTrue(example(facts { $0.artworkMaxDimension = nil }).contains { $0.hasSuffix("(cover inside, as large as it was)") })
        var root = facts(pictures: .off) { $0.folderStructureMode = .flat }
        root.musicFolder = ""
        XCTAssertEqual(example(root).first, "01 Be My Husband.mp3 (cover inside, 600 pixels at most)")
    }

    func testMirroredFoldersStayAsInTheLibrary() {
        XCTAssertEqual(example(facts(pictures: .off) { $0.folderStructureMode = .sourceRelative }).prefix(3),
                       ["Music", "  Nina Simone", "    Pastel Blues"])
    }

    // MARK: Artist pictures

    func testPictures() throws {
        let pictures = try XCTUnwrap(values(facts()).pictures)
        XCTAssertEqual(pictures.choices.map(\.title), ["Off", "One folder", "By artist"])
        XCTAssertEqual(pictures.choices.map(\.value), [.off, .artworkFolder, .artistFolders])
        XCTAssertEqual(pictures.when, "One picture goes first. The others wait until you say it shows up.")
        XCTAssertEqual(values(facts(passed: ["M5"])).pictures?.when, "New ones go with each transfer and Sync.")
        XCTAssertNil(values(facts(pictures: .off)).pictures?.when)
        XCTAssertFalse(pictures.finds.isOn)
        XCTAssertTrue(pictures.finds.canChange)
        XCTAssertTrue(pictures.finds.caption.contains("only the artist's name"), pictures.finds.caption)
        XCTAssertEqual(pictures.open, DevicePageKey(title: "Open Pictures…", action: .openPictures, isOn: true))
        XCTAssertEqual(pictures.remove, DevicePageKey(title: "Remove Those CrateDigger Added…", action: .removeAddedPictures, isOn: true))
        XCTAssertNil(pictures.whyNot)
    }

    func testPicturesOnlyWhereTheyWork() {
        XCTAssertNil(values(facts(kind: .sdCard)).pictures)
        XCTAssertNil(values(facts(kind: .sdCard)).firstTry)
        var plainRockbox = facts()
        plainRockbox.device.takesArtistPictures = false
        XCTAssertNil(values(plainRockbox).pictures)
        let away = values(facts(connected: false, matched: false))
        XCTAssertEqual(away.pictures?.remove.isOn, false)
        XCTAssertEqual(away.pictures?.whyNot, "Connect the iPod first.")
        XCTAssertEqual(away.pictures?.open.isOn, true, "it shows what is in the library")
        XCTAssertEqual(away.firstTry?.id, .picture)
    }

    func testHeldByFirmwareNothingTouchesIt() {
        var held = facts()
        held.device.firmwareHoldLine = "Keep it plugged in."
        let values = values(held)
        XCTAssertEqual(values.message?.text, "Keep it plugged in.")
        XCTAssertEqual(values.pictures?.open.isOn, false)
        XCTAssertEqual(values.pictures?.remove.isOn, false)
    }

    func testKnownByName() {
        let values = values(facts(matched: false))
        XCTAssertEqual(values.message?.key?.action, .chooseRoot)
        XCTAssertEqual(values.pictures?.remove.isOn, false)
    }

    func testTheTryNamesTheArtist() {
        var facts = facts()
        facts.firstArtist = "Nina Simone"
        facts.tried = [.picture]
        let card = values(facts).firstTry
        XCTAssertEqual(card?.passed.isOn, true)
        XCTAssertEqual(card?.steps.first?.text, "CrateDigger sends the picture of Nina Simone.")
    }

    func testNotesAndTheStepLeft() {
        var facts = facts()
        let off = PodBoxNote(kind: .artistArtOff, text: "Off."), log = PodBoxNote(kind: .playLogOff, text: "Off.")
        facts.device.notes = [log, off]
        facts.device.nextStep = PodBoxNextSteps.artCacheMenuPath
        XCTAssertEqual(values(facts).notes, [off])
        XCTAssertEqual(values(facts).stepOnIPod, PodBoxNextSteps.artCacheMenuPath)
    }

    func testTheWordsArePlain() {
        for facts in [facts(), facts(matched: false), facts(connected: false), facts(pictures: .artistFolders),
                      facts(kind: .sdCard), facts(kind: .sdCard) { $0.artworkMode = .preserve },
                      facts(kind: .sdCard) { $0.artworkMode = ArtworkMode.none }, facts(kind: .sdCard) { $0.mode = .copyOriginals }] {
            for text in PageWords.of(values(facts)) {
                XCTAssertFalse(text.contains("Preferences"), text)
                XCTAssertFalse(text.contains("/Artwork"), text)
                XCTAssertNil(text.range(of: #"\bM\d+\b"#, options: .regularExpression), text)
                if facts.device.kind == .sdCard { XCTAssertFalse(text.contains("iPod"), text) }
            }
        }
    }
}
