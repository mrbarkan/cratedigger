import CryptoKit
import Foundation

/// What CrateDigger notes inside a firmware folder it built
/// (`cratedigger.json`). The disk decides, not the Mac's memory.
public struct FirmwareReceipt: Codable, Equatable, Sendable {
    /// One file the packages brought.
    public struct File: Codable, Equatable, Sendable {
        public let path: String
        public let size: Int
        public let sha256: String

        public init(path: String, size: Int, sha256: String) {
            self.path = path
            self.size = size
            self.sha256 = sha256
        }
    }

    public static let fileName = "cratedigger.json"
    private static let receiptCap = 4 * 1024 * 1024
    private static let imageCap = 32 * 1024 * 1024

    public let installID: UUID
    public let sourceID, build: String
    public let packageSHA256: String?
    /// Of the `rockbox.ipod` this receipt was written beside.
    public let imageSHA256: String
    public let builtFrom: UUID?
    public let builtFromImageSHA256: String?
    public let files: [File]

    public init(installID: UUID, sourceID: String, build: String, packageSHA256: String?, imageSHA256: String,
                builtFrom: UUID?, builtFromImageSHA256: String?, files: [File]) {
        self.installID = installID
        self.sourceID = sourceID
        self.build = build
        self.packageSHA256 = packageSHA256
        self.imageSHA256 = imageSHA256
        self.builtFrom = builtFrom
        self.builtFromImageSHA256 = builtFromImageSHA256
        self.files = files
    }

    /// nil unless the folder has a receipt and `imageSHA256` is that of the
    /// `rockbox.ipod` beside it, so a firmware laid over it by hand is not
    /// taken for ours.
    public static func read(inFolder folder: URL) -> FirmwareReceipt? {
        func read(_ name: String, cap: Int) -> Data? {
            DeviceFirmwareProbe.readCapped(folder.appendingPathComponent(name), cap: cap, fileManager: .default)
        }
        guard let data = read(fileName, cap: receiptCap),
              let receipt = try? JSONDecoder().decode(FirmwareReceipt.self, from: data),
              let image = read("rockbox.ipod", cap: imageCap),
              SHA256.hash(data: image).hexString == receipt.imageSHA256.lowercased()
        else { return nil }
        return receipt
    }
}
