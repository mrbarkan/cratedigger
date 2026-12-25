import CrateDiggerCore
import Foundation

/// A device's name and music folder while they are being typed. Text counts
/// when `commit` takes it (Return, leaving the field, the window or the
/// device), and always for the device it was typed for. One removed meanwhile
/// stays removed.
@MainActor
final class DeviceTextFields: ObservableObject {
    @Published var name = ""
    @Published var musicFolder = ""

    /// SYNC works in the music folder it was started with, so that one is not
    /// taken while it runs.
    var isSyncing: (UUID) -> Bool = { _ in false }

    private let prefs: PreferencesStore
    private var profileID: UUID?
    /// The texts as saved. A field that differs is being typed in.
    private var savedName = ""
    private var savedMusicFolder = ""

    init(prefs: PreferencesStore = .shared) {
        self.prefs = prefs
    }

    /// Shows `profile` as it is saved now. A field being typed in keeps its
    /// text while the device stays the same, and is committed when it does not.
    func show(_ profile: ExternalDeviceProfile?) {
        if profile?.id != profileID {
            commit()
            restore()   // so the lines below find nothing being typed
            profileID = profile?.id
        }
        let newName = profile?.name ?? "", newMusicFolder = profile?.musicDirectorySubpath ?? ""
        if name == savedName { name = newName }
        if musicFolder == savedMusicFolder { musicFolder = newMusicFolder }
        savedName = newName
        savedMusicFolder = newMusicFolder
    }

    /// Saves what was typed. A text that is refused goes back.
    func commit() {
        guard let id = profileID, name != savedName || musicFolder != savedMusicFolder else { return }
        let typedName = name, typedMusicFolder = musicFolder
        let nameChanged = name != savedName, musicFolderChanged = musicFolder != savedMusicFolder
        // Before the change, which is announced at once and may show another device.
        restore()
        let saved = prefs.changeExternalDeviceProfile(id) {
            if nameChanged { _ = $0.rename(typedName) }
            if musicFolderChanged, !isSyncing(id) { _ = $0.setMusicFolder(typedMusicFolder) }
        }
        if let saved, profileID == id { show(saved) }
    }

    /// Esc: the texts as saved.
    func restore() {
        name = savedName
        musicFolder = savedMusicFolder
    }
}
