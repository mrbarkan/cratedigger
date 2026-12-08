import Foundation

/// A crate defined by what its members have in common rather than by a list of
/// paths. Evaluated against the library on demand; see `SmartCrateEvaluator`.
///
/// Persisted as one small JSON file per crate (`SmartCrateStore`), carrying no
/// track data at all, which is what makes a smart crate shareable in a way a
/// membership list is not.
public struct SmartCrate: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var match: MatchMode
    public var rules: [SmartRule]
    public var scope: Scope
    public var limit: Limit?

    /// The name is the identity: it is the file name and the sidebar row, and
    /// two crates cannot share one.
    public var id: String { name }

    public init(name: String, match: MatchMode = .all, rules: [SmartRule] = [],
                scope: Scope = .tracks, limit: Limit? = nil) {
        self.name = name
        self.match = match
        self.rules = rules
        self.scope = scope
        self.limit = limit
    }

    /// What a rule is asked of: one track, or one album as the browser groups
    /// it. A matched album contributes all its tracks.
    public enum Scope: String, Codable, Sendable, CaseIterable {
        case tracks
        case albums

        /// The word on the editor's scope switch.
        public var title: String {
            switch self {
            case .tracks: return "Tracks"
            case .albums: return "Albums"
            }
        }
    }

    /// Keeps only the first `count` matched units (tracks, or albums in album
    /// scope) when they are ordered by one number or date field.
    public struct Limit: Codable, Sendable, Equatable {
        /// Never below 1.
        public var count: Int {
            didSet { count = max(count, 1) }
        }
        /// A number or date field (`RuleField.limitFields`). Any other field
        /// makes the limit invalid, and an invalid limit is ignored.
        public var by: RuleField
        /// True for highest or most recent first.
        public var descending: Bool

        public init(count: Int, by: RuleField, descending: Bool = true) {
            self.count = max(count, 1)
            self.by = by
            self.descending = descending
        }

        public var isValid: Bool { by.kind.canOrderALimit }

        private enum CodingKeys: String, CodingKey {
            case count, by, descending
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                count: try container.decode(Int.self, forKey: .count),
                by: try container.decode(RuleField.self, forKey: .by),
                descending: try container.decodeIfPresent(Bool.self, forKey: .descending) ?? true
            )
        }
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case name, match, rules, scope, limit
    }

    /// `scope` and `limit` are optional in the file: a crate written before
    /// either existed, or by hand without them, is a track crate with no limit.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        match = try container.decodeIfPresent(MatchMode.self, forKey: .match) ?? .all
        rules = try container.decodeIfPresent([SmartRule].self, forKey: .rules) ?? []
        scope = try container.decodeIfPresent(Scope.self, forKey: .scope) ?? .tracks
        limit = try container.decodeIfPresent(Limit.self, forKey: .limit)
    }

    /// The scope is written only for an album crate and the limit only when
    /// set, so the common file stays three keys long.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(match, forKey: .match)
        try container.encode(rules, forKey: .rules)
        if scope == .albums { try container.encode(scope, forKey: .scope) }
        try container.encodeIfPresent(limit, forKey: .limit)
    }
}

/// Whether every rule has to hold, or any one of them.
public enum MatchMode: String, Codable, Sendable, CaseIterable {
    case all
    case any

    /// The word on the editor's match switch.
    public var title: String {
        switch self {
        case .all: return "All"
        case .any: return "Any"
        }
    }
}

public struct SmartRule: Codable, Sendable, Equatable {
    public var field: RuleField
    public var op: RuleOperator
    public var value: RuleValue

    public init(_ field: RuleField, _ op: RuleOperator, _ value: RuleValue = .blank) {
        self.field = field
        self.op = op
        self.value = value
    }

    /// A first rule for a field the editor just added: the field's first
    /// operator and that operator's default value.
    public static func starter(for field: RuleField, now: Date = Date()) -> SmartRule {
        let op = field.kind.operators[0]
        return SmartRule(field, op, field.defaultValue(for: op, now: now))
    }

