import Foundation

/// The newest release of each source for the guide, kept with the day it was
/// read (`PreferencesStore.firmwareGuideReleases`).
public struct FirmwareGuideReleases: Codable, Equatable, Sendable {
    public struct Read: Codable, Equatable, Sendable {
        /// Without its notes, which the guide does not show.
        public let release: FirmwareRelease
        public let at: Date
    }

    /// By the source's id. After a look that failed, still the one before.
    public private(set) var read: [String: Read] = [:]
    /// When each was last asked for, with or without an answer.
    fileprivate private(set) var askedAt: [String: Date] = [:]

    public init() {}

    public mutating func add(_ release: FirmwareRelease, at date: Date) {
        read[release.sourceID] = Read(release: release.withoutNotes, at: date)
        askedAt[release.sourceID] = date
    }

    /// Nobody is told: the guide goes on showing what it knew. It asks again
    /// the next day, or at once when GitHub was never reached.
    public mutating func failed(_ sourceID: String, _ error: Error, at date: Date) {
        if error is CancellationError { return }
        if let error = error as? FirmwareFetchError, error == .offline || error == .unreachable { return }
        askedAt[sourceID] = date
    }
}

/// When the guide looks for new releases: only once Get to know is opened, and
/// at most once a day.
public enum FirmwareGuideLook {
    public static func isDue(last: Date?, now: Date) -> Bool { FirmwareUpdateCheck.isDue(last: last, now: now) }

    /// The sources to ask for now.
    public static func dueSources(_ releases: FirmwareGuideReleases, now: Date) -> [FirmwareSource] {
        FirmwareCatalogue.sources.filter { isDue(last: releases.askedAt[$0.id], now: now) }
    }

    /// The model to ask a source's release for: this one when there is a file
    /// for it, else any there is one for. Version and day are the same for all.
    public static func target(_ target: String?, of source: FirmwareSource) -> String {
        target.flatMap { source.assetNames[$0] == nil ? nil : $0 } ?? source.assetNames.keys.sorted().first ?? ""
    }
}

private extension FirmwareRelease {
    var withoutNotes: FirmwareRelease {
        FirmwareRelease(sourceID: sourceID, title: title, tag: tag, notes: "", assetName: assetName, assetURL: assetURL,
                        size: size, sha256: sha256, fileDate: fileDate)
    }
}
