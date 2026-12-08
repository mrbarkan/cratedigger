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
public enum RuleNumberText {

    /// What was typed, as the number the rule stores. Nil when it is not one.
    /// A duration takes "4:30" as well as seconds, a rating is held to its
    /// stars, and nothing here is negative.
    public static func value(from text: String, field: RuleField) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parsed: Double?
        if field == .duration {
            parsed = RuleDuration.seconds(from: trimmed)
        } else {
            // A comma is a decimal point to half the world.
            parsed = Double(trimmed.replacingOccurrences(of: ",", with: "."))
        }
        guard let number = parsed, number.isFinite, number >= 0 else { return nil }
        if let range = field.valueRange {
            return Double(min(max(Int(number.rounded()), range.lowerBound), range.upperBound))
        }
        return number
    }

    /// The stored number as the box shows it: "4:30" for a duration, and a
    /// whole number without its ".0".
    public static func text(for value: Double, field: RuleField) -> String {
        guard value.isFinite else { return "" }
        if field == .duration { return RuleDuration.text(forSeconds: value) }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        return String(value)
    }

    /// The word beside the box. A duration is typed as minutes and seconds,
    /// whatever it is stored in.
    public static func unit(for field: RuleField) -> String? {
        field == .duration ? "min:sec" : field.unit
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