    /// Whether the evaluator can ask this rule at all: the operator belongs to
    /// the field's kind and the value has the shape that pair needs. A rule
    /// that is not valid matches nothing.
    public var isValid: Bool {
        guard field.kind.operators.contains(op) else { return false }
        switch (field.valueKind(for: op), value) {
        case (.none, _):
            return true
        case (.text, .text(let text)), (.choice, .text(let text)):
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case (.number, .number(let number)):
            return number.isFinite
        case (.date, .date):
            return true
        case (.days, .days(let days)):
            return days >= 0
        default:
            return false
        }
    }

    // MARK: - Codable

    private enum CodingKeys: String, CodingKey {
        case field, op, value
    }

    /// The value is left out of the file for an operator that needs none
    /// ("is empty", "is true"), and may be left out when writing one by hand.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        field = try container.decode(RuleField.self, forKey: .field)
        op = try container.decode(RuleOperator.self, forKey: .op)
        value = try container.decodeIfPresent(RuleValue.self, forKey: .value) ?? .blank
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(field, forKey: .field)
        try container.encode(op, forKey: .op)
        if value != .blank { try container.encode(value, forKey: .value) }
    }
}

// MARK: - Fields

/// What a rule reads off a track. Each belongs to a `RuleFieldKind`, and the
/// kind decides which operators apply and how the evaluator extracts a value,
/// so adding a field is one case here, one line in `kind` and one in `title`.
/// The case order is the editor's menu order.
public enum RuleField: String, Codable, Sendable, CaseIterable {
    case title
    case artist
    case albumArtist
    case album
    case genre
    case comment
    case path

    case year
    case trackNumber
    case discNumber
    case duration
    case bitrate
    case sampleRate
    case bitDepth
    case playCount
    case skipCount
    case rating

    case lastPlayed
    case dateAdded

    case format
    case quality

    case hasArtwork

    public var kind: RuleFieldKind {
        switch self {
        case .title, .artist, .albumArtist, .album, .genre, .comment, .path:
            return .text
        case .year, .trackNumber, .discNumber, .duration, .bitrate, .sampleRate, .bitDepth,
             .playCount, .skipCount, .rating:
            return .number
        case .lastPlayed, .dateAdded:
            return .date
        case .format, .quality:
            return .choice
        case .hasArtwork:
            return .flag
        }
    }

    /// The label in the editor's field menu.
    public var title: String {
        switch self {
        case .title:       return "Title"
        case .artist:      return "Artist"
        case .albumArtist: return "Album Artist"
        case .album:       return "Album"
        case .genre:       return "Genre"
        case .comment:     return "Comment"
        case .path:        return "File Path"
        case .year:        return "Year"
        case .trackNumber: return "Track Number"
        case .discNumber:  return "Disc Number"
        case .duration:    return "Duration"
        case .bitrate:     return "Bitrate"
        case .sampleRate:  return "Sample Rate"
        case .bitDepth:    return "Bit Depth"
        case .playCount:   return "Play Count"
        case .skipCount:   return "Skip Count"
        case .rating:      return "Rating"
        case .lastPlayed:  return "Last Played"
        case .dateAdded:   return "Date Added"
        case .format:      return "Format"
        case .quality:     return "Quality"
        case .hasArtwork:  return "Has Artwork"
        }
    }

    /// What a number in this field's rule counts, for the label beside the
    /// editor's value box. Nil where the number speaks for itself (a year).
    /// These are the units the rule's value is stored in: bitrate in kbps,
    /// sample rate in Hz (44100, not 44.1), duration in seconds.
    public var unit: String? {
        switch self {
        case .duration:   return "seconds"
        case .bitrate:    return "kbps"
        case .sampleRate: return "Hz"
        case .bitDepth:   return "bit"
        case .playCount:  return "plays"
        case .skipCount:  return "skips"
        case .rating:     return "stars"
        default:          return nil
        }
    }

