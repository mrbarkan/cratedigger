import Foundation

public enum FirmwareUpdateAnswer: Codable, Equatable, Sendable {
    case upToDate
    /// The firmware itself is the release's, but not every decoder is.
    case incomplete
    case newer
    /// The build on the iPod is from a later day than the newest release.
    case ahead
    case cannotTell
    /// Could not check, with the reason. Never shown as up to date.
    case failed(String)
}

/// The last check made for one iPod.
public struct FirmwareCheckRecord: Codable, Equatable, Sendable {
    public let checkedAt: Date
    /// `FirmwareInstall.installKey` of what was live then.
    public let installKey: String
    public let answer: FirmwareUpdateAnswer
    public let release: FirmwareRelease?

    public init(checkedAt: Date, installKey: String, answer: FirmwareUpdateAnswer, release: FirmwareRelease?) {
        self.checkedAt = checkedAt
        self.installKey = installKey
        self.answer = answer
        self.release = release
    }
}

/// The firmware or its decoders could not be read from the iPod.
public struct FirmwareUnreadableError: LocalizedError {
    public init() {}
    public var errorDescription: String? {
        "CrateDigger could not read the firmware on the iPod. Reconnect it, then press Check for Updates."
    }
}

/// Is the release newer than the install? Only proof says "up to date".
public enum FirmwareUpdateCheck {
    private static let image = "rockbox.ipod"

    /// CRC-32 by path inside the folder: `rockbox.ipod` and `codecs/*.codec`,
    /// in lower case as FAT compares names. nil when any of them cannot be
    /// read, or when `isCancelled` said to let go of the iPod.
    public static func liveCRCs(folder: URL, isCancelled: () -> Bool = { false }) -> [String: UInt32]? {
        let codecs = folder.appendingPathComponent("codecs", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: codecs.path) else { return nil }
        var crcs: [String: UInt32] = [:]
        for path in [image] + names.map({ "codecs/" + $0 }) where isCompared(path) {
            guard !isCancelled() else { return nil }
            let file = folder.appendingPathComponent(path)
            // A short read, as from an iPod pulled out, is not the file.
            guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int,
                  let data = DeviceFirmwareProbe.readCapped(file, cap: size + 1, fileManager: .default),
                  data.count == size
            else { return nil }
            crcs[path.lowercased()] = FirmwareZip.crc32(data)
        }
        return crcs
    }

    /// The same files of a release's zip, as its directory lists them.
    static func crcs(entries: [FirmwareZip.Entry]) -> [String: UInt32] {
        let folder = ".rockbox/"
        var crcs: [String: UInt32] = [:]
        for entry in entries where entry.path.hasPrefix(folder) {
            let path = String(entry.path.dropFirst(folder.count))
            if isCompared(path) { crcs[path.lowercased()] = entry.crc32 }
        }
        return crcs
    }

    /// `rockbox.ipod` or a file of `codecs/*.codec`, as FAT compares names.
    static func isCompared(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/", omittingEmptySubsequences: false)
        if parts.count == 1 { return parts[0] == image }
        return parts.count == 2 && parts[0] == "codecs" && parts[1].hasSuffix(".codec")
            && !parts[1].hasPrefix("._")
    }

    public static func answer(install: FirmwareInstall, release: FirmwareRelease,
                              live: [String: UInt32]?, archive: [String: UInt32]?) -> FirmwareUpdateAnswer {
        if let installed = install.receipt?.packageSHA256, let published = release.sha256,
           installed.lowercased() == published.lowercased() {
            return .upToDate
        }
        if let live, let archive, let published = archive[image], live[image] == published {
            return archive.allSatisfy { live[$0.key] == $0.value } ? .upToDate : .incomplete
        }
        switch FirmwareCatalogue.source(id: release.sourceID)?.buildMark {
        case .day:
            if let build = install.firmware.build?.buildDate.flatMap(dayNumber),
               let published = dayNumber(utcDay(of: release.fileDate)), build != published {
                return published > build ? .newer : .ahead
            }
        case .version:
            if let build = install.firmware.build?.version.flatMap(versionNumbers),
               let published = versionNumbers(release.tag), isHigher(published, than: build) {
                return .newer
            }
        case nil:
            break
        }
        return .cannotTell
    }

    /// A day or more since the last check, or a last check in the future.
    public static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return last > now || now.timeIntervalSince(last) >= 24 * 60 * 60
    }

    /// What to keep of a check that failed; nil for nothing, so that the day's
    /// check is still to come. The button's own failure is always kept, since
    /// someone waits for it.
    public static func record(ofFailure error: Error, byHand: Bool, previous: FirmwareCheckRecord?,
                              installKey: String, now: Date) -> FirmwareCheckRecord? {
        if !byHand {
            // GitHub was never asked: another try costs it nothing.
            if let error = error as? FirmwareFetchError, error == .offline || error == .unreachable { return nil }
            // A newer release found earlier is still there.
            if let previous, previous.installKey == installKey, previous.answer == .newer {
                return FirmwareCheckRecord(checkedAt: now, installKey: installKey, answer: .newer,
                                           release: previous.release)
            }
        }
        return FirmwareCheckRecord(checkedAt: now, installKey: installKey,
                                   answer: .failed(error.localizedDescription), release: nil)
    }

    private static func utcDay(of date: Date) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.dateComponents([.year, .month, .day], from: date)
    }

    /// 20261223, so that days can be compared. nil when a part is missing.
    private static func dayNumber(_ day: DateComponents) -> Int? {
        guard let year = day.year, let month = day.month, let number = day.day else { return nil }
        return (year * 100 + month) * 100 + number
    }

    /// The numbers of "v3.0.1" or "2.2.1". nil for text without at least two,
    /// such as a date build's "-261113" or a git hash.
    private static func versionNumbers(_ text: String) -> [Int]? {
        let bare = text.hasPrefix("v") ? text.dropFirst() : text[...]
        let numbers = bare.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
            .split(separator: ".").compactMap { Int($0) }
        return numbers.count > 1 ? numbers : nil
    }

    private static func isHigher(_ one: [Int], than other: [Int]) -> Bool {
        let count = max(one.count, other.count)
        func padded(_ numbers: [Int]) -> [Int] { numbers + Array(repeating: 0, count: count - numbers.count) }
        return padded(other).lexicographicallyPrecedes(padded(one))
    }
}
