import Foundation

/// The saved browser views as they are kept in preferences: one JSON object,
/// a view per source key.
///
/// Read one entry at a time. A view holding a column this build does not know
/// (saved by a newer one) is skipped by itself, where decoding the object
/// whole would have emptied every source's view and the next write would have
/// made that permanent. What could not be read is carried through a write
/// untouched, so the newer build finds it again.
public enum BrowserViewArchive {

    /// The views this build can read. Anything else in `data` is left out.
    public static func views(in data: Data?) -> [String: BrowserView] {
        var views: [String: BrowserView] = [:]
        let decoder = JSONDecoder()
        for (key, value) in entries(in: data) {
            guard let raw = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
                  let view = try? decoder.decode(BrowserView.self, from: raw) else { continue }
            views[key] = view
        }
        return views
    }

    /// `views` as data, keeping the entries of `existing` that this build
    /// could not read. One it could read and `views` no longer holds is gone:
    /// that is a removal, not a failure.
    public static func data(for views: [String: BrowserView], keepingUnreadableIn existing: Data?) -> Data? {
        let readable = Self.views(in: existing)
        var object: [String: Any] = entries(in: existing).filter { readable[$0.key] == nil }
        let encoder = JSONEncoder()
        for (key, view) in views {
            guard let raw = try? encoder.encode(view),
                  let value = try? JSONSerialization.jsonObject(with: raw, options: [.fragmentsAllowed]) else { continue }
            object[key] = value
        }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private static func entries(in data: Data?) -> [String: Any] {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }
}
