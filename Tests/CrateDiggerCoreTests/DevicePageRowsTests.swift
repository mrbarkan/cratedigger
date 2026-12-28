import XCTest
@testable import CrateDiggerCore

/// Nothing Preferences ▸ Devices shows about ticks, plays, playlists, pictures
/// and covers may get lost on the way to the pages: every row of those
/// sections, read from their source, has a place here. Goes with them.
final class DevicePageRowsTests: XCTestCase {
    private struct Place {
        /// How the old row begins.
        let old: String
        /// Where it is now.
        let new: String
        /// What the page has there, from a device that has everything.
        let value: Any?

        init(_ old: String, _ new: String, _ value: Any?) {
            self.old = old
            self.new = new
            self.value = value
        }
    }

    private var device: DeviceOverviewFacts {
        var facts = DeviceOverviewFacts(kind: .rockboxIPod, deviceName: "IPOD", isConnected: true, isMatchedByUUID: true)
        facts.takesPlaylists = true
        facts.takesArtistPictures = true
        facts.preferences.keptPlaylists = [KeptPlaylist(kind: .crate, name: "Jazz")]
        facts.preferences.keptListsAreIncomplete = true
        facts.preferences.artistPictures = .artworkFolder
        facts.preferences.passedChecks = ["M7"]
        facts.notes = [PodBoxNote(kind: .artistArtOff, text: "Off.")]
        return facts
    }

    private var places: [Place] {
        var facts = MusicPageFacts(device: device)
        facts.takesPlays = true
        facts.lastImport = .init(date: Date(), plays: 1, skips: 0)
        facts.madeOnIPod = [DevicePlaylistFile(name: "Road", relativePath: "Playlists/Road.m3u8")]
        let music = MusicPageValues(facts)
        facts.device.job = .sync(of: nil, .starting)
        let syncing = MusicPageValues(facts)
        let art = ArtworkPageValues(ArtworkPageFacts(device: device, settings: ExternalDeviceTransferSettings(), musicFolder: "Music"))
        var setupFacts = SetupPageFacts(device: device, profile: .rockboxIPod(name: "IPOD"))
        setupFacts.leftAloneCount = 3
        let setup = SetupPageValues(setupFacts).sending
        let ticks = DeviceKeepChoices(playlists: [], crates: ["Jazz"], smartCrates: [], artists: [], rules: device.preferences.keepRules)
        let noTicks = DeviceKeepChoices(playlists: [], crates: [], smartCrates: [], artists: [], rules: DeviceKeepRules())
        func card(_ id: DeviceFirstTry) -> DeviceTryCard? { music.tries.first { $0.id == id } }

        return [
            // Keep on this iPod
            Place("Keep on this", "Music", MusicPageValues.lead),
            Place("SYNC copies the music of everything ticked", "Music, the lead", MusicPageValues.lead),
            Place("The ticks are off while SYNC runs", "Music, over the ticks", syncing.message?.text),
            Place("Some ticks were saved or dropped", "Music, Next Sync", music.nextSync.stops.first?.text),
            Place("The Ticks Are Right", "Music, Next Sync", music.nextSync.stops.first?.key),
            Place("Filter", "Music, over the ticks", ticks.groups.first),
            Place("source.name", "Music, the ticks", ticks.groups.first?.rows.first),
            Place("group.title", "Music, the ticks", ticks.groups.first?.title),
            Place("rules.isEmpty", "Music, the count over the ticks", ticks.tickedCount == 1 ? 1 : nil),
            Place("filter.isEmpty", "Music, instead of the ticks", noTicks.emptyLine),
            Place("Verified on this \\(noun) (M15)", "Music, the first try of a removal", card(.removal)?.passed),
            Place("context.preferences.passedChecks.contains(DeviceKeepPlanner", "Music, that card", card(.removal)?.text),
            Place("\\(part.name)", "The bar under every page", DeviceBar(device).headline),
            Place("syncCaption", "Music, Next Sync", music.nextSync.line),
            // Plays from the iPod
            Place("Plays from the iPod", "Music, Plays", music.plays),
            Place("Import Plays…", "Music, Plays", music.plays?.importPlays),
            Place("Undo Last Import…", "Music, Plays", music.plays?.undo),
            Place("importCaption", "Music, Plays", music.plays?.text),
            Place("Last import:", "Music, Plays", music.plays?.lastImport),
            Place("Bring plays back when I sync", "Music, Plays", music.plays?.onSync),
            Place("state.lastImport == nil", "Music, Plays", music.plays?.onSync.caption),
            // Playlists on the iPod
            Place("Playlists on the iPod", "Music, Playlists", music.playlists),
            Place("The playlists, crates and smart crates ticked above", "Music, Playlists", music.playlists?.text),
            Place("Verified on this iPod (M7)", "Music, the first try of playlists", card(.playlists)?.isPassed == true ? card(.playlists)?.again : nil),
            Place("passedM7", "Music, that card and Playlists", card(.playlists)?.text),
            Place("Write Playlists Now", "Music, Playlists, or the card before the try", music.playlists?.write),
            Place("writeCaption", "Music, Playlists", music.playlists?.text),
            Place("Made on the iPod", "Music, Playlists", music.playlists?.made.first),
            Place("file.name", "Music, Playlists", music.playlists?.made.first?.name),
            Place("Import to Library", "Music, Playlists", music.playlists?.made.first?.importIt),
            Place("Makes a new playlist here", "Music, Playlists", MusicPageValues.Playlists.madeText),
            // PodBox
            Place("PodBox", "Artwork, Artist pictures", art.pictures),
            Place("podBoxIntro", "Firmware, Get to know", FirmwareGuide.entries.first?.what.text),
            Place("note.text", "The pages DeviceNotePlaces names", art.notes.first?.text),
            Place("On the player:", "With the note", PodBoxNote(kind: .artistArtOff, text: "", menuPath: "Settings").menuPath),
            Place("Artist pictures", "Artwork, Artist pictures", art.pictures?.choices),
            Place("Off", "Artwork, Artist pictures", art.pictures?.choices.first { $0.value == .off }),
            Place("In /Artwork/People", "Artwork, Artist pictures", art.pictures?.choices.first { $0.value == .artworkFolder }),
            Place("In artist folders", "Artwork, Artist pictures", art.pictures?.choices.first { $0.value == .artistFolders }),
            Place("artistPicturesCaption", "Artwork, Artist pictures", art.pictures?.note),
            Place("Verified on this iPod (M5)", "Artwork, the first try", art.firstTry?.passed),
            Place("verifiedCaption", "Artwork, that card", art.firstTry?.text),
            Place("Find missing artist pictures automatically", "Artwork, Artist pictures", art.pictures?.finds),
            Place("At the end of each transfer, looks up", "Artwork, Artist pictures", art.pictures?.finds.caption),
            Place("Artist Pictures…", "Artwork, Artist pictures", art.pictures?.open),
            Place("Remove artist pictures CrateDigger added", "Artwork, Artist pictures", art.pictures?.remove),
            Place("Connect the iPod to remove pictures", "Artwork, Artist pictures", art.pictures?.remove),
            // Artwork
            Place("Artwork", "Artwork, Album covers", art.covers),
            Place("In the files", "Artwork, Album covers", art.covers.choices),
            Place("Keep", "Artwork, Album covers", art.covers.choices.first { $0.value == .preserve }),
            Place("Re-embed", "Artwork, Album covers", art.covers.choices.first { $0.value == .compatReembed }),
            Place("Strip", "Artwork, Album covers", art.covers.choices.first { $0.value == ArtworkMode.none }),
            Place("Size", "Artwork, Album covers", art.covers.sizes),
            Place("verbatim: size", "Artwork, Album covers", art.covers.sizes.first),
            Place("Folder art (cover.jpg)", "Artwork, Album covers", art.covers.coverFile),
            Place("folderArtCaption", "Artwork, Album covers", art.covers.coverFile.caption),
            // Setup
            Place("Albums left alone", "Setup, Albums left alone", setup.leftAloneNote),
            Place("verbatim: leftAloneCount", "Setup, Albums left alone", setup.leftAloneNote.contains("3") ? setup.leftAloneNote : nil),
            Place("Forget albums left alone", "Setup, Albums left alone", setup.askAgain),
            Place("Albums you chose to leave alone", "Setup, Albums left alone", setup.leftAloneNote),
        ]
    }

