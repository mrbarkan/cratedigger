import Foundation

public enum FirmwareDownloadError: Error, Equatable, LocalizedError {
    case damaged
    /// Whose file it is.
    case noDigest(String)
    /// The bytes still missing.
    case noRoomOnMac(Int64)

    public var errorDescription: String? {
        switch self {
        case .damaged:
            return "The download is damaged or was replaced. Try again."
        case .noDigest(let name):
            return "\(name) published no checksum for this file, so CrateDigger cannot prove the download."
        case .noRoomOnMac(let bytes):
            let missing = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            return "This Mac needs \(missing) more for the download. Free some space and try again."
        }
    }
}

public protocol FirmwareDownloading: Sendable {
    /// The release's zip, proven by its published SHA-256. On a mismatch the
    /// release is read once more, then refused.
    func package(for source: FirmwareSource, target: String, release: FirmwareRelease, into folder: URL,
                 progress: @escaping @Sendable (Int64, Int64) -> Void) async throws
        -> (file: URL, release: FirmwareRelease)
    /// The `<theme>.zip` files of a theme repository, without `all-themes.zip`.
    func themes(repository: String) async throws -> [FirmwareAsset]
    func theme(_ asset: FirmwareAsset, into folder: URL,
               progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL
}

/// How far the files of one update have come, all of them together. A theme
/// that came after the bar was full looked like a run that hangs.
public struct FirmwareDownloadProgress: Sendable {
    private let sizes: [Int64]

    /// In the order they are downloaded.
    public init(sizes: [Int]) {
        self.sizes = sizes.map(Int64.init)
    }

    /// `received` of the file at `index`; those before it are done with.
    public func fraction(file index: Int, received: Int64) -> Double? {
        let total = sizes.reduce(0, +)
        guard total > 0, sizes.indices.contains(index) else { return nil }
        return Double(sizes[..<index].reduce(0, +) + min(received, sizes[index])) / Double(total)
    }
}

/// Brings a package or a theme from GitHub to a folder on the Mac, and hands
/// over only a file whose SHA-256 is the published one. The file is named
/// `<sha256>.zip`, so one that is there already is not downloaded again. A
/// request carries nothing about the owner or the iPod.
public struct GitHubFirmwareDownloader: FirmwareDownloading {
    private let configuration: URLSessionConfiguration
    private let fetcher: GitHubFirmwareFetcher
    private let maximumSize: Int
    private let freeSpace: @Sendable (URL) -> Int64?

    public init(configuration: URLSessionConfiguration? = nil) {
        self.init(configuration: configuration, maximumSize: FirmwareZip.maximumArchiveSize,
                  freeSpace: { $0.volumeFreeBytesNearby })
    }

    init(configuration: URLSessionConfiguration?, maximumSize: Int,
         freeSpace: @escaping @Sendable (URL) -> Int64?) {
        self.configuration = configuration ?? GitHubRules.configuration()
        fetcher = GitHubFirmwareFetcher(session: URLSession(configuration: self.configuration))
        self.maximumSize = maximumSize
        self.freeSpace = freeSpace
    }

    public func package(for source: FirmwareSource, target: String, release: FirmwareRelease, into folder: URL,
                        progress: @escaping @Sendable (Int64, Int64) -> Void) async throws
        -> (file: URL, release: FirmwareRelease) {
        func download(_ release: FirmwareRelease) async throws -> (file: URL, release: FirmwareRelease) {
            let file = try await file(at: release.assetURL, size: release.size, sha256: release.sha256,
                                      name: source.name, into: folder, progress: progress)
            return (file, release)
        }
        do {
            return try await download(release)
        } catch FirmwareDownloadError.damaged {
            // PodBox replaces its release in place, so the one read before may be gone.
            return try await download(try await fetcher.release(for: source, target: target))
        }
    }

    public func themes(repository: String) async throws -> [FirmwareAsset] {
        try await fetcher.themes(repository: repository)
    }

    public func theme(_ asset: FirmwareAsset, into folder: URL,
                      progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        try await file(at: asset.url, size: asset.size, sha256: asset.sha256, name: asset.name, into: folder,
                       progress: progress)
    }

