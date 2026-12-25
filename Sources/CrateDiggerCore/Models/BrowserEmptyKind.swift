/// Which message an empty browser shows. An empty Prep Crate or an empty crate
/// is not "no library loaded", and saying so sent people off to re-open folders.
public enum BrowserEmptyKind: Equatable, Sendable {
    case noLibrary
    case disconnected
    case prepCrate
    case emptyCrate(name: String)
    /// A smart crate whose rules match nothing: the answer is in the rules,
    /// not in adding records.
    case emptySmartCrate(name: String)
    /// A device has no folder to open: it is not connected and none of its
    /// music is known, it is connected and was not read, or it holds none.
    case deviceAway, deviceNotRead, emptyDevice

    /// Core cannot import the app's `LibrarySource`, so this mirrors only the
    /// cases this decision needs.
    public enum Source: Equatable, Sendable {
        case localAll
        case localCrate(name: String)
        case smartCrate(name: String)
        case prepCrate
        case device(isConnected: Bool, isRead: Bool)
        case other
    }

    public static func resolve(source: Source, disconnected: Bool) -> BrowserEmptyKind {
        switch source {
        case .localAll:              return disconnected ? .disconnected : .noLibrary
        case .localCrate(let name):  return disconnected ? .disconnected : .emptyCrate(name: name)
        case .smartCrate(let name):  return disconnected ? .disconnected : .emptySmartCrate(name: name)
        case .prepCrate:             return .prepCrate
        case .device(false, _):      return .deviceAway
        case .device(true, let isRead): return isRead ? .emptyDevice : .deviceNotRead
        case .other:                 return .noLibrary
        }
    }
}
