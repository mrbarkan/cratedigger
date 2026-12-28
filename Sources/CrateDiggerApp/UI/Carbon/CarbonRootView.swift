import AppKit
import CrateDiggerCore
import SwiftUI

struct CarbonRootView: View {
    @AppStorage(AppearanceMode.userDefaultsKey) private var appearanceModeRaw: String = AppearanceMode.system.rawValue
    @ObservedObject var model: LibraryViewModel
    /// Driven by `MainWindowController`; watched by `ConsoleStageView`, not
    /// by this view.
    let stage: ConsoleStage
    @ObservedObject private var themeRegistry = ThemeRegistry.shared
    @State private var dropHint: PrepCrateDropHint? = nil

    private var mode: AppearanceMode {
        AppearanceMode(rawValue: appearanceModeRaw) ?? .system
    }

    /// Resolved the same way `CarbonThemed` resolves it — `body` sits
    /// *outside* the environment scope `.carbonThemed(mode:)` establishes for
    /// its child below (a view's own `@Environment` reads reflect what its
    /// parent set, never what it sets for its own descendants), so reading
    /// `@Environment(\.carbonGeometry)` here would silently stay at the
    /// default regardless of the active theme.
    private var geometry: CarbonGeometry {
        themeRegistry.resolvedTheme(for: PreferencesStore.shared.selectedThemeID)?.geometry ?? .standard
    }

    /// Resolved the same way and for the same reason as `geometry`: the panel's
    /// title is built out here, above the themed scope. Llama '97 calls a theme
    /// a skin — see `ThemeWord`.
    private func word(_ text: String) -> String {
        ThemeWord.inflect(
            text,
            themeID: themeRegistry.activeDefinition(for: PreferencesStore.shared.selectedThemeID)?.id
        )
    }

    var body: some View {
        ChassisLayer {
            // The display and the transport are the same views in both
            // layouts. See `ConsoleStageView`.
            ConsoleStageView(stage: stage)
        }
        .libraryPresentations()
        // The activity lamp is a titlebar accessory (MainWindowController) so
        // it sits in the actual titlebar strip, mirroring the traffic lights.
        .environmentObject(model)
        .environmentObject(model.artistProfilesModel)
        .environmentObject(model.smartCratesModel)
        .environmentObject(model.devicePages)
        .carbonThemed(mode: mode)
        // Whole-window Finder drop → straight into the Prep Crate, with a HUD
        // naming the destination while the drag hovers (and calling out
        // payloads that aren't records). Inner drop targets (crate/playlist
        // rows) sit deeper in the hierarchy and keep taking precedence.
        .onDrop(of: [.fileURL], delegate: PrepCrateDropDelegate(hint: $dropHint, model: model))
        .overlay(PrepCrateDropOverlay(hint: dropHint).carbonThemed(mode: mode))
        // Hosted at the root rather than in the inspector: the editor previews
        // by re-rendering the whole app, so it has to outlive any one pane's
        // visibility (collapsing the inspector mid-edit must not kill it).
        .carbonPanel(
            // Custom setter so *every* close route drops the draft — including
            // the window's red button, which bypasses DISCARD/SAVE. A draft
            // left behind keeps outranking `selectedThemeID`, which made the
            // THEME key look broken: it was switching themes correctly, but
            // the stale draft kept rendering over the top of them.
            isPresented: Binding(
                get: { model.showingThemeEditor },
                set: { isPresented in
                    model.showingThemeEditor = isPresented
                    guard !isPresented else { return }
                    // A Simple editor never holds a draft, and it asks about
                    // unapplied changes before it lets the panel close
                    // (`ThemeEditorSession.shouldClose`, via the panel's close
                    // guard), so by now there is nothing left to ask about.
                    ThemeRegistry.shared.discardDraft()
                    // The system color panel is app-global and outlives the
                    // swatch that opened it, so closing the editor leaves an
                    // orphaned picker floating over the app.
                    if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
                }
            ),
            title: word("Theme Editor"),
            // Advanced is deliberately narrow: it previews by letting you watch
            // the app behind it, so a panel wide enough to cover the browser
            // defeats its own purpose on a laptop screen. Simple and Advanced's
            // PREVIEW widen it for their 1:1 illustration (about 1060 pt for
            // Simple's full-window picture beside its controls) and Advanced
            // narrows again on the way back (`ThemeEditorWindowSizing`).
            minSize: NSSize(width: 296, height: 420),
            initialSize: NSSize(width: 340, height: 600),
            maxSize: NSSize(width: 1100, height: 1400),
            autosaveName: "cratedigger.panel.themeEditor"
        ) {
            ThemeEditorView().environmentObject(model)
        }
        .sheet(
            item: Binding(
                get: { model.appAlert },
                set: { model.appAlert = $0 }
            )
        ) { alert in
            // Re-apply the theme so the sheet's own environment carries the
            // Carbon palette and appearance, independent of propagation.
            CarbonAlertView(alert: alert)
                .carbonThemed(mode: mode)
        }
    }
}
