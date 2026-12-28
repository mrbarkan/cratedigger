import XCTest
@testable import CrateDiggerCore

final class DeviceKeepSummaryTests: XCTestCase {
    private let copying: ExternalDeviceTransferSettings = {
        var settings = ExternalDeviceTransferSettings()
        settings.mode = .copyOriginals
        return settings
    }()

    private func removal(_ track: LoadedTrack, bytes: Int64 = 1_000_000) -> DeviceKeepRemoval {
        DeviceKeepRemoval(relativePath: track.track.title, bytes: bytes, libraryPaths: ["/Lib/x"], sentIn: UUID(), track: track)
    }

    private func album(_ name: String, artist: String = "Beach House", count: Int) -> [LoadedTrack] {
        (1...count).map { keepSong("/Volumes/CDTEST/Music/\(name)/\($0).m4a", "Song \($0)", artist: artist, album: name, number: $0) }
    }

    private func summary(removing: [LoadedTrack] = [], adding: [LoadedTrack] = [], catalog: [LoadedTrack] = [],
                         settings: ExternalDeviceTransferSettings? = nil, sourceBytes: Int64 = 1_000_000) -> DeviceKeepSummary {
        var plan = DeviceKeepPlan()
        plan.toRemove = removing.map { removal($0) }
        plan.toAdd = adding
        return DeviceKeepSummary(plan: plan, catalog: catalog, library: adding, settings: settings ?? copying,
                                 libraryFile: { _ in .readable(bytes: sourceBytes) })
    }

    func testAlbumsAreGroupedAndAPartSaysSo() {
        let bloom = album("Bloom", count: 10), dream = album("Teen Dream", count: 12)
        let part = summary(removing: bloom + dream.prefix(3), catalog: bloom + dream)
        XCTAssertEqual(part.removing.map(\.album), ["Bloom", "Teen Dream"])
        XCTAssertEqual(part.removing.map(\.countText), ["10 tracks", "3 of 12 tracks"])
        XCTAssertEqual(part.tracksToRemove, 13)
        XCTAssertEqual(part.bytesToRemove, 13_000_000)
        XCTAssertEqual(DeviceKeepText.question(part, deviceName: "IPOD"), "Remove 13 tracks from IPOD?")
        XCTAssertEqual(DeviceKeepText.removeButton(part), "Remove 13 Tracks and Sync")

        let whole = summary(removing: bloom + dream, catalog: bloom + dream)
        XCTAssertEqual(DeviceKeepText.question(whole, deviceName: "IPOD"), "Remove 2 albums from IPOD?")
        let one = summary(removing: [bloom[0]], catalog: [bloom[0]])
        XCTAssertEqual(DeviceKeepText.question(one, deviceName: "IPOD"), "Remove 1 album from IPOD?")
        XCTAssertEqual(DeviceKeepText.removeButton(one), "Remove 1 Track and Sync")
    }

    func testAdditionsAreEstimatedAtTheDevicesFormat() {
        let track = keepSong("/Lib/a.flac", "A", seconds: 100)
        XCTAssertEqual(summary(adding: [track]).bytesToAdd, 1_000_000)
        var converting = ExternalDeviceTransferSettings()
        converting.mode = .convertDuringTransfer
        converting.bitrateKbps = 192
        XCTAssertEqual(summary(adding: [track], settings: converting).bytesToAdd, 2_400_000)
    }

    func testRemovalsGoFirstOnlyWhenTheAdditionsDoNotFitWithoutThem() {
        let bloom = album("Bloom", count: 10)
        let both = summary(removing: bloom, adding: [keepSong("/Lib/a.mp3", "A")], catalog: bloom, sourceBytes: 5_000_000)
        let margin = DeviceFileExecutor.freeSpaceMargin
        XCTAssertEqual(both.order(freeBytes: margin + 5_000_000), .additionsFirst)
        XCTAssertEqual(both.order(freeBytes: margin + 4_999_999), .removalsFirst)
        XCTAssertEqual(summary(removing: bloom, adding: [keepSong("/Lib/a.mp3", "A")], catalog: bloom, sourceBytes: 11_000_000)
            .order(freeBytes: margin), .doesNotFit(short: 1_000_000))
        XCTAssertEqual(both.order(freeBytes: nil), .additionsFirst)
        XCTAssertEqual(summary(removing: bloom, catalog: bloom).order(freeBytes: 0), .additionsFirst)
    }

