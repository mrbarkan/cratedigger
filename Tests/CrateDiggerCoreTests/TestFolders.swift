import Foundation
import XCTest

/// Folders that go when the test that made them ends. XCTest keeps every test
/// case until the process ends, so the `deinit` of what a case holds never
/// runs: the fake iPods of a few hours of test runs filled a disk with 22 GB.
final class TestFolders: NSObject, XCTestObservation {
    private static let shared: TestFolders = {
        let folders = TestFolders()
        XCTestObservationCenter.shared.addTestObserver(folders)
        return folders
    }()

    private let lock = NSLock()
    private var folders: [URL] = []

    /// What a test case holds is made on the main thread, and XCTest takes an
    /// observer only there. What is made on another one goes by its `deinit`.
    static func removeAfterTest(_ folder: URL) {
        guard Thread.isMainThread else { return }
        shared.lock.withLock { shared.folders.append(folder) }
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        let done = lock.withLock {
            defer { folders = [] }
            return folders
        }
        for folder in done { try? FileManager.default.removeItem(at: folder) }
    }
}