    /// The whole numbers a rule's value may take, where the field has a fixed
    /// range. Rating is one to five stars; unrated is "is empty", not zero.
    public var valueRange: ClosedRange<Int>? {
        self == .rating ? 1...5 : nil
    }

    /// What the editor has to collect for this field under this operator.
    public func valueKind(for op: RuleOperator) -> RuleValueKind {
        guard op.needsValue else { return .none }
        switch kind {
        case .text:   return .text
        case .number: return .number
        case .choice: return .choice
        case .flag:   return .none
        case .date:   return op == .inLastDays || op == .notInLastDays ? .days : .date
        }
    }

    /// The value a rule starts with when the editor switches it to this field
    /// and operator.
    public func defaultValue(for op: RuleOperator, now: Date = Date()) -> RuleValue {
        switch valueKind(for: op) {
        case .none:   return .blank
        case .text:   return .text("")
        case .number: return .number(Double(valueRange?.lowerBound ?? 0))
        case .date:   return .date(now)
        case .days:   return .days(30)
        case .choice: return .text(fixedChoices?.first?.value ?? "")
        }
    }

    /// The menu for a choice field whose options never change. Nil for
    /// `format`, whose menu is whatever the library holds
    /// (`SmartCrateEvaluator.formatChoices(in:including:)`).
    public var fixedChoices: [RuleChoice]? {
        guard self == .quality else { return nil }
        return AudioQuality.allCases.map { RuleChoice(value: $0.rawValue, title: $0.title) }
    }

    /// The fields a limit may order by, in menu order.
    public static var limitFields: [RuleField] {
        allCases.filter(\.kind.canOrderALimit)
    }
}

/// One entry of a choice field's menu: what the rule stores and what the menu
/// shows.
public struct RuleChoice: Sendable, Equatable, Identifiable {
    public let value: String
    public let title: String

    public var id: String { value }

    public init(value: String, title: String) {
        self.value = value
        self.title = title
    }
}

public enum RuleFieldKind: String, Sendable, CaseIterable {
    case text
    case number
    case date
    case choice
    case flag

    /// What the editor offers for a field of this kind, in menu order.
    public var operators: [RuleOperator] {
        switch self {
        case .text:
            return [.contains, .doesNotContain, .equals, .notEquals,
                    .beginsWith, .endsWith, .isEmpty, .isNotEmpty]
        case .number:
            return [.equals, .notEquals, .isAtLeast, .isAtMost, .isEmpty, .isNotEmpty]
        case .date:
            return [.inLastDays, .notInLastDays, .isBefore, .isAfter, .isEmpty, .isNotEmpty]
        case .choice:
            return [.equals, .notEquals]
        case .flag:
            return [.isTrue, .isFalse]
        }
    }

    /// Only a field with an order of its own can pick "the first fifty".
    public var canOrderALimit: Bool {
        self == .number || self == .date
    }

    /// The two entries of the limit's direction menu.
    public func limitOrderTitle(descending: Bool) -> String {
        switch self {
        case .date: return descending ? "most recent first" : "oldest first"
        default:    return descending ? "highest first" : "lowest first"
        }
    }
}

public enum RuleOperator: String, Codable, Sendable, CaseIterable {
    case equals = "is"
    case notEquals = "isNot"
    case contains
    case doesNotContain
    case beginsWith
    case endsWith
    case isAtLeast
    case isAtMost
    case isBefore
    case isAfter
    case inLastDays
    case notInLastDays
    case isEmpty
    case isNotEmpty
    case isTrue
    case isFalse