    func testTheStatusLine() {
        XCTAssertEqual(DeviceKeepText.statusLine(toAdd: 12, toRemove: 3, newPlays: 48), "12 TO ADD · 3 TO REMOVE · 48 NEW PLAYS")
        XCTAssertEqual(DeviceKeepText.statusLine(toAdd: 0, toRemove: 3, newPlays: 1), "3 TO REMOVE · 1 NEW PLAY")
        XCTAssertNil(DeviceKeepText.statusLine(toAdd: 0, toRemove: 0))
    }

    func testTheQueueCountsTowardsTheRoomToo() {
        let margin = DeviceFileExecutor.freeSpaceMargin
        XCTAssertEqual(DeviceKeepSummary.order(bytesToAdd: 10, bytesToRemove: 5, freeBytes: margin + 9), .removalsFirst)
        XCTAssertEqual(DeviceKeepSummary.order(bytesToAdd: 10, bytesToRemove: 0, freeBytes: margin + 9), .doesNotFit(short: 1))
        XCTAssertEqual(DeviceKeepSummary.order(bytesToAdd: 0, bytesToRemove: 5, freeBytes: 0), .additionsFirst)
    }

    func testTheSyncKeyIsLiveOnlyWithSomethingToDo() {
        func work(_ change: (inout DeviceSyncWork) -> Void) -> DeviceSyncWork {
            var work = DeviceSyncWork()
            change(&work)
            return work
        }
        XCTAssertFalse(DeviceSyncWork().isLive)
        XCTAssertNil(DeviceSyncWork().line)
        XCTAssertTrue(work { $0.queued = 1 }.isLive)
        XCTAssertNil(work { $0.queued = 1 }.line, "the queue has its own place")
        XCTAssertTrue(work { $0.toAdd = 1 }.isLive)
        XCTAssertTrue(work { $0.toRemove = 1 }.isLive)
        XCTAssertTrue(work { $0.isUnread = true }.isLive)
        XCTAssertNotNil(work { $0.isUnread = true }.line)
        XCTAssertTrue(work { $0.hasUnnotedTicks = true }.isLive)
        XCTAssertNotNil(work { $0.hasUnnotedTicks = true }.line)
        let plays = work { $0.newPlays = 48 }
        XCTAssertFalse(plays.isLive, "SYNC leaves them until the owner has turned that on")
        XCTAssertEqual(plays.line, "48 NEW PLAYS")
        XCTAssertTrue(work { $0.newPlays = 48; $0.bringsPlaysBack = true }.isLive)
    }

    func testTheWorkTickByTick() {
        let jazz = DeviceKeepSource.list(KeptPlaylist(kind: .crate, name: "Jazz")), air = DeviceKeepSource.artist("Air")
        let tracks = ["A", "B", "C"].map { keepSong("/Lib/\($0).flac", $0) }, bloom = album("Bloom", count: 2)
        var plan = DeviceKeepPlan()
        plan.toAdd = tracks
        plan.askedForBy = ["/Lib/A.flac": air, "/Lib/B.flac": jazz, "/Lib/C.flac": air, "/Lib/InTheQueue.flac": jazz]
        plan.toRemove = bloom.map { removal($0) }
        plan.heldBack = 4
        let summary = DeviceKeepSummary(plan: plan, catalog: bloom, library: tracks, settings: copying,
                                        libraryFile: { _ in .readable(bytes: 1) })
        let rules = DeviceKeepRules(lists: [KeptPlaylist(kind: .crate, name: "Jazz"), KeptPlaylist(kind: .crate, name: "Soul")],
                                    artists: ["Air"])
        let work = DeviceSyncWork(plan, summary, rules: rules)
        XCTAssertEqual(work.additions, [.init(source: jazz, songs: 1), .init(source: air, songs: 2)],
                       "in the order of the ticks, without those that add nothing")
        XCTAssertEqual(work.additions.reduce(0) { $0 + $1.songs }, work.toAdd)
        XCTAssertEqual(work.removals.map(\.album), ["Bloom"])
        XCTAssertEqual(work.heldBack, 4)
        plan.stops = [.catalogOutOfDate]
        XCTAssertEqual(DeviceSyncWork(plan, summary, rules: rules).additions, [], "worked out against other files")
    }

