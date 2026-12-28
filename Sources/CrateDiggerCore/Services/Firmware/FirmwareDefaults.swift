import Foundation

/// A setting whose built-in default a source changed. PodBox saves only what
/// differs from its defaults, so an owner who never touched it would find the
/// iPod behaving differently after an update.
public struct ChangedDefault: Equatable, Sendable {
    /// As `config.cfg` names it.
    public let setting, oldValue: String
    /// The day the default changed, "2026-12-01": a build from before it has
    /// the old one.
    public let before: String
    /// What changes for the owner who takes the new default.
    public let sentence: String
}

/// The changed defaults each source is known to have, and how they are written
/// into a settings file.
public enum FirmwareDefaults {
    /// Read from PodBox's source history, its whole settings table compared from
    /// 14 Nov to 25 Dec 2026, for the iPod Video. Other models have old values
    /// of their own: the volume of a Classic went to +12 dB. The list is ours to
    /// keep. New looks that come with a theme are not in it.
    static let podBox = [
        ChangedDefault(setting: "volume limit", oldValue: "6", before: "2026-12-01",
                       sentence: "The volume now stops at 0 dB instead of +6 dB."),
        ChangedDefault(setting: "volume adjustment mode", oldValue: "direct", before: "2026-12-01",
                       sentence: "The volume now moves in Perceptual steps instead of Direct ones."),
        ChangedDefault(setting: "dock and car sound", oldValue: "same", before: "2026-11-29",
                       sentence: "A dock or a car now gets the music without your EQ."),
        ChangedDefault(setting: "idle poweroff", oldValue: "10", before: "2026-12-02",
                       sentence: "Left alone, it now goes to sleep after 5 minutes. Before, it switched off after 10."),
    ]

    /// `config` with a line added at the end for each of `defaults` that it
    /// does not name, so that the player keeps behaving as it did. A line that
    /// is there is never changed, and what was there stays byte for byte.
    static func adding(_ defaults: [ChangedDefault], to config: Data) -> (config: Data, added: [ChangedDefault]) {
        let named = Set(DeviceFirmwareProbe.configLines(String(decoding: config, as: UTF8.self)).map(\.name))
        let missing = defaults.filter { !named.contains($0.setting) }
        guard !missing.isEmpty else { return (config, []) }
        let newline = config.range(of: Data("\r\n".utf8)) == nil ? "\n" : "\r\n"
        var result = config
        if let last = config.last, last != UInt8(ascii: "\n") { result.append(Data(newline.utf8)) }
        for change in missing {
            result.append(Data("\(change.setting): \(change.oldValue)\(newline)".utf8))
        }
        return (result, missing)
    }
}
