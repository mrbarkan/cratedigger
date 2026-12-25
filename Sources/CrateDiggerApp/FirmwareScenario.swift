#if DEBUG
import AppKit
import Combine
import CrateDiggerCore
import DiskArbitration

/// DEBUG: `CRATEDIGGER_FIRMWARE_UI=<steps>`, beside `CRATEDIGGER_PODBOX_UI`,
/// drives the firmware sheet without a click, through the methods its buttons
/// call, and writes every state it passes to `firmware-scenario.log` in the
/// scratch crates folder. Steps are separated by `;` and each waits until it
/// can be done:
///
///     open update | goback | putback | finish | try | switch <folder> | remove <folder>[,<folder>]
///     add <source>|<zip>    choose a firmware of Try Another, "rockpod" or a file's path
///     copy <number>         choose a copy to put back, the first is 1
///     untick themes | defaults
///     start | yes | no | again | close | eject | older
///     continue | ejectagain once the sheet of the restart lets one press it
///     didnotstart           the owner's word on a firmware with Apple's name
///     back <usb name>       connect the ejected image again, as an iPod of that
///                           name: "iPod" is Apple's disk mode, "PodBox media
///                           player" is PodBox
///     step <number>         a row of the unfinished sheet, the first is 1
///     cancel|quit|sleep <phase>   when the run reaches it, "BACKING UP";
///                           quit and sleep also at "diskmode"
///     pause <seconds>       for a look at the screen
///     wait <stage>          asking, question, diskmode (it is ejected), done or failed
///
/// The image has to be `fat.dmg` beside its mount point, as
/// `scripts/fat-sandbox.sh` makes it. It hangs on no USB device, so what the
/// app sees of one is told here: at first PodBox.
///
/// It works on a disk image only, never on a disk of its own, and only in a
/// renamed copy of the app with its folders in a scratch place, so neither the
/// owner's iPod nor the owner's copies can be reached. The welcome tour has to
/// be marked as seen in the copy's preferences first
/// (`cratedigger.onboarding.tourSeen`), or the sheet waits behind it. It ticks "Verified on
/// this iPod" for the image's own profile, which nothing else ever does.
@MainActor
final class FirmwareScenario {
    private static var running: FirmwareScenario?

    private let model: LibraryViewModel
    private let device: MountedDevice
    private let profileID: UUID
    private let log: URL
    private let usb: ScriptedUSB
    private var steps: [[String]]
    private var lastLine = ""
    /// The file that the last `add` picked.
    private var pickedZip: String?
    /// How often the step at hand was tried.
    private var idle = 0

    /// The iPod the image stands for, as the USB bus would show it.
    private final class ScriptedUSB: @unchecked Sendable {
        private let lock = NSLock()
        private var now = FirmwareUSBSighting(device: 1, product: "PodBox media player", vendor: "PodBox")

        var sighting: FirmwareUSBSighting { lock.withLock { now } }

        /// Another connection.
        func connect(as name: String) {
            lock.withLock {
                now = FirmwareUSBSighting(device: now.device + 1, product: name,
                                          vendor: name == "iPod" ? "Apple" : "Rockbox")
            }
        }
    }

    static func startIfAsked(model: LibraryViewModel, device: MountedDevice) {
        let environment = ProcessInfo.processInfo.environment
        guard let script = environment["CRATEDIGGER_FIRMWARE_UI"] else { return }
        guard let scratch = environment["CRATEDIGGER_CRATES_DIR"], !scratch.isEmpty,
              environment["CFFIXED_USER_HOME"] != nil, ProcessInfo.processInfo.processName != "CrateDiggerApp",
              !device.volumeURL.resolvingSymlinksInPath().path.hasPrefix("/Volumes/"), isDiskImage(device.volumeURL),
              var profile = model.deviceProfile(for: device), model.isMatchedByUUID(device, profile) else {
            return NSLog("[firmware-ui] refusing: it needs a renamed copy of the app, CRATEDIGGER_CRATES_DIR, CFFIXED_USER_HOME, and a disk image outside /Volumes")
        }
        var preferences = profile.podBoxPreferences
        preferences.passedChecks.insert(FirmwareActions.m16aCheck)
        profile.podBox = preferences
        PreferencesStore.shared.upsertExternalDeviceProfile(profile)
        let scenario = FirmwareScenario(model: model, device: device, profileID: profile.id,
                                        log: URL(fileURLWithPath: scratch).appendingPathComponent("firmware-scenario.log"),
                                        script: script)
        running = scenario
        Task { await scenario.run() }
    }