    func testTheReportSaysWhatWasLeftOutAndWhy() {
        var plan = DeviceKeepPlan()
        XCTAssertEqual(DeviceKeepText.notes(plan, deviceName: "IPOD"), [])
        plan.missingOnMac = album("Bloom", count: 2)
        plan.copyProtected = album("Teen Dream", count: 1)
        plan.stops = [.libraryDisconnected]
        let notes = DeviceKeepText.notes(plan, deviceName: "IPOD")
        XCTAssertEqual(notes.count, 3)
        XCTAssertTrue(notes[0].hasPrefix("2 ticked songs could not be sent: their files are not on this Mac."), notes[0])
        XCTAssertTrue(notes[1].hasPrefix("1 ticked song could not be sent: it is copy protected"), notes[1])
        XCTAssertTrue(notes[2].hasPrefix("Nothing is removed from IPOD"))
        XCTAssertNil(DeviceKeepText.heldBackNote(0, deviceName: "IPOD", isIPod: true))
        XCTAssertTrue(DeviceKeepText.heldBackNote(4, deviceName: "IPOD", isIPod: true)?.contains("the other 4 tracks") == true)
    }

    /// What cannot be sent is counted, and what is in the queue already is not
    /// said to be on the device.
    func testWhatTheTicksAskForAndSyncDoesNotAdd() {
        var plan = DeviceKeepPlan()
        let bloom = album("Bloom", count: 3)
        plan.toAdd = Array(bloom.prefix(2))
        plan.toCompare = [bloom[2]]
        plan.waiting = album("Teen Dream", count: 2)
        plan.missingOnMac = album("Moon Safari", count: 4)
        plan.copyProtected = album("Loveless", count: 1)
        plan.notInLibrary = album("Heaven", count: 3)
        plan.leaveToQueue([bloom[0], bloom[2], plan.waiting[0]])
        XCTAssertEqual(plan.toAdd.map(\.track.fileURL), [bloom[1].track.fileURL])
        XCTAssertEqual(plan.toCompare.count, 0)
        XCTAssertEqual(plan.waiting.count, 1)
        XCTAssertEqual(plan.inQueue, 2)

        let work = DeviceSyncWork(plan, summary(), rules: DeviceKeepRules(artists: ["Air"]))
        XCTAssertEqual(work.tickedInQueue, 2)
        XCTAssertEqual(work.unsent, DeviceKeepUnsent(plan))
        XCTAssertEqual(work.unsent.count, 9)
        XCTAssertFalse(DeviceKeepText.preview(work, rules: DeviceKeepRules(artists: ["Air"]), deviceName: "IPOD")
            .contains("Nothing ticked is missing"))

        let lines = DeviceKeepText.unsent(work.unsent, deviceName: "IPOD")
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(Set(lines).count, 4)
        XCTAssertTrue(lines.allSatisfy { $0.contains("cannot be sent: ") }, "\(lines)")
        var one = DeviceKeepUnsent()
        one.missingOnMac = 1
        XCTAssertEqual(DeviceKeepText.unsent(one, deviceName: "IPOD"),
                       ["1 ticked song cannot be sent: its file is not on this Mac. "
                           + "Connect the drive that holds your music, or look for missing tracks in CLEANUP."])
        plan.stops = [.catalogOutOfDate]
        XCTAssertEqual(DeviceSyncWork(plan, summary(), rules: DeviceKeepRules(artists: ["Air"])).unsent.count, 0,
                       "worked out against other files")
    }

    func testTheResultLine() {
        XCTAssertEqual(DeviceKeepText.result(copies: nil, removals: nil), "Nothing to copy or remove")
        var outcome = DeviceKeepRemover.Outcome()
        XCTAssertEqual(DeviceKeepText.result(copies: "2 files copied", removals: outcome), "2 files copied")
        let gone = album("Bloom", count: 3).map { removal($0) }
        outcome.removed = Array(gone.prefix(2))
        outcome.failed = [.init(removal: gone[2], reason: "Changed")]
        XCTAssertEqual(DeviceKeepText.result(copies: "2 files copied", removals: outcome),
                       "2 files copied · 2 removed · 1 could not be removed")
    }

