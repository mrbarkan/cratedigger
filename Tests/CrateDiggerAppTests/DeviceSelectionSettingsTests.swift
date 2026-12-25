#if canImport(XCTest)
import CrateDiggerCore
import XCTest
@testable import CrateDiggerApp

/// A convert-mode device run is seeded into the CNVRT cockpit from the
/// device's settings, and the cockpit's selection is then the truth for the
/// run: the device review plans with settings built back from it. The two
/// directions must agree, or the review compares against a layout or art the
/// run never writes.
final class DeviceSelectionSettingsTests: XCTestCase {

    private func userSelection() -> ConversionOptionsSelection {
        ConversionOptionsSelection(
            batchScope: .queue,
            outputFormat: .flac,
            bitrate: nil,
            sampleRate: 96_000,
            bitDepth: 24,
            flacCompressionLevel: 8,
            artworkMode: .preserve,
            artworkMaxDimension: nil,
            folderStructureMode: .flat,
            applyMode: .applyAll,
            templatePreset: .yearArtistAlbum,
            tokenOrder: FolderTokenOrder.normalize(TemplatePreset.yearArtistAlbum.defaultTokenOrder),
            separators: []
        )
    }

    private func deviceSettings() -> ExternalDeviceTransferSettings {
        ExternalDeviceTransferSettings(
            mode: .convertDuringTransfer,
            outputFormat: .mp3,
            bitrateKbps: 256,
            sampleRateHz: 44_100,
            artworkMaxDimension: 500,
            artworkMode: .none,
            writesFolderCoverArt: true,
            deviceProfile: .ipodLegacySafe,
            folderStructureMode: .metadataTemplate,
            templateConfig: FolderTemplateConfig(
                preset: .artistYearAlbum,
                tokenOrder: FolderTokenOrder.normalize(TemplatePreset.artistYearAlbum.defaultTokenOrder),
                separators: [.space, .slash]
            )
        )
    }

    func testSelectionRoundTripsThroughSettings() {
        let settings = deviceSettings()
        let seeded = userSelection().seeded(from: settings)
        XCTAssertEqual(seeded.deviceTransferSettings(over: settings), settings)
    }

    /// The device's stored art mode reaches the cockpit (a Strip device used
    /// to get there only by an override for Rockbox), and the archival knobs
    /// a device stores nothing for are not carried onto it.
    func testSeedingTakesTheDevicesArtAndLayout() {
        let seeded = userSelection().seeded(from: deviceSettings())
        XCTAssertEqual(seeded.outputFormat, .mp3)
        XCTAssertEqual(seeded.bitrate, 256)
        XCTAssertEqual(seeded.sampleRate, 44_100)
        XCTAssertEqual(seeded.artworkMode, ArtworkMode.none)
        XCTAssertEqual(seeded.artworkMaxDimension, 500)
        XCTAssertEqual(seeded.folderStructureMode, .metadataTemplate)
        XCTAssertEqual(seeded.templatePreset, .artistYearAlbum)
        XCTAssertEqual(seeded.separators, [.space, .slash])
        XCTAssertNil(seeded.bitDepth)
        XCTAssertNil(seeded.flacCompressionLevel)
        // What the device doesn't decide stays the user's.
        XCTAssertEqual(seeded.batchScope, .queue)
        XCTAssertEqual(seeded.applyMode, .applyAll)
    }

    /// Changes made in the cockpit after seeding are what the run writes; the
    /// settings the selection has no row for stay the device's.
    func testCockpitChangesReachTheSettingsAndTheRestStaysTheDevices() {
        let base = deviceSettings()
        var selection = userSelection().seeded(from: base)
        selection.outputFormat = .aac
        selection.bitrate = 128
        selection.artworkMode = .compatReembed
        selection.artworkMaxDimension = 300
        selection.folderStructureMode = .flat

        let settings = selection.deviceTransferSettings(over: base)
        XCTAssertEqual(settings.outputFormat, .aac)
        XCTAssertEqual(settings.bitrateKbps, 128)
        XCTAssertEqual(settings.artworkMode, .compatReembed)
        XCTAssertEqual(settings.artworkMaxDimension, 300)
        XCTAssertEqual(settings.folderStructureMode, .flat)
        XCTAssertTrue(settings.writesFolderCoverArt)
        XCTAssertEqual(settings.deviceProfile, .ipodLegacySafe)
    }

