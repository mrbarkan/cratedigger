import CryptoKit
import Foundation

/// What CrateDigger notes inside a firmware folder it built
/// (`cratedigger.json`). The disk decides, not the Mac's memory.
public struct FirmwareReceipt: Codable, Equatable, Sendable {
    /// One file the packages brought. For a copy put back of a build whose
    /// package is not known, `rockbox.ipod` and the decoders.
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
    /// nil when CrateDigger does not know the build: a copy put back of one, or
    /// a zip the owner picked.
    public let sourceID, build: String?
    /// nil when the package is not known.
    public let packageSHA256: String?
    /// Of the `rockbox.ipod` this receipt was written beside.
    public let imageSHA256: String
    /// The install this one took the place of, which Go Back returns to: its
    /// receipt's ID or, when that had none, the hash of its `rockbox.ipod`. nil
    /// for one that was added beside the live one.
    public let builtFrom: UUID?
    public let builtFromImageSHA256: String?
    public let files: [File]

    public init(installID: UUID, sourceID: String?, build: String?, packageSHA256: String?, imageSHA256: String,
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
        read(inFolder: folder) {
            let image = folder.appendingPathComponent("rockbox.ipod")
            return DeviceFirmwareProbe.readCapped(image, cap: imageCap, fileManager: .default)
                .map { SHA256.hash(data: $0).hexString }
        }
    }

    /// For a caller that hashes the image anyway. Asked only when there is a
    /// receipt to compare it with.
    static func read(inFolder folder: URL, imageSHA256: () -> String?) -> FirmwareReceipt? {
        guard let data = DeviceFirmwareProbe.readCapped(folder.appendingPathComponent(fileName),
                                                        cap: receiptCap, fileManager: .default),
              let receipt = try? JSONDecoder().decode(FirmwareReceipt.self, from: data),
              imageSHA256() == receipt.imageSHA256.lowercased()
        else { return nil }
        return receipt
    }
}
