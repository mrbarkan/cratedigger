import XCTest
@testable import CrateDiggerCore

/// Cuts a run off at every single step, looks at what is left as the app does,
/// and presses every button it offers. Whatever happened, the firmware that is
/// live is one complete install, and nothing of the owner's is lost.
final class FirmwareCutOffTests: XCTestCase {

    /// Over a thousand cuts in half a minute, on all cores.
    func testEveryStepOfEveryRun() throws {
        let place = try Place()
        var jobs: [(start: FirmwareCutStart, step: Int, how: FirmwareCut)] = []
        for scenario in FirmwareCutScenario.all {
            let start = try FirmwareCutStart(scenario, in: place.folder)
            print("\(scenario.name): \(start.steps.count) steps")
            for step in start.steps.indices {
                jobs += FirmwareCut.allCases.map { (start, step, $0) }
            }
        }

        let found = Findings()
        DispatchQueue.concurrentPerform(iterations: jobs.count) { index in
            autoreleasepool {
                let job = jobs[index]
                found.add {
                    let own = place.folder.appendingPathComponent("\(index)", isDirectory: true)
                    defer { try? FileManager.default.removeItem(at: own) }
                    let bench = try FirmwareCutBench.onTheMac(in: own, rig: job.start.rig)
                    return try job.start.problems(cuttingAt: job.step, job.how, on: bench,
                                                  keep: own.appendingPathComponent("kept", isDirectory: true))
                }
            }
        }
        print("\(jobs.count) cuts, \(found.count) buttons pressed")
        XCTAssertEqual(found.problems.count, 0, found.problems.sorted().prefix(12).joined(separator: "\n"))
        XCTAssertGreaterThan(found.count, 500)
    }
}

/// The same for 20 cuts on FAT32 disks that are really unmounted and checked.
/// Four disks at a time: each run checks its disk and mounts it anew. A pulled
/// cable is an unmount here, so what macOS had not yet written is not lost.
final class FirmwareCutOffSandboxTests: FirmwareSandboxTestCase {
    func testTwentyCutsOnFAT() throws {
        let place = try Place()
        /// A step counted from the start, or from the end when negative.
        let cuts: [[(FirmwareCutScenario, Int, FirmwareCut)]] = [
            [(.update, 1, .pulled), (.update, -4, .pulledThoughMade), (.putBackWithoutLive, 20, .pulled),
             (.add, 12, .pulled), (.finishSwitch, -2, .pulled)],
            [(.update, 25, .pulled), (.goBack, -2, .pulled), (.putBack, -2, .failsThoughMade),
             (.add, -2, .pulledThoughMade), (.finishSwitch, -4, .pulledThoughMade)],
            [(.update, -6, .pulledThoughMade), (.goBack, -4, .pulledThoughMade), (.putBackWithoutLive, -6, .pulled),
             (.add, -1, .pulled), (.finishSwitchBack, -3, .pulled)],
            [(.update, -2, .fails), (.putBack, 30, .pulledThoughMade), (.putBackWithoutLive, -2, .pulledThoughMade),
             (.addAgain, -3, .pulledThoughMade), (.finishSwitchBack, -2, .pulledThoughMade)],
        ]
        let images = try cuts.map { _ in try image(megabytes: 128) }

        let found = Findings()
        DispatchQueue.concurrentPerform(iterations: images.count) { index in
            let image = images[index]
            for (scenario, step, how) in cuts[index] {
                found.add {
                    let own = place.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    let start = try FirmwareCutStart(scenario, in: own, uuid: image.uuid)
                    let volume = try MountedFirmwareVolume(volumeRoot: image.mountPoint, uuid: image.uuid)
                    let mac = own.appendingPathComponent("mac", isDirectory: true)
                    try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
                    let device = self.device(at: image.mountPoint)
                    let bench = FirmwareCutBench(
                        root: image.mountPoint, mac: mac, volume: volume, rig: start.rig,
                        unplug: { try volume.unmount(device) },
                        plugIn: { try volume.mount(device, at: image.mountPoint.path, hidden: true) })
                    return try start.problems(cuttingAt: step < 0 ? start.steps.count + step : step, how, on: bench,
                                              keep: own.appendingPathComponent("kept", isDirectory: true))
                }
            }
        }
        print("20 cuts, \(found.count) buttons pressed")
        XCTAssertEqual(found.problems.count, 0, found.problems.sorted().prefix(12).joined(separator: "\n"))
        for image in images { try assertOurs(image.mountPoint, image: image.folder.appendingPathComponent("fat.dmg")) }
    }
}

