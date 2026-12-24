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
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    public func release(for source: FirmwareSource, target: String) async throws -> FirmwareRelease {
        let path: String
        switch source.tag {
        case .fixed(let tag): path = "releases/tags/\(tag)"
        case .newest: path = "releases/latest"
        }
        guard let url = URL(string: "https://api.github.com/repos/\(source.repository)/\(path)") else {
            throw FirmwareFetchError.unreadable
        }
        var request = Self.request(url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (body, _) = try await answer(to: request, status: 200, cap: Self.answerCap, name: source.name)
        return try FirmwareRelease.parse(body, source: source, target: target)
    }

    public func archiveCRCs(of release: FirmwareRelease) async throws -> [String: UInt32] {
        let size = release.size
        guard size > 0, size <= FirmwareZip.maximumArchiveSize else { throw FirmwareFetchError.unreadable }
        var start = max(0, size - Self.tailLength)
        // The zip's list of files is at its end, and may start before the part read.
        while true {
            let tail = try await bytes(of: release, from: start)
            do {
                let crcs = FirmwareUpdateCheck.crcs(entries: try FirmwareZip.entries(tail: tail, archiveSize: size))
                guard crcs["rockbox.ipod"] != nil else { throw FirmwareFetchError.unreadable }
                return crcs
            } catch FirmwareZipError.directoryStartsAt(let earlier)
                        where earlier >= 0 && earlier < start && size - earlier <= Self.answerCap {
                start = earlier
            } catch is FirmwareZipError {
                throw FirmwareFetchError.unreadable
            }
        }
    }

    /// From `start` to the end of the file, and only if it is still that long.
    private func bytes(of release: FirmwareRelease, from start: Int) async throws -> Data {
        let url = release.assetURL
        guard url.scheme == "https", ["api.github.com", "github.com"].contains(url.host?.lowercased()) else {
            throw FirmwareFetchError.unreadable
        }
        // GitHub refuses "the last N bytes", so both ends are named.
        let range = "\(start)-\(release.size - 1)"
        var request = Self.request(url)
        request.setValue("bytes=\(range)", forHTTPHeaderField: "Range")
        let length = release.size - start
        let name = FirmwareCatalogue.source(id: release.sourceID)?.name ?? release.sourceID
        let (body, response) = try await answer(to: request, status: 206, cap: length, name: name)
        guard body.count == length,
              response.value(forHTTPHeaderField: "Content-Range") == "bytes \(range)/\(release.size)"
        else { throw FirmwareFetchError.unreadable }
        return body
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        request.setValue(ReleaseProviderSupport.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// The body of the answer with the wanted status, never more than `cap`
    /// bytes of it. `name` is the source's, for the message.
    private func answer(to request: URLRequest, status: Int, cap: Int,
                        name: String) async throws -> (Data, HTTPURLResponse) {
        do {
            let (stream, response) = try await session.bytes(for: request, delegate: GitHubRedirects())
            defer { stream.task.cancel() }
            guard let response = response as? HTTPURLResponse else { throw FirmwareFetchError.unreadable }
            switch response.statusCode {
            case status: break
            case 403, 429: throw FirmwareFetchError.limited
            case 404: throw FirmwareFetchError.noRelease(name)
            default: throw FirmwareFetchError.unreadable
            }
            var body: [UInt8] = []
            for try await byte in stream {
                guard body.count < cap else { throw FirmwareFetchError.unreadable }
                body.append(byte)
            }
            return (Data(body), response)
        } catch let error as FirmwareFetchError {
            throw error
        } catch let error as URLError where error.code == .notConnectedToInternet || error.code == .dataNotAllowed {
            throw FirmwareFetchError.offline
        } catch where ReleaseProviderSupport.isCancellation(error) {
            // Not a failed check: the caller stores nothing.
            throw CancellationError()
        } catch is URLError {
            throw FirmwareFetchError.unreachable
        } catch {
            throw FirmwareFetchError.unreadable
        }
    }
}

/// Follows a redirect only to GitHub over HTTPS. Refused, the redirect itself
/// is the answer, which is not one we accept.
private final class GitHubRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, url.scheme == "https", let host = url.host?.lowercased(),
              host == "api.github.com" || host == "github.com" || host.hasSuffix(".githubusercontent.com")
        else { return nil }
        return request
    }
}