    /// The label in the editor's operator menu.
    public var title: String {
        switch self {
        case .equals:         return "is"
        case .notEquals:      return "is not"
        case .contains:       return "contains"
        case .doesNotContain: return "does not contain"
        case .beginsWith:     return "begins with"
        case .endsWith:       return "ends with"
        case .isAtLeast:      return "is at least"
        case .isAtMost:       return "is at most"
        case .isBefore:       return "is before"
        case .isAfter:        return "is after"
        case .inLastDays:     return "in the last"
        case .notInLastDays:  return "not in the last"
        case .isEmpty:        return "is empty"
        case .isNotEmpty:     return "is not empty"
        case .isTrue:         return "is true"
        case .isFalse:        return "is false"
        }
    }

    /// Whether the rule carries a value the editor has to collect. The two
    /// emptiness operators and the two flag operators are complete alone.
    public var needsValue: Bool {
        switch self {
        case .isEmpty, .isNotEmpty, .isTrue, .isFalse: return false
        default: return true
        }
    }

    /// The word after the value box, where the operator brings its own:
    /// "in the last 30 days".
    public var unit: String? {
        switch self {
        case .inLastDays, .notInLastDays: return "days"
        default: return nil
        }
    }
}

// MARK: - Values

/// The shape of the value one field and operator need, which is the control
/// the editor shows for it.
public enum RuleValueKind: String, Sendable, CaseIterable {
    /// Nothing to collect.
    case none
    /// A text box; stored as `RuleValue.text`.
    case text
    /// A number box; stored as `RuleValue.number`.
    case number
    /// A day picker; stored as `RuleValue.date`.
    case date
    /// A whole number of days; stored as `RuleValue.days`.
    case days
    /// A menu; stored as `RuleValue.text` holding the chosen `RuleChoice.value`.
    case choice
}

/// A rule's right-hand side. Encoded as a single-key object naming the type
/// (`{"text": "FLAC"}`) so a hand-edited file stays readable and a decode
/// cannot silently reinterpret a number as a string.
public enum RuleValue: Codable, Sendable, Equatable {
    case blank
    case text(String)
    case number(Double)
    case date(Date)
    case days(Int)

    private enum CodingKeys: String, CodingKey {
        case blank = "none"
        case text, number, date, days
    }

    /// A value of a shape this build does not know is an error, not a blank:
    /// read as blank it would be written back as one, losing what was there.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try container.decodeIfPresent(String.self, forKey: .text) {
            self = .text(text)
        } else if let number = try container.decodeIfPresent(Double.self, forKey: .number) {
            self = .number(number)
        } else if let date = try container.decodeIfPresent(Date.self, forKey: .date) {
            self = .date(date)
        } else if let days = try container.decodeIfPresent(Int.self, forKey: .days) {
            self = .days(days)
        } else if container.contains(.blank) {
            self = .blank
        } else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "A rule value must be one of text, number, date, days or none."
            ))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .blank:             try container.encode(true, forKey: .blank)
        case .text(let value):   try container.encode(value, forKey: .text)
        case .number(let value): try container.encode(value, forKey: .number)
        case .date(let value):   try container.encode(value, forKey: .date)
        case .days(let value):   try container.encode(value, forKey: .days)
        }
    }
}

/// A duration rule stores seconds. These turn that into what a person types
/// and back, so the editor's box can take "4:30" as well as "270".
public enum RuleDuration {

    /// "270", "4:30" or "1:02:03" as seconds. Nil for anything else.
    public static func seconds(from text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0.0
        for part in parts {
            guard let number = Double(part), number >= 0, number.isFinite else { return nil }
            total = total * 60 + number
        }
        return total
    }

    /// 270 as "4:30", 3723 as "1:02:03".
    public static func text(forSeconds seconds: Double) -> String {
        let whole = Int(max(seconds, 0).rounded())
        let (hours, minutes, rest) = (whole / 3600, whole % 3600 / 60, whole % 60)
        let pad = { (value: Int) in value < 10 ? "0\(value)" : "\(value)" }
        return hours > 0 ? "\(hours):\(pad(minutes)):\(pad(rest))" : "\(minutes):\(pad(rest))"
    }
}
