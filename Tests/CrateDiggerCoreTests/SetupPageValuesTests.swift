import XCTest
@testable import CrateDiggerCore

/// What the Setup page shows, in each state a device can be in.
final class SetupPageValuesTests: XCTestCase {
    /// A PodBox iPod, connected and known by its disk, that converts to MP3.
    private func facts(kind: ExternalDeviceKind = .rockboxIPod, connected: Bool = true, matched: Bool = true,
                       passed: Set<String> = [], _ change: (inout ExternalDeviceTransferSettings) -> Void = { _ in }) -> SetupPageFacts {
        var profile = ExternalDeviceProfile(name: "IPOD", kind: kind, rootDisplayPath: "/Volumes/IPOD", volumeUUID: "1111")
        profile.transferSettings = ExternalDeviceTransferSettings(outputFormat: .mp3, bitrateKbps: 192)
        profile.transferSettings.templateConfig = RockboxLayoutPreset.podBoxRecommended.template!
        change(&profile.transferSettings)
        profile.changePodBox { $0.passedChecks = passed }
        var device = DeviceOverviewFacts(kind: kind, deviceName: "IPOD", isConnected: connected,
                                         isMatchedByUUID: connected && matched)
        device.preferences = profile.podBoxPreferences
        device.takesArtistPictures = connected && kind == .rockboxIPod
        var facts = SetupPageFacts(device: device, profile: profile)
        facts.collectsMacFiles = connected
        facts.isClearingChecked = connected
        return facts
    }

    private func with(_ facts: SetupPageFacts, _ change: (inout SetupPageFacts) -> Void) -> SetupPageValues {
        var facts = facts
        change(&facts)
        return SetupPageValues(facts)
    }

    private func queue(converted: Int, others: Int = 0) -> DeviceSyncQueueSummary {
        DeviceSyncQueueSummary(stagedCount: converted, copyCount: others, stagedBytes: 0, transferBytes: 0, missingSourceCount: 0,
                               unstagedWillConvert: true)
    }

    // MARK: How music is sent

    func testCopyHidesWhatOnlyConvertingNeeds() {
        let convert = SetupPageValues(facts()).sending
        XCTAssertEqual(convert.modes.map(\.title), ["Convert", "Copy as they are"])
        XCTAssertEqual(convert.mode, .convertDuringTransfer)
        XCTAssertEqual(convert.formats.map(\.value), OutputFormat.allCases)
        XCTAssertEqual(convert.format, .mp3)
        XCTAssertEqual(convert.olderIPods?.isOn, false)
        XCTAssertEqual(convert.setInConversion.map(\.title), ["Sample rate"])

        let copy = SetupPageValues(facts { $0.mode = .copyOriginals }).sending
        XCTAssertEqual(copy.mode, .copyOriginals)
        XCTAssertEqual(copy.formats, [])
        XCTAssertEqual(copy.bitrates, [])
        XCTAssertNil(copy.olderIPods)
        XCTAssertEqual(copy.setInConversion, [])
        XCTAssertFalse(copy.layouts.isEmpty, "copies are put in folders too")
        XCTAssertNotEqual(copy.modeNote, convert.modeNote)
    }

    func testBitrateOnlyWhereTheFormatHasOne() {
        for format in OutputFormat.allCases {
            let sending = SetupPageValues(facts { $0.outputFormat = format }).sending
            XCTAssertEqual(sending.bitrates.isEmpty, format.isLossless, format.rawValue)
        }
        let mp3 = SetupPageValues(facts()).sending
        XCTAssertEqual(mp3.bitrates.map(\.title), ["Automatic", "96 kbps", "128 kbps", "160 kbps", "192 kbps", "256 kbps", "320 kbps"])
        XCTAssertEqual(mp3.bitrate, 192)
    }

    func testAStoredValueNoPickerOffersIsShown() {
        let own = FolderTemplateConfig(preset: .custom, tokenOrder: [.year, .album])
        let sending = SetupPageValues(facts {
            $0.bitrateKbps = 64
            $0.sampleRateHz = 48_000
            $0.templateConfig = own
        }).sending
        XCTAssertEqual(sending.bitrate, 64)
        XCTAssertEqual(sending.bitrates.dropFirst().first?.title, "64 kbps", "in its place among the others")
        XCTAssertEqual(sending.layout, .custom)
        XCTAssertEqual(sending.layouts.map(\.title), ["With year", "Without", "My own"])
        XCTAssertEqual(sending.layoutNote, "1965, then Pastel Blues. Set while you send music, on the conversion screen (Open CNVRT). Choosing here replaces it.")
        XCTAssertEqual(sending.setInConversion.first?.value, "48 kHz")

        let none = SetupPageValues(facts { $0.bitrateKbps = nil }).sending
        XCTAssertNil(none.bitrate)
        XCTAssertEqual(none.bitrates.first?.title, "Automatic")
    }

