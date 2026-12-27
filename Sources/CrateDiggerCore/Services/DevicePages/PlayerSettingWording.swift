import Foundation

/// How a value from the settings file reads on the page. One that is not known
/// stays as it is written: the file can be from any build, or edited by hand.
enum PlayerSettingWording: Equatable, Sendable {
    case choice([String: String])
    /// The iPod Classic writes its bass and treble in tenths.
    case decibels(tenthsOnClassic: Bool)
    case balance, brightness
    /// Seconds. `off` is never on, `on` is always on.
    case light
    /// 0 for never.
    case minutes
    case file(ending: String, none: String)
    case language
    case folder
    /// Between colons.
    case folders
    case text

    static let onOff = PlayerSettingWording.choice(["off": "Off", "on": "On"])

    private static let longest = 60
    /// The players PodBox is built for. All write whole decibels, but for the
    /// Classic's bass and treble.
    private static let decibelTargets: Set = ["ipodvideo", "ipod6g", "ipod4g", "ipodcolor", "ipodmini1g", "erosqnative"]

    /// `value`: as `clean` leaves it.
    func words(for value: String, target: String?, noun: String) -> String {
        let words = inFull(value, target: target, noun: noun)
        return words.count > Self.longest ? words.prefix(Self.longest - 1) + "…" : words
    }

    /// Without what cannot be seen, or would turn the text around.
    static func clean(_ raw: String) -> String {
        let seen = raw.unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: return false
            default: return true
            }
        }
        return String(String.UnicodeScalarView(seen)).trimmingCharacters(in: .whitespaces)
    }

    private func inFull(_ value: String, target: String?, noun: String) -> String {
        let number = Int32(value).map(Int.init)
        switch self {
        case .choice(let words):
            return words[value] ?? value
        case .decibels(let tenthsOnClassic):
            guard let number else { return value }
            guard let target, Self.decibelTargets.contains(target) else {
                // Another player may count in other steps: only the direction is sure.
                if number == 0 { return "0 dB" }
                if tenthsOnClassic { return number < 0 ? "Turned down" : "Turned up" }
                return number < 0 ? "Below full volume" : "Above full volume"
            }
            return Self.decibels(tenths: tenthsOnClassic && target == "ipod6g" ? number : number * 10)
        case .balance:
            guard let number else { return value }
            return number == 0 ? "In the middle" : "\(abs(number))% to the \(number < 0 ? "left" : "right")"
        case .brightness:
            let most = ["ipodvideo": 32, "ipod6g": 63][target ?? ""]
            guard let number, let most, 1...most ~= number else { return value }
            return "\(number) of \(most)"
        case .light:
            switch value {
            case "off", "-1": return "Never"
            case "on", "0": return "Always"
            default: return number.flatMap { $0 > 0 ? Self.duration(seconds: $0) : nil } ?? value
            }
        case .minutes:
            guard let number, number >= 0 else { return value }
            return number == 0 ? "Never" : Self.duration(seconds: number * 60)
        case .file(let ending, let none):
            return ["", "-"].contains(value) ? none : Self.stem(value, ending: ending)
        case .language:
            let name = Self.stem(value, ending: ".lng")
            return name.isEmpty ? "English" : name.prefix(1).uppercased() + name.dropFirst()
        case .folder:
            let folder = Self.folder(value)
            return folder == "/" ? "The top of the \(noun)" : folder
        case .folders:
            let folders = value.split(separator: ":").map { Self.folder($0.trimmingCharacters(in: .whitespaces)) }
            if folders.isEmpty { return "No folder" }
            return folders.contains("/") ? "The whole \(noun)" : folders.joined(separator: ", ")
        case .text:
            return value
        }
    }

    private static func decibels(tenths: Int) -> String {
        let size = abs(tenths)
        let number = size % 10 == 0 ? "\(size / 10)" : "\(size / 10).\(size % 10)"
        return (tenths < 0 ? "−" : tenths > 0 ? "+" : "") + number + " dB"
    }

    private static func duration(seconds: Int) -> String {
        [(seconds / 3600, "h"), (seconds / 60 % 60, "min"), (seconds % 60, "s")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " ")
    }

    private static func stem(_ path: String, ending: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return name.lowercased().hasSuffix(ending) ? String(name.dropLast(ending.count)) : name
    }

    /// The iPod may write its own disk in front.
    static func folder(_ path: String) -> String {
        var parts = path.split(separator: "/")
        if parts.first == "<HDD0>" { parts.removeFirst() }
        return "/" + parts.joined(separator: "/")
    }
}
