import Foundation
import XCTest

/// Spec invariant I1: every byte written to a device and every file deleted
/// from one goes through `DeviceFileIO`, and only `DeviceFileExecutor` and,
/// for firmware folders, `FirmwareInstaller` call `DeviceFileIO`'s mutators.
/// Three checks, all by reading the sources:
///
/// 1. **Guarded code** (the device folders in Core and the App) may not call
///    any file-system mutator directly: Foundation, POSIX, streams, or a
///    shell tool launched with `Process`.
/// 2. **All of `Sources`** may not call the door's own mutators
///    (`copyDataOnly`, `writeAtomically`, `DeviceFileIO.remove`, ...)
///    anywhere but in those two, so nothing can skip the volume, policy and
///    journal checks by calling the primitives itself.
/// 3. The primitives for whole folders (`renameFolder`, `removeTree`, ...)
///    are the installer's alone: they ask no policy and keep no journal, so
///    the executor may not call them either.
///
/// Lines are normalised before matching (backticks dropped, `x . y` and
/// `f (` closed up, `.init(` read as `(`), names match on word boundaries,
/// a method named without a call (`fm.removeItem` as a value) still counts,
/// and code after a `*/` on the same line is scanned. Crude on purpose, and
/// it fails toward flagging: a code line is flagged even when the call sits
/// in a trailing `//` comment.
///
/// A line that really writes on the Mac goes in `allowedLines` with its
/// reason. Each entry must excuse exactly one line: one that matches nothing
/// fails, so the list cannot rot, and one that matches two fails, so an
/// entry cannot quietly cover a second write added beside the first.
final class DeviceWriteDoorLintTests: XCTestCase {
    typealias Exemption = (fileSuffix: String, substring: String, reason: String)

    /// Folders (or single files) checked by rule 1, relative to the repo
    /// root, minus the file names in `excluding`.
    static let guardedPaths: [(path: String, excluding: Set<String>)] = [
        // DeviceFileIO.swift is the door itself.
        ("Sources/CrateDiggerCore/Services/DeviceFiles", excluding: ["DeviceFileIO.swift"]),
        ("Sources/CrateDiggerCore/Services/PodBox", excluding: []),
        ("Sources/CrateDiggerCore/Services/DeviceTransfer", excluding: []),
        ("Sources/CrateDiggerCore/Services/DeviceKeep", excluding: []),
        ("Sources/CrateDiggerCore/Services/Video", excluding: []),
        ("Sources/CrateDiggerCore/Services/Firmware", excluding: []),
        ("Sources/CrateDiggerCore/Services/FolderCoverArtWriter.swift", excluding: []),
        ("Sources/CrateDiggerApp/UI/ExternalDevices", excluding: []),
        // The convert-to-device path and the view model's own device wiring
        // (catalog writes, the convert hand-off) live outside that folder.
        ("Sources/CrateDiggerApp/UI/Conversion/LibraryViewModel+Conversion.swift", excluding: []),
        ("Sources/CrateDiggerApp/UI/Carbon/Library/LibraryViewModel.swift", excluding: []),
    ]

    /// Rule 2: where the door's mutators may be called (and are defined).
    static let doorFiles = [
        "Sources/CrateDiggerCore/Services/DeviceFiles/DeviceFileIO.swift",
        "Sources/CrateDiggerCore/Services/DeviceFiles/DeviceFileExecutor.swift",
        "Sources/CrateDiggerCore/Services/Firmware/FirmwareInstaller.swift",
    ]

    /// Rule 3: where whole folders may be written, renamed and removed.
    static let folderDoorFiles = [
        "Sources/CrateDiggerCore/Services/DeviceFiles/DeviceFileIO.swift",
        "Sources/CrateDiggerCore/Services/Firmware/FirmwareInstaller.swift",
    ]