    /// The first argument of every row, title, key and line in `source`.
    private func rows(in source: String) throws -> [String] {
        let row = try NSRegularExpression(
            pattern: #"\b(?:Section|Toggle|Button|Picker|Label|LabeledContent|TextField|Text|caption)\(\s*("?)([^\n]+)"#)
        return row.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { match in
            String(source[Range(match.range(at: 2), in: source)!])
        }
    }

    private func function(_ name: String, in source: String) throws -> String {
        let start = try XCTUnwrap(source.range(of: "private func \(name)("), "\(name) is gone; so may its rows here be")
        let end = try XCTUnwrap(source.range(of: "\n    }\n", range: start.upperBound..<source.endIndex))
        return String(source[start.lowerBound..<end.upperBound])
    }

    func testEveryOldRowHasAPlace() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/CrateDiggerApp/UI/ExternalDevices")
        func read(_ name: String) throws -> String {
            try String(contentsOf: folder.appendingPathComponent(name + ".swift"), encoding: .utf8)
        }
        let view = try read("DevicesPreferencesView")
        let source = try [read("DeviceKeepSection"), read("DevicePreferencesSections"),
                          function("onTheIPodSection", in: view), function("artworkSection", in: view)].joined(separator: "\n")
        let old = try rows(in: source).filter { !$0.hasPrefix("_ text: String") && !$0.hasPrefix("text)") }
        XCTAssertGreaterThan(old.count, 40, "the sections were not read")

        let places = places
        for row in old {
            XCTAssertTrue(places.contains { row.hasPrefix($0.old) }, "no place for: \(row)")
        }
        for place in places {
            XCTAssertTrue(old.contains { $0.hasPrefix(place.old) }, "not in the sections: \(place.old)")
            if let value = place.value {
                XCTAssertFalse(PageWords.of(value).contains(""), "nothing is said at \(place.new) for \(place.old)")
            } else {
                XCTFail("\(place.new) has nothing for: \(place.old)")
            }
        }
    }
}
