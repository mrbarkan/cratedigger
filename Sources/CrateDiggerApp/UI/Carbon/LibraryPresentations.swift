import AppKit
import CrateDiggerCore
import SwiftUI

/// Every sheet, panel and one-shot window trigger the app presents from
/// model state. They live on the root, above the layout switch, because the
/// compact player removes `MainShell` and the inspector from the tree: a
/// sheet attached there would never show, and a `carbonPanel` would close
/// on disappear but leave its model flag set, so it could never reopen.
private struct LibraryPresentations: ViewModifier {
    @Environment(\.carbon) private var theme
    @EnvironmentObject private var model: LibraryViewModel

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.showingAddStreamSheet) {
                AddStreamSheet()
            }
            .sheet(isPresented: $model.showingRecordDividerSheet) {
                RecordDividerSheet()
            }
            .sheet(isPresented: $model.showingOnboarding) {
                OnboardingView()
            }
            .sheet(isPresented: $model.showingWelcomeTour,
                   onDismiss: { model.welcomeTourDidDismiss() }) {
                WelcomeTourView()
            }
            .sheet(isPresented: $model.showingWhatsNew,
                   onDismiss: { model.whatsNewDidDismiss() }) {
                WhatsNewView()
            }
            // Edit Tags is a working panel: movable and resizable so it can sit
            // beside the browser instead of covering it.
            .carbonPanel(
                isPresented: Binding(
                    get: { model.tagEditTarget != nil },
                    set: { if !$0 { model.tagEditTarget = nil } }
                ),
                title: "Edit Tags",
                minSize: NSSize(width: 520, height: 420),
                initialSize: NSSize(width: 640, height: 620),
                maxSize: NSSize(width: 900,  height: 1000),
                autosaveName: "cratedigger.panel.editTags"
            ) {
                if let target = model.tagEditTarget {
                    MetadataEditorView(tracks: target.tracks).environmentObject(model)
                }
            }
            .sheet(isPresented: $model.showingEQEditor) {
                EqualizerEditorView()
            }
            // "View Artwork": a PDF booklet opens the rich page reader; everything
            // else (cover, booklet scans, inlay, disc, back, tray) flows through the
            // unified artwork navigator. Both float in their own window, so neither
            // disturbs the current source/selection. The album is a one-shot trigger.
            .onChange(of: model.artworkViewerAlbum) { album in
                guard let album else { return }
                if let booklet = album.booklet, case .pdf = booklet.source {
                    BookletWindowManager.shared.showBooklet(booklet,
                                                            albumTitle: album.title,
                                                            artistName: album.artistName,
                                                            theme: theme)
                } else {
                    ArtworkViewerPresenter.show(album: album, theme: theme, model: model)
                }
                model.artworkViewerAlbum = nil
            }
            // Artist Pictures (a device's context menu, Preferences ▸ Devices):
            // an AppKit sheet on the key window, from here so it opens in the
            // compact player too. One-shot, like the artwork viewer.
            .onChange(of: model.artistPicturesRequest) { profileID in
                guard let profileID else { return }
                model.artistPicturesRequest = nil
                guard let host = model.presentationHostViewController else {
                    AppLog.library.error("Artist Pictures has no window to present from")
                    return
                }
                ArtistPicturesSheetController.present(profileID: profileID, library: model, from: host)
            }
            // The Import Plays preview (a device's context menu, the DEVICES
            // screen, Preferences ▸ Devices). One-shot. Reading a device can
            // take a while, so the app may have no key window by then.
            .onChange(of: model.devicePlayImportRequest) { request in
                guard let request else { return }
                model.devicePlayImportRequest = nil
                guard let host = model.presentationHostViewController
                    ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })?.contentViewController else {
                    AppLog.library.error("Import Plays has no window to present from")
                    return
                }
                DevicePlayImportSheetController.present(request, model: model, from: host)
            }
            // The question before a SYNC removes anything from a device. One-shot.
            .onChange(of: model.deviceRemovalRequest?.id) { id in
                guard id != nil, let request = model.deviceRemovalRequest else { return }
                model.deviceRemovalRequest = nil
                DeviceRemovalSheetController.present(
                    request, model: model,
                    from: model.presentationHostViewController
                        ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })?.contentViewController)
            }
            // Convert Videos (File menu, a device's Send Videos…, videos
            // dropped on a device), and again by itself with the report when
            // the sheet was hidden during the run. One-shot.
            .onChange(of: model.videosSheetRequested) { requested in
                guard requested else { return }
                model.videosSheetRequested = false
                // An hour later the app may have no key window.
                guard let host = model.presentationHostViewController
                    ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })?.contentViewController else {
                    AppLog.library.error("Convert Videos has no window to present from")
                    return
                }
                VideosSheetController.present(model: model, from: host)
            }
            // The firmware sheet (Preferences ▸ Devices, the line on DEVICES).
            // Each request is a new model; one whose sheet is up stays there.
            .onChange(of: model.firmwareSheet.map(ObjectIdentifier.init)) { id in
                guard id != nil else { return }
                guard let host = model.presentationHostViewController
                    ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })?.contentViewController else {
                    AppLog.library.error("The firmware sheet has no window to present from")
                    model.firmwareSheet = nil
                    return
                }
                FirmwareSheetController.present(model: model, from: host)
            }
            // Edit Artist (the artist page's EDIT…, Choose Default…): an
            // AppKit sheet on the key window, from here so it opens in the
            // compact player too. One-shot.
            .onChange(of: model.artistEditRequest) { name in
                guard let name else { return }
                model.artistEditRequest = nil
                guard let host = model.presentationHostViewController else {
                    AppLog.library.error("Edit Artist has no window to present from")
                    return
                }
                EditArtistSheetController.present(name: name, model: model, from: host)
            }
            // The smart crate editor (File ▸ New Smart Crate…, the sidebar's
            // add menu, a smart crate's Edit Rules…): an AppKit sheet, from
            // here so it opens in the compact player too. One-shot.
            .onChange(of: model.smartCrateEditRequest) { request in
                guard let request else { return }
                model.smartCrateEditRequest = nil
                guard let host = model.presentationHostViewController else {
                    AppLog.library.error("The smart crate editor has no window to present from")
                    return
                }
                SmartCrateEditorSheetController.present(original: request.original, model: model, from: host)
            }
            // The artist photo viewer (the artist page's portrait). One-shot,
            // like the artwork viewer.
            .onChange(of: model.artistPhotoViewerRequest) { name in
                guard let name else { return }
                model.artistPhotoViewerRequest = nil
                ArtistPhotoViewerPresenter.show(name: name, theme: theme, model: model)
            }
            .onChange(of: model.fullScreenPlayerRequested) { requested in
                guard requested else { return }
                NowPlayingFullScreenPresenter.toggle(theme: theme, model: model)
                model.fullScreenPlayerRequested = false
            }
            // FIX TAGS conflict review — driven by the conflicts themselves so a
            // repair pass with no disagreements never flashes an empty panel.
            .carbonPanel(
                isPresented: Binding(
                    get: { !model.metadataRepairConflicts.isEmpty },
                    set: { if !$0 { model.metadataRepairConflicts = [] } }
                ),
                title: "Fix Tags",
                minSize: NSSize(width: 560, height: 400),
                initialSize: NSSize(width: 720, height: 560),
                maxSize: NSSize(width: 1100, height: 900),
                autosaveName: "cratedigger.panel.fixTags"
            ) {
                MetadataRepairSheetView().environmentObject(model)
            }
            // FIX TAGS online match review — same pattern: the matches are the state.
            .carbonPanel(
                isPresented: Binding(
                    get: { !model.metadataMatches.isEmpty },
                    set: { if !$0 { model.cancelMatchQueue() } }
                ),
                title: "Match Tags Online",
                minSize: NSSize(width: 620, height: 460),
                initialSize: NSSize(width: 820, height: 620),
                maxSize: NSSize(width: 1200, height: 950),
                autosaveName: "cratedigger.panel.matchTags"
            ) {
                MetadataMatchSheetView().environmentObject(model)
            }
            // The library assistant's tag proposals. Closing
            // the panel discards the proposal, the same as DISCARD.
            .carbonPanel(
                isPresented: Binding(
                    get: { model.assistantTagProposal != nil },
                    set: { if !$0 { model.discardAssistantTagProposal() } }
                ),
                title: "Assistant Tag Review",
                minSize: NSSize(width: 560, height: 400),
                initialSize: NSSize(width: 760, height: 600),
                maxSize: NSSize(width: 1200, height: 1000),
                autosaveName: "cratedigger.panel.assistantTags"
            ) {
                if let proposal = model.assistantTagProposal {
                    AssistantTagReviewSheet(proposal: proposal)
                        .id(proposal.id)
                        .environmentObject(model)
                }
            }
    }
}

extension View {
    func libraryPresentations() -> some View {
        modifier(LibraryPresentations())
    }
}