    /// Exemptions: a line in a file ending `fileSuffix` whose text contains
    /// `substring` may call a mutator, for `reason`.
    static let allowedLines: [Exemption] = [
        // The journal: everything it writes is on the Mac.
        ("DeviceFiles/DeviceWriteJournal.swift", "fileManager.createDirectory(at: folder",
         "makes the journal's own folder in Application Support, on the Mac"),
        ("DeviceFiles/DeviceWriteJournal.swift", "open(url.path, O_RDWR | O_APPEND | O_CREAT, 0o644)",
         "creates or appends to journal.jsonl on the Mac (O_APPEND: writers never interleave)"),
        ("DeviceFiles/DeviceWriteJournal.swift", "try data.write(to: url)",
         "writes a backup into the journal folder on the Mac"),
        ("DeviceFiles/DeviceWriteJournal.swift", "fileManager.createDirectory(at: directory",
         "makes a backup's folder inside the journal folder, on the Mac"),
        ("DeviceFiles/DeviceWriteJournal.swift", "fileManager.copyItem(at: url, to: destination)",
         "backs a device file up to the Mac: reads the device, writes only the Mac"),
        // The prepared-picture cache.
        ("PodBox/ArtistPictureStore.swift", "fileManager.createDirectory(at: imageDirectory",
         "makes the prepared-picture cache in Application Support, on the Mac"),
        ("PodBox/ArtistPictureStore.swift", "try prepared.write(to: url, options: .atomic)",
         "writes a prepared picture into that cache, on the Mac"),
        ("PodBox/ArtistPictureStore.swift", "try data.write(to: fileURL, options: .atomic)",
         "saves library.cdartists in the library's index folder, on the Mac"),
        ("PodBox/DevicePlayLedger.swift", "try data.write(to: fileURL, options: .atomic)",
         "saves library.cddeviceplays in the library's index folder, on the Mac"),
        // A saved device's own settings.
        ("ExternalDevices/DeviceTextFields.swift", "$0.rename(typedName)",
         "ExternalDeviceProfile.rename: changes the device's name in the preferences, no file"),
        // The Artist Pictures sheet's DEBUG preview keeps made-up profiles in
        // a temporary folder of its own.
        ("ExternalDevices/ArtistPicturesSheetController.swift",
         "try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)",
         "makes the DEBUG preview's profile folder in the Mac's temporary folder"),
        // Left-alone albums: a per-profile file in Application Support.
        ("DeviceTransfer/DeviceLeftAloneStore.swift", "try? fileManager.removeItem(at: url(for: profileID))",
         "forgets the left-alone list, a file in Application Support on the Mac"),
        ("DeviceTransfer/DeviceLeftAloneStore.swift", "try fileManager.createDirectory(at: directory",
         "makes the left-alone folder in Application Support, on the Mac"),
        ("DeviceTransfer/DeviceLeftAloneStore.swift", "try JSONEncoder().encode(sorted).write(to: url(for: profileID)",
         "saves the left-alone list in Application Support, on the Mac"),
        // What a device's ticks have covered: a file in Application Support.
        ("DeviceKeep/DeviceKeepMemory.swift", "try fileManager.createDirectory(at: url.deletingLastPathComponent()",
         "makes the profile's folder in Application Support, on the Mac"),
        ("DeviceKeep/DeviceKeepMemory.swift", "try data.write(to: url, options: .atomic)",
         "saves what the ticks have covered in Application Support, on the Mac"),
        // Device sync: the staging folder is on the Mac.
        ("ExternalDevices/LibraryViewModel+DeviceSync.swift",
         "try? FileManager.default.createDirectory(at: stagingRoot",
         "makes the sync staging folder, which is on the Mac"),
        ("ExternalDevices/LibraryViewModel+DeviceSync.swift", "defer { try? fm.removeItem(at: runRoot) }",
         "removes this SYNC's conversion folder in the Mac's temporary folder"),
        ("ExternalDevices/LibraryViewModel+DeviceSync.swift",
         "defer { if let converted { try? fm.removeItem(at: converted.deletingLastPathComponent()) } }",
         "removes one entry's converted file (and its folder) from that temporary folder on the Mac"),
        // Videos: ffmpeg works in a staging folder on the Mac; a player gets
        // the finished file through the door, a Mac folder gets it moved.
        ("Video/VideoConverter.swift", "try? FileManager.default.removeItem(at: output)",
         "removes a stopped or failed conversion's partial file from the staging folder on the Mac"),
        ("Video/VideoJobRunner.swift", "try FileManager.default.createDirectory(at: staging",
         "makes one job's staging folder on the Mac"),
        ("Video/VideoJobRunner.swift", "defer { try? FileManager.default.removeItem(at: staging) }",
         "removes that staging folder again"),
        ("Video/VideoJobRunner.swift", "return (try? poster.write(to: url, options: .withoutOverwriting)) != nil",
         "a poster in the Mac folder the owner chose (`.folder` target, never a player's disk)"),
        ("Video/VideoJobRunner.swift", "try? FileManager.default.removeItem(at: converted)",
         "removes a copy that failed its check from the staging folder, before it is encoded instead"),
        ("Video/VideoJobRunner.swift", "try files.createDirectory(at: place",
         "makes the shelf folders in the Mac folder the owner chose"),
        ("Video/VideoJobRunner.swift", "try files.trashItem(at: destination, resultingItemURL: nil)",
         "a video the owner ticked to replace, in the Mac folder they chose, goes to the Trash"),
        ("Video/VideoJobRunner.swift", "try? files.removeItem(at: unfinished) // left by",
         "removes CrateDigger's own half copy, left in the Mac folder by a run that was cut off"),
        ("Video/VideoJobRunner.swift", "defer { try? files.removeItem(at: unfinished) }",
         "removes that half copy when this move fails"),
        ("Video/VideoJobRunner.swift", "try files.moveItem(at: file, to: unfinished)",
         "moves the finished video from staging into the Mac folder the owner chose, under a temporary name"),
        ("Video/VideoJobRunner.swift", "try files.moveItem(at: unfinished, to: destination)",
         "gives it its own name there once it is whole"),
        ("ExternalDevices/VideosSheetController.swift", "try? FileManager.default.removeItem(at: stagingRoot)",
         "removes a video run's staging folder, always made in the Mac's temporary folder"),
        // The copies of firmware folders: the iPod is only read, and everything
        // written, moved or removed is in the store's folder on the Mac.
        ("Firmware/FirmwareCopyStore.swift", "try FileManager.default.moveItem(at: part, to: finished)",
         "gives a proven copy its name, inside the store on the Mac"),
        ("Firmware/FirmwareCopyStore.swift",
         "try? FileManager.default.removeItem(at: finished.appendingPathComponent(Self.marker))",
         "drops the unfinished mark from the copy just named, on the Mac"),
        ("Firmware/FirmwareCopyStore.swift", "open(target.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)",
         "writes one file of the copy, in the store's `.part` folder on the Mac"),
        ("Firmware/FirmwareCopyStore.swift",
         "try FileManager.default.setAttributes([.modificationDate: file.modified], ofItemAtPath: target.path)",
         "gives the copied file on the Mac the original's date"),
        ("Firmware/FirmwareCopyStore.swift",
         "try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)",
         "makes the store and the folders of a copy, on the Mac"),
        ("Firmware/FirmwareCopyStore.swift", "try data.write(to: url, options: .atomic)",
         "writes copy.json and the unfinished mark, on the Mac"),
        ("Firmware/FirmwareCopyStore.swift", "try FileManager.default.moveItem(at: copy.folder, to: part)",
         "marks a copy that is being removed as unfinished, inside the store on the Mac"),
        ("Firmware/FirmwareCopyStore.swift",
         "try FileManager.default.removeItem(at: folder.appendingPathComponent(name))",
         "empties one folder directly in the store on the Mac (`discard` refuses any other)"),
        ("Firmware/FirmwareCopyStore.swift", "try FileManager.default.removeItem(at: folder)",
         "removes one folder directly in the store on the Mac (`discard` refuses any other)"),
        // Firmware downloads: into a folder on the Mac, never on the iPod.
        ("Firmware/FirmwareDownloader.swift", "try FileManager.default.createDirectory(at: folder",
         "makes the folder a download is kept in, on the Mac"),
        ("Firmware/FirmwareDownloader.swift", "try FileManager.default.moveItem(at: part, to: file)",
         "gives a proven download its name, in that folder on the Mac"),
        ("Firmware/FirmwareDownloader.swift", "try? FileManager.default.removeItem(at: file)",
         "removes a download of ours that is not proven, in that folder on the Mac"),
        ("Firmware/FirmwareDownloader.swift", "try FileManager.default.moveItem(at: location, to: destination)",
         "takes the session's temporary file into that folder, on the Mac"),
        ("Firmware/FirmwareRun.swift", "try FileManager.default.createDirectory(at: folder",
         "makes the folder of the run records in Application Support, on the Mac"),
        ("Firmware/FirmwareActions.swift", "case remove([String])",
         "names a button of the firmware sheet; nothing is removed by it"),
        ("Firmware/FirmwareRunFlow.swift", "case remove(String, then: [String] = [], acceptsNoCopy: Bool = false)",
         "names a job for FirmwareInstaller, which removes the folder itself"),
        ("Firmware/FirmwareRun.swift", "try JSONEncoder().encode(record).write(to: file(record.volumeUUID)",
         "notes what a switch is about to do, on the Mac"),
        ("Firmware/FirmwareRun.swift", "try? FileManager.default.removeItem(at: file(volumeUUID))",
         "drops that note once the switch is done, on the Mac"),
        ("Firmware/FirmwareRun.swift", "case rename(from: String, to: String)",
         "declares a step that is announced; it is no call"),
        ("Firmware/FirmwareRun.swift", "case remove(String)",
         "declares a step that is announced; it is no call"),
        ("Firmware/FirmwareInstaller.swift", "try announce(.rename(from: from.name, to: to.name))",
         "announces a rename, which DeviceFileIO.renameFolder then makes"),
        ("Firmware/FirmwarePackageStore.swift",
         "try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))",
         "removes a download of ours that no install came from, on the Mac"),
        // Covers: a device run passes DeviceTransferDoor.writeCover; only an
        // ordinary conversion's cover takes this default.
        ("Services/FolderCoverArtWriter.swift", "try data.write(to: destination, options: .atomic)",
         "an ordinary (non-device) conversion's cover, in the destination folder the user chose"),
        // The convert hand-off: ffmpeg converts into a staging folder on the
        // Mac, and the door copies the results over.
        ("Conversion/LibraryViewModel+Conversion.swift",
         "defer { try? FileManager.default.removeItem(at: stagingRoot) }",
         "removes a device send's staging folder in the Mac's temporary folder"),
        // The ordinary conversion's preflight. A device run never calls it
        // (it uses deviceWritabilityProblem, which writes nothing).
        ("Conversion/LibraryViewModel+Conversion.swift",
         "try fm.createDirectory(at: destinationRoot, withIntermediateDirectories: true)",
         "an ordinary conversion makes the output folder the user chose; device runs use deviceWritabilityProblem"),
        ("Conversion/LibraryViewModel+Conversion.swift", "try Data().write(to: probe)",
         "an ordinary conversion's writability probe in the output folder the user chose, never a device run's"),
        ("Conversion/LibraryViewModel+Conversion.swift", "try? fm.removeItem(at: probe)",
         "removes that probe again, in the same ordinary output folder"),
        // The view model: CD rips, artwork, the library index.
        ("Library/LibraryViewModel.swift",
         "if let workingFolder { try? FileManager.default.removeItem(at: workingFolder) }",
         "removes Secure Mode's verified WAVs from the Mac's temporary folder"),
        ("Library/LibraryViewModel.swift",
         "try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)",
         "makes Secure Mode's working folder in the Mac's temporary folder"),
        ("Library/LibraryViewModel.swift", "return (try? data.write(to: destination, options: .atomic)) != nil",
         "fetches chosen artwork into ArtworkStaging, which is in the Mac's Caches folder"),
        ("Library/LibraryViewModel.swift",
         "if (try? small.data.write(to: tmp, options: .atomic)) != nil { embedURL = tmp; tempURL = tmp }",
         "art embed's temporary cover beside the album: on a browsed device too, a known gap the owner keeps outside this wave"),
        ("Library/LibraryViewModel.swift", "if let tempURL { try? FileManager.default.removeItem(at: tempURL) }",
         "removes that temporary embed cover again (same known gap)"),
        ("Library/LibraryViewModel.swift", "try? fm.createDirectory(at: dir, withIntermediateDirectories: true)",
         "DEBUG: makes the CRATEDIGGER_CRATES_DIR library index folder on the Mac"),
        ("Library/LibraryViewModel.swift", "try? fm.createDirectory(at: folder, withIntermediateDirectories: true)",
         "makes the library index folder the user chose"),
        ("Library/LibraryViewModel.swift", "try? fm.createDirectory(at: cratesDir, withIntermediateDirectories: true)",
         "makes the fallback library index folder in Application Support"),
        ("Library/LibraryViewModel.swift", "try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)",
         "Delete Crate moves a .cdcrate in the library index folder to the Trash"),
        ("Library/LibraryViewModel.swift", "try data.write(to: url, options: .atomic)",
         "saves a crate's .cdcrate in the library index folder"),
        ("Library/LibraryViewModel.swift", "try? membership.write(to: crateURL, options: .atomic)",
         "the legacy .cdlib migration writes its .cdcrate in the library index folder"),
        ("Library/LibraryViewModel.swift", "try? fm.removeItem(at: backup)",
         "the legacy migration replaces an older .cdlib.bak in the library index folder"),
        ("Library/LibraryViewModel.swift", "try? fm.moveItem(at: url, to: backup)",
         "the legacy migration renames a .cdlib to .cdlib.bak in the library index folder"),
        ("Library/LibraryViewModel.swift",
         "try fm.moveItem(at: file, to: newURL.appendingPathComponent(file.lastPathComponent))",
         "moves the library index files to the folder the user chose"),
        ("Library/LibraryViewModel.swift",
         "try? fm.moveItem(at: newURL.appendingPathComponent(file.lastPathComponent), to: file)",
         "rolls that index move back after a failure"),
    ]