    private init(model: LibraryViewModel, device: MountedDevice, profileID: UUID, log: URL, script: String) {
        self.model = model
        self.device = device
        self.profileID = profileID
        self.log = log
        let usb = ScriptedUSB()
        self.usb = usb
        let place = device.volumeURL
        model.usbSighting = { $0.path == place.path && MountedFirmwareVolume.isMounted(at: $0) ? usb.sighting : nil }
        steps = script.split(separator: ";").map { $0.split(separator: " ", maxSplits: 1).map {
            $0.trimmingCharacters(in: .whitespaces) } }.filter { !$0.isEmpty }
    }

    private static func isDiskImage(_ volume: URL) -> Bool {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromVolumePath(nil, session, volume as CFURL),
              let about = DADiskCopyDescription(disk) as? [CFString: Any] else { return false }
        return about[kDADiskDescriptionDeviceModelKey] as? String == "Disk Image"
    }

    private func run() async {
        write("begin \(device.volumeURL.path)")
        while true {
            note()
            if let step = steps.first {
                if perform(step) {
                    write("> " + step.joined(separator: " "))
                    steps.removeFirst()
                    idle = 0
                } else {
                    idle += 1
                    // 20 minutes: a disk check may take half of that.
                    if idle > 24_000 {
                        write("gave up waiting for: " + step.joined(separator: " "))
                        steps = []
                    }
                }
            }
            if steps.isEmpty, idle >= 0 {
                write("all steps done")
                idle = -1
            }
            // Fast enough to catch a phase of a small image.
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// false when it cannot be done yet.
    private func perform(_ step: [String]) -> Bool {
        let what = step[0], detail = step.count > 1 ? step[1] : ""
        if what == "open" { return open(detail) }
        if what == "back" { return connect(as: detail) }
        if what == "pause" { return idle >= (Int(detail) ?? 0) * 20 }
        guard let sheet = model.firmwareSheet, sheet.controller != nil else { return false }
        switch what {
        case "copy":
            guard let number = Int(detail), sheet.copies.indices.contains(number - 1) else { return false }
            sheet.chosenCopy = sheet.copies[number - 1].info.folderName
        case "add":
            guard sheet.action == .tryAnother, sheet.flow.stage == .asking else { return false }
            let isFile = detail.hasPrefix("/")
            if isFile, pickedZip != detail {
                pickedZip = detail
                sheet.pick(URL(fileURLWithPath: detail))
            }
            // One that is refused shows why, and is not waited for.
            if isFile, case .failed = sheet.zip { return true }
            let choice: FirmwareTryList.Choice = isFile ? .zip : .source(detail)
            guard sheet.tryList?.canAdd(choice) == true else { return false }
            sheet.choice = choice
        case "didnotstart":
            guard sheet.wait?.step == .unsure else { return false }
            sheet.press(FirmwareSheetText.DiskMode.Press.didNotStart)
        case "continue", "ejectagain":
            let press: FirmwareSheetText.DiskMode.Press = what == "continue" ? .goOn : .ejectAgain
            guard case .diskMode = sheet.flow.stage, let step = sheet.wait?.step else { return false }
            let words = FirmwareSheetText.diskMode(step, live: sheet.state.live, deviceName: sheet.deviceName)
            guard words.press == press, words.isOn else { return false }
            sheet.press(press)
        case "untick":
            guard sheet.canStart else { return false }
            if detail == "defaults" { sheet.keepsDefaults = false }
            if detail == "themes" { for index in sheet.themes.indices { sheet.themes[index].getsNewest = false } }
        case "start":
            guard sheet.canStart else { return false }
            sheet.start()
        case "step":
            guard sheet.flow.stage == .asking, let number = Int(detail), sheet.steps.indices.contains(number - 1)
            else { return false }
            sheet.press(sheet.steps[number - 1])
        case "yes", "no":
            guard case .question = sheet.flow.stage else { return false }
            sheet.answer(goesOn: what == "yes")
        case "again":
            guard case .failed = sheet.flow.stage else { return false }
            sheet.tryAgain()
        case "close":
            guard sheet.flow.canClose else { return false }
            if sheet.flow.isRunning { sheet.giveUp() } else { sheet.controller?.close() }
        case "eject":
            guard case .done = sheet.flow.stage else { return false }
            sheet.eject()
        case "older":
            guard case .done(let ending) = sheet.flow.stage, !ending.removable.isEmpty else { return false }
            sheet.open(.remove(ending.removable))
        case "cancel", "quit", "sleep":
            guard (sheet.flow.phase.map(FirmwareSheetText.word) ?? stageName(sheet.flow.stage)) == detail else { return false }
            switch what {
            case "cancel": sheet.cancelRun()
            // From the run loop, as the menu does: Quit waits in a loop of its
            // own, in which the queue this runs on would stand still.
            case "quit": NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
            default: NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            }
        case "wait":
            if case .diskMode = sheet.flow.stage, sheet.wait?.step != .restarting { return false }
            return stageName(sheet.flow.stage) == detail
        default:
            write("unknown step: " + step.joined(separator: " "))
        }
        return true
    }

    /// false while the last eject has not taken the image away yet.
    private func connect(as name: String) -> Bool {
        let place = device.volumeURL, image = place.deletingLastPathComponent().appendingPathComponent("fat.dmg")
        guard !MountedFirmwareVolume.isMounted(at: place) else { return false }
        usb.connect(as: name)
        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", "-mountpoint", place.path, image.path]
        attach.standardOutput = FileHandle.nullDevice
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) // on the Mac
            try attach.run()
        } catch {
            write("could not connect the image: \(error.localizedDescription)")
        }
        return true
    }

