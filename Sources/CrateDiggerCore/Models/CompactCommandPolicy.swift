import Foundation

/// Commands that behave differently in the compact player or on a device page.
/// Everything not listed here always works — playback above all.
public enum PlayerCommand: CaseIterable, Sendable {
    case find
    case goToCurrentSong
    case selectDisplay
    case revealSelection
    case convertSelected
    case transferToDevice
    case playNextSelection
    case playLastSelection
    case rate
    /// Arrow-key navigation of the browser columns (a key monitor, not a menu item).
    case browserKeyboard
    /// ⌘A, which reaches the hosting controller through the responder chain.
    case selectAll
    /// File ▸ New Smart Crate…: its editor is a sheet presented from the root.
    case newSmartCrate
    case editTags
    case moveToTrash
}

public enum CommandAvailability: Sendable, Equatable {
    case available
    /// Asking for it is asking for the full window: expand, then run.
    case expandsFirst
    /// Acts on a browser selection that is not on screen.
    case disabled
}

public enum CompactCommandPolicy {
    /// `onDevicePage`: a device page is shown in place of the browser columns.
    public static func availability(_ command: PlayerCommand, in layout: PlayerLayout,
                                    onDevicePage: Bool = false) -> CommandAvailability {
        switch command {
        case .newSmartCrate:
            // The editor needs no browser; the crate is there on the way back.
            return .available
        case .find, .goToCurrentSong, .selectDisplay:
            return layout == .compact ? .expandsFirst : .available
        case .revealSelection, .convertSelected, .transferToDevice,
             .playNextSelection, .playLastSelection, .rate,
             .browserKeyboard, .selectAll:
            return layout == .compact || onDevicePage ? .disabled : .available
        case .editTags, .moveToTrash:
            // Asked for only from the browser and the inspector, neither of
            // which the compact player has.
            return onDevicePage ? .disabled : .available
        }
    }
}
