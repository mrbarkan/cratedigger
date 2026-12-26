import Foundation

/// A choice made on the Artwork page. Each changes one field.
public enum ArtworkPageChange: Equatable, Sendable {
    case coverMode(ArtworkMode)
    /// nil is Original.
    case coverSize(Int?)
    case coverFile(Bool)
    case pictures(ArtistPictureDestination)
    /// Look for missing ones online.
    case finds(Bool)
}

extension ExternalDeviceProfile {
    /// Made inside `PreferencesStore.changeExternalDeviceProfile`, on the
    /// device as it is saved at that moment.
    public mutating func apply(_ change: ArtworkPageChange) {
        switch change {
        case .coverMode(let mode): transferSettings.artworkMode = mode
        case .coverSize(let size): transferSettings.artworkMaxDimension = size
        case .coverFile(let isOn): transferSettings.writesFolderCoverArt = isOn
        case .pictures(let destination): changePodBox { $0.artistPictures = destination }
        case .finds(let isOn): changePodBox { $0.findsArtistPicturesAutomatically = isOn }
        }
    }
}