    /// The proven file in `folder`. It is downloaded as `….part` and gets its
    /// name only when its hash is right; whatever else happens, no part stays.
    private func file(at url: URL, size: Int, sha256 published: String?, name: String, into folder: URL,
                      progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        // The hash becomes the file's name, so it has to be one.
        guard let sha256 = published?.lowercased(), sha256.count == 64, sha256.allSatisfy(\.isHexDigit) else {
            throw FirmwareDownloadError.noDigest(name)
        }
        let file = folder.appendingPathComponent(sha256 + ".zip")
        if (try? DeviceFileIO.sha256(of: file)) == sha256 {
            progress(Int64(size), Int64(size))
            return file
        }
        guard size <= maximumSize else { throw FirmwareZipError.tooLarge }
        guard size > 0, GitHubRules.isGitHub(url) else { throw FirmwareFetchError.unreadable }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let free = freeSpace(folder), free < size {
            throw FirmwareDownloadError.noRoomOnMac(Int64(size) - free)
        }

        let part = file.appendingPathExtension("part")
        discard(file)
        discard(part)
        defer { discard(part) }
        let download = Download(to: part, size: size, maximumSize: maximumSize, name: name, progress: progress)
        try await download.run(GitHubRules.request(url, timeout: 30), configuration: configuration)
        guard try DeviceFileIO.sha256(of: part) == sha256 else { throw FirmwareDownloadError.damaged }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: part, to: file)
        return file
    }

    /// Removes a download of ours that is not proven, if it is there.
    private func discard(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
    }
}

/// One download task into one file. URLSession reports on a serial queue of
/// its own, the only one to touch `tooLarge` and `saved`; the lock is for the
/// two ends meeting, since a cancelled task can finish before anyone waits.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let size: Int
    private let maximumSize: Int
    private let name: String
    private let progress: @Sendable (Int64, Int64) -> Void

    private var tooLarge = false
    private var saved: Result<Void, Error> = .failure(FirmwareFetchError.unreadable)

    private let lock = NSLock()
    private var waiting: CheckedContinuation<Void, Error>?
    private var finished: Result<Void, Error>?

    init(to destination: URL, size: Int, maximumSize: Int, name: String,
         progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.destination = destination
        self.size = size
        self.maximumSize = maximumSize
        self.name = name
        self.progress = progress
    }

    func run(_ request: URLRequest, configuration: URLSessionConfiguration) async throws {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    if let finished {
                        continuation.resume(with: finished)
                    } else {
                        waiting = continuation
                        task.resume()
                    }
                }
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(GitHubRules.redirect(request))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        // Stopped as soon as it shows, not after the disk has taken it all.
        if max(totalBytesWritten, totalBytesExpectedToWrite) > maximumSize {
            tooLarge = true
            downloadTask.cancel()
        } else {
            progress(totalBytesWritten, Int64(size))
        }
    }

    /// The system removes its file when this returns, so it is moved here.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        saved = Result {
            guard let response = downloadTask.response as? HTTPURLResponse else {
                throw FirmwareFetchError.unreadable
            }
            guard response.statusCode == 200 else {
                throw GitHubRules.refusal(status: response.statusCode, name: name)
            }
            let bytes = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard max(Int64(bytes), response.expectedContentLength) <= maximumSize else {
                throw FirmwareZipError.tooLarge
            }
            try FileManager.default.moveItem(at: location, to: destination)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Result<Void, Error>
        if tooLarge {
            result = .failure(FirmwareZipError.tooLarge)
        } else if let error = error ?? saved.failure {
            result = .failure(explain(error))
        } else {
            result = .success(())
        }
        lock.withLock {
            finished = result
            waiting?.resume(with: result)
            waiting = nil
        }
    }

    private func explain(_ error: Error) -> Error {
        // A full disk shows as either: the session's own write, or the move.
        if (error as? URLError)?.code == .cannotWriteToFile || (error as? CocoaError)?.code == .fileWriteOutOfSpace {
            return FirmwareDownloadError.noRoomOnMac(Int64(size))
        }
        // The Mac's file errors already say what went wrong; the line's do not.
        return error is URLError ? GitHubRules.failure(error) : error
    }
}

private extension Result {
    var failure: Failure? {
        guard case .failure(let error) = self else { return nil }
        return error
    }
}
