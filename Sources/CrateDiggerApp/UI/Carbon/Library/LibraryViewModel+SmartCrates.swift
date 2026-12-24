import AppKit
import CrateDiggerCore
import Foundation

/// The smart crate editor to open: a new crate, or one to change.
struct SmartCrateEditRequest: Equatable, Identifiable {
    let id = UUID()
    /// Nil for a new crate.
    var original: SmartCrate?
}

/// Which library a list of tracks is: the track store it came from, how many
/// times that store has changed, and who is in the list in what order. A tag
/// edit moves the store's revision; a crate gaining or losing a track moves
/// the members.
struct LibrarySignature: Equatable {
    let store: UUID
    let revision: Int
    let count: Int
    let members: Int

    init(store: TrackStore, tracks: [LoadedTrack]) {
        self.store = store.identity
        revision = store.revision
        count = tracks.count
        var hasher = Hasher()
        for loaded in tracks { hasher.combine(loaded.track.id) }
        members = hasher.finalize()
    }
}

/// What saving the editor's crate came to.
enum SmartCrateSaveResult: Equatable {
    case saved
    /// `storedAs` is the name the crate's file has now: the new one when the
    /// rename went through and the write after it did not, so a retry starts
    /// from where the file really is.
    case failed(reason: String, storedAs: String?)
}

/// Smart crates as the sidebar shows them, apart from `LibraryViewModel`'s
/// published state: only the sidebar observes this, so a count that lands
/// after a play redraws the sidebar and not the browser's lists.
///
/// It also keeps what an evaluation works from and leaves behind (the library
/// it was asked of, each crate's members). None of that is published.
@MainActor
final class SmartCratesModel: ObservableObject {
    /// By name, as the store lists them.
    @Published fileprivate(set) var crates: [SmartCrate] = []
    /// How much each crate holds, by name. A crate not yet evaluated has none.
    @Published fileprivate(set) var summaries: [String: SmartCrateSummary] = [:]
    /// How many of each crate's tracks match the live search, nil when
    /// nothing is typed.
    @Published fileprivate(set) var matchCounts: [String: Int]?
    /// `.cdsmart` files that did not read, by name. Not listed as crates.
    @Published fileprivate(set) var unreadableNames: [String] = []

    /// Every name a rule file holds, readable or not.
    fileprivate(set) var takenNames: [String] = []

    // MARK: Evaluation state

    /// The tracks the rules are asked of: what All Records shows.
    fileprivate(set) var library: [LoadedTrack] = []
    /// What `library` was built from, so "did it change" is a comparison of
    /// four integers and not of every track.
    private var librarySignature: LibrarySignature?
    /// The track IDs matching the live search, nil when nothing is typed. The
    /// crates' own match count works these out; smart crates only look up.
    fileprivate var searchMatches: Set<UUID>?
    /// Moves on whenever `library` changes; a result for an older one is dropped.
    fileprivate var generation = 0
    /// The album grouping and cover lookup for `library`, kept between runs.
    fileprivate var grouping: (generation: Int, value: SmartCrateBatch.Grouping)?
    /// Each crate's members as last evaluated, in library order.
    fileprivate var memberIDs: [String: [UUID]] = [:]
    /// What the browser is drawing for the selected smart crate, and of which
    /// library, so an evaluation that changed neither leaves it alone.
    fileprivate var shownIDs: [UUID] = []
    fileprivate var shownGeneration = -1
    /// False while the shown crate has never been evaluated: its empty browser
    /// then means "not counted yet", not "nothing matches".
    fileprivate var shownIsEvaluated = false
    fileprivate var evaluation: Task<Void, Never>?
    private var tracksByID: (generation: Int, value: [UUID: LoadedTrack])?

    fileprivate func setLibrary(_ tracks: [LoadedTrack], signature: LibrarySignature) -> Bool {
        guard signature != librarySignature else { return false }
        librarySignature = signature
        library = tracks
        generation += 1
        return true
    }

    /// The library by track ID, built once per library.
    fileprivate func track(for id: UUID) -> LoadedTrack? {
        if tracksByID?.generation != generation {
            tracksByID = (generation, Dictionary(library.map { ($0.track.id, $0) }, uniquingKeysWith: { first, _ in first }))
        }
        return tracksByID?.value[id]
    }

    fileprivate func tracks(of name: String) -> [LoadedTrack] {
        (memberIDs[name] ?? []).compactMap { track(for: $0) }
    }
}

/// Smart crates: the list, the editor's entry points, saving, and keeping
/// each crate's members current.
///
/// What a crate holds is Core's (`SmartCrateEvaluator`, run for every crate at
/// once by `SmartCrateBatch`), and it runs off the main actor. This file
/// decides when: on selection, when the library changes, after an edit, and
/// when a play, skip or rating lands. Requests are coalesced into one pending
/// run, and a result is dropped when the library has moved on since.
@MainActor
extension LibraryViewModel {