/// A temporary folder on the Mac, by its real path, gone with the test.
private final class Place {
    let folder: URL

    init() throws {
        let given = FileManager.default.temporaryDirectory
            .appendingPathComponent("FirmwareCuts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: given, withIntermediateDirectories: true)
        guard let real = realpath(given.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        folder = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

/// What the runs on all threads found.
private final class Findings: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var problems: [String] = []
    private(set) var count = 0

    func add(_ work: () throws -> (pressed: Int, problems: [String])) {
        let result: (pressed: Int, problems: [String])
        do { result = try work() } catch { result = (0, ["the test itself failed: \(error)"]) }
        lock.withLock {
            count += result.pressed
            problems += result.problems
        }
    }
}

private extension FirmwareCutBench {
    /// In a folder on the Mac. Unplugging it gives that another name, so that
    /// a call nobody announced fails as well.
    static func onTheMac(in folder: URL, rig: FirmwareRig) throws -> FirmwareCutBench {
        let root = folder.appendingPathComponent("ipod", isDirectory: true)
        let mac = folder.appendingPathComponent("mac", isDirectory: true)
        let away = folder.appendingPathComponent("unplugged", isDirectory: true)
        for folder in [root, mac] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return FirmwareCutBench(root: root, mac: mac, volume: FakeFirmwareVolume(at: root, uuid: rig.volume.uuid),
                                rig: rig, unplug: { try FileManager.default.moveItem(at: root, to: away) },
                                plugIn: { try FileManager.default.moveItem(at: away, to: root) })
    }
}

/// The state a run starts from, the run once without a cut, and what may be
/// found after one with a cut.
private final class FirmwareCutStart {
    typealias Contents = FirmwareCutBench.Contents
    private static let live = ".rockbox"
    private static let unfinished: Set<String> = [".rockbox-cd-new", ".rockbox-cd-ready", ".rockbox-cd-trash"]

    let rig: FirmwareRig
    private let scenario: FirmwareCutScenario
    private let reference: FirmwareCutBench
    private let folders: [String: Contents]
    private let live: Contents?
    /// Every install that can come of it.
    private var complete: [Contents] = []
    /// The broken states whose buttons were pressed: many cuts leave the same.
    private var seen: Set<String> = []
    private let lock = NSLock()

    var steps: [FirmwareStep] { reference.steps }

    init(_ scenario: FirmwareCutScenario, in folder: URL, uuid: String = FakeFirmwareVolume.anyUUID) throws {
        self.scenario = scenario
        rig = try scenario.rig(uuid: uuid)
        reference = try .onTheMac(in: folder.appendingPathComponent(scenario.name), rig: rig)
        try reference.fill(root: rig.ipod.root, mac: rig.mac)
        folders = try reference.folders()
        live = folders[Self.live]
        let copies = try reference.copies.copies(volumeUUID: uuid)
            .map { try FirmwareCutBench.contents($0.firmwareFolder) }

        // An update first, for Start Again, and then the run itself.
        if scenario.canUpdate, live?["rockbox.ipod"] != nil {
            try reference.press(.startAgain)
            complete += try reference.folders().values.map(Self.essential)
            try reference.fill(root: rig.ipod.root, mac: rig.mac)
        }
        try reference.record { try scenario.run(reference, $0) }
        complete += try reference.folders().values.map(Self.essential) + copies.map(Self.essential)
        complete += folders.filter { ![".rockbox-cd-new", ".rockbox-cd-trash"].contains($0.key) }
            .map { Self.essential($0.value) }
    }

    /// Without what the installer writes anew: the receipt has another ID each
    /// time, and a missing `database.ignore` is added.
    private static func essential(_ contents: Contents) -> Contents {
        contents.filter { $0.key != FirmwareReceipt.fileName && $0.key != FirmwareInstallPlan.ignoreMarker }
    }

    /// What is wrong after the run was cut off at step `n`, and after each
    /// button that is then offered, each pressed on the same broken state. When
    /// another cut left that very state, they were pressed there.
    func problems(cuttingAt n: Int, _ how: FirmwareCut, on bench: FirmwareCutBench,
                  keep: URL) throws -> (pressed: Int, problems: [String]) {
        let cut = "\(scenario.name), step \(n) \(steps[n]), \(how.rawValue)"
        var problems: [String] = []
        try bench.fill(root: rig.ipod.root, mac: rig.mac)
        let outside = try bench.outside(), installs = scenario.onlyAdds ? try bench.installs() : [:]

        let error = try bench.cut(at: n, how, like: reference) { try scenario.run(bench, $0) }

        if bench.steps.count <= n || bench.steps[n] != steps[n] { problems.append("another step was cut") }
        problems += try whatIsWrong(on: bench, outside: outside, installs: installs)
        let now = try bench.folders()[Self.live]
        switch error {
        case nil:
            // The last rename reported an error and was made: the switch is done.
            if case .rename(_, to: Self.live) = steps[n], how == .failsThoughMade, now != nil, now != live { break }
            // The same of the one that gives a new firmware its own name.
            if scenario.onlyAdds, case .rename(".rockbox-cd-ready", to: let name) = steps[n], how == .failsThoughMade,
               FirmwareFolderName(name)?.isParked == true, try bench.folders()[name] != nil { break }
            problems.append("the run ended as if all were well")
        case FirmwareInstallError.unconfirmed? where !scenario.onlyAdds: break
        case FirmwareInstallError.withoutFirmware?:
            if now != nil { problems.append("the error says there is no firmware, and there is") }
        case let error?:
            if now != live { problems.append("the error does not say that the firmware changed: \(error)") }
        }
        if let live, now != live {
            let copies = try bench.copies.copies(volumeUUID: bench.volume.uuid)
                .map { try FirmwareCutBench.contents($0.firmwareFolder) }
            if !copies.contains(live) { problems.append("the live folder was parked before it was copied") }
        }
        if !how.isPulled, live != nil, now == nil {
            problems.append("an iPod that answers was left without a firmware")
        }
        // Start Again would replace the live one, which this run was not about.
        if scenario.onlyAdds, bench.steps.contains(.makeFolder(".rockbox-cd-new")),
           try bench.situation().offers.contains(.startAgain) { problems.append("an update is offered") }
        problems = problems.map { "\(cut): \($0)" }

        guard isNew(try state(of: bench)) else { return (0, problems) }
        let keptRoot = keep.appendingPathComponent("ipod"), keptMac = keep.appendingPathComponent("mac")
        try bench.save(root: keptRoot, mac: keptMac)
        var buttons = try bench.buttons()
        // An iPod without any firmware folder is not unfinished. The owner is
        // where they were before the run.
        if buttons.isEmpty, now == nil, live == nil { buttons = bench.copyButtons() }
        for (index, button) in buttons.enumerated() {
            if index > 0 { try bench.fill(root: keptRoot, mac: keptMac) }
            problems += try afterPressing(button, on: bench, outside: outside, installs: installs).map { "\(cut), then \(button): \($0)" }
        }
        if buttons.isEmpty {
            problems += try whatIsWrong(on: bench, outside: outside, installs: installs, isOver: true)
                .map { "\(cut), nothing offered: \($0)" }
        }
        if case .faulty(let faults) = try bench.volume.checkDisk() { problems.append("\(cut): disk faults: \(faults)") }
        return (buttons.count, problems)
    }

    /// Everything the buttons and their runs go by. The receipts' IDs and the
    /// copies' names are others in each run.
    private func state(of bench: FirmwareCutBench) throws -> String {
        let folders = try bench.folders().mapValues { contents in
            contents.map { path, hash in
                [FirmwareReceipt.fileName, FirmwareInstaller.marker].contains(path) ? path : "\(path) \(hash)"
            }.sorted()
        }.sorted { $0.key < $1.key }
        let copies = bench.copies.copies(volumeUUID: bench.volume.uuid)
            .map { "\($0.info.imageSHA256) \($0.info.parkedAs ?? "")" }
        let record = bench.records.record(volumeUUID: bench.volume.uuid)
            .map { "\($0.kind) \($0.isSwitching) \($0.goesLive) \($0.livesOnAs ?? "")" }
        return "\(folders) \(copies) \(record ?? "")"
    }

    private func isNew(_ state: String) -> Bool {
        lock.withLock { seen.insert(state).inserted }
    }

    /// Presses a button, and then the first one offered until none is.
    private func afterPressing(_ button: FirmwareCutBench.Button, on bench: FirmwareCutBench,
                               outside: [String: String], installs: [String: String]) throws -> [String] {
        var installs = installs
        var next: FirmwareCutBench.Button? = button
        var pressed = 0
        while let button = next, pressed < 4 {
            switch button { // These two do replace the live one.
            case .startAgain, .putBack: installs = [:]
            default: break
            }
            do { try bench.press(button) } catch { return ["\(button) ended with \(error)"] }
            if case .putBack(let name) = button {
                let copy = bench.copies.copies(volumeUUID: bench.volume.uuid).first { $0.info.folderName == name }
                if try bench.folders()[Self.live]?["rockbox.ipod"] != copy?.info.imageSHA256 {
                    return ["another firmware is live than that of \(name)"]
                }
            }
            pressed += 1
            next = try bench.buttons().first
        }
        return try whatIsWrong(on: bench, outside: outside, installs: installs, isOver: true)
    }

    /// `installs` are those that have to be as they were, dates and all.
    /// `isOver`: nothing may be left to do either.
    private func whatIsWrong(on bench: FirmwareCutBench, outside: [String: String], installs: [String: String],
                             isOver: Bool = false) throws -> [String] {
        var wrong: [String] = []
        let found = try bench.folders()
        let copies = bench.copies.copies(volumeUUID: bench.volume.uuid)

        if try bench.outside() != outside { wrong.append("something outside the firmware folders changed") }
        if try installs != bench.installs().filter({ installs[$0.key] != nil }) {
            wrong.append("an install that was there changed")
        }
        for (name, contents) in found where name != ".rockbox-cd-new" && name != ".rockbox-cd-trash" {
            if !complete.contains(Self.essential(contents)) { wrong.append("\(name) is not a complete install") }
        }
        for copy in copies {
            if let paths = bench.copies.problems(in: copy) { wrong.append("a copy on the Mac is damaged: \(paths)") }
        }
        // The installs that were there, to the last byte and receipt.
        let kept = try found.filter { !Self.unfinished.contains($0.key) }.values
            + copies.map { try FirmwareCutBench.contents($0.firmwareFolder) }
        func isKept(_ install: Contents) -> Bool {
            kept.contains { install.merging($0) { mine, _ in mine } == $0
                && Set($0.keys).subtracting(install.keys).isSubset(of: [FirmwareInstallPlan.ignoreMarker]) }
        }
        for (name, contents) in folders where !Self.unfinished.contains(name) && !isKept(contents) {
            wrong.append("what was in \(name) is lost")
        }
        guard isOver else { return wrong }

        let situation = try bench.situation()
        if situation.isUnfinished { wrong.append("still offered: \(situation.offers)") }
        let left = Self.unfinished.intersection(found.keys)
        if !left.isEmpty { wrong.append("left behind: \(left.sorted())") }
        if bench.records.record(volumeUUID: bench.volume.uuid) != nil, !situation.closesRecord {
            wrong.append("the record stays open")
        }
        do { // the iPod can start it, and its receipt agrees
            _ = try FirmwareFolderCheck.check(folder: bench.root.appendingPathComponent(Self.live),
                                              target: "ipodvideo", copy: nil, checkpoint: {})
        } catch {
            wrong.append("the live folder does not pass its checks: \(error)")
        }
        return wrong
    }
}
