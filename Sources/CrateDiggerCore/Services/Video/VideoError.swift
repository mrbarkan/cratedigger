import Foundation

/// What can go wrong between picking a video and it standing on the shelf,
/// said so the owner knows what to do about it.
public enum VideoError: Error, Equatable, LocalizedError {
    case unreadable
    case noPicture
    case copyProtected
    case tooLong
    /// `needed` and `available` in bytes; nil when it was found out while writing.
    case noSpaceOnMac(needed: Int64?, available: Int64?)
    case noSpaceAtDestination(needed: Int64?, available: Int64?)
    case tooLarge
    case missingDetail(String)
    case cannotDrawSubtitles
    /// The finished file broke a rule of the player's.
    case failedCheck(String)
    case stoppedEarly
    case conversionFailed(String)
    case folderIsOnIPod

    public var errorDescription: String? {
        switch self {
        case .unreadable:
            return "This file could not be read as a video. It may be damaged or still downloading."
        case .noPicture:
            return "This file has no picture in it. Add it to the library as music instead."
        case .copyProtected:
            return "This video is copy-protected, so it can't be converted. Protected purchases and rentals only play in Apple's TV app."
        case .tooLong:
            return "This video is longer than the iPod can play in one file, about five hours. Split it into parts and add those."
        case let .noSpaceOnMac(needed, available):
            return "There is not enough room on this Mac to convert this video\(Self.room(needed, available)). Free up some space and try again."
        case let .noSpaceAtDestination(needed, available):
            return "There is not enough room for this video where it is going\(Self.room(needed, available)). Free up some space or choose Small."
        case .tooLarge:
            return "The finished video would be larger than 4 GB, which an iPod's disk can't hold. Choose Small or split the video into parts."
        case .missingDetail(let detail):
            return "Fill in \(detail) so the video gets a place on the iPod."
        case .cannotDrawSubtitles:
            return "This FFmpeg can't draw these subtitles. Turn subtitles off, or use the FFmpeg that comes with CrateDigger."
        case .failedCheck(let reason):
            return "The converted video would not play on the iPod, so it was not sent. \(reason)."
        case .stoppedEarly:
            return "The converted video came out much shorter than the original, so it was not sent. The original may be damaged; check that it plays to the end."
        case .conversionFailed(let reason):
            return reason.isEmpty ? "FFmpeg could not convert this video." : "FFmpeg could not convert this video: \(reason)"
        case .folderIsOnIPod:
            return "That folder is on an iPod. Use Send Videos on the iPod instead, or choose a folder on this Mac."
        }
    }

    private static func room(_ needed: Int64?, _ available: Int64?) -> String {
        guard let needed, let available else { return "" }
        let size = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        return ": it needs about \(size(needed)) and \(size(max(0, available))) is free"
    }
}
