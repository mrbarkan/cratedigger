import CrateDiggerCore
import Foundation

/// The jobs that keep a Sync from starting, as `LibraryViewModel` keeps them
/// (`isDeviceInUse` and the SYNC under way).
struct DeviceJobs {
    var syncing: (profileID: UUID, name: String)?
    var syncProgress: DeviceSyncProgressSnapshot?
    /// Its progress is that of a rip, a download and a send as well.
    var conversion = ConversionProgressSnapshot.idle
    /// What the running conversion really is.
    var conversionKind: BusyJobKind?
    var isTransferring = false
    var isClearingMacFiles = false
    var isAddingCovers = false
    var isWritingExtras = false
    var isReading = false

    /// As the bar of one device says it.
    func job(for profileID: UUID) -> DeviceJob? {
        if let syncing {
            return .sync(of: syncing.profileID == profileID ? nil : syncing.name, syncStage)
        }
        let progress = DeviceJob.Progress(done: conversion.jobsCompleted, total: conversion.jobsTotal)
        if conversion.isRunning {
            switch conversionKind {
            case .rip, .secureRead: return .rip
            case .download: return .download
            case .transfer: return .send(progress)
            default: return isTransferring ? .send(progress) : .convert(progress)
            }
        }
        if isTransferring { return .send(nil) }
        if isClearingMacFiles { return .clearingMacFiles }
        if isAddingCovers { return .addingCovers }
        if isWritingExtras { return .writingExtras }
        return isReading ? .reading : nil
    }

    private var syncStage: DeviceJob.SyncStage {
        // What is left of the last one says it is not running.
        guard let sync = syncProgress, sync.isRunning else { return .starting }
        guard sync.completed < sync.total else { return .ending }
        let progress = DeviceJob.Progress(done: sync.completed, total: sync.total)
        return sync.isRemoving ? .removing(progress) : .copying(progress)
    }
}
