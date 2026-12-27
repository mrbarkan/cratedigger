import Foundation

/// A first try the owner does before CrateDigger does all of it: one artist
/// picture, one playlist, one album removed by a Sync.
public enum DeviceFirstTry: String, CaseIterable, Sendable {
    case picture, playlists, removal

    /// Its mark in `PodBoxPreferences.passedChecks`.
    public var check: String {
        switch self {
        case .picture: return ArtistPictureSession.m5Check
        case .playlists: return DevicePlaylistPlanner.m7Check
        case .removal: return DeviceKeepPlanner.m15Check
        }
    }

    /// What was done on this very disk, by CrateDigger's own records
    /// (`DeviceWriteJournal.records`, read off the main actor). A record or a
    /// disk with no ID never counts, as it could be another device. What was
    /// written and removed since was still done.
    public static func done(in records: [DeviceFileRecord], volumeUUID: String?) -> Set<DeviceFirstTry> {
        guard let volumeUUID else { return [] }
        return Set(records.lazy.filter { $0.volumeUUID == volumeUUID }.compactMap(proven))
    }

    /// Whose picture was the last one written on this disk, as its file or its
    /// folder is named. nil for none.
    public static func lastPicture(in records: [DeviceFileRecord], volumeUUID: String?) -> String? {
        guard let volumeUUID,
              let last = records.last(where: { $0.volumeUUID == volumeUUID && proven(by: $0) == .picture }) else { return nil }
        let path = last.relativePath as NSString
        return last.role == DeviceFileRole.artistPicture.rawValue
            ? (path.lastPathComponent as NSString).deletingPathExtension
            : (path.deletingLastPathComponent as NSString).lastPathComponent
    }

    private static func proven(by record: DeviceFileRecord) -> DeviceFirstTry? {
        switch record.kind {
        case .created, .replaced:
            switch DeviceFileRole(rawValue: record.role) {
            case .artistPicture, .artistFolderPicture: return .picture
            case .playlist: return .playlists
            default: return nil
            }
        case .deleted:
            return record.role == DeviceDeleteReason.sentAudio.rawValue ? .removal : nil
        default:
            return nil
        }
    }
}

/// The tries that found nothing to do because it is already right, until the
/// app quits. By device and disk, as `FirmwareTryOpened`.
public struct DeviceTriesFoundRight: Equatable, Sendable {
    private struct Device: Hashable, Sendable {
        let profileID: UUID
        let volumeUUID: String
    }

    private var tries: [Device: Set<DeviceFirstTry>] = [:]

    public init() {}

    /// Nothing for a disk with no ID.
    public mutating func add(_ first: DeviceFirstTry, profileID: UUID, volumeUUID: String?) {
        guard let volumeUUID else { return }
        tries[Device(profileID: profileID, volumeUUID: volumeUUID), default: []].insert(first)
    }

    public func tries(profileID: UUID, volumeUUID: String?) -> Set<DeviceFirstTry> {
        volumeUUID.flatMap { tries[Device(profileID: profileID, volumeUUID: $0)] } ?? []
    }
}

extension DevicePlaylistPlan {
    /// Nothing is to be written, and a kept list is on the device as it should be.
    public func isAlreadyRight(for kept: [KeptPlaylist]) -> Bool {
        let writesOne = operations.contains { if case .write = $0 { true } else { false } }
        let there = kept.filter { !notFound.contains($0) && !empty.contains($0) }
        // Which list a changed file is of is not known here.
        return refusal == nil && !writesOne && there.count > changedOnDevice.count
    }
}

extension ArtistPicturePlan {
    /// Nothing is to be sent, and the iPod shows a picture for an artist.
    public var isAlreadyRight: Bool { refusal == nil && operations.isEmpty && !alreadyHasPicture.isEmpty }
}

extension ExternalDeviceProfile {
    /// The owner says it works. `volumeUUID` is the disk that is connected
    /// now. false, and nothing changed, when it is not the one this device is
    /// saved with.
    public mutating func pass(_ first: DeviceFirstTry, on volumeUUID: String?) -> Bool {
        guard let volumeUUID, volumeUUID == self.volumeUUID else { return false }
        changePodBox { $0.passedChecks.insert(first.check) }
        return true
    }

    /// Check Again.
    public mutating func takeBack(_ first: DeviceFirstTry) {
        changePodBox { $0.passedChecks.remove(first.check) }
    }
}
