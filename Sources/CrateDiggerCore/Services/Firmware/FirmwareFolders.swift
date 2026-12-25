import Foundation

/// The one place that says where the app keeps the copies of firmwares, the
/// downloads and the notes of runs on this Mac.
///
/// The copies may be of builds that cannot be downloaded again, and the
/// installer tidies them. So a run with `CRATEDIGGER_CRATES_DIR` set, which
/// tests and tries things out, keeps all three inside that scratch folder and
/// never reaches the owner's.
public struct FirmwareFolders: Sendable {
    public let copies: FirmwareCopyStore
    public let packages: FirmwarePackageStore
    public let records: FirmwareRunRecordStore

    /// Those of this process.
    public static let current = FirmwareFolders(
        environment: ProcessInfo.processInfo.environment,
        applicationSupport: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])

    public init(environment: [String: String], applicationSupport: URL) {
        let scratch = environment["CRATEDIGGER_CRATES_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        let root = scratch.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? applicationSupport.appendingPathComponent("CrateDigger", isDirectory: true)
        copies = FirmwareCopyStore(root: root.appendingPathComponent("Firmware", isDirectory: true))
        packages = FirmwarePackageStore(root: root.appendingPathComponent("Firmware Downloads", isDirectory: true))
        records = FirmwareRunRecordStore(folder: root.appendingPathComponent("Firmware Runs", isDirectory: true))
    }
}