    /// The template says one thing and the folders are not made from it.
    func testALayoutThatFollowsTheLibraryIsOnesOwn() {
        for mode in [FolderStructureMode.sourceRelative, .flat] {
            let sending = SetupPageValues(facts { $0.folderStructureMode = mode }).sending
            XCTAssertEqual(sending.layout, .custom, mode.rawValue)
            XCTAssertTrue(sending.layouts.contains { $0.value == .custom })
        }
        XCTAssertEqual(SetupPageValues(facts { $0.folderStructureMode = .flat }).sending.layoutNote,
                       "No folders. Set while you send music, on the conversion screen (Open CNVRT). Choosing here replaces it.")
        XCTAssertEqual(SetupPageValues(facts { $0.folderStructureMode = .sourceRelative }).sending.layoutNote,
                       "As in your library. Set while you send music, on the conversion screen (Open CNVRT). Choosing here replaces it.")
    }

    func testTheSampleRateSaysWhereItIsSet() {
        func line(_ format: OutputFormat, _ rate: Int?) -> SetupPageValues.Line? {
            SetupPageValues(facts { $0.outputFormat = format; $0.sampleRateHz = rate }).sending.setInConversion.first
        }
        XCTAssertEqual(line(.mp3, 44_100), .init(title: "Sample rate", value: "44.1 kHz", note: "Set while you send music, on the conversion screen (Open CNVRT)."))
        XCTAssertEqual(line(.flac, nil)?.value, "As in your library")
        XCTAssertNil(line(.opus, 44_100), "Opus has one of its own")
    }

    private func waiting(_ count: Int, madeAnew: Int = 0, changeable: Int = 0, away: Int = 0, job: DeviceJob? = nil,
                         _ change: (inout ExternalDeviceTransferSettings) -> Void = { _ in }) -> SetupPageValues.Waiting? {
        with(facts(change)) {
            $0.device.queue = queue(converted: count, others: 3)
            $0.device.job = job
            $0.waiting = DeviceWaitingSongs(count: count, madeAnew: madeAnew, changeable: changeable, withoutOriginal: away)
        }.sending.waiting
    }

    func testWaitingSongsSayWhatBecomesOfThem() throws {
        XCTAssertNil(waiting(0))
        let one = try XCTUnwrap(waiting(1)), many = try XCTUnwrap(waiting(12))
        XCTAssertEqual(one.title, "1 converted song is waiting")
        XCTAssertEqual(one.note, "The next Sync copies it as it is.")
        XCTAssertEqual(many.title, "12 converted songs are waiting")
        XCTAssertEqual(many.note, "The next Sync copies them as they are.")
        XCTAssertNil(many.again, "it would change nothing")

        // The format was changed since.
        XCTAssertEqual(waiting(12, madeAnew: 12)?.note, "The next Sync makes them anew in MP3, as the format or the song was changed since.")
        XCTAssertEqual(waiting(1, madeAnew: 1)?.note, "The next Sync makes it anew in MP3, as the format or the song was changed since.")
        XCTAssertNil(waiting(12, madeAnew: 12)?.again)

        // Something else was.
        let changeable = try XCTUnwrap(waiting(12, changeable: 12))
        XCTAssertEqual(changeable.note, "They stay as they were made. Convert Again makes them anew as set above.")
        XCTAssertEqual(changeable.again, DevicePageKey(title: "Convert Again", action: .convertAgain, isOn: true))
        XCTAssertEqual(waiting(1, changeable: 1)?.note, "It stays as it was made. Convert Again makes it anew as set above.")

        let mixed = try XCTUnwrap(waiting(12, madeAnew: 3, changeable: 4, away: 2))
        XCTAssertEqual(mixed.note, "The next Sync makes 3 of them anew in MP3, as the format or the song was changed since. "
                       + "4 stay as they were made. Convert Again makes those anew as set above. "
                       + "2 go as they are, as your own files were not found.")
        XCTAssertEqual(mixed.again?.isOn, true)
    }

