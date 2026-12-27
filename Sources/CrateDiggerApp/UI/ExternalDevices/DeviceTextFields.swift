import CrateDiggerCore
import Foundation

/// A device's name and music folder while they are being typed. Text counts
/// when `commit` takes it (Return, leaving the field, the window or the
/// device), and always for the device it was typed for. One removed meanwhile
/// stays removed.
@MainActor
final class DeviceTextFields: ObservableObject {
    @Published var name = "" { didSet { if name != savedName { nameRefusal = nil } } }
    @Published var musicFolder = "" { didSet { if musicFolder != savedMusicFolder { musicFolderRefusal = nil } } }
    /// Why the last text was not taken, until something else is typed.
    @Published private(set) var nameRefusal: String?
    @Published private(set) var musicFolderRefusal: String?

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
            clearRefusals()
        }
        let newName = profile?.name ?? "", newMusicFolder = profile?.musicDirectorySubpath ?? ""
        // Shown again and again while a job runs; only a new text is to draw the fields again.
        if name == savedName, name != newName { name = newName }
        if musicFolder == savedMusicFolder, musicFolder != newMusicFolder { musicFolder = newMusicFolder }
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
        let isSyncing = isSyncing(id)
        var isNameTaken = true, isMusicFolderTaken = true
        let saved = prefs.changeExternalDeviceProfile(id) {
            if nameChanged { isNameTaken = $0.rename(typedName) }
            if musicFolderChanged, !isSyncing { isMusicFolderTaken = $0.setMusicFolder(typedMusicFolder) }
        }
        guard let saved, profileID == id else { return }
        show(saved)
        if !isNameTaken { nameRefusal = "It needs a name, so the old one is back." }
        if musicFolderChanged, isSyncing {
            musicFolderRefusal = "It cannot change while a job works in it. Type it again after that."
        } else if !isMusicFolderTaken {
            musicFolderRefusal = "It has to be on the disk itself, so \"..\" cannot be part of it."
        }
    }

    /// The texts as saved.
    func restore() {
        name = savedName
        musicFolder = savedMusicFolder
    }

    /// Esc in one of the fields: whatever was typed in the other one stays.
    func restoreName() {
        name = savedName
        nameRefusal = nil
    }

    func restoreMusicFolder() {
        musicFolder = savedMusicFolder
        musicFolderRefusal = nil
    }

    private func clearRefusals() {
        nameRefusal = nil
        musicFolderRefusal = nil
    }
}