    func testEveryStopSaysWhatToDo() {
        let list = DeviceKeepSource.list(KeptPlaylist(kind: .crate, name: "Jazz"))
        let stops: [DeviceKeepRemovalStop] = [.libraryDisconnected, .notMatchedByVolumeID, .ticksIncomplete, .memoryDamaged,
                                              .memoryFromNewerVersion, .catalogOutOfDate, .sourceNotFound(list), .sourceEmptied(list),
                                              .sourceIncomplete(list)]
        let messages = stops.map { DeviceKeepText.message($0, deviceName: "IPOD") }
        XCTAssertEqual(Set(messages).count, stops.count)
        XCTAssertTrue(messages.allSatisfy { $0.hasPrefix("Nothing is removed from IPOD: ") })
        XCTAssertTrue(messages[6].contains("“Jazz”"))
    }

    func testThePreviewSaysWhatIsKnownAndWhyNothingGoes() {
        let rules = DeviceKeepRules(artists: ["Can"])
        func preview(_ work: DeviceSyncWork, _ rules: DeviceKeepRules) -> String {
            DeviceKeepText.preview(work, rules: rules, deviceName: "IPOD")
        }
        var plan = DeviceKeepPlan()
        let nothing = summary()
        let clean = "Nothing ticked is missing, and nothing would be removed."
        XCTAssertEqual(preview(DeviceSyncWork(plan, nothing, rules: rules), rules), clean)
        XCTAssertTrue(preview(DeviceSyncWork(), rules).contains("not been compared"), "right after a tick")
        XCTAssertTrue(preview(DeviceSyncWork(plan, nothing, rules: DeviceKeepRules(artists: ["Neu!"])), rules)
            .contains("not been compared"), "worked out for other ticks")
        XCTAssertTrue(preview(DeviceSyncWork(), DeviceKeepRules()).hasPrefix("Nothing is ticked"))

        plan.stops = [.libraryDisconnected]
        let stopped = preview(DeviceSyncWork(plan, nothing, rules: rules), rules)
        XCTAssertTrue(stopped.contains(DeviceKeepText.message(.libraryDisconnected, deviceName: "IPOD")))

        plan.stops = [.catalogOutOfDate]
        let stale = DeviceSyncWork(plan, summary(adding: album("Bloom", count: 2)), rules: rules)
        XCTAssertEqual(stale.toAdd, 0, "counted against files that are not there")
        XCTAssertTrue(stale.isUnread && stale.isLive)
        XCTAssertTrue(stale.isOutOfDate)
        XCTAssertFalse(DeviceSyncWork(DeviceKeepPlan(), nothing, rules: rules).isOutOfDate)
        XCTAssertTrue(preview(stale, rules).contains("SYNC reads it first"))
    }

    func testNoRoomForTheQueueAloneSaysNothingOfTicks() {
        func text(canRemove: Bool, hasTicks: Bool) -> String {
            DeviceKeepText.doesNotFit(short: 5_000_000, deviceName: "IPOD", canRemove: canRemove, hasTicks: hasTicks)
        }
        XCTAssertFalse(text(canRemove: false, hasTicks: false).lowercased().contains("tick"))
        XCTAssertTrue(text(canRemove: false, hasTicks: true).contains("Untick"))
        XCTAssertTrue(text(canRemove: true, hasTicks: true).contains("let it remove"))
    }

    func testSpokenWordIsToldByGenreMediaTypeOrFile() {
        func isSpoken(_ genre: String?, path: String = "/a.mp3", tag: (String, String)? = nil) -> Bool {
            let tags = tag.map { [MetadataTagPair(key: $0.0, value: $0.1)] } ?? []
            return DeviceSpaceUse.isSpokenWord(keepSong(path, "x", genre: genre, tags: tags))
        }
        for genre in ["Audiobook", "Fantasy Audio Book", "spoken word", "Speech", "Podcasts", "podcast/News", "Books", "(101)"] {
            XCTAssertTrue(isSpoken(genre), genre)
        }
        for genre in ["Bookworm Pop", "Rock", "Podcastle", nil] { XCTAssertFalse(isSpoken(genre), genre ?? "none") }
        XCTAssertTrue(isSpoken(nil, path: "/a.M4B"))
        XCTAssertTrue(isSpoken("Rock", tag: ("stik", "2")))
        XCTAssertTrue(isSpoken(nil, tag: ("MEDIA TYPE", "Podcast")))
        XCTAssertFalse(isSpoken("Rock", tag: ("stik", "1")))
    }
}