    func testWaitingSongsOfADeviceThatTakesTheOriginals() throws {
        let copied = try XCTUnwrap(waiting(12, changeable: 12) { $0.mode = .copyOriginals })
        XCTAssertEqual(copied.again?.title, "Send Originals")
        XCTAssertEqual(copied.note, "They were converted before. Send Originals copies your own files in their place.")
        XCTAssertEqual(waiting(12, madeAnew: 12) { $0.mode = .copyOriginals }?.note,
                       "The next Sync copies your own files in their place.")
        XCTAssertNil(waiting(12, madeAnew: 12) { $0.mode = .copyOriginals }?.again)
    }

    func testWithEveryOriginalAwayTheKeyIsOffAndTheRowSaysWhy() {
        let away = waiting(12, away: 12)
        XCTAssertEqual(away?.again, DevicePageKey(title: "Convert Again", action: .convertAgain, isOn: false))
        XCTAssertEqual(away?.note, "Your own files were not found, so these go as they are.")
        XCTAssertEqual(waiting(1, away: 1)?.note, "Your own file was not found, so this one goes as it is.")
    }

    /// Nothing is said that nobody looked at.
    func testBeforeTheOriginalsWereLookedAt() {
        let values = with(facts()) { $0.device.queue = queue(converted: 12) }.sending.waiting
        XCTAssertEqual(values?.title, "12 converted songs are waiting")
        XCTAssertEqual(values?.note, "They go with the next Sync.")
        XCTAssertNil(values?.again)
        // A look at another queue.
        XCTAssertNil(with(facts()) {
            $0.device.queue = queue(converted: 12)
            $0.waiting = DeviceWaitingSongs(count: 3, madeAnew: 0, changeable: 3, withoutOriginal: 0)
        }.sending.waiting?.again)
    }

    func testConvertAgainAnswersInItsRow() {
        func answer(_ count: Int, kept: Int = 0, _ change: (inout ExternalDeviceTransferSettings) -> Void = { _ in }) -> SetupPageValues.Waiting? {
            with(facts(change)) {
                $0.device.queue = queue(converted: kept, others: count)
                $0.madeAnew = DeviceSongsMadeAnew(count: count, kept: kept)
            }.sending.waiting
        }
        XCTAssertEqual(answer(12), .init(title: "12 songs are to be converted again", note: "The next Sync makes them anew as set above.", again: nil))
        XCTAssertEqual(answer(1), .init(title: "1 song is to be converted again", note: "The next Sync makes it anew as set above.", again: nil))
        XCTAssertEqual(answer(10, kept: 2)?.note, "The next Sync makes them anew as set above. "
                       + "2 more go as they are, as your own files were not found.")
        XCTAssertEqual(answer(12) { $0.mode = .copyOriginals },
                       .init(title: "12 originals are to be sent", note: "The next Sync copies your own files.", again: nil))
    }

    func testConvertAgainWaitsForAnyJob() {
        for job in [DeviceJob.sync(of: nil, .starting), .sync(of: "OTHER", .starting)] {
            XCTAssertEqual(waiting(12, changeable: 12, job: job)?.again?.isOn, false)
        }
    }

    /// The switch says what it does for the format and the covers chosen.
    func testOlderIPodsSaysOnlyWhatItDoes() {
        func caption(_ format: OutputFormat, _ mode: ArtworkMode, cap: Int?, isOn: Bool = false) -> String? {
            SetupPageValues(facts {
                $0.outputFormat = format
                $0.artworkMode = mode
                $0.artworkMaxDimension = cap
                $0.deviceProfile = isOn ? .ipodLegacySafe : .generic
            }).sending.olderIPods?.caption
        }
        XCTAssertEqual(caption(.mp3, .compatReembed, cap: nil), "One steady bitrate, and covers no larger than 600 pixels.")
        XCTAssertEqual(caption(.mp3, .compatReembed, cap: 1_024), "One steady bitrate, and covers of about 300 KB at most.")
        XCTAssertEqual(caption(.mp3, .none, cap: 600), "One steady bitrate.")
        XCTAssertEqual(caption(.aac, .compatReembed, cap: nil), "Covers no larger than 600 pixels.")
        XCTAssertEqual(caption(.alac, .compatReembed, cap: 300), "Covers of about 300 KB at most.")
        // It would do nothing, whatever is saved.
        for isOn in [true, false] {
            XCTAssertNil(caption(.aac, .none, cap: nil, isOn: isOn))
            XCTAssertNil(caption(.flac, .preserve, cap: 600, isOn: isOn))
            XCTAssertNil(caption(.wav, .compatReembed, cap: 600, isOn: isOn), "a WAV holds no picture")
        }
    }