    /// The Folder Art row is seeded from the device and goes back to it: what
    /// the review compares (the stored switch) is what the cockpit showed.
    func testFolderArtSwitchSeedsAndReturns() {
        let base = deviceSettings()
        var selection = userSelection().seeded(from: base)
        XCTAssertTrue(selection.writesFolderCoverArt)

        selection.writesFolderCoverArt = false
        XCTAssertFalse(selection.deviceTransferSettings(over: base).writesFolderCoverArt)

        var off = base
        off.writesFolderCoverArt = false
        XCTAssertFalse(userSelection().seeded(from: off).writesFolderCoverArt)
    }

    /// A selection saved before the switch existed decodes with it off, and
    /// one saved with it keeps it.
    func testSelectionDecodesWithoutTheFolderArtKey() throws {
        var selection = userSelection()
        selection.writesFolderCoverArt = true
        let encoded = try JSONEncoder().encode(selection)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["writesFolderCoverArt"] as? Bool, true)
        XCTAssertTrue(try JSONDecoder().decode(ConversionOptionsSelection.self, from: encoded).writesFolderCoverArt)

        object.removeValue(forKey: "writesFolderCoverArt")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ConversionOptionsSelection.self, from: legacy)
        XCTAssertFalse(decoded.writesFolderCoverArt)
        XCTAssertEqual(decoded.outputFormat, .flac)
    }

    /// The PodBox layout drops the year from an undated album's folder. The
    /// cockpit carries that rule there and back, and every planner reads it
    /// from the one `templateConfig`, so the layout reads back as the
    /// preset (not Custom) and never writes "Unknown Year" folders.
    func testPodBoxLayoutRoundTripsWithItsMissingYearRule() throws {
        var base = deviceSettings()
        base.templateConfig = try XCTUnwrap(RockboxLayoutPreset.podBoxRecommended.template)
        let seeded = userSelection().seeded(from: base)
        XCTAssertTrue(seeded.omitsMissingYear)
        XCTAssertEqual(seeded.templateConfig, base.templateConfig)
        let back = seeded.deviceTransferSettings(over: base)
        XCTAssertEqual(back, base)
        XCTAssertEqual(RockboxLayoutPreset.matching(back.templateConfig), .podBoxRecommended)

        let undated = LoadedTrack(
            track: AudioTrack(fileURL: URL(fileURLWithPath: "/Src/Air/01.flac"), title: "One", artist: "Air",
                              album: "Demos"),
            metadata: ConversionMetadata(title: "One", artist: "Air", albumArtist: "Air", album: "Demos"))
        let folder = OutputPathPlanner().buildOutputSubpath(for: undated, templateConfig: seeded.templateConfig)
        XCTAssertFalse(folder.contains("Unknown Year"), folder)

        // Saved and read back, as the last selection is.
        let decoded = try JSONDecoder().decode(ConversionOptionsSelection.self, from: JSONEncoder().encode(seeded))
        XCTAssertTrue(decoded.omitsMissingYear)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(seeded)) as? [String: Any])
        legacy.removeValue(forKey: "omitsMissingYear")
        XCTAssertFalse(try JSONDecoder().decode(ConversionOptionsSelection.self,
                                                from: JSONSerialization.data(withJSONObject: legacy)).omitsMissingYear)
    }

    /// A run from the cockpit always converts, whatever the stored mode says
    /// by the time Go is pressed: the planner then names files by the output
    /// format, as the jobs write them.
    func testSettingsAlwaysConvert() {
        var base = deviceSettings()
        base.mode = .copyOriginals
        let settings = userSelection().seeded(from: base).deviceTransferSettings(over: base)
        XCTAssertEqual(settings.mode, .convertDuringTransfer)
    }

    // MARK: A send waiting in CNVRT while its device changes

    /// A device saved in a store of its own, and a send to it waiting in CNVRT.
    @MainActor
    private func waitingSend(_ settings: ExternalDeviceTransferSettings) throws
        -> (prefs: PreferencesStore, defaults: UserDefaults, pending: PendingDeviceConversion, selection: ConversionOptionsSelection) {
        let suite = "DeviceSelectionSettings.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let prefs = PreferencesStore(defaults: defaults)
        let profile = ExternalDeviceProfile(name: "IPOD", kind: .rockboxIPod, transferSettings: settings)
        prefs.addExternalDeviceProfile(profile)
        let pending = PendingDeviceConversion(profileID: profile.id, deviceName: "IPOD",
                                              destinationRoot: URL(fileURLWithPath: "/nowhere"), tracks: [],
                                              openedSettings: settings)
        return (prefs, defaults, pending, userSelection().seeded(from: settings))
    }

    @MainActor
    func testABitrateChangedOnTheDeviceReachesTheSendAndKeepsItsFormat() throws {
        var (prefs, _, pending, selection) = try waitingSend(deviceSettings())
        selection.outputFormat = .flac
        selection.bitDepth = 24
        let changed = try XCTUnwrap(prefs.changeExternalDeviceProfile(pending.profileID) {
            $0.transferSettings.bitrateKbps = 128
        })

        pending.follow(changed, selection: &selection)

        XCTAssertEqual(selection.outputFormat, .flac)
        XCTAssertEqual(selection.bitrate, 128)
        XCTAssertEqual(selection.bitDepth, 24, "a device stores no depth, so none was changed on it")
        XCTAssertEqual(pending.openedSettings, changed.transferSettings)

        pending.keep(selection, in: prefs)
        let kept = try XCTUnwrap(prefs.savedExternalDeviceProfiles.first).transferSettings
        XCTAssertEqual(kept.outputFormat, .flac)
        XCTAssertEqual(kept.bitrateKbps, 128)
    }

    /// The device keeps a layout of three tokens, which the cockpit pads to five.
    @MainActor
    func testASendCancelledUnchangedLeavesTheDeviceByteForByte() throws {
        var settings = deviceSettings()
        settings.mode = .copyOriginals
        settings.templateConfig = FolderTemplateConfig(preset: .artistYearAlbum,
                                                       tokenOrder: TemplatePreset.artistYearAlbum.defaultTokenOrder)
        var (prefs, defaults, pending, selection) = try waitingSend(settings)
        let key = "cratedigger.externalDevices.profiles"
        let before = try XCTUnwrap(defaults.data(forKey: key))
        pending.keep(selection, in: prefs)
        XCTAssertEqual(defaults.data(forKey: key), before)

        // Nor does a change of something else give the layout another form.
        pending.follow(try XCTUnwrap(prefs.savedExternalDeviceProfiles.first), selection: &selection)
        selection.bitrate = 128
        pending.keep(selection, in: prefs)
        settings.bitrateKbps = 128
        XCTAssertEqual(prefs.savedExternalDeviceProfiles.first?.transferSettings, settings)
    }

    /// What was picked in CNVRT and never seen by the device's page is written
    /// beside what changed there, not over it.
    @MainActor
    func testKeepingTheCockpitsChangesLeavesTheOthers() throws {
        var (prefs, _, pending, selection) = try waitingSend(deviceSettings())
        selection.outputFormat = .flac
        prefs.changeExternalDeviceProfile(pending.profileID) {
            $0.transferSettings.artworkMaxDimension = 600
            $0.transferSettings.mode = .copyOriginals
        }
        pending.keep(selection, in: prefs)
        var expected = deviceSettings()
        expected.outputFormat = .flac
        expected.artworkMaxDimension = 600
        expected.mode = .copyOriginals
        XCTAssertEqual(prefs.savedExternalDeviceProfiles.first?.transferSettings, expected)
    }

    /// The rows changed again while a send runs: what the send wrote on the
    /// device as it started does not come back to the panel as a change of it.
    @MainActor
    func testWhatWasPickedDuringARunStays() throws {
        var (prefs, _, pending, selection) = try waitingSend(deviceSettings())
        selection.outputFormat = .flac
        pending.keep(selection, in: prefs)
        selection.outputFormat = .aac

        let saved = try XCTUnwrap(prefs.savedExternalDeviceProfiles.first)
        XCTAssertEqual(saved.transferSettings.outputFormat, .flac)
        pending.follow(saved, selection: &selection)
        XCTAssertEqual(selection.outputFormat, .aac)
    }

    /// Re-embed picked in CNVRT and sent; while the send runs, the device is set
    /// to Keep in Preferences.
    @MainActor
    func testAChangeOfTheDeviceDuringARunStays() throws {
        var (prefs, _, pending, selection) = try waitingSend(deviceSettings())
        selection.artworkMode = .compatReembed
        pending.keep(selection, in: prefs)
        let changed = try XCTUnwrap(prefs.changeExternalDeviceProfile(pending.profileID) {
            $0.transferSettings.artworkMode = .preserve
        })
        pending.follow(changed, selection: &selection)
        XCTAssertEqual(selection.artworkMode, .preserve)

        pending.keep(selection, in: prefs)
        XCTAssertEqual(prefs.savedExternalDeviceProfiles.first?.transferSettings.artworkMode, .preserve)
    }

    /// FLAC picked in the Convert Selected sheet while the bitrate changed on
    /// the device, sent, and the route then cancelled in CNVRT.
    @MainActor
    func testWhatTheSheetSentIsNotUndoneByTheNextCancel() throws {
        var (prefs, _, pending, selection) = try waitingSend(deviceSettings())
        let opened = pending.openedSettings
        var sheet = selection
        sheet.outputFormat = .flac
        sheet.bitDepth = 24
        let changed = try XCTUnwrap(prefs.changeExternalDeviceProfile(pending.profileID) {
            $0.transferSettings.bitrateKbps = 128
        })
        pending.follow(changed, selection: &selection)

        selection = pending.selection(fromSheet: sheet, openedAs: opened)
        XCTAssertEqual(selection.outputFormat, .flac)
        XCTAssertEqual(selection.bitrate, 128)
        XCTAssertEqual(selection.bitDepth, 24)

        for _ in ["SEND", "CANCEL"] {
            pending.keep(selection, in: prefs)
            let kept = try XCTUnwrap(prefs.savedExternalDeviceProfiles.first).transferSettings
            XCTAssertEqual(kept.outputFormat, .flac)
            XCTAssertEqual(kept.bitrateKbps, 128)
        }
    }

    /// The sheet has no row for the art mode or the separators: it hands them
    /// on for a device, which keeps them, and not for an ordinary conversion,
    /// which would lose its covers without a word.
    @MainActor
    func testTheSheetHandsOnTheArtModeOnlyForADevice() {
        var opened = userSelection()
        opened.artworkMode = .none
        opened.separators = [.space]
        func built(isForDevice: Bool) -> ConversionOptionsSelection {
            ConversionOptionsSheetView(initialSelection: opened, outputFormats: [], bitrateOptions: [],
                                       sampleRateOptions: [], isForDevice: isForDevice) { _ in }.buildSelection()
        }
        XCTAssertEqual(built(isForDevice: true).artworkMode, ArtworkMode.none)
        XCTAssertEqual(built(isForDevice: true).separators, [.space])
        XCTAssertEqual(built(isForDevice: false).artworkMode, .preserve)
        XCTAssertEqual(built(isForDevice: false).separators, [])
    }

    // MARK: Where the send goes

    private func track(_ name: String) -> LoadedTrack {
        LoadedTrack(track: AudioTrack(fileURL: URL(fileURLWithPath: "/Src/\(name).flac"), title: name, artist: "Air",
                                      album: "Demos"),
                    metadata: ConversionMetadata(title: name, artist: "Air", albumArtist: "Air", album: "Demos"))
    }

    private let root = URL(fileURLWithPath: "/nowhere/IPOD", isDirectory: true)

    private func device(_ id: UUID = UUID(), name: String = "IPOD", folder: String = "Music") -> ExternalDeviceProfile {
        ExternalDeviceProfile(id: id, name: name, kind: .rockboxIPod, rootDisplayPath: root.path,
                              musicDirectorySubpath: folder, transferSettings: deviceSettings())
    }

    func testAnotherMusicFolderKeepsTheTracksThatWait() {
        let iPod = device()
        var waiting = PendingDeviceConversion(to: iPod, mountedAt: root, tracks: [track("One")], joining: nil)
        waiting.openedSettings.bitrateKbps = 96

        let next = PendingDeviceConversion(to: device(iPod.id, folder: "Songs"), mountedAt: root,
                                           tracks: [track("Two")], joining: waiting)
        XCTAssertEqual(next.tracks.map(\.track.title), ["One", "Two"])
        XCTAssertEqual(next.destinationRoot.path, "/nowhere/IPOD/Songs")
        XCTAssertEqual(next.openedSettings.bitrateKbps, 96)

        let other = PendingDeviceConversion(to: device(), mountedAt: root, tracks: [track("Two")], joining: waiting)
        XCTAssertEqual(other.tracks.map(\.track.title), ["Two"])
    }

    func testAWaitingSendFollowsTheNameAndTheMusicFolder() {
        let iPod = device()
        var waiting = PendingDeviceConversion(to: iPod, mountedAt: root, tracks: [track("One")], joining: nil)
        var selection = userSelection().seeded(from: iPod.transferSettings)
        waiting.follow(device(iPod.id, name: "Kitchen", folder: "Songs"), selection: &selection)
        XCTAssertEqual(waiting.deviceName, "Kitchen")
        XCTAssertEqual(waiting.destinationRoot.path, "/nowhere/IPOD/Songs")
        XCTAssertEqual(waiting.tracks.count, 1)
    }

    // MARK: Another disk

    @MainActor
    func testADiskWithoutAnIDIsAskedAboutWhenTheDeviceHasOne() throws {
        var iPod = device()
        XCTAssertNil(LibraryViewModel.newDiskQuestion(for: iPod, volumeUUID: nil), "there is no ID to lose")
        iPod.volumeUUID = "1111"
        XCTAssertNil(LibraryViewModel.newDiskQuestion(for: iPod, volumeUUID: "1111"))
        XCTAssertNil(LibraryViewModel.newDiskQuestion(for: iPod, volumeUUID: "2222"), "nothing was tried")

        let loses = try XCTUnwrap(LibraryViewModel.newDiskQuestion(for: iPod, volumeUUID: nil))
        XCTAssertTrue(loses.message.contains("no ID"), loses.message)
        XCTAssertFalse(loses.message.contains("tried"), "nothing was: \(loses.message)")

        iPod.changePodBox { $0.passedChecks = ["M5"] }
        let both = try XCTUnwrap(LibraryViewModel.newDiskQuestion(for: iPod, volumeUUID: nil))
        XCTAssertTrue(both.message.contains("no ID"), both.message)
        XCTAssertTrue(both.message.contains("tried again"), both.message)
        let tries = try XCTUnwrap(LibraryViewModel.newDiskQuestion(for: iPod, volumeUUID: "2222"))
        XCTAssertFalse(tries.message.contains("no ID"), tries.message)
    }
}
#endif
