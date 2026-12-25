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
        let answer = try GitHubRelease(json, name: source.name)
        let wanted = source.assetNames[target] ?? []
        guard let named = wanted.lazy.compactMap({ name in answer.assets.first { $0.name == name } }).first else {
            throw FirmwareFetchError.noAsset(source.name)
        }
        guard let asset = named.asset else { throw FirmwareFetchError.unreadable }
        return FirmwareRelease(
            sourceID: source.id,
            title: answer.name.flatMap { $0.isEmpty ? nil : $0 } ?? answer.tag_name,
            tag: answer.tag_name,
            notes: (answer.body ?? "").replacingOccurrences(of: "\r\n", with: "\n"),
            assetName: asset.name, assetURL: asset.url, size: asset.size, sha256: asset.sha256,
            fileDate: asset.fileDate)
    }
}

/// One file of a release, as GitHub lists it.
public struct FirmwareAsset: Codable, Equatable, Sendable {
    public let name: String
    public let url: URL
    public let size: Int
    public let sha256: String?
    /// When the file was published.
    public let fileDate: Date

    public init(name: String, url: URL, size: Int, sha256: String?, fileDate: Date) {
        self.name = name
        self.url = url
        self.size = size
        self.sha256 = sha256
        self.fileDate = fileDate
    }

    /// One `<theme>.zip` for each theme of a theme repository's release.
    /// `all-themes.zip` is the same themes over again.
    static func themes(in json: Data, repository: String) throws -> [FirmwareAsset] {
        try GitHubRelease(json, name: repository).assets.compactMap(\.asset).filter { asset in
            let name = asset.name.lowercased()
            return name.hasSuffix(".zip") && name != "all-themes.zip"
        }
    }
}

/// The parts of GitHub's answer about a release that are read.
private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let size: Int
        let digest: String?
        let updated_at: String
        let browser_download_url: String

        /// nil when its date or its address cannot be used.
        var asset: FirmwareAsset? {
            guard let date = ISO8601DateFormatter().date(from: updated_at),
                  let url = URL(string: browser_download_url), url.scheme == "https"
            else { return nil }
            let sha256 = digest.flatMap { $0.hasPrefix("sha256:") ? $0.dropFirst(7).lowercased() : nil }
            return FirmwareAsset(name: name, url: url, size: size, sha256: sha256, fileDate: date)
        }
    }

    let tag_name: String
    let name: String?
    let body: String?
    let draft: Bool?
    let assets: [Asset]

    /// `name` says whose release it is, for the message.
    init(_ json: Data, name: String) throws {
        guard let answer = try? JSONDecoder().decode(Self.self, from: json) else {
            throw FirmwareFetchError.unreadable
        }
        guard answer.draft != true else { throw FirmwareFetchError.noRelease(name) }
        self = answer
    }
}
