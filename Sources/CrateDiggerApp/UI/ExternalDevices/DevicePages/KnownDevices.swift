import CrateDiggerCore
import Foundation

/// The space of a device as read since it was connected.
struct DeviceSpaceNow: Equatable {
    let device: MountedDevice
    var room: DeviceRoom
    var measured: DeviceSpaceUse?
}

/// What the app knows of its devices at one moment, as `LibraryViewModel`
/// keeps it: some by saved device, some by mounted one. Nothing here reads a
/// device.
struct KnownDevices {
    /// The mounted device of each saved one that is connected.
    var mounted: [UUID: MountedDevice] = [:]
    var firmware: [MountedDevice.ID: DeviceFirmware] = [:]
    var capabilities: [MountedDevice.ID: DeviceCapabilities] = [:]
    var firmwareStates: [UUID: FirmwareState] = [:]
    var firmwareLooks: [UUID: FirmwareLookOutcome] = [:]
    var notes: [MountedDevice.ID: [PodBoxNote]] = [:]
    /// Of those whose music was read.
    var songs: [MountedDevice.ID: Int] = [:]
    var work: [UUID: DeviceSyncWork] = [:]
    var queues: [UUID: DeviceSyncQueueSummary] = [:]
    /// The device a send waits for in CNVRT, and its tracks.
    var waitingSend: (profileID: UUID, tracks: Int)?
    var jobs = DeviceJobs()
    var space: [UUID: DeviceSpaceNow] = [:]
    var nextSteps: [UUID: String] = [:]
    /// The iPod firmware work has, and what to do meanwhile. By saved device: a
    /// restart can bring it back under another path. No ID when it was removed.
    var held: (profileID: UUID?, name: String, line: String)?
    /// The same for the Firmware page, with why and until when.
    var firmwareHoldLine: String?
    /// Kept by `DevicePagesModel`.
    var openedTries = FirmwareTryOpened()
    /// When the owner last asked for a look at new firmware (`checkedAt`).
    var askedLooks: [UUID: Date] = [:]
    var copiesOfThoseAway: [UUID: [FirmwareCopy]] = [:]
    var releases = FirmwareGuideReleases()
    var isLibraryConnected = true
    /// By saved device: the last import of plays.
    var lastImports: [UUID: MusicPageFacts.LastImport] = [:]
    var done: [UUID: DeviceDoneNow] = [:]
    var unproven = DeviceTriesUnproven()
    /// Kept by `DevicePagesModel`.
    var pictureArtists: [UUID: DevicePictureArtist] = [:]

    var leftAlone: [UUID: Int] = [:]
    /// As kept by `DevicePagesModel`.
    var foundNoMacFiles: [UUID: MountedDevice] = [:]
    var looksDailyForFirmware = true
    var waitingSongs: [UUID: DeviceWaitingSongs] = [:]
    /// With the queue it left behind: the answer is out of date once that changes.
    var songsMadeAnew: [UUID: (queue: DeviceSyncQueueSummary?, answer: DeviceSongsMadeAnew)] = [:]

    // MARK: - For the pages

    func values(of profile: ExternalDeviceProfile, lastSeen: DeviceLastSeen) -> DeviceOverviewValues {
        let device = mounted[profile.id]
        let can = device.flatMap { capabilities[$0.id] } ?? []
        let state = device == nil ? nil : firmwareStates[profile.id]
        // Its name or its path may have brought another disk here, and the
        // notes are of the one with the ID.
        let isAnotherDisk = device.map { !profile.isMatchedByUUID($0) } ?? false
        let lastSeen = isAnotherDisk ? DeviceLastSeen() : lastSeen
        var facts = DeviceOverviewFacts(kind: profile.kind, deviceName: profile.name, isConnected: device != nil,
                                        isMatchedByUUID: device.map(profile.isMatchedByUUID) ?? false)
        facts.hasBuildForIPod = hasBuildForIPod(profile, lastSeen: lastSeen)
        facts.hasPlace = profile.volumeUUID != nil || profile.rootDisplayPath != nil
        facts.lastSeen = lastSeen
        facts.found = connection(of: profile)
        facts.songs = device.flatMap { songs[$0.id] }
        facts.firmwareActions = device.flatMap { firmwareActions(for: profile, on: $0, isIPod: facts.isIPod) }
        facts.firmwareRecord = state?.currentRecord
        facts.notes = device.flatMap { notes[$0.id] } ?? []
        facts.work = work[profile.id] ?? DeviceSyncWork()
        facts.queue = queues[profile.id] ?? .empty
        facts.convertsTo = profile.transferSettings.summary
        if let waitingSend, waitingSend.profileID == profile.id { facts.waitingSend = waitingSend.tracks }
        facts.job = jobs.job(for: profile.id)
        if let now = space[profile.id], now.device == device {
            facts.room = now.room
            facts.measuredSpace = now.measured
        }
        facts.preferences = profile.podBoxPreferences
        facts.writesCoverJPG = profile.usesFolderCoverArt
        facts.takesPlaylists = can.contains(.playlistCatalog)
        facts.takesArtistPictures = can.contains(.centralPeopleArtwork)
        facts.nextStep = nextSteps[profile.id] == nil ? nil : PodBoxNextSteps.artCacheMenuPath
        if let held {
            if held.profileID == profile.id {
                facts.firmwareHoldLine = held.line
            } else {
                facts.job = .firmware(of: held.name)
            }
        }

        let hasFirmware = device.map { firmware[$0.id] != nil } ?? false
        let found = DevicePageFacts(kind: profile.kind,
                                    hasRockboxFolder: hasFirmware || state?.installs.isEmpty == false,
                                    hasFirmwareCopy: state?.copies.isEmpty == false,
                                    hasUnfinishedFirmware: state?.situation?.isUnfinished == true)
        var values = DeviceOverviewValues(
            profile: profile, facts: facts,
            pageFacts: found.adding(lastSeen, isLookedAt: facts.firmwareActions?.wasLookedAt == true))
        values.device = device
        values.music = MusicPageValues(musicPage(of: profile, facts: facts))
        values.artwork = ArtworkPageValues(artworkPage(of: profile, facts: facts))
        values.setup = SetupPageValues(setupPage(of: profile, facts: facts))
        if values.pages.contains(.firmware) {
            values.firmware = FirmwarePageValues(firmwarePage(of: profile, on: device, lastSeen: lastSeen))
        }
        if values.pages.contains(.settings) {
            values.settings = PlayerSettingsValues(.init(device: facts, firmware: device.flatMap { firmware[$0.id] }))
        }
        return values
    }

