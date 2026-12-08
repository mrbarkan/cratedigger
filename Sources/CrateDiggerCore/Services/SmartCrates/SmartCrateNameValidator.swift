import Foundation

/// Whether a proposed smart crate name can be used. A smart crate shares the
/// sidebar with ordinary crates, so it may not take the name of either kind.
/// Pure, so the app can call it before touching a file.
public enum SmartCrateNameValidator {

    /// - Parameters:
    ///   - proposed: What was typed, untrimmed.
    ///   - crates: The ordinary crates' names.
    ///   - smartCrates: Every smart crate name already taken, the one being
    ///     renamed included: pass `SmartCrateStore.Listing.takenNames`.
    ///   - currentName: The smart crate being renamed, if any. Keeping its own
    ///     name, or changing only its case or accents, is allowed.
    ///
    /// The name's own rules (not empty, no "/" or ":", no leading dot) and the
    /// trimming are `CrateNameValidator`'s, so both kinds of crate become file
    /// names the same way.
    public static func validate(_ proposed: String,
                                crates: [String],
                                smartCrates: [String],
                                currentName: String? = nil) -> CrateNameValidation {
        let shape = CrateNameValidator.validate(proposed, existing: [])
        guard case .ok(let name) = shape else { return shape }

        // Its own name first: a smart crate edited under the name it already
        // has stays saveable even if an ordinary crate has since taken that
        // name (another Mac on the same folder), or its rules could never be
        // changed again.
        if let currentName, collides(name, with: [currentName]) { return .ok(name) }

        if collides(name, with: crates) {
            return .invalid(reason: "A crate named “\(name)” already exists.")
        }
        let others = smartCrates.filter { other in
            guard let currentName else { return true }
            return !collides(other, with: [currentName])
        }
        if collides(name, with: others) {
            return .invalid(reason: "A smart crate named “\(name)” already exists.")
        }
        return .ok(name)
    }

    /// Whether `name` is one of `existing` once case and accents are folded
    /// away, which is how a case-insensitive disk and a reader both see it.
    public static func collides(_ name: String, with existing: [String]) -> Bool {
        let key = fold(name)
        return existing.contains { fold($0) == key }
    }

    private static func fold(_ name: String) -> String {
        BrowserFilter.fold(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