    // MARK: - The list

    var smartCrates: [SmartCrate] { smartCratesModel.crates }

    func smartCrate(named name: String) -> SmartCrate? {
        smartCratesModel.crates.first { $0.name == name }
    }

    /// The smart crate the current queue came from, while something is
    /// playing out of it. The sidebar keeps that row in sight when its
    /// section is folded, as it does a crate's.
    var playingSmartCrateName: String? {
        guard nowPlayingTrack != nil, case let .smartCrate(name) = playingSource,
              smartCrate(named: name) != nil else { return nil }
        return name
    }

    /// False until the crate has been evaluated once, so the empty browser
    /// can say "counting" before it says "nothing matches".
    func isSmartCrateEvaluated(_ name: String) -> Bool {
        smartCratesModel.memberIDs[name] != nil
    }

    /// Whether smart crates can be made and changed: everywhere a crate can
    /// be, which is any library but a disconnected one. With no folder chosen
    /// they live in the Application Support fallback, beside the crates. The
    /// same rule as `refuseWhileLibraryDisconnected`, which every writer here
    /// starts with.
    var canEditSmartCrates: Bool {
        if case .disconnected = libraryLocation { return false }
        return true
    }

    private var smartCrateStore: SmartCrateStore {
        SmartCrateStore(directory: cratesDirectoryURL)
    }

    /// Read the rule files of the current crates folder (the offline copy's
    /// while the drive is out). Called from `refreshAvailableCrates`, which
    /// every folder or location change already goes through.
    func refreshSmartCrates() {
        let model = smartCratesModel
        let listing = smartCrateStore.list()
        if !listing.unreadable.isEmpty {
            // Names can be anything the owner typed, so only the count is public.
            AppLog.library.warning("\(listing.unreadable.count, privacy: .public) smart crate file(s) could not be read and are not listed")
        }
        model.takenNames = listing.takenNames
        let unreadable = listing.unreadable.map { $0.deletingPathExtension().lastPathComponent }
        if unreadable != model.unreadableNames { model.unreadableNames = unreadable }
        guard listing.crates != model.crates else { return }
        model.crates = listing.crates
        let names = Set(listing.crates.map(\.name))
        model.memberIDs = model.memberIDs.filter { names.contains($0.key) }
        let summaries = model.summaries.filter { names.contains($0.key) }
        if summaries != model.summaries { model.summaries = summaries }
        scheduleSmartCrateEvaluation()
    }

    // MARK: - Names

    /// Why an ordinary crate may not take this name, when a smart crate (or a
    /// rule file this build cannot read) already holds it.
    func smartCrateNameClash(_ name: String) -> String? {
        SmartCrateNameValidator.collides(name, with: smartCratesModel.takenNames)
            ? "A smart crate named “\(name)” already exists."
            : nil
    }

    /// The editor's live check of a name.
    func validateSmartCrateName(_ proposed: String, currentName: String?) -> CrateNameValidation {
        SmartCrateNameValidator.validate(proposed, crates: availableCrates,
                                         smartCrates: smartCratesModel.takenNames, currentName: currentName)
    }

    // MARK: - Editor entry points

    /// File ▸ New Smart Crate…, and the sidebar's add menu.
    func newSmartCrate() {
        guard !refuseWhileLibraryDisconnected() else { return }
        smartCrateEditRequest = SmartCrateEditRequest(original: nil)
    }

    /// Edit Rules…, and the empty crate's key.
    func editSmartCrate(named name: String) {
        guard !refuseWhileLibraryDisconnected() else { return }
        guard let crate = smartCrate(named: name) else { return }
        smartCrateEditRequest = SmartCrateEditRequest(original: crate)
    }

    // MARK: - Writing

    /// Save the editor's crate. `original` is the name it was opened with,
    /// nil for a new one; a changed name renames the file first.
    @discardableResult
    func saveSmartCrate(_ crate: SmartCrate, replacing original: String?) -> SmartCrateSaveResult {
        guard !refuseWhileLibraryDisconnected() else {
            return .failed(reason: "The library is disconnected.", storedAs: original)
        }
        var crate = crate
        switch validateSmartCrateName(crate.name, currentName: original) {
        case .invalid(let reason): return .failed(reason: reason, storedAs: original)
        case .ok(let name): crate.name = name
        }
        let store = smartCrateStore
        var storedAs = original
        do {
            if let original, original != crate.name {
                try store.rename(from: original, to: crate.name)
                storedAs = crate.name
                smartCrateRenamed(from: original, to: crate.name)
            }
            // A new crate never replaces a file that appeared since the list
            // was read (another Mac on the same folder).
            try store.save(crate, asNew: original == nil)
        } catch {
            AppLog.library.error("Failed to save a smart crate: \(Self.logCase(error), privacy: .public)")
            refreshSmartCrates()
            if case SmartCrateStore.StoreError.nameTaken(let name) = error {
                return .failed(reason: "A smart crate named “\(name)” already exists.", storedAs: storedAs)
            }
            return .failed(reason: "Could not save “\(crate.name)”: \(error.localizedDescription)",
                           storedAs: storedAs)
        }
        refreshSmartCrates()
        // A new crate is what the owner wants to see next; an edited one is
        // re-shown where it is on screen, when the evaluation lands.
        if original == nil { selectSource(.smartCrate(name: crate.name)) }
        return .saved
    }

