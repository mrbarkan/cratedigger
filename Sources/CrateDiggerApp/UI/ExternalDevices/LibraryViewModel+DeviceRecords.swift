import CrateDiggerCore
import Foundation

@MainActor
extension LibraryViewModel {
    /// One at a time, in the order the files moved.
    private static let journalMoves = DispatchQueue(label: "CrateDigger.journalMoves", qos: .utility)

    /// Files that moved keep their place in what the app remembers of the
    /// owner's devices: which library track each file it sent is a copy of
    /// (every device's journal) and what the ticks have covered, both off the
    /// main actor since each may have to be read first, and which track each
    /// imported play counted for (so Undo Last Import finds it). Writes
    /// nothing to a device.
    func repointDeviceRecords(_ moves: [String: String]) {
        Self.journalMoves.async {
            DeviceWriteJournal.repointLibraryPaths(moves)
            DeviceKeepMemoryStore().repoint(moves)
        }

        var ledger = DevicePlayLedger(indexDirectory: cratesDirectoryURL)
        guard ledger.repoint(moves) else { return }
        do {
            try ledger.save()
        } catch {
            AppLog.library.error("The imported plays could not follow moved files: \(error.localizedDescription, privacy: .public)")
        }
    }
}