    func testAlbumsLeftAlone() {
        let none = SetupPageValues(facts()).sending
        XCTAssertEqual(none.leftAloneNote, "None")
        XCTAssertNil(none.askAgain)
        XCTAssertEqual(with(facts()) { $0.leftAloneCount = 1 }.sending.leftAloneNote, "1 album you said not to ask about again")
        let two = with(facts()) { $0.leftAloneCount = 2 }.sending
        XCTAssertEqual(two.leftAloneNote, "2 albums you said not to ask about again")
        XCTAssertEqual(two.askAgain, DevicePageKey(title: "Ask Again", action: .askAgainAboutAlbums, isOn: true))
    }

    func testLayoutOnlyForARockboxIPod() {
        let iPod = SetupPageValues(facts()).sending
        XCTAssertEqual(iPod.layouts.map(\.title), ["With year", "Without"])
        XCTAssertEqual(iPod.layout, .podBoxRecommended)
        XCTAssertEqual(iPod.layoutNote, "Nina Simone, then 1965 Pastel Blues")
        XCTAssertEqual(SetupPageValues(facts { $0.templateConfig = RockboxLayoutPreset.artistAlbum.template! }).sending.layoutNote,
                       "Nina Simone, then Pastel Blues")

        for kind in ExternalDeviceKind.allCases where kind != .rockboxIPod {
            let sending = SetupPageValues(facts(kind: kind)).sending
            XCTAssertEqual(sending.layouts, [], kind.rawValue)
            XCTAssertEqual(sending.setInConversion.map(\.title), ["Folder layout", "Sample rate"])
            XCTAssertEqual(sending.setInConversion.first?.value, "Nina Simone, then 1965 Pastel Blues")
        }
        // Songs that are only copied never come by the conversion screen.
        XCTAssertEqual(SetupPageValues(facts(kind: .sdCard) { $0.mode = .copyOriginals }).sending.setInConversion.map(\.note),
                       ["Only for a device that converts can it be changed."])
    }

    // MARK: What was tried

    func testTriesSayWorksOrNotYet() {
        let all: Set<String> = [DeviceFirstTry.picture.check, DeviceFirstTry.playlists.check, DeviceFirstTry.removal.check,
                                FirmwareActions.m16aCheck]
        let names = ["Artist pictures", "Playlists", "Removing music", "Changing the firmware"]
        let none = SetupPageValues(facts()).tries
        XCTAssertEqual(none.map(\.title), names)
        XCTAssertEqual(none.map(\.state), Array(repeating: "Not yet", count: 4))
        XCTAssertEqual(none.map(\.key), Array(repeating: "Show Me How", count: 4))
        XCTAssertEqual(none.map(\.action), [.showTry(.picture), .showTry(.playlists), .showTry(.removal), .showFirmwareTry])

        let passed = SetupPageValues(facts(passed: all)).tries
        XCTAssertEqual(passed.map(\.state), Array(repeating: "Works", count: 4))
        XCTAssertEqual(passed.map(\.key), Array(repeating: "Try Again", count: 4))
        XCTAssertEqual(passed.map(\.action), [.showTry(.picture), .showTry(.playlists), .showTry(.removal), .openPage(.firmware)])

        // Known by its name it may be another one than it was passed on.
        XCTAssertEqual(SetupPageValues(facts(matched: false, passed: all)).tries.map(\.works), Array(repeating: false, count: 4))
        XCTAssertEqual(SetupPageValues(facts(connected: false, passed: all)).tries.map(\.works), Array(repeating: true, count: 4))
        XCTAssertEqual(SetupPageValues(facts(passed: [DeviceFirstTry.removal.check])).tries.map(\.works), [false, false, true, false])
    }