    // MARK: Rules

    struct Rule {
        let label: String
        let regex: NSRegularExpression

        init(_ label: String, _ pattern: String) {
            self.label = label
            // A bad pattern is a bug in this file: fail loudly at first use.
            regex = try! NSRegularExpression(pattern: pattern)
        }

        func firstMatch(in line: String) -> Int? {
            regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))?.range.location
        }
    }

    private static let notIdent = "(?<![A-Za-z0-9_])"
    private static let endIdent = "(?![A-Za-z0-9_])"

    /// Method names that mutate, matched as a whole word whether called or
    /// passed as a value.
    static let mutatingMethods = [
        "copyItem", "moveItem", "removeItem", "trashItem", "createFile", "replaceItem", "replaceItemAt",
        "linkItem", "createSymbolicLink", "setAttributes", "createDirectory", "changeFileAttributes",
        // NSWorkspace.recycle moves to a Trash (on a device, `.Trashes`);
        // URL.setResourceValues renames with `.name` and sets other metadata.
        "recycle", "setResourceValues",
    ]
    /// C and POSIX calls distinctive enough to match as a whole word, called or not.
    static let distinctiveFunctions = [
        "unlink", "unlinkat", "renameat", "renamex_np", "renameatx_np", "rmdir", "mkdir", "mkdirat", "creat",
        "fopen", "freopen", "ftruncate", "clonefile", "clonefileat", "fclonefileat", "copyfile", "fcopyfile",
        "removexattr", "fremovexattr", "setxattr", "fsetxattr", "exchangedata", "symlinkat", "linkat",
        "lchmod", "fchmod", "fchown", "lchown", "utimes", "lutimes", "futimes", "setattrlist", "fsetattrlist",
        // Writers that create their output file themselves.
        "CGImageDestinationCreateWithURL", "AVAssetWriter", "AudioFileCreateWithURL", "ExtAudioFileCreateWithURL",
    ]
    /// Calls whose names are ordinary words: only when called.
    static let wordFunctions = ["rename", "truncate", "link", "symlink", "chmod", "chown", "OutputStream", "NSOutputStream"]

    static let forbidden: [Rule] = {
        var rules: [Rule] = []
        for name in mutatingMethods { rules.append(Rule(name, notIdent + name + endIdent)) }
        for name in distinctiveFunctions { rules.append(Rule(name, notIdent + name + endIdent)) }
        // A declaration ("func rename(") is not a call.
        for name in wordFunctions { rules.append(Rule(name + "(", "(?<!func )" + notIdent + name + "\\(")) }
        rules += [
            // C remove(): with its module, or bare (not a method like array.remove(at:)).
            Rule("remove(", "\(notIdent)(?:Darwin|Glibc|Foundation)\\.remove\(endIdent)|(?<!func )(?<![A-Za-z0-9_.])remove\\("),
            // Data/NSData/String writes, with or without a receiver.
            Rule("write(to:", "\(notIdent)write\\((?:to|toFile|toURL):"),
            Rule("FileHandle for writing", "\(notIdent)(?:NS)?FileHandle\\((?:forWriting|forUpdating)"),
            Rule("open for writing", "\(notIdent)O_(?:WRONLY|RDWR|CREAT|TRUNC|APPEND)\(endIdent)"),
            // A shell or a file tool launched with Process.
            Rule("file tool via Process",
                 "\"(?:/usr)?(?:/s?bin/)?(?:rm|mv|cp|ditto|rsync|unlink|rmdir|mkdir|touch|dd|ln|chmod|chown|install|srm|xattr|sh|bash|zsh)\""),
        ]
        return rules
    }()

    /// The door's mutators (rule 2).
    static let doorRules: [Rule] = [
        Rule("copyDataOnly", notIdent + "copyDataOnly" + endIdent),
        Rule("writeAtomically", notIdent + "writeAtomically" + endIdent),
        Rule("removeProvenAppleDouble", notIdent + "removeProvenAppleDouble" + endIdent),
        // The provenance twin a write on FAT just made: the executor's, after its own write only.
        Rule("removeProvenanceTwin", notIdent + "removeProvenanceTwins?" + endIdent),
        Rule("stripExtendedAttributes", notIdent + "stripExtendedAttributes" + endIdent),
        Rule("writeAndSync", notIdent + "writeAndSync" + endIdent),
        Rule("discardTemp", notIdent + "discardTemp" + endIdent),
        Rule("DeviceFileIO.remove", notIdent + "DeviceFileIO\\.remove" + endIdent),
        Rule("DeviceFileIO.createDirectory", notIdent + "DeviceFileIO\\.createDirectory" + endIdent),
        Rule("DeviceFileIO.rename", notIdent + "DeviceFileIO\\.rename" + endIdent),
        Rule("DeviceFileIO.renameExclusively", notIdent + "DeviceFileIO\\.renameExclusively" + endIdent),
        Rule("DeviceFileIO.removeEmptyFolders", notIdent + "DeviceFileIO\\.removeEmptyFolders" + endIdent),
        // Ways to reach those without naming them here.
        Rule("extension DeviceFileIO", "\(notIdent)extension\\s+DeviceFileIO\(endIdent)"),
        Rule("alias of DeviceFileIO", "=\\s*DeviceFileIO(?:\\.self)?\(endIdent)(?!\\.)"),
    ]

    /// The primitives for whole folders (rule 3).
    static let folderDoorRules: [Rule] = ["makeFolder", "writeFile", "renameFolder", "removeTree"].map {
        Rule("DeviceFileIO.\($0)", notIdent + "DeviceFileIO\\.\($0)" + endIdent)
    }

    struct Violation: Equatable, CustomStringConvertible {
        let file: String
        let line: Int
        let call: String
        let text: String
        var description: String { "\(file):\(line): \(call) in `\(text)`" }
    }

    // MARK: Scanning

    /// Backticks dropped, whitespace around `.` and before `(` or after `(`
    /// removed, `.init(` read as `(`.
    static func normalise(_ line: String) -> String {
        var text = line.replacingOccurrences(of: "`", with: "")
        for (pattern, replacement) in [("\\s*\\.\\s*", "."), ("\\s+\\(", "("), ("\\(\\s+", "("), ("\\.init\\(", "(")] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return text
    }

    /// The code on one line with `/* */` comments removed; `inBlock` carries a
    /// comment that runs on to later lines. A `/*` inside a string literal is
    /// not a comment.
    static func stripBlockComments(_ line: String, inBlock: inout Bool) -> String {
        var code = ""
        var rest = Substring(line)
        while !rest.isEmpty {
            if inBlock {
                guard let end = rest.range(of: "*/") else { return code }
                rest = rest[end.upperBound...]
                inBlock = false
            } else {
                guard let start = rest.range(of: "/*") else { code += rest; break }
                let before = rest[..<start.lowerBound]
                if before.filter({ $0 == "\"" }).count % 2 == 1 { // inside a string
                    code += rest[..<start.upperBound]
                    rest = rest[start.upperBound...]
                    continue
                }
                code += before
                rest = rest[start.upperBound...]
                inBlock = true
            }
        }
        return code
    }

    /// Scans one file's source against `rules`, which excuse a call of
    /// `DeviceFileIO` in `callers`. Returns the violations and, per `allowed`
    /// entry, how many lines it excused.
    static func scan(_ source: String, file: String, rules: [Rule] = forbidden, callers: [String] = doorFiles,
                     allowed: [Exemption] = allowedLines) -> (violations: [Violation], usedExemptions: [Int: Int]) {
        var violations: [Violation] = []
        var used: [Int: Int] = [:]
        var inBlock = false
        let mayCallDoor = callers.contains { file.hasSuffix($0) }
        for (index, rawLine) in source.components(separatedBy: "\n").enumerated() {
            let code = stripBlockComments(rawLine, inBlock: &inBlock).trimmingCharacters(in: .whitespaces)
            if code.isEmpty || code.hasPrefix("//") { continue }
            var normalised = normalise(code)
            if mayCallDoor {
                // These call the door by name; that is the point of it.
                normalised = normalised.replacingOccurrences(
                    of: "DeviceFileIO\\.[A-Za-z_]+", with: "DeviceFileIO.door", options: .regularExpression)
            }
            let hits = rules.compactMap { rule in rule.firstMatch(in: normalised).map { (rule.label, $0) } }
            guard let call = hits.min(by: { $0.1 < $1.1 })?.0 else { continue }
            if let exemption = allowed.indices.first(where: {
                file.hasSuffix(allowed[$0].fileSuffix) && code.contains(allowed[$0].substring)
            }) {
                used[exemption, default: 0] += 1
                continue
            }
            violations.append(Violation(file: file, line: index + 1, call: call, text: code))
        }
        return (violations, used)
    }

    /// One line on its own, for the spelling tests.
    static func hits(_ line: String, rules: [Rule] = forbidden, file: String = "Planted.swift") -> Int {
        scan(line, file: file, rules: rules, allowed: []).violations.count
    }

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CrateDiggerCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent()
    }

    /// The Swift files under one path, sorted. nil when it is missing.
    private static func sources(_ path: String, excluding: Set<String> = []) -> [URL]? {
        let url = repoRoot.appendingPathComponent(path)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return nil }
        guard isFolder.boolValue else { return [url] }
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
        return (walker?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "swift" && !excluding.contains($0.lastPathComponent) }
            .sorted { $0.path < $1.path }
    }

    private static func relative(_ url: URL) -> String {
        String(url.path.dropFirst(repoRoot.path.count + 1))
    }

    // MARK: Tests

    func testNoDirectFileMutationOutsideTheDoor() throws {
        var violations: [Violation] = []
        var used: [Int: Int] = [:]
        var scanned = 0

        // Rule 1: guarded code calls no mutator.
        for guarded in Self.guardedPaths {
            guard let files = Self.sources(guarded.path, excluding: guarded.excluding) else {
                XCTFail("\(guarded.path) is guarded but does not exist; was it moved?")
                continue
            }
            for file in files {
                let result = Self.scan(try String(contentsOf: file, encoding: .utf8), file: Self.relative(file))
                violations += result.violations
                used.merge(result.usedExemptions, uniquingKeysWith: +)
                scanned += 1
            }
        }
        XCTAssertGreaterThan(scanned, 15, "the lint read almost nothing; is the repo root right?")

        // Rule 2: nothing in Sources calls the door's mutators but the executor and the installer.
        let everything = try XCTUnwrap(Self.sources("Sources"))
        XCTAssertGreaterThan(everything.count, 200)
        for file in everything where !Self.doorFiles.contains(Self.relative(file)) {
            let result = Self.scan(try String(contentsOf: file, encoding: .utf8), file: Self.relative(file),
                                   rules: Self.doorRules)
            violations += result.violations
            used.merge(result.usedExemptions, uniquingKeysWith: +)
        }

        // Rule 3: and the primitives for whole folders are the installer's.
        for file in everything {
            violations += Self.scan(try String(contentsOf: file, encoding: .utf8), file: Self.relative(file),
                                    rules: Self.folderDoorRules, callers: Self.folderDoorFiles, allowed: []).violations
        }

        for violation in violations {
            XCTFail("Device file mutation outside the door: \(violation). Go through DeviceFileExecutor, or add an allowedLines entry with a reason if this writes only on the Mac.")
        }
        for index in Self.allowedLines.indices {
            let entry = Self.allowedLines[index]
            switch used[index, default: 0] {
            case 1:
                break
            case 0:
                XCTFail("allowedLines entry matches nothing any more, remove it: \(entry.fileSuffix) / \(entry.substring)")
            case let count:
                XCTFail("allowedLines entry excuses \(count) lines, not one; give each its own entry: \(entry.fileSuffix) / \(entry.substring)")
            }
        }
    }

    func testEveryExemptionHasAReason() {
        for entry in Self.allowedLines {
            XCTAssertFalse(entry.reason.trimmingCharacters(in: .whitespaces).isEmpty, entry.substring)
            XCTAssertFalse(entry.substring.isEmpty, entry.fileSuffix)
        }
    }

    func testLintCatchesAPlantedViolation() {
        let source = """
        import Foundation
        func tidy(_ fm: FileManager, _ x: URL) throws {
            try fm.removeItem(at: x)
        }
        """
        let result = Self.scan(source, file: "Sources/CrateDiggerCore/Services/PodBox/Planted.swift")
        XCTAssertEqual(result.violations,
                       [Violation(file: "Sources/CrateDiggerCore/Services/PodBox/Planted.swift", line: 3,
                                  call: "removeItem", text: "try fm.removeItem(at: x)")])
    }

    /// Every way round the old substring match the review found, and the
    /// calls it asked for. Each must be caught.
    func testBypassSpellingsAreCaught() {
        let spellings = [
            // Spelling.
            "try fm.`removeItem`(at: x)",
            "try fm.removeItem (at: x)",
            "try fm . removeItem(at: x)",
            "try fm.removeItem( at: x)",
            "let zap = fm.removeItem",                    // a method reference, no paren
            "let zap = FileManager.removeItem(at:)",
            "try FileManager.default",                   // (first line of a call split over two)
            "    .removeItem(at: x)",                    // (its second line)
            "/* hidden */ try fm.removeItem(at: x)",     // after a block comment on the same line
            "try fm.moveItem(at: a, to: b)",
            "try fm.copyItem(at: a, to: b)",
            "try fm.trashItem(at: a, resultingItemURL: nil)",
            "_ = try fm.replaceItemAt(a, withItemAt: b)",
            "fm.createFile(atPath: p, contents: d)",
            "try fm.createDirectory(atPath: p, withIntermediateDirectories: true)",
            "try fm.setAttributes([:], ofItemAtPath: p)",
            "try fm.createSymbolicLink(at: a, withDestinationURL: b)",
            "try fm.linkItem(at: a, to: b)",
            // Writes.
            "try data.write(to: url)",
            "try write(to: url)",                        // implicit self
            "try data.write(to: url, options: .atomic)",
            "try text.write(toFile: p, atomically: true, encoding: .utf8)",
            "let h = try FileHandle(forWritingTo: url)",
            "let h = try FileHandle.init(forWritingTo: url)",
            "let h = FileHandle(forUpdatingAtPath: p)",
            "let h = FileHandle(forWritingAtPath: p)",
            "let s = OutputStream(url: url, append: false)",
            "let s = OutputStream(toFileAtPath: p, append: true)",
            "let fd = open(p, O_WRONLY)",
            "let fd = open(p, O_RDWR)",
            "let fd = open(p, O_CREAT | O_EXCL, 0o644)",
            // POSIX.
            "Darwin.remove(p)",
            "remove(p)",
            "unlink(p)",
            "Darwin.unlink(p)",
            "let f = unlink",
            "unlinkat(fd, p, 0)",
            "rename(a, b)",
            "Darwin.rename(a, b)",
            "renameat(fd, a, fd, b)",
            "renamex_np(a, b, UInt32(RENAME_SWAP))",
            "rmdir(p)",
            "mkdir(p, 0o755)",
            "creat(p, 0o644)",
            "let f = fopen(p, \"w\")",
            "truncate(p, 0)",
            "try handle.truncate(atOffset: 0)",
            "clonefile(a, b, 0)",
            "copyfile(a, b, nil, copyfile_flags_t(COPYFILE_DATA))",
            "setxattr(p, n, v, 1, 0, 0)",
            "removexattr(p, n, 0)",
            "symlink(a, b)",
            "chmod(p, 0o644)",
            // A tool launched with Process.
            "process.executableURL = URL(fileURLWithPath: \"/bin/rm\")",
            "process.arguments = [\"rm\", \"-rf\", path]",
            "process.executableURL = URL(fileURLWithPath: \"/bin/mv\")",
            "process.executableURL = URL(fileURLWithPath: \"/bin/cp\")",
            "Process.launchedProcess(launchPath: \"/usr/bin/ditto\", arguments: [a, b])",
            "process.executableURL = URL(fileURLWithPath: \"/bin/sh\")",
            // File writers the first version missed.
            "NSWorkspace.shared.recycle([url]) { _, _ in }",
            "try await NSWorkspace.shared.recycle([url])",
            "try url.setResourceValues(values)",
            "var values = URLResourceValues(); values.name = n; try target.setResourceValues(values)",
            "let dest = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil)",
            "let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)",
            "AudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &format, [], &file)",
            "ExtAudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &format, nil, 0, &file)",
        ]
        // The split call: its second line must be caught on its own.
        for spelling in spellings where spelling != "try FileManager.default" {
            XCTAssertEqual(Self.hits(spelling), 1, spelling)
        }
    }

    func testDoorCallsOutsideTheExecutorAreCaught() {
        let calls = [
            "try DeviceFileIO.copyDataOnly(from: a, to: b)",
            "try DeviceFileIO.writeAtomically(data, to: b)",
            "try DeviceFileIO.remove(url)",
            "try DeviceFileIO . remove(url)",
            "try DeviceFileIO.createDirectory(url)",
            "DeviceFileIO.stripExtendedAttributes(at: url)",
            "_ = try DeviceFileIO.removeProvenAppleDouble(url, proof: p)",
            "DeviceFileIO.removeProvenanceTwins(twins)",
            "_ = DeviceFileIO.removeProvenanceTwin(twin)",
            "let w = DeviceFileIO.writeAtomically",
            "typealias IO = DeviceFileIO",
            "let io = DeviceFileIO.self",
            "extension DeviceFileIO {",
        ]
        for call in calls {
            XCTAssertEqual(Self.hits(call, rules: Self.doorRules, file: "Sources/CrateDiggerApp/Somewhere.swift"), 1,
                           call)
        }
        // The executor may: that is the door.
        for call in calls.prefix(9) {
            XCTAssertEqual(Self.hits(call, rules: Self.doorRules,
                                     file: "Sources/CrateDiggerCore/Services/DeviceFiles/DeviceFileExecutor.swift"),
                           0, call)
            XCTAssertEqual(Self.hits(call, rules: Self.forbidden,
                                     file: "Sources/CrateDiggerCore/Services/DeviceFiles/DeviceFileExecutor.swift"),
                           0, call)
        }
        // Reading through DeviceFileIO is fine anywhere.
        for read in ["let h = try DeviceFileIO.sha256(of: url)", "DeviceFileIO.isAppleDoubleHeader(header)",
                     "let t = path + DeviceFileIO.tempSuffix"] {
            XCTAssertEqual(Self.hits(read, rules: Self.doorRules, file: "Sources/CrateDiggerApp/Somewhere.swift"), 0,
                           read)
        }
    }

    func testWholeFoldersAreTheInstallersAlone() {
        func hits(_ line: String, _ file: String) -> Int {
            Self.scan(line, file: "Sources/CrateDiggerCore/Services/" + file, rules: Self.folderDoorRules,
                      callers: Self.folderDoorFiles, allowed: []).violations.count
        }
        for call in ["try DeviceFileIO.makeFolder(url)", "try DeviceFileIO.writeFile(url, modified: nil) { _ in }",
                     "try DeviceFileIO.renameFolder(a, to: b)", "try DeviceFileIO . removeTree (url) { _ in }",
                     "let zap = DeviceFileIO.removeTree"] {
            XCTAssertEqual(hits(call, "DeviceFiles/DeviceFileExecutor.swift"), 1, call)
            XCTAssertEqual(hits(call, "Firmware/FirmwareCopyStore.swift"), 1, call)
            XCTAssertEqual(hits(call, "Firmware/FirmwareInstaller.swift"), 0, call)
        }
        XCTAssertEqual(hits("try DeviceFileIO.isThere(url)", "Firmware/FirmwareCopyStore.swift"), 0)
        // The installer has no other way to the disk either.
        XCTAssertEqual(Self.hits("try FileManager.default.removeItem(at: x)",
                                 file: "Sources/CrateDiggerCore/Services/Firmware/FirmwareInstaller.swift"), 1)
    }

    func testOrdinaryCodeIsNotFlagged() {
        for line in [
            "queue.remove(at: index)",
            "names.removeAll()",
            "let renamed = true",
            "let symlinks = 3",
            "dictionary.removeValue(forKey: k)",
            "let fd = open(p, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)",
            "try handle.write(contentsOf: data)",
            "let link = url",
            "label = \"/Music/*.mp3\"",
            "createdDirectoryCount += 1",
            "public func remove(_ ids: Set<DeviceAlbumIdentity>, profileID: UUID) {",
            "func rename(_ name: String) -> String {",
        ] {
            XCTAssertEqual(Self.hits(line), 0, line)
        }
    }

    func testCommentsAreIgnored() {
        let source = """
        // try fm.removeItem(at: x)
            /// Never call copyItem( on a device.
        /* moveItem(
           createFile(
        */
        /* data.write(to: url) */
        let ok = true /* unlink(p) */
        let pattern = "Music/*.mp3" // a glob in a string is not a comment
        """
        XCTAssertEqual(Self.scan(source, file: "Planted.swift").violations, [])
    }

    func testStringThatLooksLikeACommentStartDoesNotHideCode() {
        XCTAssertEqual(Self.hits("let glob = \"/*\"; try fm.removeItem(at: x)"), 1)
    }

    func testAnExemptionCountsEveryLineItExcuses() {
        let source = """
        try data.write(to: url)
        try data.write(to: url)
        """
        let file = "Sources/x/DeviceFiles/DeviceWriteJournal.swift"
        let entry = Self.allowedLines.firstIndex { $0.substring == "try data.write(to: url)" }
        let result = Self.scan(source, file: file)
        XCTAssertEqual(result.violations, [])
        XCTAssertEqual(entry.flatMap { result.usedExemptions[$0] }, 2,
                       "two lines under one entry: testNoDirectFileMutationOutsideTheDoor fails on that")
    }

    func testAllowedLineNeedsBothFileAndSubstring() {
        let line = "try data.write(to: url)"
        XCTAssertEqual(Self.scan(line, file: "Sources/x/DeviceFiles/DeviceWriteJournal.swift").violations, [])
        XCTAssertEqual(Self.scan(line, file: "Sources/x/DeviceFiles/DeviceFileExecutor.swift").violations.count, 1)
        XCTAssertEqual(Self.scan("try other.write(to: url)",
                                 file: "Sources/x/DeviceFiles/DeviceWriteJournal.swift").violations.count, 1)
    }
}
