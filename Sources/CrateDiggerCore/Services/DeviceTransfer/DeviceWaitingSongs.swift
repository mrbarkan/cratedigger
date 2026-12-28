import Foundation

/// The converted songs that wait for a device, and what becomes of each. It
/// takes a look at their originals, so off the main actor.
public struct DeviceWaitingSongs: Equatable, Sendable {
    public let count: Int
    /// The next Sync makes these anew by itself, or sends the original on a
    /// device that takes songs as they are: the format or the song was changed.
    public let madeAnew: Int
    /// Sent as they are, though Convert Again would make them otherwise.
    public let changeable: Int
    /// Sent as they are, as the converted file is all there is.
    public let withoutOriginal: Int

    public init(count: Int, madeAnew: Int, changeable: Int, withoutOriginal: Int) {
        self.count = count
        self.madeAnew = madeAnew
        self.changeable = changeable
        self.withoutOriginal = withoutOriginal
    }

    /// `originalModifiedAt`: nil for a file that is not there.
    public static func look(at entries: [DeviceSyncQueueEntry], settings: ExternalDeviceTransferSettings,
                            originalModifiedAt: (URL) -> Date?) -> DeviceWaitingSongs {
        let preset = settings.conversionPreset
        var count = 0, madeAnew = 0, changeable = 0, withoutOriginal = 0
        for entry in entries where entry.isStaged {
            count += 1
            let original = entry.track.track.fileURL
            guard let modifiedAt = originalModifiedAt(original) else {
                withoutOriginal += 1
                continue
            }
            let wanted = preset.map { OutputFormat.extensionKeepingBooks($0.outputExtension, for: original) } ?? original.pathExtension
            let isInFormat = (entry.destinationRelativePath as NSString).pathExtension.lowercased() == wanted.lowercased()
            if !isInFormat || (preset != nil && modifiedAt != entry.sourceModifiedAt) {
                madeAnew += 1
            } else if preset == nil || entry.madeWith != preset?.recipe {
                changeable += 1
            }
        }
        return DeviceWaitingSongs(count: count, madeAnew: madeAnew, changeable: changeable, withoutOriginal: withoutOriginal)
    }
}

/// What Convert Again did, until something else happens to the queue.
public struct DeviceSongsMadeAnew: Equatable, Sendable {
    public let count: Int
    /// Their originals were not found.
    public let kept: Int

    public init(count: Int, kept: Int) {
        self.count = count
        self.kept = kept
    }
}