    /// A row leads to a card, so there is none without one.
    func testOnlyTheTriesTheDeviceHas() {
        XCTAssertEqual(with(facts()) { $0.device.takesArtistPictures = false }.tries.map(\.title),
                       ["Removing music", "Changing the firmware"], "it does not run PodBox")
        XCTAssertEqual(SetupPageValues(facts(kind: .sdCard)).tries.map(\.title), ["Removing music"])
    }

    // MARK: This iPod

    func testKnownByNameLeadsToChoose() {
        let known = SetupPageValues(facts())
        XCTAssertNil(known.message)
        XCTAssertNil(known.mainKey)
        XCTAssertNil(known.device.nameNote)
        XCTAssertEqual(known.device.place, "/Volumes/IPOD")

        let byName = SetupPageValues(facts(matched: false))
        XCTAssertEqual(byName.mainKey, .chooseRoot)
        XCTAssertEqual(byName.message, DevicePageMessage(
            text: "CrateDigger knows this iPod only by its name, and another one can have the same. "
                + "Until you choose its disk, Sync only copies to it.", key: nil),
                       "the key is at Where it is")
        XCTAssertEqual(byName.device.choosePlace, DevicePageKey(title: "Choose…", action: .chooseRoot, isOn: true))
        XCTAssertEqual(byName.device.nameNote, "CrateDigger finds it by this name until you choose where it is.")

        let without = with(facts(connected: false)) {
            $0.device.hasPlace = false
            $0.profile.rootDisplayPath = nil
            $0.profile.volumeUUID = nil
        }
        XCTAssertEqual(without.mainKey, .chooseRoot)
        XCTAssertEqual(without.device.place, "Not chosen yet")
    }

    func testWhileSyncingFourAreOffWithTheReason() {
        let values = with(facts()) { $0.device.job = .sync(of: nil, .starting) }
        XCTAssertFalse(values.device.canChange)
        XCTAssertFalse(values.device.choosePlace.isOn)
        XCTAssertFalse(values.upkeep.remove.isOn)
        XCTAssertEqual(values.device.lead, "Kind, place, music folder and Remove are off while this iPod syncs. "
                       + "Other changes count from the next Sync.")
        XCTAssertNil(values.message)
        XCTAssertNil(values.upkeep.whyNot, "it is said above")

        // Of another one: only what needs the devices to be free.
        let other = with(facts()) { $0.device.job = .sync(of: "OTHER", .starting) }
        XCTAssertTrue(other.device.canChange)
        XCTAssertTrue(other.device.choosePlace.isOn)
        XCTAssertFalse(other.upkeep.remove.isOn)
        XCTAssertFalse(other.upkeep.clearNow.isOn)
        XCTAssertEqual(other.device.lead, "Clear Now… and Remove are off until the job in the bar below is done.")
        XCTAssertNil(other.upkeep.whyNot)
    }

    func testWhileFirmwareWorkHasItNothingMovesUnderIt() {
        let values = with(facts()) { $0.device.firmwareHoldLine = FirmwareSheetText.paneLine(isSilent: false) }
        XCTAssertEqual(values.message, DevicePageMessage(
            text: "The iPod's firmware is being changed. Keep it plugged in; this page works again afterwards.", key: nil))
        XCTAssertFalse(values.device.canChange)
        XCTAssertFalse(values.device.choosePlace.isOn)
        XCTAssertFalse(values.upkeep.remove.isOn)
        XCTAssertFalse(values.upkeep.clearNow.isOn)
        XCTAssertNil(values.mainKey)
        XCTAssertEqual(values.device.lead, "Kind, place, music folder, Clear Now… and Remove are off until its firmware is done.")
    }

    /// Nothing on this page has to be read from the iPod.
    func testUnpluggedItCanStillBeChanged() {
        let values = SetupPageValues(facts(connected: false))
        XCTAssertEqual(values.message, DevicePageMessage(
            text: "Your iPod is not connected. What you change here is saved all the same.", key: nil))
        XCTAssertTrue(values.device.canChange)
        XCTAssertTrue(values.upkeep.remove.isOn)
        XCTAssertFalse(values.upkeep.clearNow.isOn)
        XCTAssertNil(values.mainKey)
    }

    func testAnEmptyMusicFolderIsTheTopOfTheDisk() {
        let values = with(facts()) { $0.profile.musicDirectorySubpath = "" }
        XCTAssertEqual(values.device.musicFolder, "")
        XCTAssertEqual(values.device.musicFolderNote, "Empty is the top of its disk. Music already there is not moved.")
    }

    // MARK: Upkeep

