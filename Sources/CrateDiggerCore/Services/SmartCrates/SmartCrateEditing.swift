import Foundation

/// What the editor does to a rule and a crate, kept here so it can be tested
/// without the sheet.
extension SmartRule {

    /// The rule after its field menu changed. Another field means another set
    /// of operators and another shape of value, so the rule starts over.
    public func changing(field newField: RuleField, now: Date = Date()) -> SmartRule {
        newField == field ? self : .starter(for: newField, now: now)
    }

    /// The rule after its operator menu changed. The value is kept when the
    /// new operator collects the same kind of thing ("is at least 320" to "is
    /// at most 320") and replaced by the default when it does not ("in the
    /// last 30 days" to "is before a date").
    public func changing(op newOp: RuleOperator, now: Date = Date()) -> SmartRule {
        guard newOp != op else { return self }
        let keeps = field.valueKind(for: op) == field.valueKind(for: newOp)
        return SmartRule(field, newOp, keeps ? value : field.defaultValue(for: newOp, now: now))
    }
}

/// A number rule's value as the editor's box shows and reads it.
///
/// Every number field holds whole numbers, so a comma or a point in what was
/// typed is a thousands separator ("44,100", "1.000") and never a decimal
/// point. The one exception is a sample rate, which people know in kHz.
public enum RuleNumberText {

    /// What was typed, as the number the rule stores. Nil when it is not one.
    /// A duration takes "4:30" as well as seconds, a sample rate under 1000
    /// is kHz ("44.1", "44,1" and "96" are 44100, 44100 and 96000), a rating
    /// is held to its stars, and nothing here is negative.
    public static func value(from text: String, field: RuleField) -> Double? {
        let typed = text.filter { !$0.isWhitespace }
        let parsed: Double?
        switch field {
        case .duration:   parsed = RuleDuration.seconds(from: typed)
        case .sampleRate: parsed = sampleRate(from: typed)
        default:          parsed = whole(from: typed).map(Double.init)
        }
        guard let number = parsed, number.isFinite, number >= 0 else { return nil }
        let rounded = number.rounded()
        if let range = field.valueRange {
            return Double(min(max(Int(rounded), range.lowerBound), range.upperBound))
        }
        return rounded
    }

    /// A count typed into a box (the limit's): a whole number of one or more.
    public static func count(from text: String) -> Int? {
        guard let number = whole(from: text.filter { !$0.isWhitespace }), number >= 1 else { return nil }
        return number
    }

    /// The stored number as the box shows it: "4:30" for a duration, and a
    /// whole number with no separators.
    public static func text(for value: Double, field: RuleField) -> String {
        guard value.isFinite, abs(value) < 1e15 else { return "" }
        if field == .duration { return RuleDuration.text(forSeconds: value) }
        return String(Int(value.rounded()))
    }

    /// The word beside the box. A duration is typed as minutes and seconds,
    /// whatever it is stored in.
    public static func unit(for field: RuleField) -> String? {
        field == .duration ? "min:sec" : field.unit
    }

    /// What an empty box says about the shapes it takes, for the two fields
    /// where that is not obvious.
    public static func placeholder(for field: RuleField) -> String {
        switch field {
        case .sampleRate: return "44100 or 44.1"
        case .duration:   return "4:30"
        default:          return ""
        }
    }

    /// Digits, with thousands separators allowed where they belong: "1,000",
    /// "1.000", "2'822'400". "2,5" and "320.0" are not whole numbers.
    private static func whole(from typed: String) -> Int? {
        guard !typed.isEmpty else { return nil }
        let separators: Set<Character> = [",", ".", "'", "’"]
        let groups = typed.split(omittingEmptySubsequences: false) { separators.contains($0) }
        guard groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isDigit) }) else { return nil }
        if groups.count > 1 {
            guard groups[0].count <= 3, groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        return Int(groups.joined())
    }

    /// One comma or point is read as a decimal point first, so "44.1" and
    /// "44,100" both come to 44.1 kHz; anything under 1000 is kHz.
    private static func sampleRate(from typed: String) -> Double? {
        let marks = typed.filter { $0 == "," || $0 == "." }
        let number: Double?
        if marks.count == 1, typed.allSatisfy({ isDigit($0) || $0 == "," || $0 == "." }) {
            number = Double(typed.replacingOccurrences(of: ",", with: "."))
        } else {
            number = whole(from: typed).map(Double.init)
        }
        guard let number, number > 0 else { return number }
        return number < 1000 ? number * 1000 : number
    }

    private static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }
}

extension SmartCrate {

    /// The crate as the editor saves and counts it: rules the evaluator
    /// cannot ask yet (an empty text box, a number that is not one) are left
    /// out, so one unfinished row neither empties the crate nor reaches the
    /// file, and a limit that cannot order is dropped.
    public var finished: SmartCrate {
        var copy = self
        copy.rules = rules.filter(\.isValid)
        if let limit, !limit.isValid { copy.limit = nil }
        return copy
    }

    /// Rules the editor is still waiting on.
    public var unfinishedRuleCount: Int {
        rules.count - rules.filter(\.isValid).count
    }
}
