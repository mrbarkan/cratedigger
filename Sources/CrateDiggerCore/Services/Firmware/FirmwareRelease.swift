import Foundation

/// Why the newest release could not be read. Never an answer about the iPod.
public enum FirmwareFetchError: Error, Equatable, LocalizedError {
    case limited
    case offline
    /// No answer came: no way out of the network, a time-out, a lost connection.
    case unreachable
    /// The source's name.
    case noRelease(String)
    /// The source's name.
    case noAsset(String)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .limited: return "GitHub is limiting requests from this network. Try again in an hour."
        case .offline: return "This Mac is offline."
        case .unreachable:
            return "CrateDigger could not reach GitHub. Check the internet connection and try again."
        case .noRelease(let name): return "\(name) has no release to read right now. Try again later."
        case .noAsset(let name): return "\(name)'s newest release has nothing for this iPod model."
        case .unreadable: return "GitHub gave an answer CrateDigger could not read. Try again later."
        }
    }
}

/// A source's newest release, and its one file for this iPod model.
public struct FirmwareRelease: Codable, Equatable, Sendable {
    public let sourceID, title, tag: String
    /// Other people's text: shown as plain text, never as a link.
    public let notes: String
    public let assetName: String
    public let assetURL: URL
    public let size: Int
    public let sha256: String?
    /// When the file was published. The release itself may be much older.
    public let fileDate: Date

    public static func parse(_ json: Data, source: FirmwareSource, target: String) throws -> FirmwareRelease {
        struct Answer: Decodable {
            struct Asset: Decodable {
                let name: String
                let size: Int
                let digest: String?
                let updated_at: String
                let browser_download_url: String
            }
            let tag_name: String
            let name: String?
            let body: String?
            let draft: Bool?
            let assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json) else {
            throw FirmwareFetchError.unreadable
        }
        guard answer.draft != true else { throw FirmwareFetchError.noRelease(source.name) }
        let wanted = source.assetNames[target] ?? []
        guard let asset = wanted.lazy.compactMap({ name in answer.assets.first { $0.name == name } }).first else {
            throw FirmwareFetchError.noAsset(source.name)
        }
        guard let date = ISO8601DateFormatter().date(from: asset.updated_at),
              let url = URL(string: asset.browser_download_url), url.scheme == "https"
        else { throw FirmwareFetchError.unreadable }
        let digest = asset.digest.flatMap { $0.hasPrefix("sha256:") ? $0.dropFirst(7).lowercased() : nil }
        return FirmwareRelease(
            sourceID: source.id,
            title: answer.name.flatMap { $0.isEmpty ? nil : $0 } ?? answer.tag_name,
            tag: answer.tag_name,
            notes: (answer.body ?? "").replacingOccurrences(of: "\r\n", with: "\n"),
            assetName: asset.name, assetURL: url, size: asset.size, sha256: digest, fileDate: date)
    }
}
