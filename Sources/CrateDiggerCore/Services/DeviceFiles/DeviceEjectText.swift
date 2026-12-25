import Foundation

public enum DeviceEjectText {
    private static let busy = -47   // fBsyErr

    /// Why a disk was not ejected, and what to do about it.
    public static func problem(_ error: Error) -> String {
        let error = error as NSError
        if error.domain == NSOSStatusErrorDomain, error.code == busy {
            return "An app or a window on this Mac still uses it. Close what has its files open, then eject it again."
        }
        return "\(error.localizedDescription) Wait a moment, then eject it again."
    }
}
