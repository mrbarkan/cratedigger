import CrateDiggerCore
import Foundation

extension OutputFormat {
    var appDisplayName: String {
        switch self {
        case .mp3:  return "MP3"
        case .aac:  return "AAC (M4A)"
        case .alac: return "ALAC (M4A)"
        case .flac: return "FLAC"
        case .wav:  return "WAV"
        case .aiff: return "AIFF"
        case .ogg:  return "Ogg Vorbis"
        case .opus: return "Opus"
        }
    }
}
