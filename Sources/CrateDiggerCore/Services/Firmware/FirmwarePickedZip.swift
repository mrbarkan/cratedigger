import CryptoKit
import Foundation

/// A firmware zip the owner picked, which passed every check but the one with a
/// published SHA-256: nobody vouches for who made it.
public struct FirmwarePickedZip: Equatable, Sendable {
    public let file: URL
    public let size: Int
    /// Of the whole file.
    public let sha256: String
    public let zip: FirmwareZip
    public let package: FirmwarePackage

    /// `target` is the iPod's model as `rockbox-info.txt` names it. Reads the
    /// whole file, so not on the main thread.
    public init(contentsOf file: URL, target: String) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        self.file = file
        size = data.count
        zip = try FirmwareZip(data: data)
        package = try FirmwarePackage(zip: zip, target: target)
        sha256 = SHA256.hash(data: data).hexString
    }

    /// The same file once more, when the run begins: the owner said yes to what
    /// was in it then.
    public func readAgain(target: String) throws -> FirmwarePickedZip {
        let again = try FirmwarePickedZip(contentsOf: file, target: target)
        guard again == self else { throw Changed(name: file.lastPathComponent) }
        return again
    }

    public static func == (one: Self, other: Self) -> Bool { one.file == other.file && one.sha256 == other.sha256 }

    private struct Changed: LocalizedError {
        let name: String
        var errorDescription: String? { "\(name) changed since you chose it. Choose it again." }
    }
}