    /// Rename from the sidebar. Returns false, with an alert, when the name is
    /// not usable or the file could not be moved.
    @discardableResult
    func renameSmartCrate(_ oldName: String, to proposed: String) -> Bool {
        guard !refuseWhileLibraryDisconnected() else { return false }
        switch validateSmartCrateName(proposed, currentName: oldName) {
        case .invalid(let reason):
            appAlert = .error(title: "Can’t Rename Smart Crate", message: reason)
            return false
        case .ok(let newName):
            guard newName != oldName else { return true }
            do {
                try smartCrateStore.rename(from: oldName, to: newName)
            } catch {
                appAlert = .error(title: "Rename Failed", message: error.localizedDescription)
                return false
            }
            smartCrateRenamed(from: oldName, to: newName)
            refreshSmartCrates()
            return true
        }
    }

    /// Everything that knew the crate by its old name follows it: the
    /// selection, the playing mark, its members and its remembered view.
    private func smartCrateRenamed(from oldName: String, to newName: String) {
        let model = smartCratesModel
        model.memberIDs[newName] = model.memberIDs.removeValue(forKey: oldName)
        if let summary = model.summaries[oldName] {
            var summaries = model.summaries
            summaries[oldName] = nil
            summaries[newName] = summary
            model.summaries = summaries
        }
        let old = LibrarySource.smartCrate(name: oldName)
        let new = LibrarySource.smartCrate(name: newName)
        var views = prefs.savedBrowserViews
        if let view = views.removeValue(forKey: old.persistenceKey) {
            views[new.persistenceKey] = view
            prefs.savedBrowserViews = views
        }
        if playingSource == old { playingSource = new }
        if sourceBeforeSearch == old { sourceBeforeSearch = new }
        if currentSource == old { currentSource = new }
        keptPlaylistRenamed(.smartCrate, from: oldName, to: newName)
    }