    private func firmwarePage(of profile: ExternalDeviceProfile, on device: MountedDevice?,
                              lastSeen: DeviceLastSeen) -> FirmwarePageFacts {
        let isIPod = profile.kind == .rockboxIPod || hasBuildForIPod(profile, lastSeen: lastSeen)
        var facts = FirmwarePageFacts(deviceName: profile.name, isIPod: isIPod,
                                      isConnected: device != nil,
                                      isMatchedByUUID: device.map(profile.isMatchedByUUID) ?? false)
        facts.lastSeen = lastSeen
        facts.passed = profile.podBoxPreferences.passedChecks
        facts.releases = releases
        if let held, held.profileID == profile.id { facts.holdLine = firmwareHoldLine ?? held.line }
        guard let device else {
            facts.copies = copiesOfThoseAway[profile.id] ?? []
            return facts
        }
        let state = firmwareStates[profile.id]
        facts.volume = device.volumeURL
        facts.actions = firmwareActions(for: profile, on: device, isIPod: isIPod)
        facts.installs = state?.installs ?? []
        facts.firmware = firmware[device.id]
        facts.situation = state?.situation ?? firmwareLooks[profile.id]?.situation
        facts.record = state?.currentRecord
        facts.isChecking = state?.isChecking ?? false
        facts.wasLookAskedFor = facts.record.map { askedLooks[profile.id] == $0.checkedAt } ?? false
        facts.sizes = state?.sizes ?? [:]
        facts.copies = state?.copies ?? []
        facts.notes = notes[device.id] ?? []
        facts.hasOpenedTry = openedTries.contains(profileID: profile.id, volumeUUID: device.volumeUUID)
        facts.hasSeenAway = openedTries.hasSeenAway(profileID: profile.id, volumeUUID: device.volumeUUID)
        return facts
    }

    /// nil only until the firmware of a connected device was looked at.
    private func firmwareActions(for profile: ExternalDeviceProfile, on device: MountedDevice,
                                 isIPod: Bool) -> FirmwareActions? {
        guard let look = firmwareLooks[profile.id] else { return nil }
        return (firmwareStates[profile.id] ?? FirmwareState(installs: [], situation: look.situation))
            .actions(passed: profile.podBoxPreferences.passedChecks, isMatchedByUUID: profile.isMatchedByUUID(device),
                     isIPod: isIPod)
    }

    private func hasBuildForIPod(_ profile: ExternalDeviceProfile, lastSeen: DeviceLastSeen) -> Bool {
        if lastSeen.connected?.value.isIPod == true { return true }
        guard let device = mounted[profile.id] else { return false }
        return firmware[device.id]?.build?.isForIPod == true
            || firmwareStates[profile.id]?.installs.contains { $0.firmware.build?.isForIPod == true } == true
    }

    /// nil while it is away, and until its folders could be listed.
    private func connection(of profile: ExternalDeviceProfile) -> DeviceLastSeen.Connection? {
        guard let device = mounted[profile.id], let situation = firmwareLooks[profile.id]?.situation else { return nil }
        let state = firmwareStates[profile.id]
        return DeviceLastSeen.Connection(
            installs: state?.installs ?? [], firmware: firmware[device.id],
            hasFirmwareCopy: state?.copies.isEmpty == false, situation: situation, notes: notes[device.id] ?? [])
    }

    // MARK: - For the notes on the Mac

    typealias Note = @Sendable (inout DeviceLastSeen) -> Void

    /// What the probe and the look at the firmware found. nil when there is
    /// nothing to note, or the device could be another one.
    func connectionNote(of profile: ExternalDeviceProfile, at date: Date) -> Note? {
        guard let device = matched(profile), let found = connection(of: profile) else { return nil }
        let uuid = profile.volumeUUID
        let running = firmware[device.id]
        // PodBox's notes come a moment after its firmware.
        let areNotesKnown = running == nil || notes[device.id] != nil
        return { seen in
            var found = found
            if !areNotesKnown { found.notes = seen.connected?.value.notes ?? [] }
            seen.connected = .init(found, at: date, volumeUUID: uuid)
            if let running { seen.noteSettings(of: running, at: date, volumeUUID: uuid) }
        }
    }

    /// nil until its music was read.
    func musicNote(of profile: ExternalDeviceProfile, at date: Date) -> Note? {
        guard let device = matched(profile), let count = songs[device.id] else { return nil }
        let music = DeviceLastSeen.Music(songs: count, lists: profile.podBoxPreferences.keepRules.sources.count)
        let uuid = profile.volumeUUID
        return { $0.music = .init(music, at: date, volumeUUID: uuid) }
    }

    private func matched(_ profile: ExternalDeviceProfile) -> MountedDevice? {
        mounted[profile.id].flatMap { profile.isMatchedByUUID($0) ? $0 : nil }
    }
}