    func testClearingIsOffWhereMacOSLeavesNoFiles() {
        let values = with(facts()) {
            $0.collectsMacFiles = false
            $0.isClearingChecked = false
        }
        XCTAssertFalse(values.upkeep.clears.canChange)
        XCTAssertFalse(values.upkeep.clearNow.isOn)
        XCTAssertEqual(values.upkeep.macLeftovers, "macOS leaves them only on disks in the FAT or exFAT format. This one has another.")

        let away = SetupPageValues(facts(connected: false))
        XCTAssertFalse(away.upkeep.clears.canChange)
        XCTAssertFalse(away.upkeep.clearNow.isOn)
        XCTAssertNotEqual(away.upkeep.macLeftovers, values.upkeep.macLeftovers, "nobody knows its disk now")
        XCTAssertNil(away.upkeep.whyNot, "the page says that it is away")
    }

    func testEachOfTheTwoSaysWhereItLooks() {
        let upkeep = SetupPageValues(facts()).upkeep
        XCTAssertEqual(upkeep.macLeftovers, "Small hidden files that macOS leaves. Clear Now… looks on the whole disk and asks first. "
                       + "A copy is kept on this Mac.")
        XCTAssertEqual(upkeep.clears.title, "Clear Mac leftovers after each Sync")
        XCTAssertEqual(upkeep.clears.caption, "Only in the folders music was sent to.")
    }

    func testAfterEachTransferWaitsForACheckedCleanup() {
        let first = with(facts()) { $0.isClearingChecked = false }.upkeep
        XCTAssertFalse(first.clears.isOn)
        XCTAssertFalse(first.clears.canChange)
        XCTAssertTrue(first.clearNow.isOn)
        XCTAssertEqual(first.whyNot, "Press Clear Now… first and look at what it finds. Then this can be switched on.")

        let checked = SetupPageValues(facts()).upkeep
        XCTAssertTrue(checked.clears.canChange)
        XCTAssertNil(checked.whyNot)

        // One that is on already stays on, and can be switched off anywhere.
        for state in [facts(), facts(connected: false), facts(matched: false)] {
            let on = with(state) {
                $0.device.preferences.appleDoubleCleanup = true
                $0.isClearingChecked = false
                $0.collectsMacFiles = false
            }.upkeep
            XCTAssertTrue(on.clears.isOn)
            XCTAssertTrue(on.clears.canChange)
            XCTAssertNil(on.whyNot)
        }
        XCTAssertFalse(SetupPageValues(facts(matched: false)).upkeep.clears.canChange, "it may be another disk")
    }

    func testOnlyTheOwnersCleanupOfThisDiskCounts() {
        func record(_ kind: DeviceFileRecord.Kind, _ reason: DeviceDeleteReason, volume: String?) -> DeviceFileRecord {
            DeviceFileRecord(relativePath: "Music/._One.mp3", kind: kind, role: reason.rawValue, volumeUUID: volume, sessionID: UUID())
        }
        let cleared = record(.deleted, .appleDouble, volume: "1111")
        XCTAssertTrue(MacFilesCleared.wasDone(in: [cleared], volumeUUID: "1111"))
        XCTAssertFalse(MacFilesCleared.wasDone(in: [cleared], volumeUUID: "2222"))
        XCTAssertFalse(MacFilesCleared.wasDone(in: [cleared], volumeUUID: nil))
        XCTAssertFalse(MacFilesCleared.wasDone(in: [record(.deleted, .appleDouble, volume: nil)], volumeUUID: nil))
        XCTAssertFalse(MacFilesCleared.wasDone(in: [record(.deleted, .ownedByCrateDigger, volume: "1111")], volumeUUID: "1111"))
        XCTAssertFalse(MacFilesCleared.wasDone(in: [], volumeUUID: "1111"))
    }

