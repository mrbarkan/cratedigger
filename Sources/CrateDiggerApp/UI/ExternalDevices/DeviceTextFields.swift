import CrateDiggerCore
import Foundation

/// A device's name and music folder while they are being typed. Text counts
/// when `commit` takes it (Return, leaving the field, the window or the
/// device), and always for the device it was typed for. One removed meanwhile
/// stays removed.
@MainActor
final class DeviceTextFields: ObservableObject {
    @Published var name = "" { didSet { if name != oldValue { nameRefusal = nil } } }
    @Published var musicFolder = "" { didSet { if musicFolder != oldValue { musicFolderSays = nil } } }
    /// Why the last text was not taken, until something else is typed.
    @Published private(set) var nameRefusal: String?
    /// Why the last folder was not taken, or what became of its name, until
    /// something else is typed.
    @Published private(set) var musicFolderSays: String?

    /// SYNC works in the music folder it was started with, so that one is not
    /// taken while it runs.
    var isSyncing: (UUID) -> Bool = { _ in false }
    /// What has to be asked before the music folder of a device becomes this
    /// one; nil when nothing is lost by it.
    var question: (ExternalDeviceProfile, String) -> DeviceSetupChange.Question? = { _, _ in nil }
    /// Shows it, and calls back when the answer is yes. false when it cannot be
    /// shown now.
    var ask: (DeviceSetupChange.Question, @escaping @MainActor () -> Void) -> Bool = { _, _ in false }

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
            nameRefusal = nil
            musicFolderSays = nil
        }
        let newName = profile?.name ?? "", newMusicFolder = profile?.musicDirectorySubpath ?? ""
        // Shown again and again while a job runs; only a new text is to draw the fields again.
        if name == savedName, name != newName { name = newName }
        if musicFolder == savedMusicFolder, musicFolder != newMusicFolder { musicFolder = newMusicFolder }
        savedName = newName
        savedMusicFolder = newMusicFolder
    }

    /// Saves what was typed. true when it asks about the music folder first,
    /// so that whatever needs that folder can wait for the answer.
    ///
    /// `asks`: a question can be shown now. Else a music folder that needs one
    /// stays typed, and the saved one stays saved.
    @discardableResult
    func commit(asks: Bool = true) -> Bool {
        guard let id = profileID else { return false }
        commitName(of: id)
        // Saving is announced at once and may show another device, which takes the folder too.
        guard profileID == id, musicFolder != savedMusicFolder else { return false }
        return commitMusicFolder(of: id, asks: asks)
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
        musicFolderSays = nil
    }

    // MARK: - Private

    /// A name of only spaces goes back.
    private func commitName(of id: UUID) {
        guard name != savedName else { return }
        let typedName = name
        name = savedName
        var isTaken = true
        let saved = prefs.changeExternalDeviceProfile(id) { isTaken = $0.rename(typedName) }
        guard let saved, profileID == id else { return }
        show(saved)
        if !isTaken { nameRefusal = "It needs a name, so the old one is back." }
    }

    private func commitMusicFolder(of id: UUID, asks: Bool) -> Bool {
        guard let device = saved(id) else {
            restoreMusicFolder()
            return false
        }
        guard !isSyncing(id) else {
            sayItIsHeld(by: id)
            return false
        }
        switch device.musicFolder(typed: musicFolder) {
        case .refused(let why):
            // Kept, to be corrected.
            musicFolderSays = why
            return false
        case .folder(let folder, let isRenamed):
            let typed = musicFolder
            guard folder != device.musicDirectorySubpath, let question = question(device, folder) else {
                save(folder, isRenamed: isRenamed, of: id)
                return false
            }
            guard asks else { return false }
            // The question may stand for as long as the owner likes, and "no" changes nothing.
            musicFolder = savedMusicFolder
            let isAsked = ask(question) { [weak self] in
                self?.answered(folder, isRenamed: isRenamed, of: id, insteadOf: device.musicDirectorySubpath)
            }
            if !isAsked { musicFolder = typed }
            return isAsked
        }
    }

    /// Yes. Not for a device that was removed or got another folder meanwhile.
    private func answered(_ folder: String, isRenamed: Bool, of id: UUID, insteadOf asked: String) {
        guard saved(id)?.musicDirectorySubpath == asked else { return }
        guard !isSyncing(id) else { return sayItIsHeld(by: id) }
        save(folder, isRenamed: isRenamed, of: id)
    }

    private func save(_ folder: String, isRenamed: Bool, of id: UUID) {
        if profileID == id { musicFolder = savedMusicFolder }
        let saved = prefs.changeExternalDeviceProfile(id) { $0.musicDirectorySubpath = folder }
        guard let saved, profileID == id else { return }
        show(saved)
        if isRenamed { musicFolderSays = "Not every name can be a folder on the disk, so it is \(folder) now." }
    }

    private func sayItIsHeld(by id: UUID) {
        guard profileID == id else { return }
        musicFolder = savedMusicFolder
        musicFolderSays = "It cannot change while a job works in it. Type it again after that."
    }

    private func saved(_ id: UUID) -> ExternalDeviceProfile? { prefs.savedExternalDeviceProfiles.first { $0.id == id } }
}
