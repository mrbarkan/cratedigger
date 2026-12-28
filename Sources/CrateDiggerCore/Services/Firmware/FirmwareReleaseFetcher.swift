import Foundation

public protocol FirmwareReleaseFetching: Sendable {
    func release(for source: FirmwareSource, target: String) async throws -> FirmwareRelease
    /// CRC-32 of the release zip's firmware and decoders, without downloading it.
    func archiveCRCs(of release: FirmwareRelease) async throws -> [String: UInt32]
}

/// Asks GitHub. A request carries nothing about the owner, the iPod or the
/// library: a public address, a generic client name and, for the CRCs, a range.
public struct GitHubFirmwareFetcher: FirmwareReleaseFetching {
    private static let answerCap = 2 * 1024 * 1024
    private static let tailLength = 64 * 1024

    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? URLSession(configuration: GitHubRules.configuration())
    }

    public func release(for source: FirmwareSource, target: String) async throws -> FirmwareRelease {
        let path: String
        switch source.tag {
        case .fixed(let tag): path = "releases/tags/\(tag)"
        case .newest: path = "releases/latest"
        }
        let body = try await releaseAnswer(source.repository, path, name: source.name)
        return try FirmwareRelease.parse(body, source: source, target: target)
    }

    /// The theme zips of a theme repository's `latest` release.
    public func themes(repository: String) async throws -> [FirmwareAsset] {
        let body = try await releaseAnswer(repository, "releases/tags/latest", name: repository)
        return try FirmwareAsset.themes(in: body, repository: repository)
    }

    public func archiveCRCs(of release: FirmwareRelease) async throws -> [String: UInt32] {
        FirmwareUpdateCheck.crcs(entries: try await archiveEntries(of: release))
    }

    /// The files a release lays into the firmware folder, by their paths in it,
    /// without downloading it.
    public func archiveFiles(of release: FirmwareRelease) async throws -> [String] {
        let folder = ".rockbox/"
        return try await archiveEntries(of: release).filter { !$0.isFolder && $0.path.hasPrefix(folder) }
            .map { String($0.path.dropFirst(folder.count)) }
    }

    /// The zip's own list, read from its end.
    private func archiveEntries(of release: FirmwareRelease) async throws -> [FirmwareZip.Entry] {
        let size = release.size
        guard size > 0, size <= FirmwareZip.maximumArchiveSize else { throw FirmwareFetchError.unreadable }
        var start = max(0, size - Self.tailLength)
        // The zip's list of files is at its end, and may start before the part read.
        while true {
            let tail = try await bytes(of: release, from: start)
            do {
                let entries = try FirmwareZip.entries(tail: tail, archiveSize: size)
                guard FirmwareUpdateCheck.crcs(entries: entries)["rockbox.ipod"] != nil else {
                    throw FirmwareFetchError.unreadable
                }
                return entries
            } catch FirmwareZipError.directoryStartsAt(let earlier)
                        where earlier >= 0 && earlier < start && size - earlier <= Self.answerCap {
                start = earlier
            } catch is FirmwareZipError {
                throw FirmwareFetchError.unreadable
            }
        }
    }

    private func releaseAnswer(_ repository: String, _ path: String, name: String) async throws -> Data {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/\(path)") else {
            throw FirmwareFetchError.unreadable
        }
        var request = GitHubRules.request(url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return try await answer(to: request, status: 200, cap: Self.answerCap, name: name).0
    }

    /// From `start` to the end of the file, and only if it is still that long.
    private func bytes(of release: FirmwareRelease, from start: Int) async throws -> Data {
        let url = release.assetURL
        guard GitHubRules.isGitHub(url) else { throw FirmwareFetchError.unreadable }
        // GitHub refuses "the last N bytes", so both ends are named.
        let range = "\(start)-\(release.size - 1)"
        var request = GitHubRules.request(url)
        request.setValue("bytes=\(range)", forHTTPHeaderField: "Range")
        let length = release.size - start
        let name = FirmwareCatalogue.source(id: release.sourceID)?.name ?? release.sourceID
        let (body, response) = try await answer(to: request, status: 206, cap: length, name: name)
        guard body.count == length,
              response.value(forHTTPHeaderField: "Content-Range") == "bytes \(range)/\(release.size)"
        else { throw FirmwareFetchError.unreadable }
        return body
    }

    /// The body of the answer with the wanted status, never more than `cap`
    /// bytes of it. `name` is the source's, for the message.
    private func answer(to request: URLRequest, status: Int, cap: Int,
                        name: String) async throws -> (Data, HTTPURLResponse) {
        do {
            let (stream, response) = try await session.bytes(for: request, delegate: GitHubRedirects())
            defer { stream.task.cancel() }
            guard let response = response as? HTTPURLResponse else { throw FirmwareFetchError.unreadable }
            guard response.statusCode == status else {
                throw GitHubRules.refusal(status: response.statusCode, name: name)
            }
            var body: [UInt8] = []
            for try await byte in stream {
                guard body.count < cap else { throw FirmwareFetchError.unreadable }
                body.append(byte)
            }
            return (Data(body), response)
        } catch let error as FirmwareFetchError {
            throw error
        } catch {
            throw GitHubRules.failure(error)
        }
    }
}

/// What every request to GitHub keeps to, a download's included.
enum GitHubRules {
    /// A session that keeps nothing and does not wait for a network.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        return configuration
    }

    /// `timeout` is how long the line may be silent, not how long it may take.
    static func request(_ url: URL, timeout: TimeInterval = 15) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        request.setValue(ReleaseProviderSupport.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// An address the app may ask for: GitHub's own, over HTTPS. The address
    /// of a file comes from an answer, so it is checked like anyone's.
    static func isGitHub(_ url: URL) -> Bool {
        url.scheme == "https" && ["api.github.com", "github.com"].contains(url.host?.lowercased())
    }

    /// A redirect may also lead to GitHub's file hosts. Refused (nil), the
    /// redirect itself is the answer, which is not one we accept.
    static func redirect(_ request: URLRequest) -> URLRequest? {
        guard let url = request.url, isGitHub(url)
                || (url.scheme == "https" && url.host?.lowercased().hasSuffix(".githubusercontent.com") == true)
        else { return nil }
        return request
    }

    /// Why an answer with the wrong status is not one.
    static func refusal(status: Int, name: String) -> FirmwareFetchError {
        switch status {
        case 403, 429: return .limited
        case 404: return .noRelease(name)
        default: return .unreadable
        }
    }

    /// The session's own errors in the app's words.
    static func failure(_ error: Error) -> Error {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .dataNotAllowed: return FirmwareFetchError.offline
        // Not a failed check: the caller stores nothing.
        case _ where ReleaseProviderSupport.isCancellation(error): return CancellationError()
        case .some: return FirmwareFetchError.unreachable
        case nil: return FirmwareFetchError.unreadable
        }
    }
}

private final class GitHubRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        GitHubRules.redirect(request)
    }
}