    private func open(_ detail: String) -> Bool {
        guard model.firmwareStates[profileID] != nil, !model.isDeviceBusy, model.firmwareSheet == nil else { return false }
        let words = detail.split(separator: " ", maxSplits: 1).map(String.init)
        let action: FirmwareAction
        switch words.first {
        case "update": action = .update
        case "putback": action = .putBackACopy
        case "finish": action = .finish
        case "try": action = .tryAnother
        case "switch": action = .switchTo(words.last ?? "")
        case "remove": action = .remove((words.last ?? "").components(separatedBy: ","))
        case "goback":
            guard let previous = model.firmwareStates[profileID]?.previous.first else { return false }
            action = .goBack(previous)
        default:
            write("unknown sheet: " + detail)
            return true
        }
        pickedZip = nil
        model.openFirmwareSheet(action, profileID: profileID)
        return true
    }

    private func stageName(_ stage: FirmwareRunFlow.Stage) -> String {
        switch stage {
        case .asking: return "asking"
        case .running: return "running"
        case .question: return "question"
        case .diskMode: return "diskmode"
        case .done: return "done"
        case .failed: return "failed"
        }
    }

    // MARK: The log

    /// What is on screen now, when it is not what was there before.
    private func note() {
        var parts: [String] = []
        if let sheet = model.firmwareSheet {
            switch sheet.flow.stage {
            case .asking:
                parts = ["asking", sheet.asking.title, "\(sheet.loading)", sheet.notice ?? "", sheet.playsLine ?? ""]
                if let offer = sheet.offer { parts += ["themes " + sheet.themes.map(\.name).joined(separator: ", "),
                                                       "own \(offer.preview?.ownThemes ?? [])",
                                                       "edited \(offer.preview?.editedFiles?.description ?? "unknown")"] }
                if sheet.action == .finish { parts += sheet.steps.map(\.title) }
                if sheet.action == .tryAnother {
                    parts += (sheet.tryList?.rows ?? []).flatMap { [$0.title, $0.text] + $0.notes }
                }
            case .running(let phase, _):
                parts = ["running", FirmwareSheetText.ticker(phase, nil), sheet.flow.stopLine ?? "",
                         sheet.flow.isWithoutAnswer ? "no answer" : "", "busy \(model.isDeviceBusy)",
                         "playing \(model.nowPlayingTrack != nil)"]
            case .question(let question): parts = ["question", "\(question)"]
            case .diskMode(let folder):
                parts = ["diskmode", folder, "\(sheet.wait?.step ?? .ejecting)", sheet.flow.refusal ?? "",
                         "held \(model.iPodHeldByFirmware != nil)"]
            case .done(let ending):
                parts = ["done", ending.title] + ending.lines + ending.notes + ["older \(ending.removable)"]
            case .failed(let problem): parts = ["failed", problem]
            }
        } else {
            parts = ["no sheet", "held \(model.iPodHeldByFirmware != nil)"]
        }
        let state = model.firmwareStates[profileID]
        parts.append("installs \(state?.installs.map(\.folderName) ?? [])")
        parts.append("unfinished \(state?.situation.map { "\($0.isUnfinished)" } ?? "unknown")")
        if let alert = model.appAlert { parts.append("alert \(alert)") }
        write(parts.filter { !$0.isEmpty }.joined(separator: " | "))
    }

    private func write(_ line: String) {
        guard line != lastLine else { return }
        lastLine = line
        let text = Data("\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(line)\n".utf8)
        if let file = try? FileHandle(forWritingTo: log) {
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: text)
        } else {
            try? text.write(to: log)
        }
    }
}
#endif
