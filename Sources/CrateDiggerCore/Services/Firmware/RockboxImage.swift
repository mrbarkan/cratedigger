import Foundation

/// The `rockbox.ipod` file: a sum, the model's four letters, then the code.
public enum RockboxImage {
    /// "ipodvideo" is ("ipvd", 5), "ipod6g" is ("ip6g", 71). nil: a model we do not know.
    public static func model(forTarget target: String) -> (letters: String, number: UInt32)? {
        switch target {
        case "ipodvideo": return ("ipvd", 5)
        case "ipod6g": return ("ip6g", 71)
        default: return nil
        }
    }

    /// The image is for `target` and whole: its first four bytes, big-endian,
    /// are the model number plus every byte of the code. The bootloader checks
    /// the same sum.
    public static func isIntact(_ data: Data, target: String) -> Bool {
        guard let model = model(forTarget: target), data.count >= 8,
              data.dropFirst(4).prefix(4).elementsEqual(model.letters.utf8)
        else { return false }
        let stored = data.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return stored == data.dropFirst(8).reduce(model.number) { $0 &+ UInt32($1) }
    }
}

/// The header of a `.codec` file: a decoder, or an encoder of a build that can
/// record. Those of two different builds differ here, and the player cannot
/// run one built for another load address.
public struct RockboxCodecHeader: Hashable, Sendable {
    public let target: UInt16, apiVersion: UInt16, loadAddress: UInt32

    public init?(_ data: Data) {
        let bytes = [UInt8](data.prefix(12))
        // The magic, stored little-endian: "RCOD" for a decoder, "RENC" for an encoder.
        guard bytes.count == 12, ["DOCR", "CNER"].contains(where: { bytes[0..<4].elementsEqual($0.utf8) })
        else { return nil }
        target = UInt16(bytes[4]) | UInt16(bytes[5]) << 8
        apiVersion = UInt16(bytes[6]) | UInt16(bytes[7]) << 8
        loadAddress = bytes[8..<12].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }
}