    func testTheMacFilesNoteKeepsItsText() throws {
        let text = try XCTUnwrap(DeviceCleanupSummary.mountHint(count: 3))
        func noted(_ change: (inout SetupPageFacts) -> Void = { _ in }) -> SetupPageValues {
            with(facts()) {
                $0.device.notes = [PodBoxNote(kind: .playLogOff, text: "Another."), PodBoxNote(kind: .macFiles, text: text)]
                change(&$0)
            }
        }
        XCTAssertEqual(noted().upkeep.macFiles, text)
        XCTAssertEqual(noted().mainKey, .clearMacFiles)
        XCTAssertNil(noted { $0.device.job = .sync(of: "OTHER", .starting) }.mainKey, "its key is off")
        XCTAssertNil(noted { $0.device.queue = queue(converted: 1) }.mainKey, "Sync is lit")
        XCTAssertNil(SetupPageValues(facts()).upkeep.macFiles)
        XCTAssertNil(SetupPageValues(facts()).mainKey)
        // Its place comes first.
        XCTAssertEqual(noted { $0.device.isMatchedByUUID = false }.mainKey, .chooseRoot)
    }

    func testLookingForFirmwareIsForEveryIPod() {
        XCTAssertEqual(SetupPageValues(facts()).upkeep.looksDaily,
                       DevicePageSwitch(title: "Look for new firmware once a day", isOn: true, canChange: true, caption: "For every iPod."))
        XCTAssertEqual(with(facts()) { $0.looksDailyForFirmware = false }.upkeep.looksDaily?.isOn, false)
        XCTAssertNil(SetupPageValues(facts(kind: .sdCard)).upkeep.looksDaily)
    }

    func testRemoveSaysWhatItForgets() {
        let upkeep = SetupPageValues(facts()).upkeep
        XCTAssertEqual(upkeep.remove, DevicePageKey(title: "Remove This iPod…", action: .remove, isOn: true))
        XCTAssertEqual(upkeep.removeQuestion, .init(
            title: "Remove IPOD?",
            message: "CrateDigger forgets its settings, what you ticked for it and what you tried on it. "
                + "If you add it again, Sync no longer removes what it copied before. Nothing on the iPod is touched.",
            key: "Remove"))
        func message(_ waiting: Int) -> String {
            with(facts()) { $0.device.queue = queue(converted: waiting) }.upkeep.removeQuestion.message
        }
        XCTAssertTrue(message(1).contains("The song that waits for it is not sent."), message(1))
        XCTAssertTrue(message(12).contains("The 12 songs that wait for it are not sent."), message(12))
        XCTAssertTrue(message(12).hasSuffix("Nothing on the iPod is touched."), message(12))
        // It can go while it is away.
        XCTAssertTrue(SetupPageValues(facts(connected: false)).upkeep.remove.isOn)
    }

    // MARK: Words

    func testNotAnIPodSaysDevice() {
        for kind in ExternalDeviceKind.allCases where kind != .rockboxIPod {
            for state in [facts(kind: kind), facts(kind: kind, connected: false), facts(kind: kind, matched: false)] {
                let values = with(state) {
                    $0.device.queue = queue(converted: 2)
                    $0.waiting = DeviceWaitingSongs(count: 2, madeAnew: 0, changeable: 1, withoutOriginal: 1)
                }
                XCTAssertEqual(values.device.title, "This device")
                XCTAssertEqual(values.upkeep.remove.title, "Remove This Device…")
                for words in PageWords.of(values) where !Self.maySayIPod(words) {
                    XCTAssertFalse(words.contains("iPod"), words)
                }
            }
        }
        XCTAssertEqual(SetupPageValues(facts()).device.title, "This iPod")
        XCTAssertEqual(with(facts(kind: .sdCard)) { $0.device.hasBuildForIPod = true }.device.title, "This iPod")
    }

    /// The kinds to choose from, and what older iPods play.
    private static func maySayIPod(_ words: String) -> Bool {
        words == ExternalDeviceKind.rockboxIPod.title || words.contains("lder iPods")
    }

    func testNoWordOfTheDevelopers() {
        let states = [facts(), facts(connected: false), facts(matched: false), facts(kind: .sdCard),
                      facts { $0.mode = .copyOriginals }, facts { $0.folderStructureMode = .flat }]
        for state in states {
            let waiting = with(state) {
                $0.device.queue = queue(converted: 4)
                $0.waiting = DeviceWaitingSongs(count: 4, madeAnew: 1, changeable: 1, withoutOriginal: 1)
            }
            for words in PageWords.of(waiting) {
                for word in ["staged", "bake", "profile", "root", "UUID", "metadata", "legacy", "M5", "M16", "._", "volume", "—", "–",
                             "twin", "subpath", "Preferences"] {
                    XCTAssertFalse(words.contains(word), words)
                }
                XCTAssertFalse(words.contains("player"), words)
            }
        }
    }
}