    /// Delete from the sidebar: the rule file goes to the Trash, as a crate's
    /// list does. Nothing in the library is touched.
    func deleteSmartCrate(named name: String) {
        guard !refuseWhileLibraryDisconnected() else { return }
        let alert = NSAlert()
        alert.messageText = "Delete the smart crate \u{201C}\(name)\u{201D}?"
        alert.informativeText = "Its rules move to the Trash, where you can put them back. "
            + "Nothing is removed from your library, and the music files are not touched."
        alert.addButton(withTitle: "Delete Smart Crate")
        alert.buttons.first?.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let url = smartCrateStore.url(for: name)
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            appAlert = .error(title: "Can’t Delete Smart Crate", message: error.localizedDescription)
            return
        }
        var views = prefs.savedBrowserViews
        if views.removeValue(forKey: LibrarySource.smartCrate(name: name).persistenceKey) != nil {
            prefs.savedBrowserViews = views
        }
        refreshSmartCrates()
        if currentSource == .smartCrate(name: name) { selectSource(.localAll) }
    }

    // MARK: - Showing one

    /// `selectSource`'s half: draw the crate from its last known members,
    /// against the library as it is now, and ask for a fresh evaluation.
    /// Selecting never waits on one.
    func showSmartCrate(named name: String) {
        // Counts the crates and hands this file the library, so the members
        // below are resolved against today's tracks (a tag edit re-selects).
        refreshCrateCounts()
        drawSmartCrate(named: name)
        scheduleSmartCrateEvaluation()
    }

    private func drawSmartCrate(named name: String) {
        let model = smartCratesModel
        let tracks = model.tracks(of: name)
        model.shownIDs = tracks.map(\.track.id)
        model.shownGeneration = model.generation
        model.shownIsEvaluated = model.memberIDs[name] != nil
        setSmartCrateIndex(tracks)
    }

    // MARK: - When to evaluate

    /// `refreshCrateCounts` built the list All Records shows; that list is
    /// what the rules are asked of.
    func smartCrateLibraryRefreshed(_ library: [LoadedTrack]) {
        let signature = LibrarySignature(store: currentTrackStore(), tracks: library)
        guard smartCratesModel.setLibrary(library, signature: signature) else { return }
        // New tracks may be ones an older scan left without a bit depth.
        wakeBitDepthBackfill()
        // A scan or a batch edit refreshes more than once: let it settle.
        scheduleSmartCrateEvaluation(after: .milliseconds(250))
    }

    /// A play, a skip or a rating was recorded.
    func smartCrateListeningChanged() {
        guard !smartCratesModel.crates.isEmpty else { return }
        scheduleSmartCrateEvaluation(after: .milliseconds(500))
    }

    /// One pending run at a time: a newer request replaces an older one, and
    /// the result of a run the library has moved on from is dropped.
    func scheduleSmartCrateEvaluation(after delay: Duration = .zero) {
        let model = smartCratesModel
        model.evaluation?.cancel()
        guard !model.crates.isEmpty else {
            model.evaluation = nil
            return
        }
        model.evaluation = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            // Read after the wait, so the run sees the library and the plays
            // as they are when it starts.
            let generation = model.generation
            let crates = model.crates
            let library = model.library
            let stats = self.currentListeningStore().allStats
            let grouping = model.grouping.flatMap { $0.generation == generation ? $0.value : nil }
            let result = await Task.detached(priority: .userInitiated) {
                SmartCrateBatch.evaluate(crates, in: library, statsByPath: stats, grouping: grouping)
            }.value
            guard generation == model.generation else { return }
            // Worth keeping even when a newer request has replaced this run.
            model.grouping = (generation, result.grouping)
            guard !Task.isCancelled, crates == model.crates else { return }
            self.applySmartCrateEvaluation(result.memberships, generation: generation)
        }
    }

    private func applySmartCrateEvaluation(_ memberships: [String: SmartCrateMembership], generation: Int) {
        let model = smartCratesModel
        model.memberIDs = memberships.mapValues(\.trackIDs)
        let summaries = memberships.mapValues(\.summary)
        if summaries != model.summaries { model.summaries = summaries }

        // The browser is rebuilt only when who is in the crate changed, or the
        // tracks themselves did: a play that moved nothing must not cost the
        // owner their scroll position and selection.
        if case .smartCrate(let name) = currentSource,
           model.memberIDs[name] ?? [] != model.shownIDs || model.shownGeneration != generation
            || !model.shownIsEvaluated {
            drawSmartCrate(named: name)   // recounts the search matches too
        } else {
            refreshSmartCrateMatchCounts()
        }
    }

    // MARK: - Search

    /// The live query's matches changed (every keystroke): `matches` is the
    /// IDs of the local library's matching tracks, which the crates' own
    /// count has just worked out, or nil when nothing is typed.
    func updateSmartCrateMatchCounts(matching matches: Set<UUID>?) {
        smartCratesModel.searchMatches = matches
        refreshSmartCrateMatchCounts()
    }

    /// How many of each smart crate's tracks match the live query, for the
    /// sidebar. A set lookup per member: no track is matched against the
    /// query here, that was done once for the whole library. Also called when
    /// a smart crate's members change under a query that has not.
    func refreshSmartCrateMatchCounts() {
        let model = smartCratesModel
        guard let matches = model.searchMatches, !model.crates.isEmpty else {
            if model.matchCounts != nil { model.matchCounts = nil }
            return
        }
        var counts: [String: Int] = [:]
        for crate in model.crates {
            counts[crate.name] = (model.memberIDs[crate.name] ?? []).reduce(0) { $0 + (matches.contains($1) ? 1 : 0) }
        }
        if counts != model.matchCounts { model.matchCounts = counts }
    }

    // MARK: - The editor's readouts

    /// What a crate being edited would hold, counted off the main actor
    /// against the library as it is now. Nil when the task was cancelled.
    func smartCrateSummary(for draft: SmartCrate) async -> SmartCrateSummary? {
        let model = smartCratesModel
        let generation = model.generation
        let library = model.library
        let stats = currentListeningStore().allStats
        let grouping = model.grouping.flatMap { $0.generation == generation ? $0.value : nil }
        let result = await Task.detached(priority: .userInitiated) {
            SmartCrateBatch.evaluate([draft], in: library, statsByPath: stats, grouping: grouping)
        }.value
        if generation == model.generation { model.grouping = (generation, result.grouping) }
        guard !Task.isCancelled else { return nil }
        return result.memberships[draft.name]?.summary
    }

    /// The formats the library holds, for a Format rule's menu.
    func smartCrateFormatChoices() async -> [RuleChoice] {
        let library = smartCratesModel.library
        return await Task.detached(priority: .userInitiated) {
            SmartCrateEvaluator.formatChoices(in: library)
        }.value
    }
}
