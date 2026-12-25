import CrateDiggerCore
import NowPlayingFeed
import SwiftUI

// MARK: - Shared OLED palette

/// The OLED foreground family (#F5F1E6 by default) and helpers. Everything on
/// the glass is drawn from this + the Carbon accents (orange/sun/cyan/indigo/red).
///
/// The values live in `ActiveOLEDPalette`, written by `CarbonThemed.body` from
/// the active theme's `oledForeground`/`oledForegroundMuted`/`onAir` tokens
/// (same idempotent-global pattern as `ActiveThemeFonts`). The ~50 call sites
/// in this file default-parameter off these computed globals; default
/// parameters are evaluated per call and every pane re-renders when the theme
/// environment changes, so theme overrides propagate live without threading
/// `theme` through each call.
enum ActiveOLEDPalette {
    static var foreground = Color(red: 0.961, green: 0.945, blue: 0.902)
    static var muted = Color.white.opacity(0.55)
    static var onAir = Color(red: 1.0, green: 0.357, blue: 0.29)   // #ff5b4a
}
var oledFG: Color { ActiveOLEDPalette.foreground }
func oledFGo(_ opacity: Double) -> Color { oledFG.opacity(opacity) }
private var oledMuted: Color { ActiveOLEDPalette.muted }
private var onAirRed: Color { ActiveOLEDPalette.onAir }

// MARK: - Screen override

private struct OLEDScreenOverrideKey: EnvironmentKey {
    static let defaultValue: OLEDView? = nil
}

extension EnvironmentValues {
    /// Pins the glass to one screen regardless of `model.oledView`. The
    /// compact player sets `.nowPlaying`: the app keeps switching screens
    /// underneath (scans, rips, search) and the full window shows whichever
    /// it last chose when it comes back.
    var oledScreenOverride: OLEDView? {
        get { self[OLEDScreenOverrideKey.self] }
        set { self[OLEDScreenOverrideKey.self] = newValue }
    }
}

// MARK: - OLED display (one glass, three permanent zones)

/// The OLED reads as ONE physical device screen with fixed geometry, not
/// swappable cards: a persistent annunciator rail (top), a context zone whose
/// panes swap inside a fixed frame (center), and a 5-cell data rail (bottom).
/// Everything on the glass *snaps* between views — no crossfades.
struct OLEDDisplay: View {
    @Environment(\.carbon) private var theme
    @Environment(\.carbonGeometry) private var geometry
    @EnvironmentObject private var model: LibraryViewModel

    /// What the display's contents render against: the theme as-is, or its
    /// single-phosphor version when the theme asks for a monochrome panel.
    private var glassTheme: CarbonTheme {
        theme.oledMonochrome ? theme.monochromeGlass : theme
    }

    var body: some View {
        // The glass is the *background*, with the panes overlaid on it — not a
        // ZStack, which would size itself to whichever pane is tallest and let
        // a roomy pane (DEV) stretch the screen out of the header. An overlay
        // takes the glass's frame, so content that doesn't fit clips like a
        // real display instead of resizing the hardware.
        background
            // Top-aligned: a pane whose natural height beats the glass (a theme
            // whose fonts have taller line boxes, or a dialled-down header) must
            // clip at the bottom like a real display — centred, the overflow
            // shoved the annunciator rail off the top edge instead.
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    DisplayRail()
                    DisplayContext()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.top, 8)
                .padding(.horizontal, 18)
                .padding(.bottom, 4)
                // Real LCD, VFD and LED panels emit one colour, so a
                // monochrome theme hands the glass — and only the glass — a
                // palette whose accents *are* the phosphor. Doing it here
                // rather than at each of the ~46 accent reads below means the
                // panes never have to know, and it stays a colour change
                // rather than a filter over the finished screen.
                .environment(\.carbon, glassTheme)
            }
            // The display effects go *over* the finished screen, not under it:
            // a rake, a dot screen and a reflection are on the glass, so they
            // fall across the lit type as much as the dark panel between it.
            // (The rake used to sit under the panes, where it could only ever
            // texture the background.) All three are no-ops at 0.
            .scanlines(opacity: theme.oledScanlineOpacity)
            .carbonHalftone(theme.oledHalftoneAmount, on: theme.oledSurface)
            .carbonGlare(theme.oledGlareAmount)
            .clipShape(RoundedRectangle(cornerRadius: geometry.oledCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: geometry.oledCornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(theme.isDark ? 0.08 : 0.22), lineWidth: 1)
            )
            .compositingGroup()
            // The console's grain stops at the bezel: the glass is a separate
            // material with its own effects above (rake, dot screen, glare).
            .grainFree(cornerRadius: geometry.oledCornerRadius)
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: geometry.oledCornerRadius, style: .continuous)
            .fill(theme.oledSurface)
            .overlay(
                RoundedRectangle(cornerRadius: geometry.oledCornerRadius, style: .continuous)
                    .strokeBorder(theme.oledStrokeInner, lineWidth: 2)
            )
            .overlay(
                LinearGradient(
                    colors: [
                        Color.white.opacity(theme.isDark ? 0.04 : 0.08),
                        Color.clear,
                        theme.oledSurfaceShade
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .contentShadow(color: Color.black.opacity(0.5), radius: 6, y: 4)
    }
}

/// The context zone — the six panes swap inside a fixed frame. A plain switch
/// with no animation → the glass snaps like a real FL display.
private struct DisplayContext: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.oledScreenOverride) private var screenOverride

    var body: some View {
        ZStack {
            switch screenOverride ?? model.oledView {
            case .nowPlaying:  NowPlayingPane()
            case .conversion:  ConversionPane()
            case .scan:        ScanPane()
            case .remoteSync:  RemoteSyncPane()
            case .dub:       DubPane()
            case .devices:     DevicesPane()
            case .search:      SearchPane()
            case .stats:       StatsPane()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Annunciator rail + persistent transport strip

private struct DisplayRail: View {
    @Environment(\.carbon) private var theme
    @EnvironmentObject private var model: LibraryViewModel

    @Environment(\.oledScreenOverride) private var screenOverride

    private var v: OLEDView { screenOverride ?? model.oledView }
    private var radioLive: Bool { model.isRadioMode || model.isStreamActive }

    var body: some View {
        AnnunciatorRailRow {
            // What is playing leads the rail: the clock sits on the left edge
            // where it never moves, and the title grows right into the gap.
            RailLive(clock: model.playbackClock)
        } minis: { available in
            // Busy Signals: a mini for every job not on this screen. Its slot
            // takes width from the title above and adds no height (see
            // `BusyRailSlot`), so the rail never grows when a mini appears.
            BusyRailMinis(available: available)
        } annunciators: {
            RailAnnunciators(screen: v, radioLive: radioLive, onAirPulse: onAirPulse)
        }
        .padding(.bottom, 7)
        // Transient system notice (tag saves etc.) — snaps in on the rail
        // instead of interrupting the user with a modal alert.
        //
        // An overlay rather than a member of the HStack: in the flow it pushed
        // the transport strip sideways every time a notice came and went, and
        // it read as a third thing crammed after the annunciators rather than
        // as the display talking to you. Centred on the glass it is the one
        // thing the panel is saying, which is what a notice is.
        .overlay(alignment: .center) {
            if let notice = model.oledNotice {
                Text(notice)
                    .font(CarbonFont.mono(9, weight: .bold))
                    .tracking(1.8)
                    .foregroundStyle(theme.sun)
                    .shadow(color: theme.sun.opacity(0.55), radius: 6)
                    .lineLimit(1)
                    .fixedSize()
                    // A backing plate: the notice occludes whatever it lands
                    // on, Busy Signals minis included. Hiding the minis while
                    // a notice is up instead would blink them on every volume
                    // nudge and every FIX TAGS tick (spec §4).
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(theme.oledSurface)
                    .padding(.bottom, 7)
                    // Background work that finished while the user was
                    // elsewhere gets the annunciators' attention blink; a
                    // notice they asked for stays still.
                    .modifier(AnnBlink(mode: model.oledNoticeBlinks ? .flash : .none))
            }
        }
        .overlay(
            Rectangle().fill(oledFGo(0.09)).frame(height: 1),
            alignment: .bottom
        )
    }

    /// ON AIR animation: fast flash while a stream is buffering, slow breathe
    /// while it's actually on the air, steady when radio is merely selected.
    ///
    /// Keyed on the *stream* being live, not on `radioLive`: `playbackState` is
    /// shared with local playback, so browsing Radio with a record on kept the
    /// lamp breathing after the stream had been stopped.
    private var onAirPulse: AnnPulse {
        guard model.isStreamActive else { return .none }
        switch model.playbackState {
        case .loading: return .flash
        case .playing: return .breathe
        default:       return .none
        }
    }
}

/// The rail's flow: what is playing, the Busy Signals slot, and the
/// annunciators pinned to the far edge. Model-free, so `BusyRailMinisTests`
/// lays out exactly this row with fixture parts.
///
/// It measures three widths and hands the minis what is left of the rail
/// after the annunciators and `RailLiveContent`'s floor (`RailLiveFloorKey`),
/// so a mini only appears where it fits without pushing the row past the
/// glass. The floor is measured rather than assumed: a theme's mono override
/// can be far wider than JetBrains Mono (Llama '97's PixelOperatorMono8 is a
/// full em per glyph: ≈ 270 pt off NOW against ≈ 184).
struct AnnunciatorRailRow<Live: View, Minis: View, Annunciators: View>: View {
    private let live: Live
    private let minis: (CGFloat) -> Minis
    private let annunciators: Annunciators

    @State private var railWidth: CGFloat = 0
    @State private var annunciatorWidth: CGFloat = 0
    @State private var liveFloor: CGFloat = 0

    /// `minis` receives the width it may occupy (`BusyRailSlot.available`).
    init(@ViewBuilder live: () -> Live,
         @ViewBuilder minis: @escaping (CGFloat) -> Minis,
         @ViewBuilder annunciators: () -> Annunciators) {
        self.live = live()
        self.minis = minis
        self.annunciators = annunciators()
    }

    var body: some View {
        HStack(spacing: 0) {
            // No Spacer: this block takes the whole remainder of the rail
            // itself, so the annunciators stay pinned to the far edge.
            live
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, RailLiveContent.trailing)

            minis(BusyRailSlot.available(railWidth: railWidth,
                                         annunciatorWidth: annunciatorWidth,
                                         liveFloor: liveFloor + RailLiveContent.trailing))

            // Every mode permanently printed on the glass.
            annunciators
                .background(WidthReader<AnnunciatorWidthKey>())
        }
        // The width the rail is given, not the width its row takes: were the
        // row ever to overflow, measuring the row would report the overflow
        // as room and hand the minis more of it.
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(WidthReader<RailWidthKey>())
        .onPreferenceChange(RailWidthKey.self) { railWidth = $0 }
        .onPreferenceChange(AnnunciatorWidthKey.self) { annunciatorWidth = $0 }
        .onPreferenceChange(RailLiveFloorKey.self) { liveFloor = $0 }
    }
}

/// Every annunciator, each lit in its own accent (the same color the
/// display-toggle strip glows — see `OLEDView.accent`).
struct RailAnnunciators: View {
    let screen: OLEDView
    let radioLive: Bool
    let onAirPulse: AnnPulse

    @Environment(\.carbon) private var theme

    var body: some View {
        HStack(spacing: 12) {
            ann("NOW", lit: screen == .nowPlaying, color: OLEDView.nowPlaying.accent(theme))
            ann("CNVRT", lit: screen == .conversion, color: OLEDView.conversion.accent(theme))
            ann("SCAN", lit: screen == .scan, color: OLEDView.scan.accent(theme))
            ann("SYNC", lit: screen == .remoteSync, color: OLEDView.remoteSync.accent(theme))
            ann("DUB", lit: screen == .dub, color: OLEDView.dub.accent(theme))
            ann("DEV", lit: screen == .devices, color: OLEDView.devices.accent(theme))
            ann("SRCH", lit: screen == .search, color: OLEDView.search.accent(theme))
            ann("STAT", lit: screen == .stats, color: OLEDView.stats.accent(theme))
            ann("ON AIR", lit: radioLive, color: theme.onAir, pulse: onAirPulse)
        }
    }

    /// One printed annunciator segment: ghost when inactive, lit (color + glow)
    /// when its view is active. Segments snap — no fade.
    private func ann(_ label: String, lit: Bool, color: Color, pulse: AnnPulse = .none) -> some View {
        HStack(spacing: 5) {
            AnnDot(lit: lit, color: color)
            Text(label)
                .font(CarbonFont.mono(8, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(lit ? color : oledFGo(0.16))
                .shadow(color: lit ? color.opacity(0.55) : .clear, radius: lit ? 7 : 0)
        }
        .fixedSize()
        .modifier(AnnBlink(mode: lit ? pulse : .none))
    }
}

/// `RailLiveContent`'s floor: the width its parts that never shrink take, so
/// the minis leave it alone (see `AnnunciatorRailRow`).
private struct RailLiveFloorKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The annunciator rail's own width, and its annunciator block's.
private struct RailWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct AnnunciatorWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Reports its view's width under `Key`, for a `background`.
private struct WidthReader<Key: PreferenceKey>: View where Key.Value == CGFloat {
    var body: some View {
        GeometryReader { Color.clear.preference(key: Key.self, value: $0.size.width) }
    }
}

/// How an annunciator animates: `.breathe` is the slow on-air pulse, `.flash`
/// the fast attention blink used while a stream is still connecting.
enum AnnPulse { case none, breathe, flash }

/// Opacity animation for a whole annunciator (dot + label). Restarts cleanly
/// when the mode changes (loading → playing swaps flash for breathe).
///
/// Opacity only, so Reduce Motion leaves it on: it is the lamp's message
/// (connecting, on the air), not decoration. It does stop while no window is
/// on screen: ON AIR breathes for as long as a stream plays, which can be
/// hours, and a repeating animation nobody can see still costs a redraw
/// every frame. The same `AppVisibility` gate halts the matrix and the disc.
private struct AnnBlink: ViewModifier {
    let mode: AnnPulse
    @ObservedObject private var visibility = AppVisibility.shared
    @State private var dim = false

    /// Half a blink: 0.44 s on-off while connecting (a little over 2 Hz, well
    /// under the 3 Hz flash threshold), a 1.4 s breath while on the air.
    private static let flashHalfPeriod = 0.22
    private static let breatheHalfPeriod = 0.7

    /// The pulse actually running: none while the app is out of sight.
    private var running: AnnPulse { visibility.isVisible ? mode : .none }

    func body(content: Content) -> some View {
        content
            .opacity(dim ? (running == .flash ? 0.2 : 0.4) : 1.0)
            .onAppear(perform: restart)
            .onChange(of: running) { _ in restart() }
    }

    private func restart() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { dim = false }
        guard running != .none else { return }
        let period = running == .flash ? Self.flashHalfPeriod : Self.breatheHalfPeriod
        withAnimation(.easeInOut(duration: period).repeatForever(autoreverses: true)) { dim = true }
    }
}

/// The annunciator dot — 5px, ghost or lit. Pulsing happens at the whole-
/// annunciator level (`AnnBlink`), so the dot itself is static.
private struct AnnDot: View {
    let lit: Bool
    let color: Color

    var body: some View {
        Circle()
            .fill(lit ? color : oledFGo(0.09))
            .frame(width: 5, height: 5)
            .shadow(color: lit ? color : .clear, radius: lit ? 5 : 0)
    }
}

/// The persistent transport strip: what's playing and how far in.
///
/// It carries only what the rest of the screen isn't already saying. On the
/// nowPlaying view the title and the clock are on the pane itself, so the strip
/// just names the screen (NOW PLAYING) — on every other view this rail is the
/// *only* place playback is visible, so the clock and the title come back.
///
/// The progress bar used to live here too, squeezed between the clocks. It has
/// moved down to the top edge of the cell rail (`OLEDProgressLine`), where it
/// spans the whole glass instead of a 240pt slot and stops competing with the
/// notice for the middle of the rail. The VOL meter that sat in the corner is
/// gone as well: volume is a control, it belongs on the footer fader that sets
/// it, and repeating it on the glass said nothing the fader wasn't already
/// showing.
private struct RailLive: View {
    @EnvironmentObject private var model: LibraryViewModel
    // Playback time lives on the isolated clock; observe it to keep ticking.
    @ObservedObject var clock: PlaybackClock

    @Environment(\.oledScreenOverride) private var screenOverride

    var body: some View {
        RailLiveContent(
            showsClock: (screenOverride ?? model.oledView) != .nowPlaying,
            now: model.displayedCurrentTime.asClockPadded,
            total: model.playbackDuration.asClockPadded,
            // Only when something is loaded: the title falls back to the
            // selected track, which isn't playing.
            hasTrack: model.nowPlayingTrack != nil,
            // The centred notice owns the middle of the rail while it's up,
            // and the title is the only element long enough to run under it.
            // Yield rather than overlap; the title is back a couple of
            // seconds later.
            showsTitle: model.oledNotice == nil,
            title: (model.nowPlayingTrack?.track.title ?? model.selectedTrack?.track.title ?? "—").uppercased()
        )
    }
}

/// `RailLive`'s row, model-free so the rail's layout can be tested.
///
/// It reports its floor under `RailLiveFloorKey`: the parts that never shrink
/// (the clock or the "NOW PLAYING" label, the "NOW PLAYING:" prefix) with the
/// gaps between them and the title's "…". Measured from a hidden copy of
/// those parts, so it is right for whatever mono the theme draws with. The
/// floor counts the title even while a notice hides it, so a notice coming
/// and going never makes a mini appear and vanish.
struct RailLiveContent: View {
    /// Between the clock and the title, and between the prefix and the title.
    static let clockGap: CGFloat = 12
    static let prefixGap: CGFloat = 6
    /// Before the Busy Signals slot or the annunciators.
    static let trailing: CGFloat = 14

    /// Every screen but NOW: the clock and the title. On NOW, where the pane
    /// already shows both, only the screen's name.
    let showsClock: Bool
    let now: String
    let total: String
    /// Whether "NOW PLAYING:" prefixes the title.
    let hasTrack: Bool
    let showsTitle: Bool
    let title: String

    @Environment(\.carbon) private var theme

    var body: some View {
        HStack(spacing: Self.clockGap) {
            lead

            if showsClock && showsTitle {
                HStack(spacing: Self.prefixGap) {
                    if hasTrack { prefix }
                    Text(title)
                        .tracking(1.08)
                        .foregroundStyle(theme.orange)
                        .shadow(color: theme.orange.opacity(0.4), radius: 6)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(CarbonFont.mono(9, weight: .bold))
                // Takes whatever the clock doesn't: a long title is what
                // the spare width on this rail is *for*.
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if showsClock {
                // Hold the rail open so the annunciators don't drift inward
                // as a notice comes and goes.
                Spacer(minLength: 0)
            }
        }
        .background(alignment: .leading) { floorTemplate }
    }

    /// Elapsed over total, as one reading. They used to flank the progress
    /// bar; with the bar gone they'd read as two loose numbers, so the slash
    /// holds them together.
    ///
    /// First on the rail, so the clock is anchored to the left edge and stays
    /// put while the title beside it changes length or yields to a notice.
    @ViewBuilder private var lead: some View {
        if showsClock {
            OLEDTimeReading(now: now, total: total)
        } else {
            // The NOW screen's own name, in the corner where every other
            // view keeps its clock.
            Text("NOW PLAYING")
                .font(CarbonFont.mono(9, weight: .bold))
                .tracking(1.08)
                .foregroundStyle(oledFGo(0.4))
                .fixedSize()
        }
    }

    private var prefix: some View {
        Text("NOW PLAYING:")
            .tracking(1.08)
            .foregroundStyle(oledFGo(0.4))
            .fixedSize()
    }

    /// The row at its narrowest, the title cut to its "…", never drawn.
    private var floorTemplate: some View {
        HStack(spacing: Self.clockGap) {
            lead
            if showsClock {
                HStack(spacing: Self.prefixGap) {
                    if hasTrack { prefix }
                    Text("…").tracking(1.08)
                }
                .font(CarbonFont.mono(9, weight: .bold))
            }
        }
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
        .background(WidthReader<RailLiveFloorKey>())
    }
}

/// Elapsed over total as one small reading (`00:26 / 02:04`): on the rail for
/// every view but NOW, and under the artist line on NOW itself. The slash holds
/// the two numbers together so they don't read as loose figures.
private struct OLEDTimeReading: View {
    let now: String
    let total: String
    var size: CGFloat = 9

    var body: some View {
        HStack(spacing: 4) {
            Text(now)
                .foregroundStyle(oledFG)
            Text("/")
                .foregroundStyle(oledFGo(0.25))
            Text(total)
                .foregroundStyle(oledFGo(0.4))
        }
        .font(CarbonFont.mono(size, weight: .bold))
        .fixedSize()
    }
}

// MARK: - Pane scaffold + shared parts

/// Every pane shares one composition: a headline row (titles left / numeric
/// readout right), an optional ticker just above the cell rail, and the 5-cell
/// data rail pinned to the bottom.
///
/// A job screen's panes also pass `picture`, the Busy Signals record the
/// ledger wants drawn there (`model.busyPicture(on:)`), and the pane then
/// makes room for it (`BusyPictureBand`). With nil the body is the plain
/// composition, untouched, so every idle pane stays pixel-identical.
private struct OLEDPaneScaffold<Headline: View, Readout: View, Ticker: View, Cells: View>: View {
    var picture: BusyJobRecord? = nil
    @ViewBuilder var headline: () -> Headline
    @ViewBuilder var readout: () -> Readout
    @ViewBuilder var ticker: () -> Ticker
    @ViewBuilder var cells: () -> Cells

    var body: some View {
        if let picture {
            BusyPictureBand(headline: headline, readout: readout, ticker: ticker, cells: cells) {
                // Keyed by the record, so a new job starts a fresh timeline,
                // while DubPane's 1 s TimelineView re-running this body does
                // not restart the one already going.
                BusyPictureView(recordID: picture.id)
                    .id(picture.id)
            }
        } else {
            OLEDPaneStack(headline: headline, readout: readout, ticker: ticker, cells: cells)
        }
    }
}

/// The plain pane composition: headline row, spacer, ticker, cell rail. Shared
/// by an idle pane and by a job pane whose picture was dropped, so the two can
/// never drift apart.
///
/// When the content is taller than the glass (a short theme header, taller
/// line boxes) the stack overflows as one piece, from the top: the cell rail
/// is pushed down and clips at the glass edge, and nothing is ever drawn over
/// it.
private struct OLEDPaneStack<Headline: View, Readout: View, Ticker: View, Cells: View>: View {
    @ViewBuilder var headline: () -> Headline
    @ViewBuilder var readout: () -> Readout
    @ViewBuilder var ticker: () -> Ticker
    @ViewBuilder var cells: () -> Cells

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 24) {
                headline().frame(maxWidth: .infinity, alignment: .leading)
                readout()
            }
            Spacer(minLength: 8)
            ticker()
            cells()
        }
        .padding(.top, OLEDPaneMetrics.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The pane's fixed geometry around its content.
enum OLEDPaneMetrics {
    /// Space between the screen rail and a pane's headline.
    static let topInset: CGFloat = 6
}

private struct BusyPictureShownKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside a job pane while a Busy Signals picture is actually laid
    /// out beside its text: set by `BusyPictureBand` from the frame it drew,
    /// never from whether a record exists, so a picture dropped for room hands
    /// the pane its full width back. `DSPTicker` reads it to drop its
    /// fixed-size meta, which with the prefix is wider than the room beside a
    /// picture (spec §5).
    var busyPictureShown: Bool {
        get { self[BusyPictureShownKey.self] }
        set { self[BusyPictureShownKey.self] = newValue }
    }
}

/// A job pane while it hosts a Busy Signals picture, laid out the way
/// `NowPlayingScaffold` lays out its band (spec §5).
///
/// - **The band** is the room above the cell rail: the pane's size less its
///   top inset and the 48 pt rail. It is *measured*, never imposed on the
///   content: the text column is the same stack as the plain pane's, so when
///   it does not fit it overflows the way the plain pane does, rail pushed
///   down and clipped at the glass, never overprinted.
/// - **The picture** hangs off the cell rail's grid, at the text edge of the
///   third cell, and stands from the title's cap height down to the rail, as
///   the NOW matrix does. `BusyPictureLayout` sizes it, and drops it when the
///   band is too short (a theme with a short header) or too narrow for the
///   readout to keep its room; the pane is then exactly `OLEDPaneStack`.
/// - **The headline and the ticker** stop at the rail's own gutter before the
///   picture: an explicit `maxWidth`, not trailing padding, because the
///   readout shares the headline's row and padding would take its width a
///   second time. A part that cannot shrink that far (`DSPTicker`'s
///   fixed-size prefix in a window dragged below its minimum) is cut at the
///   gutter rather than drawn under the picture.
/// - **The readout** keeps its place at the right, bottom-aligned with the
///   headline.
///
/// Internal rather than private so the snapshot tests can render it with
/// fixture content, without a view model.
struct BusyPictureBand<Headline: View, Readout: View, Ticker: View, Cells: View, Picture: View>: View {
    @ViewBuilder var headline: () -> Headline
    @ViewBuilder var readout: () -> Readout
    @ViewBuilder var ticker: () -> Ticker
    @ViewBuilder var cells: () -> Cells
    @ViewBuilder var picture: () -> Picture

    /// The cell whose text the picture starts at.
    static var pictureColumn: Int { 2 }

    /// The band above the cell rail in a pane this size.
    static func bandSize(inPane paneSize: CGSize) -> CGSize {
        CGSize(width: paneSize.width,
               height: max(paneSize.height - OLEDPaneMetrics.topInset - OLEDCells.footprint, 0))
    }

    /// Where the picture goes in a band this size, or nil when it is dropped.
    static func pictureFrame(in bandSize: CGSize) -> CGRect? {
        BusyPictureLayout.frame(bandSize: bandSize,
                                leading: OLEDCells.textLeading(ofColumn: pictureColumn, in: bandSize.width),
                                topInset: NPTitles.capTopInset())
    }

    /// How wide the headline and the ticker may run beside a picture at
    /// `frame`: up to the rail's gutter before it, as a cell's text does.
    static func textWidth(beside frame: CGRect) -> CGFloat {
        max(frame.minX - OLEDCells.cellPadding * 2, 0)
    }

    var body: some View {
        GeometryReader { geo in
            Group {
                if let frame = Self.pictureFrame(in: Self.bandSize(inPane: geo.size)) {
                    withPicture(at: frame)
                } else {
                    OLEDPaneStack(headline: headline, readout: readout, ticker: ticker, cells: cells)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    private func withPicture(at frame: CGRect) -> some View {
        let textWidth = Self.textWidth(beside: frame)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                headline()
                    .frame(maxWidth: textWidth, alignment: .leading)
                    .modifier(GutterCut(width: textWidth))
                Spacer(minLength: 0)
                readout()
            }
            Spacer(minLength: 8)
            ticker()
                .frame(maxWidth: textWidth, alignment: .leading)
                .modifier(GutterCut(width: textWidth))
            cells()
        }
        // The band's origin is the stack's: the picture rides with the text,
        // so an overflowing stack moves both and the rail stays clear.
        .overlay(alignment: .topLeading) {
            picture()
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
        }
        .environment(\.busyPictureShown, true)
        .padding(.top, OLEDPaneMetrics.topInset)
    }
}

/// Cuts a text part off at the gutter before the picture. A frame's
/// `maxWidth` cannot stop a child that refuses to shrink (it takes the
/// child's width instead), so the cut is a mask of the exact width, with
/// slack above, below and to the left, so ascenders and glow (DEV's glyph
/// starts at x = 0) are left alone; only the gutter edge cuts.
private struct GutterCut: ViewModifier {
    let width: CGFloat

    func body(content: Content) -> some View {
        content.mask(alignment: .leading) {
            Rectangle()
                .frame(width: width + 12)
                .padding(.leading, -12)
                .padding(.vertical, -12)
        }
    }
}

/// The big thin track title + uppercase sub line (np-titles).
private struct NPTitles: View {
    let title: String
    let sub: String
    var titleColor: Color = oledFG
    var titleSize: CGFloat = Self.defaultTitleSize
    /// System messages (the idle nudge) render oblique so they can never be
    /// mistaken for a track title.
    var titleItalic: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(CarbonFont.display(titleSize, weight: .thin))
                .italic(titleItalic)
                .tracking(-0.4)
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Text(sub)
                .font(CarbonFont.mono(9.5, weight: .semibold))
                .tracking(1.9)
                .textCase(.uppercase)
                .foregroundStyle(oledMuted)
                .lineLimit(1)
        }
    }

    static let defaultTitleSize: CGFloat = 44

    /// From the top of the title's line to the top of its capitals, in the
    /// display face the theme is drawing with: where something set beside the
    /// title has to start to stand as tall as its type.
    static func capTopInset(titleSize: CGFloat = defaultTitleSize) -> CGFloat {
        (CarbonFont.displayAscent - CarbonFont.displayCapHeight) * titleSize
    }
}

/// The large thin clock/number readout (np-clock): big `now` + smaller `tot`.
private struct NPClock: View {
    @Environment(\.carbon) private var theme
    let now: String
    let tot: String
    var nowColor: Color = oledFG
    var totColor: Color = oledFGo(0.4)
    var nowSize: CGFloat = 34

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(now)
                .font(CarbonFont.display(nowSize, weight: .thin))
                .foregroundStyle(nowColor)
                .shadow(color: theme.orange.opacity(nowColor == oledFG ? 0.28 : 0), radius: 7)
            if !tot.isEmpty {
                Text(tot)
                    .font(CarbonFont.mono(12, weight: .semibold))
                    .tracking(1.7)
                    .foregroundStyle(totColor)
            }
        }
    }
}

/// The NOW screen's LED matrix: 12 × 6 segments laid out by `MatrixLayout` in
/// whatever frame the pane gives it (see `NowPlayingScaffold`). It owns its
/// driver, so the timer exists only while the matrix is on the glass. Which
/// animation it plays is `LibraryViewModel.matrixAnimation`; a change swaps
/// the driver's animation live, from a dark matrix. Decorative, so VoiceOver
/// skips it.
private struct OLEDMatrix: View {
    @EnvironmentObject private var model: LibraryViewModel
    @StateObject private var meters = MeterDriver()

    var body: some View {
        // The canvas only sees the frame and the kind (for the dark print's
        // tint), so a view-model change that leaves the picture alone does not
        // redraw it.
        OLEDMatrixCanvas(frame: meters.frame, kind: model.matrixAnimation)
            .accessibilityHidden(true)
            .onAppear {
                // Locals, so the providers' weak captures are the only ones.
                let model = self.model
                meters.spectrumProvider = { [weak model] in model?.currentPlaybackSpectrum() ?? [] }
                meters.levelsProvider = { [weak model] in model?.currentPlaybackLevels() ?? (0, 0) }
                meters.animation = model.matrixAnimation.make()
                syncRunning()
            }
            .onChange(of: model.playbackState) { _ in syncRunning() }
            .onChange(of: model.matrixAnimation) { kind in
                meters.animation = kind.make()
                syncRunning()
            }
            .onDisappear { meters.halt() }
    }

    private func syncRunning() {
        if model.playbackState == .playing { meters.start() } else { meters.stop() }
    }
}

/// Draws one `MatrixFrame` as LED segments (`MatrixLayout`). The panel has
/// two inks, the way a hardware meter has colour zones: a cell is cyan below
/// `MatrixCell.hotHeat` and Meter High (`meterHot`, the accent unless a theme
/// pins it) at or above it, never a blend of the two. Each animation decides
/// which way the heat runs (up a column, along a bar, in from the edge), so
/// the view only ever asks which ink a cell means.
///
/// A lit cell glows in its own ink, brighter as its intensity rises, and a
/// cell at full intensity is the peak, its ink lifted a step towards the
/// theme's bright version of it. An unlit cell is a faint print of the ink it
/// would light in: its heat is always 0 in the frame, so the ink comes from
/// the kind's `restingHeat`, which is what lets the dark grid shade the same
/// way the animation does.
///
/// A monochrome panel has one phosphor, so there the cells are OLED ink, told
/// apart by intensity alone.
///
/// Cells are filled in groups, one path per colour, not one fill per cell:
/// the canvas redraws up to 30 times a second while music plays, and most
/// cells share a colour with others (a whole dark row of a VU, a whole ring).
private struct OLEDMatrixCanvas: View {
    @Environment(\.carbon) private var theme
    let frame: MatrixFrame
    let kind: MatrixAnimationKind

    /// The VU bars' body intensity: a cell this bright or brighter draws its
    /// ink at full body strength, and a fading ring dims from there.
    private static let fullBody = 0.75
    /// How strongly a bar's body draws, below the peak's full ink, so the
    /// peak reads as a cap without changing colour.
    private static let bodyOpacity = 0.82
    /// The dark grid's print. Faint enough that in a quiet passage the matrix
    /// recedes instead of sitting beside the title as a rectangle.
    private static let restingOpacity = 0.05
    /// How far a peak's ink moves towards the theme's bright version of it.
    private static let peakLift = 0.35

    /// A lit cell's glow: which ink, and how strongly.
    private struct Glow: Hashable {
        var hot: Bool
        var strength: Double
    }

    /// Monochrome ink for one cell: 7% unlit, and 0.55 to 0.85 when lit. A VU
    /// bar's body (0.75) and its peak (1) land on the two ends, the levels the
    /// meter has always used; a fading ring steps down between them and then
    /// goes out. Nothing lit falls below 0.55, so a dim cell never passes for
    /// a dark one on a panel with only one colour to tell them apart.
    static func monochromeInk(_ intensity: Double) -> Double {
        guard intensity > 0 else { return 0.07 }
        let aboveBody = min(max((intensity - fullBody) / (1 - fullBody), 0), 1)
        return 0.55 + (0.85 - 0.55) * aboveBody
    }

    var body: some View {
        Canvas { context, size in
            let layout = MatrixLayout(size: size)
            guard !layout.isEmpty else { return }
            let radius = min(layout.segment.height * 0.18, 2)

            /// The cells `key` picks out, one path per key. Segments never
            /// overlap, so filling a group's path paints exactly what filling
            /// each of its cells would.
            func grouped<Key: Hashable>(by key: (MatrixCell, Int, Int) -> Key?) -> [Key: Path] {
                var groups: [Key: Path] = [:]
                for row in 0..<MatrixFrame.rows {
                    for column in 0..<MatrixFrame.columns {
                        guard let k = key(frame[column: column, row: row], column, row) else { continue }
                        groups[k, default: Path()].addPath(
                            Path(roundedRect: layout.rect(column: column, row: row),
                                 cornerRadius: radius, style: .continuous))
                    }
                }
                return groups
            }

            if theme.oledMonochrome {
                // Quantised intensities give at most nine inks.
                for (ink, path) in grouped(by: { cell, _, _ in Self.monochromeInk(cell.intensity) }) {
                    context.fill(path, with: .color(oledFGo(ink)))
                }
                return
            }

            func ink(hot: Bool) -> Color { hot ? theme.meterHot : theme.cyan }
            let coolPeak = HeatRamp(from: theme.cyan, to: theme.cyanGlow).color(at: Self.peakLift)
            let hotPeak = HeatRamp(from: theme.meterHot, to: theme.meterHotHi).color(at: Self.peakLift)

            let unlit = grouped { cell, column, row in
                cell.intensity == 0 ? MatrixCell.isHot(heat: kind.restingHeat(column: column, row: row)) : nil
            }
            for (hot, path) in unlit {
                context.fill(path, with: .color(ink(hot: hot).opacity(Self.restingOpacity)))
            }

            // One layer per ink, so each glows in its own colour rather than
            // a cyan bar haloed in orange.
            let lit = grouped { cell, _, _ in
                cell.intensity > 0 && cell.intensity < 1
                    ? Glow(hot: MatrixCell.isHot(heat: cell.heat),
                           strength: min(cell.intensity / Self.fullBody, 1) * Self.bodyOpacity)
                    : nil
            }
            let peaks = grouped { cell, _, _ in cell.intensity >= 1 ? MatrixCell.isHot(heat: cell.heat) : nil }
            for hot in [false, true] {
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: ink(hot: hot).opacity(0.55), radius: 3))
                    for (glow, path) in lit where glow.hot == hot {
                        layer.fill(path, with: .color(ink(hot: hot).opacity(glow.strength)))
                    }
                    if let path = peaks[hot] {
                        layer.fill(path, with: .color(hot ? hotPeak : coolPeak))
                    }
                }
            }
        }
    }
}

/// Two theme colours and the straight line between them in sRGB, for
/// colouring a cell by its heat. The ends are converted once per draw; each
/// cell is then three multiply-adds, not a colour-space conversion.
private struct HeatRamp {
    private let start: Color
    private let from: (r: Double, g: Double, b: Double, a: Double)?
    private let to: (r: Double, g: Double, b: Double, a: Double)?

    init(from start: Color, to end: Color) {
        self.start = start
        from = Self.components(start)
        to = Self.components(end)
    }

    func color(at heat: Double) -> Color {
        // A colour that can't be brought into sRGB leaves the cool end, the
        // better wrong answer than a hole in the grid.
        guard let from, let to else { return start }
        let t = min(max(heat, 0), 1)
        return Color(.sRGB,
                     red: from.r + (to.r - from.r) * t,
                     green: from.g + (to.g - from.g) * t,
                     blue: from.b + (to.b - from.b) * t,
                     opacity: from.a + (to.a - from.a) * t)
    }

    private static func components(_ color: Color) -> (r: Double, g: Double, b: Double, a: Double)? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return (Double(rgb.redComponent), Double(rgb.greenComponent),
                Double(rgb.blueComponent), Double(rgb.alphaComponent))
    }
}

/// One cell in the bottom data rail.
private struct OLEDCellData: Identifiable {
    let key: String
    let value: String
    let sub: String
    var valueColor: Color = oledFG
    var id: String { key }
}

/// The 5-cell data rail (np-cells) — equal-width cells with hairline separators,
/// pinned to the bottom of every pane.
///
/// The rail is *fixed hardware*: always five columns at a fixed height, so the
/// hairlines land on the same pixels whatever pane is on the glass. A pane with
/// less to say (SYNC has three facts, a device sync four) leaves the spare
/// columns blank rather than re-spacing the rail, and the fixed height stops a
/// long value's `minimumScaleFactor` from shrinking the row under the lines.
private struct OLEDCells: View {
    @EnvironmentObject private var model: LibraryViewModel
    let cells: [OLEDCellData]

    init(_ cells: [OLEDCellData]) {
        self.cells = cells
    }

    /// Column count and rail height are the panel's geometry, not the content's.
    static let columns = 5
    private static let railHeight: CGFloat = 42
    /// How much of a pane's height the rail takes: the rail itself plus the
    /// 6 pt gap above it, which carries the progress line.
    static let footprint: CGFloat = railHeight + 6
    /// Space between a divider and the text on either side of it.
    static let cellPadding: CGFloat = 10
    private static let dividerWidth: CGFloat = 1

    /// Where column `index`'s text starts, from the rail's leading edge, in a
    /// rail `width` wide. The HStack below offers every cell the same share of
    /// what the dividers leave, so this is exact rather than estimated; the NOW
    /// pane uses it to hang its matrix off the same verticals.
    static func textLeading(ofColumn index: Int, in width: CGFloat) -> CGFloat {
        guard index > 0 else { return 0 }
        let cellWidth = (width - CGFloat(columns - 1) * dividerWidth) / CGFloat(columns)
        return CGFloat(index) * (cellWidth + dividerWidth) + cellPadding
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<max(Self.columns, cells.count), id: \.self) { i in
                if i > 0 {
                    Rectangle().fill(oledFGo(0.12)).frame(width: Self.dividerWidth).padding(.vertical, 1)
                }
                if i < cells.count {
                    cell(cells[i], leading: i > 0)
                } else {
                    Color.clear.frame(maxWidth: .infinity)
                }
            }
        }
        .frame(height: Self.railHeight, alignment: .top)
        .padding(.top, Self.footprint - Self.railHeight)
        .overlay(OLEDProgressLine(clock: model.playbackClock), alignment: .top)
    }

    private func cell(_ c: OLEDCellData, leading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(c.key.uppercased())
                .font(CarbonFont.mono(7.5, weight: .semibold))
                .tracking(1.65)
                .foregroundStyle(oledFGo(0.45))
            Text(c.value)
                .font(CarbonFont.mono(13, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(c.valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(c.sub.uppercased())
                .font(CarbonFont.mono(7.5, weight: .semibold))
                .tracking(1.35)
                .foregroundStyle(oledFGo(0.55))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, Self.cellPadding)
        .padding(.leading, leading ? Self.cellPadding : 0)
    }
}

/// The playback position, drawn as the cell rail's own top edge.
///
/// It is the hairline that was always there — it just fills in orange as the
/// track plays. Down here it spans the full width of the glass, which is both
/// more resolution than the old 240pt slot in the rail and one fewer thing
/// crowding the middle of that rail. It stays a hairline: this is a rule that
/// happens to report a position, not a control, and a thicker bar would read as
/// something you could drag.
private struct OLEDProgressLine: View {
    @Environment(\.carbon) private var theme
    @EnvironmentObject private var model: LibraryViewModel
    // The clock is its own object so a tick doesn't republish the whole model.
    @ObservedObject var clock: PlaybackClock

    private var progress: CGFloat {
        guard model.playbackDuration > 0 else { return 0 }
        return CGFloat(min(max(model.displayedCurrentTime / model.playbackDuration, 0), 1))
    }

    var body: some View {
        Rectangle().fill(oledFGo(0.12))
            .frame(height: 1)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle().fill(theme.orange)
                        .frame(width: proxy.size.width * progress)
                        .shadow(color: theme.orange.opacity(0.7), radius: 3)
                }
            }
    }
}

/// The scan / sync / cd / devices path ticker (dsp-ticker): a prefix label + a
/// breadcrumb path (leaf lit) + optional trailing meta, above the cell rail.
/// Internal rather than private so that a test can render it.
struct DSPTicker: View {
    let prefix: String
    let path: AttributedString
    var meta: String? = nil
    var leadingInset: CGFloat = 0
    /// The meta steps aside while a Busy Signals picture stands beside the
    /// ticker, and comes back as soon as it leaves (spec §5).
    @Environment(\.busyPictureShown) private var pictureShown

    var body: some View {
        HStack(spacing: 12) {
            Text(prefix)
                .font(CarbonFont.mono(8.5, weight: .bold))
                .tracking(1.9)
                .foregroundStyle(oledFGo(0.5))
                .fixedSize()
            Text(path)
                .font(CarbonFont.mono(10))
                .tracking(0.4)
                // For the parts without a colour of their own: the window's
                // text colour is dark in the light appearance, the glass is not.
                .foregroundStyle(oledFGo(0.85))
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let meta, !pictureShown {
                Text(meta)
                    .font(CarbonFont.mono(9, weight: .semibold))
                    .tracking(1.7)
                    .foregroundStyle(oledFGo(0.5))
                    .fixedSize()
            }
        }
        .padding(.leading, leadingInset)
        .padding(.bottom, 4)
    }
}

/// A capsule tag (NOW PLAYING / CONVERT · ARMED / etc.).
private struct OLEDTag: View {
    let text: String
    let ink: Color
    let background: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(ink).frame(width: 6, height: 6)
            Text(text)
                .font(CarbonFont.mono(9, weight: .bold))
                .tracking(1.8)
                .foregroundStyle(ink)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(background))
    }
}

/// A thin progress / sweep bar shared by SCAN / SYNC / CD / DEVICES readouts.
private struct ScanBar: View {
    @Environment(\.carbon) private var theme

    enum Style { case rainbow(Double), orange(Double), indigoSweep, level(Color, Double) }
    let style: Style

    var body: some View {
        GeometryReader { proxy in
            let w = max(proxy.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(oledFGo(0.10))
                switch style {
                case .rainbow(let f):
                    reveal(LinearGradient(colors: [theme.cyan, theme.indigo, theme.orange], startPoint: .leading, endPoint: .trailing),
                           fraction: f, width: w)
                        .shadow(color: theme.cyan.opacity(0.34), radius: 5)
                case .orange(let f):
                    Capsule()
                        .fill(theme.orange)
                        .frame(width: w * CGFloat(min(max(f, 0), 1)))
                        .shadow(color: theme.orange.opacity(0.34), radius: 5)
                case .indigoSweep:
                    SweepSegment(width: w)
                // How much of the source came back, in a given colour. Not a
                // sweep: the filter is synchronous and finished before this is
                // drawn, so anything still moving would be claiming work that
                // isn't happening.
                case .level(let color, let f):
                    reveal(LinearGradient(colors: [color.opacity(0.55), color], startPoint: .leading, endPoint: .trailing),
                           fraction: f, width: w)
                        .shadow(color: color.opacity(0.34), radius: 5)
                }
            }
        }
        .frame(height: 5)
    }

    /// Paints the gradient across the whole rail and uncovers `fraction` of it,
    /// so each colour stays pinned to its spot on the rail (16% shows only the
    /// cyan end) instead of the full ramp squeezing into the lit part.
    private func reveal(_ fill: LinearGradient, fraction: Double, width: CGFloat) -> some View {
        Capsule()
            .fill(fill)
            .mask(alignment: .leading) {
                Capsule().frame(width: width * CGFloat(min(max(fraction, 0), 1)))
            }
    }
}

/// The indeterminate bar's segment (`ScanBar.indigoSweep`): a scanner that
/// rides back and forth while the work has no measurable progress.
///
/// Under Reduce Motion it parks in the middle and breathes instead, which
/// still says "working" without anything travelling. Like `AnnBlink`, it
/// stops while no window is on screen.
private struct SweepSegment: View {
    @Environment(\.carbon) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var visibility = AppVisibility.shared
    let width: CGFloat
    @State private var phase = false

    /// One leg of the sweep, end to end. Eased at both ends, so the segment
    /// slows into each turn like a scanner head rather than bouncing off it.
    private static let leg = 1.6
    private static let segment: CGFloat = 0.24

    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [theme.indigo, theme.cyan], startPoint: .leading, endPoint: .trailing))
            .frame(width: width * Self.segment)
            .shadow(color: theme.indigo.opacity(0.4), radius: 5)
            .offset(x: offset)
            .opacity(reduceMotion && phase ? 0.4 : 1)
            .onAppear(perform: restart)
            .onChange(of: visibility.isVisible) { _ in restart() }
            .onChange(of: reduceMotion) { _ in restart() }
    }

    private var offset: CGFloat {
        if reduceMotion { return width * (1 - Self.segment) / 2 }
        return phase ? width * 0.72 : width * 0.04
    }

    private func restart() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { phase = false }
        guard visibility.isVisible else { return }
        withAnimation(.easeInOut(duration: Self.leg).repeatForever(autoreverses: true)) { phase = true }
    }
}

// MARK: - NOW PLAYING pane

private struct NowPlayingPane: View {
    @EnvironmentObject private var model: LibraryViewModel

    private var isRadio: Bool {
        (model.isStreamActive || model.isRadioMode) && model.selectedStream != nil
    }

    var body: some View {
        if isRadio { RadioNowPlaying(clock: model.playbackClock) } else { LibraryNowPlaying(clock: model.playbackClock) }
    }
}

/// The NOW screen's composition, which differs from `OLEDPaneScaffold`: the
/// titles sit top-left with a small time reading pinned under them, right on the
/// cell rail's progress line, and the LED matrix shares the headline area with
/// them as an equal. The rail above already names the screen, so the pane
/// needs no big clock of its own.
///
/// Both blocks hang off the cell rail's grid below: the titles start where the
/// first cell's text does and the matrix where the fourth cell's text does, so
/// the screen has one set of verticals rather than two that nearly agree. The
/// matrix's top is the title's cap height and its bottom the reading's, so it
/// stands exactly as tall as the type beside it. With the animation off there
/// is no matrix at all, so no driver ticks, and the title has the whole width
/// back.
private struct NowPlayingScaffold<Headline: View, Reading: View>: View {
    @EnvironmentObject private var model: LibraryViewModel
    let cells: [OLEDCellData]
    @ViewBuilder var headline: () -> Headline
    @ViewBuilder var reading: () -> Reading

    /// The cell whose text the matrix starts at.
    private static var matrixColumn: Int { 3 }

    private var showsMatrix: Bool { model.matrixAnimation != .off }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in
                let matrixLeading = OLEDCells.textLeading(ofColumn: Self.matrixColumn, in: geo.size.width)
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        headline()
                        Spacer(minLength: 6)
                        reading()
                    }
                    // The rail's own gutter: a cell's text stops this far short
                    // of the next divider, and so does the title.
                    .padding(.trailing, showsMatrix ? OLEDCells.cellPadding * 2 : 0)
                    .frame(width: showsMatrix ? matrixLeading : geo.size.width,
                           height: geo.size.height, alignment: .leading)
                    if showsMatrix {
                        OLEDMatrix()
                            .padding(.top, NPTitles.capTopInset())
                            .frame(width: max(geo.size.width - matrixLeading, 0), height: geo.size.height)
                    }
                }
            }
            .padding(.bottom, 6)
            OLEDCells(cells)
        }
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// What the NOW pane shows while nothing is playing — a little crate-digger
/// nudge instead of leaking the browser selection onto the glass. The lines
/// live in `NowPlayingFeed`, so the widget's phrase mode speaks with the same
/// voice.
private enum OLEDIdleMessages {
    static func pick() -> String { NowPlayingFeed.idlePhrases.randomElement() ?? "Drop the needle" }
}

private struct LibraryNowPlaying: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme
    // Playback time lives on the isolated clock; observe it to keep ticking.
    @ObservedObject var clock: PlaybackClock
    @State private var idleMessage = OLEDIdleMessages.pick()

    /// The NOW pane shows only what is actually playing — never the browser
    /// selection. No track loaded = the idle message.
    private var isIdle: Bool { model.nowPlayingTrack == nil }

    var body: some View {
        NowPlayingScaffold(cells: libraryCells) {
            NPTitles(title: displayTrackTitle, sub: subtitle,
                     titleColor: isIdle ? oledFGo(0.6) : oledFG,
                     titleItalic: isIdle)
        } reading: {
            OLEDTimeReading(now: isIdle ? "--:--" : model.displayedCurrentTime.asClockPadded,
                            total: isIdle ? "--:--" : model.playbackDuration.asClockPadded,
                            size: 10)
        }
        // A fresh nudge each time playback winds down.
        .onChange(of: isIdle) { nowIdle in
            if nowIdle { idleMessage = OLEDIdleMessages.pick() }
        }
    }

    private var libraryCells: [OLEDCellData] { LibraryNowPlayingCells.make(model: model) }

    private var displayTrackTitle: String {
        if isIdle { return idleMessage.uppercased() }
        if let recordTrack = model.currentRecordTrack { return recordTrack.title.uppercased() }
        return (model.nowPlayingTrack?.track.title ?? "—").uppercased()
    }

    private var subtitle: String {
        guard let track = model.nowPlayingTrack else { return "Nothing playing" }
        if let index = model.currentRecordTrackIndex {
            let total = model.nowPlayingRecordMarkers.count
            let album = track.track.album.isEmpty ? track.track.title : track.track.album
            return "TRACK \(index + 1)/\(total) · \(album)"
        }
        let parts = [track.track.artist, track.track.album, track.track.year.map(String.init) ?? ""].filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }
}

private struct RadioNowPlaying: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme
    // Playback time lives on the isolated clock; observe it to keep ticking.
    @ObservedObject var clock: PlaybackClock

    private var stream: StreamSource? { model.selectedStream }
    private var isLive: Bool { stream?.isLive ?? false }
    private var isNative: Bool { model.radioEngineKind == .native }

    var body: some View {
        NowPlayingScaffold(cells: radioCells) {
            NPTitles(title: headline.uppercased(), sub: subtitle)
        } reading: {
            radioReading
        }
    }

    /// A live stream has no duration to count towards, so its small reading is
    /// how long it has been on the air instead.
    @ViewBuilder
    private var radioReading: some View {
        if isLive {
            HStack(spacing: 6) {
                Circle().fill(onAirRed).frame(width: 6, height: 6)
                    .shadow(color: onAirRed.opacity(0.7), radius: 3)
                Text("ON AIR")
                    .foregroundStyle(oledFG)
                Text("UPTIME \(uptimeString)")
                    .foregroundStyle(oledFGo(0.4))
            }
            .font(CarbonFont.mono(10, weight: .bold))
            .fixedSize()
        } else {
            OLEDTimeReading(now: model.displayedCurrentTime.asClockPadded,
                            total: model.playbackDuration.asClockPadded,
                            size: 10)
        }
    }

    private var radioCells: [OLEDCellData] {
        [
            OLEDCellData(key: "Source", value: "YouTube", sub: isLive ? "Live Stream" : (stream?.kind.rawValue ?? "—")),
            OLEDCellData(key: "Codec", value: codecValue, sub: codecSub),
            OLEDCellData(key: "Bitrate", value: "—", sub: isNative ? "VBR" : "Web Player"),
            OLEDCellData(key: "Buffer", value: "—", sub: isNative ? "Native" : "Browser"),
            OLEDCellData(key: "Tuned In", value: tunedValue, sub: isLive ? "Listening" : "Source")
        ]
    }

    private var headline: String {
        if let chapter = model.currentChapter { return chapter.title }
        return stream?.title ?? "—"
    }

    private var subtitle: String {
        guard let stream else { return "Tune in" }
        if model.currentChapter != nil { return "\(stream.title) · \(stream.channel)" }
        let suffix = isLive ? "YouTube Live Stream" : stream.kind.rawValue.capitalized
        return "\(stream.channel) · \(suffix)"
    }

    private var uptimeString: String {
        let t = max(0, model.radioUptimeSeconds)
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    private var codecValue: String { isNative ? (isLive ? "HLS" : "AAC") : "—" }
    private var codecSub: String { isNative ? (isLive ? "Stream" : "M4A") : "Embedded" }
    private var tunedValue: String {
        if isLive { return stream?.viewers ?? "—" }
        return (stream?.kind.rawValue ?? "—").uppercased()
    }
}


/// Shared builder for the library spec cells (used by NOW PLAYING).
private enum LibraryNowPlayingCells {
    @MainActor
    static func make(model: LibraryViewModel) -> [OLEDCellData] {
        // NOW cells describe the *playing* file only; browser selection
        // stays off the glass (the Inspector is where selection lives).
        let track = model.nowPlayingTrack

        let trackVal: String
        let trackSub: String
        if let album = model.selectedAlbum, let t = track,
           let idx = album.tracks.firstIndex(where: { $0.track.id == t.track.id }) {
            trackVal = String(format: "%02d / %02d", idx + 1, album.tracks.count)
        } else {
            let count = model.selectedAlbum?.trackCount ?? model.visibleTracks.count
            trackVal = count > 0 ? "\(count) TRK" : "—"
        }
        let total = model.selectedAlbum?.trackCount ?? model.visibleTracks.count
        trackSub = total > 0 ? "\(total) Total" : "—"

        let bitrate = track?.track.bitrateKbps.map { "\($0) kbps" } ?? "—"
        let sample = track?.track.sampleRateHz.map(AudioEncodingSettings.kilohertz) ?? "—"
        let size: String = {
            guard let url = track?.track.fileURL,
                  let v = try? url.resourceValues(forKeys: [.fileSizeKey]), let s = v.fileSize else { return "—" }
            return String(format: "%.1f MB", Double(s) / 1_048_576.0)
        }()

        // With nothing loaded, or a file whose quality is unknown, there is
        // nothing to call lossy or constant, so these subs stay blank.
        let formatSub: String
        let bitrateSub: String
        switch track.map({ AudioQuality.of($0.track) }) {
        case .hiRes?, .lossless?:
            (formatSub, bitrateSub) = ("Lossless", "Lossless")
        case .lossyHigh?, .lossyStandard?, .lossyLow?:
            (formatSub, bitrateSub) = ("Lossy", "Constant")
        case .unknown?, nil:
            (formatSub, bitrateSub) = ("—", "—")
        }
        // DSD is left out: ffprobe reports 8 bits for its 1-bit stream.
        let isDSD = track?.track.formatName?.hasPrefix("DSD") == true
        let depth = isDSD ? nil : track?.track.bitDepth
        let sampleSub = track == nil ? "—" : (depth.map { "\($0)-bit" } ?? "Audio")

        return [
            OLEDCellData(key: "Track", value: trackVal, sub: trackSub),
            OLEDCellData(key: "Format", value: track?.track.formatName?.uppercased() ?? "—", sub: formatSub),
            OLEDCellData(key: "Bitrate", value: bitrate, sub: bitrateSub),
            OLEDCellData(key: "Sample", value: sample, sub: sampleSub),
            OLEDCellData(key: "Size", value: size, sub: "File Size")
        ]
    }
}

// MARK: - CONVERT pane

private struct ConversionPane: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme

    private var done: Int { model.conversionProgress.jobsCompleted }
    private var total: Int { model.conversionProgress.jobsTotal }

    var body: some View {
        if model.conversionProgress.isRunning {
            runningBody
        } else {
            previewBody
        }
    }

    // MARK: - Running (convert or send-to-device)
    //
    // The glass narrates the run — the Patch Bay's queue list stays a list of
    // what's in scope, with no progress bar of its own to keep in sync.

    private var runningBody: some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .conversion)) {
            NPTitles(title: runningTitle, sub: runningSub, titleSize: 40)
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                NPClock(now: String(format: "%02d", min(done + 1, max(total, 1))),
                        tot: "/ \(String(format: "%02d", total))")
                ScanBar(style: .orange(runningProgress)).frame(width: 150)
            }
            .fixedSize()
        } ticker: {
            DSPTicker(
                prefix: String(format: "%@ · %02d / %02d",
                               model.pendingDeviceConversion == nil ? "WRITING" : "SENDING",
                               min(done + 1, max(total, 1)), total),
                path: AttributedString(model.conversionProgress.currentFilename ?? "—")
            )
        } cells: {
            OLEDCells(runningVideos.map(videoCells) ?? cells)
        }
    }

    private func videoCells(_ videos: VideosSheetModel) -> [OLEDCellData] {
        [
            OLEDCellData(key: "Scope", value: "\(total)", sub: total == 1 ? "Video" : "Videos"),
            OLEDCellData(key: "Format", value: "M4V", sub: "H.264"),
            OLEDCellData(key: "Size", value: videos.size.title.uppercased(), sub: videos.size.pixels),
            OLEDCellData(key: "Sound", value: "AAC", sub: "Stereo"),
            OLEDCellData(key: "Output", value: videos.deviceName?.uppercased() ?? "FOLDER", sub: "Movies & TV")
        ]
    }

    /// Videos run on the same channel, and none of the audio settings
    /// below are theirs.
    private var runningVideos: VideosSheetModel? {
        model.videosSheet.flatMap { $0.isRunning ? $0 : nil }
    }

    private var runningTitle: String {
        if runningVideos != nil { return "VIDEO" }
        return model.pendingDeviceConversion?.deviceName.uppercased() ?? "CONVERT"
    }

    /// No count here — the readout and the ticker already carry it.
    private var runningSub: String {
        if let videos = runningVideos {
            return videos.deviceName.map { "For \($0)" } ?? "To a folder"
        }
        let kind = model.isLosslessSelectedFormat ? "Lossless" : "Lossy"
        let verb = model.pendingDeviceConversion == nil ? "Converting" : "Sending"
        return "\(verb) · \(targetFormatPrimary) · \(kind)"
    }

    private var runningProgress: Double {
        total > 0 ? (Double(done) + model.conversionProgress.partOfCurrent) / Double(total) : 0
    }

    private var previewBody: some View {
        // A finished convert's picture stays here until it is seen and left.
        OLEDPaneScaffold(picture: model.busyPicture(on: .conversion)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .bottom, spacing: 14) {
                    formatBlock(sourceFormatPrimary, dim: true)
                    Text("►")
                        .font(CarbonFont.display(26))
                        .foregroundStyle(theme.orange)
                        .shadow(color: theme.orange.opacity(0.6), radius: 4)
                    formatBlock(targetFormatPrimary, dim: false)
                }
                Text(pipelineSub)
                    .font(CarbonFont.mono(9.5, weight: .semibold))
                    .tracking(1.9).textCase(.uppercase)
                    .foregroundStyle(oledMuted)
                    .lineLimit(1)
            }
        } readout: {
            VStack(alignment: .trailing, spacing: 4) {
                NPClock(now: estimateNow, tot: "EST")
                Text("OUTPUT \(outputValue)")
                    .font(CarbonFont.mono(9.5, weight: .semibold))
                    .tracking(1.9).textCase(.uppercase)
                    .foregroundStyle(oledMuted)
            }
            .fixedSize()
        } ticker: {
            // The meta steps aside by itself while a picture is laid out
            // beside it (`busyPictureShown`).
            DSPTicker(prefix: tickerPrefix, path: tickerPath, meta: tickerMeta)
        } cells: {
            OLEDCells(cells)
        }
    }

    private func formatBlock(_ text: String, dim: Bool) -> some View {
        Text(text)
            .font(CarbonFont.display(40, weight: .thin))
            .foregroundStyle(dim ? oledFGo(0.55) : oledFG)
            .lineLimit(1)
    }

    private var cells: [OLEDCellData] {
        [
            OLEDCellData(key: "Scope", value: scopeValue, sub: scopeSub),
            OLEDCellData(key: "Format", value: formatValue, sub: formatSub),
            // Lossless has no bitrate to show; its resolution is the depth.
            model.isLosslessSelectedFormat
                ? OLEDCellData(key: "Depth", value: depthValue, sub: depthSub)
                : OLEDCellData(key: "Bitrate", value: bitrateValue, sub: "kbps"),
            OLEDCellData(key: "Sample", value: sampleValue, sub: sampleSub),
            OLEDCellData(key: "Output", value: outputValue, sub: outputSub)
        ]
    }

    private var pipelineSub: String {
        let count = model.conversionQueueTracks.count
        let kind = model.isLosslessSelectedFormat ? "Lossless" : "Lossy"
        let container: String
        switch model.conversionSelection.outputFormat {
        case .aac, .alac: container = "M4A"
        default: container = model.conversionSelection.outputFormat.fileExtension.uppercased()
        }
        // A routed run says where it's going here, in the line under the
        // formats — the glass used to name the device only once the transfer
        // was already running, which is after the decision.
        let state = model.pendingCDRip.map { _ in "Rip Audio CD" }
            ?? model.pendingDeviceConversion.map { "To \($0.deviceName)" }
            ?? (count == 0 ? "Queue Idle" : "Queue Armed")
        if count == 0 { return "\(state) · \(container) · \(kind)" }
        return "\(state) · \(count) Tracks · \(container) · \(kind)"
    }

    private var estimateNow: String {
        let s = model.conversionQueueDurationSeconds
        guard s > 0 else { return "~—" }
        return "~" + s.asClockHMS
    }

    private var sourceFormatPrimary: String {
        let formats = Set(model.conversionQueueTracks.compactMap { $0.track.formatName?.uppercased() })
        if formats.isEmpty { return "—" }
        if formats.count == 1, let only = formats.first { return only }
        return "MIX"
    }

    private var targetFormatPrimary: String { formatValue }

    private var scopeValue: String { "\(model.conversionQueueTracks.count) TRK" }
    private var scopeSub: String {
        // On a route the batch scope isn't what filled the queue — the browser did.
        if model.pendingCDRip != nil { return "Audio CD" }
        if model.pendingDeviceConversion != nil { return "Device Queue" }
        switch model.conversionSelection.batchScope {
        case .queue:     return "Convert Queue"
        case .prep:      return "Prep Crate"
        case .selection: return "Selection"
        }
    }

    private var formatValue: String {
        switch model.conversionSelection.outputFormat {
        case .mp3: return "MP3"; case .aac: return "AAC"; case .alac: return "ALAC"
        case .flac: return "FLAC"; case .wav: return "WAV"; case .aiff: return "AIFF"
        case .ogg: return "OGG"; case .opus: return "OPUS"
        }
    }

    private var formatSub: String {
        switch model.conversionSelection.outputFormat {
        case .aac, .alac: return "M4A · " + (model.isLosslessSelectedFormat ? "Lossless" : "Lossy")
        case .mp3, .ogg, .opus: return model.conversionSelection.outputFormat.fileExtension.uppercased() + " · Lossy"
        case .flac: return "FLAC · Lossless"
        case .wav, .aiff: return model.conversionSelection.outputFormat.fileExtension.uppercased() + " · PCM"
        }
    }

    /// What will actually be encoded, not what the selection remembers for
    /// knobs this format ignores.
    private var encoding: AudioEncodingSettings { model.conversionSelection.encoding.normalized() }

    private var bitrateValue: String {
        "\(encoding.bitrateKbps ?? OutputFormat.defaultBitrateKbps)"
    }

    private var depthValue: String {
        encoding.bitDepth.map { "\($0)-bit" } ?? "SOURCE"
    }

    private var depthSub: String {
        guard let level = encoding.flacCompressionLevel else { return "Lossless" }
        return "Lossless · Level \(level)"
    }

    private var sampleValue: String {
        guard let hz = encoding.sampleRateHz ?? encoding.format.fixedSampleRateHz else { return "SOURCE" }
        return AudioEncodingSettings.kilohertz(hz)
    }

    private var sampleSub: String {
        if encoding.sampleRateHz != nil { return "Output rate" }
        return encoding.format.fixedSampleRateHz == nil ? "Kept per file" : "Opus native"
    }

    private var outputValue: String {
        let bytes = model.conversionEstimatedOutputBytes
        if bytes <= 0 { return "—" }
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1024 { return String(format: "~%.1f GB", mb / 1024.0) }
        return String(format: "~%.1f MB", mb)
    }

    private var outputSub: String {
        let count = model.conversionQueueTracks.count
        return count == 0 ? "No Queue" : "\(count) Tracks"
    }

    private var tickerPrefix: String {
        let count = model.conversionQueueTracks.count
        let label = model.pendingDeviceConversion == nil ? "PREVIEW" : "SENDING TO"
        return count == 0 ? "\(label) · —" : String(format: "%@ · 01 / %02d", label, count)
    }

    private var tickerPath: AttributedString {
        var out = AttributedString("")
        var head = AttributedString(model.conversionDestinationPathOnly)
        head.foregroundColor = theme.orange
        out.append(head)
        if let preview = model.conversionQueueTracks.first {
            var album = AttributedString("\(preview.track.artist)/\(preview.track.year.map(String.init) ?? "—") \(preview.track.album)/")
            album.foregroundColor = Color(hex: 0xFFD1BD)
            out.append(album)
            let ext = OutputFormat.extensionKeepingBooks(model.conversionSelection.outputFormat.fileExtension,
                                                         for: preview.track.fileURL)
            let num = String(format: "%02d", preview.track.trackNumber ?? 1)
            var title = AttributedString("\(num) \(preview.track.title).\(ext)")
            title.foregroundColor = theme.orange
            out.append(title)
        }
        return out
    }

    private var tickerMeta: String {
        switch model.conversionSelection.folderStructureMode {
        case .sourceRelative:   return "LAYOUT · SOURCE"
        case .flat:             return "LAYOUT · FLAT"
        case .metadataTemplate: return "TEMPLATE · {ARTIST}/{YEAR} {ALBUM}"
        }
    }
}

// MARK: - SCAN pane

/// SEARCH — the tuner. Shows what you typed, how wide it is looking, and what
/// it found, so the display answers "why is the browser only showing three
/// rows" without you having to look back at the field.
private struct SearchPane: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme

    var body: some View {
        OLEDPaneScaffold {
            NPTitles(title: headline, sub: subtitle, titleColor: titleColor)
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                Text(matchValue)
                    .font(CarbonFont.display(34, weight: .thin))
                    .foregroundStyle(oledFG)
                // Always drawn, so the readout doesn't change height when a
                // query starts: empty well at rest, filled to the share of the
                // source that matched while searching.
                ScanBar(style: .level(theme.lampSearch, matchFraction)).frame(width: 150)
            }
            .fixedSize()
        } ticker: {
            EmptyView()
        } cells: {
            OLEDCells(cells)
        }
    }

    private var headline: String {
        model.isSearchActive ? model.searchQuery : "READY"
    }

    private var titleColor: Color {
        model.isSearchActive ? oledFG : oledFGo(0.45)
    }

    private var subtitle: String {
        guard model.isSearchActive else { return "Type to search" }
        if model.browsedIndex.allTracks.isEmpty { return "No match" }
        return searchingEverything ? "Searching all records" : "Searching this crate"
    }

    /// All Records *is* every crate, so a search in it reads as the wide one
    /// whether or not the scope switch was ever touched.
    private var searchingEverything: Bool {
        model.searchScope == .everywhere || model.currentSource == .localAll
    }

    /// The number the eye goes to: how many tracks came back.
    private var matchValue: String {
        model.isSearchActive ? "\(model.browsedIndex.allTracks.count)" : "—"
    }

    /// The share of the source still showing. Floored just above zero while
    /// anything matched, so a single hit in a big library is still a mark on
    /// the bar rather than nothing at all.
    private var matchFraction: Double {
        guard model.isSearchActive else { return 0 }
        let total = model.index.allTracks.count
        guard total > 0 else { return 0 }
        let found = model.browsedIndex.allTracks.count
        guard found > 0 else { return 0 }
        return max(0.015, Double(found) / Double(total))
    }

    private var cells: [OLEDCellData] {
        [
            OLEDCellData(key: "Artists", value: count(model.browsedIndex.artists.count), sub: "Found",
                         valueColor: theme.orange),
            OLEDCellData(key: "Albums", value: count(model.browsedIndex.albumCount), sub: "Found",
                         valueColor: theme.sun),
            OLEDCellData(key: "Tracks", value: count(model.browsedIndex.allTracks.count), sub: "Found",
                         valueColor: theme.cyan),
            OLEDCellData(key: "Scope", value: searchingEverything ? "ALL" : "CRATE",
                         sub: searchingEverything ? "Every Crate" : "This Crate"),
            OLEDCellData(key: "Of", value: "\(model.index.allTracks.count)", sub: "In Source")
        ]
    }

    private func count(_ n: Int) -> String {
        model.isSearchActive ? "\(n)" : "—"
    }
}

/// STATS: what you have been playing. The headline is the window's top
/// record, the readout its play count with the period tag under it, and the
/// rail names the rest. The tag cycles Month, Year, All Time.
private struct StatsPane: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme

    var body: some View {
        OLEDPaneScaffold {
            NPTitles(title: headline, sub: subtitle, titleColor: titleColor)
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                Text(playsValue)
                    .font(CarbonFont.display(34, weight: .thin))
                    .foregroundStyle(oledFG)
                Button(action: { model.cycleStatsWindow() }) {
                    OLEDTag(text: periodLabel, ink: theme.lampStats, background: theme.lampStats.opacity(0.14))
                }
                .buttonStyle(.plain)
                .carbonTip("Click to change the period")
            }
            .fixedSize()
        } ticker: {
            EmptyView()
        } cells: {
            OLEDCells(cells)
        }
        // The summary is computed lazily: showing the screen is what asks
        // for it, so a relaunch straight into STATS draws real numbers too.
        .onAppear { model.refreshListeningSummaryIfNeeded() }
    }

    private var summary: ListeningSummary? { model.listeningSummary }
    private var hasPlays: Bool { !(summary?.isEmpty ?? true) }
    private var windowTitle: String { model.statsWindow.title(now: Date(), calendar: .current) }

    private var headline: String {
        summary?.topRecord?.name ?? "NOTHING YET"
    }

    private var titleColor: Color {
        hasPlays ? oledFG : oledFGo(0.45)
    }

    private var subtitle: String {
        guard hasPlays, let record = summary?.topRecord else { return "Play something · \(windowTitle)" }
        return record.detail.isEmpty
            ? "Top record · \(windowTitle)"
            : "\(record.detail) · Top record · \(windowTitle)"
    }

    private var playsValue: String {
        hasPlays ? "\(summary?.plays ?? 0)" : "—"
    }

    private var periodLabel: String {
        switch model.statsWindow {
        case .month:   return "MONTH"
        case .year:    return "YEAR"
        case .allTime: return "ALL"
        }
    }

    private var cells: [OLEDCellData] {
        [
            OLEDCellData(key: "Artist", value: summary?.topArtist?.name ?? "—",
                         sub: summary?.topArtist.map { "\($0.plays) plays" } ?? "Top",
                         valueColor: theme.lampStats),
            OLEDCellData(key: "Track", value: summary?.topTrack?.name ?? "—",
                         sub: summary?.topTrack?.detail.nonEmpty ?? "Top",
                         valueColor: theme.sun),
            OLEDCellData(key: "Hours", value: hoursValue, sub: "Listened"),
            OLEDCellData(key: "Records", value: count(summary?.recordsTouched), sub: "Played"),
            OLEDCellData(key: "Tracks", value: count(summary?.tracksTouched), sub: "Played")
        ]
    }

    private var hoursValue: String {
        guard hasPlays, let seconds = summary?.listenedSeconds, seconds > 0 else { return "—" }
        let hours = seconds / 3600
        return hours < 10 ? String(format: "%.1f", hours) : "\(Int(hours.rounded()))"
    }

    private func count(_ n: Int?) -> String {
        guard hasPlays, let n else { return "—" }
        return "\(n)"
    }
}

private extension String {
    /// nil for "", so a `??` fallback can take over an empty detail line.
    var nonEmpty: String? { isEmpty ? nil : self }
}

private struct ScanPane: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme

    var body: some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .scan)) {
            NPTitles(title: headline, sub: subtitle)
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(percentValue)
                        .font(CarbonFont.display(34, weight: .thin)).foregroundStyle(oledFG)
                    Text("%")
                        .font(CarbonFont.mono(12, weight: .semibold)).foregroundStyle(oledFGo(0.4))
                }
                ScanBar(style: .rainbow(progressValue)).frame(width: 150)
            }
            .fixedSize()
        } ticker: {
            if let data = pathTickerData {
                DSPTicker(prefix: data.prefix, path: data.path)
            } else {
                EmptyView()
            }
        } cells: {
            OLEDCells(cells)
        }
    }

    private var cells: [OLEDCellData] {
        [
            OLEDCellData(key: "Tracks", value: "\(model.index.allTracks.count)", sub: "Indexed", valueColor: theme.cyan),
            OLEDCellData(key: "Albums", value: "\(model.index.albumCount)", sub: "Releases", valueColor: theme.sun),
            OLEDCellData(key: "Artists", value: "\(model.index.artists.count)", sub: "Performers", valueColor: theme.orange),
            OLEDCellData(key: "Size", value: sizeValue, sub: "On Disk"),
            OLEDCellData(key: "Time", value: timeValue, sub: "Playtime")
        ]
    }

    /// A library on an unplugged drive is not an empty one, and must not read
    /// like one: "NO LIBRARY" is what made the drive look lost.
    private var libraryDisconnected: Bool {
        model.isLibraryDisconnected && model.isLocalSource
    }

    private var headline: String {
        if libraryDisconnected {
            return model.disconnectedLibraryVolumeName.map { "\($0.uppercased()) DISCONNECTED" }
                ?? "LIBRARY NOT FOUND"
        }
        return model.index.allTracks.isEmpty ? "NO LIBRARY" : "\(model.index.allTracks.count) TRACKS"
    }

    private var subtitle: String {
        if model.scanProgress.isRunning {
            if let total = model.scanProgress.totalCandidates {
                return "\(model.scanProgress.filesProbed) / \(total) files probed · Indexing"
            }
            return "\(model.scanProgress.filesProbed) files probed · Indexing"
        }
        if libraryDisconnected {
            return model.index.allTracks.isEmpty
                ? "Connect the drive to see your library"
                : "Showing your last saved library · Changes paused"
        }
        if model.index.allTracks.isEmpty { return "Library empty · Press ⌘O to load a folder" }
        return "Indexed across \(model.index.albumCount) albums · \(sourceLine) · Ready"
    }

    private var sourceLine: String {
        if let name = model.scanProgress.folderName, !name.isEmpty { return name }
        return "Library Index"
    }

    private var percentValue: String { "\(Int((progressValue * 100).rounded()))" }

    private var progressValue: Double {
        if model.scanProgress.isRunning, let total = model.scanProgress.totalCandidates, total > 0 {
            return min(max(Double(model.scanProgress.filesProbed) / Double(total), 0), 1)
        }
        // Total not known yet (candidate enumeration) — show an empty bar, not
        // a fake stuck percentage.
        if model.scanProgress.isRunning { return 0 }
        return model.index.allTracks.isEmpty ? 0.08 : 1
    }

    private var sizeValue: String { OLEDByte.string(model.index.totalSizeBytes) }

    private var timeValue: String {
        let total = Int(model.index.allTracks.reduce(0.0) { $0 + $1.track.durationSeconds })
        guard total > 0 else { return "—" }
        let h = total / 3600, m = (total % 3600) / 60
        if h >= 24 { return "\(h / 24)d \(h % 24)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m \(total % 60)s"
    }

    private var pathTickerData: (prefix: String, path: AttributedString)? {
        guard let track = model.selectedTrack else { return nil }
        let folder = track.track.fileURL.deletingLastPathComponent().path
        let prefix: String
        let display: String
        if case .device(let root) = model.currentSource {
            let volume = URL(fileURLWithPath: root).lastPathComponent
            prefix = OLEDByte.freeSpace(forPath: root).map { "\(volume) · \($0) FREE" } ?? volume
            display = folder.hasPrefix(root) ? "/" + volume + String(folder.dropFirst(root.count)) : folder
        } else {
            prefix = "LIBRARY"
            display = folder.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
        let leadingSlash = display.hasPrefix("/")
        let parts = display.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var path = AttributedString()
        for (i, part) in parts.enumerated() {
            let sep = i == 0 ? (leadingSlash ? "/" : "") : "/"
            var seg = AttributedString(sep + part)
            seg.foregroundColor = i == parts.count - 1 ? theme.orange : oledFGo(0.5)
            path.append(seg)
        }
        return (prefix, path)
    }
}

// MARK: - REMOTE SYNC pane

private struct RemoteSyncPane: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme

    var body: some View {
        OLEDPaneScaffold {
            NPTitles(title: "SYNC", sub: "Navidrome · Syncing metadata from Subsonic server…",
                     titleColor: theme.indigo)
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                Text("CONNECTING")
                    .font(CarbonFont.mono(12, weight: .semibold)).tracking(1.7)
                    .foregroundStyle(theme.indigo)
                ScanBar(style: .indigoSweep).frame(width: 150)
            }
            .fixedSize()
        } ticker: {
            DSPTicker(prefix: "SERVER", path: serverPath)
        } cells: {
            OLEDCells([
                OLEDCellData(key: "Artists", value: "\(model.index.artists.count)", sub: "Performers", valueColor: theme.orange),
                OLEDCellData(key: "Albums", value: "\(model.index.albumCount)", sub: "Releases", valueColor: theme.sun),
                OLEDCellData(key: "Tracks", value: "\(model.index.allTracks.count)", sub: "Indexed", valueColor: theme.cyan)
            ])
        }
    }

    private var serverPath: AttributedString {
        var out = AttributedString("https://music.example.net")
        out.foregroundColor = theme.orange
        var tail = AttributedString(" · SUBSONIC API v1.16")
        tail.foregroundColor = oledFGo(0.5)
        out.append(tail)
        return out
    }
}

// MARK: - CD RIP pane

/// DUB: getting audio off a source and into the library. An audio CD, an SACD
/// ISO, or a stream downloaded for offline listening — three sources, one
/// screen. The download state is its own body rather than borrowing the rip's:
/// a YouTube download has no disc, no CDDA sample rate, no read speed and no
/// track count, so showing it under "CD-RIP · Disc: CDDA" was a lie in every
/// cell.
private struct DubPane: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme

    private var done: Int { model.conversionProgress.jobsCompleted }
    private var total: Int { model.conversionProgress.jobsTotal }

    var body: some View {
        if let stream = downloadingStream {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                downloadingBody(stream)
            }
        } else if model.conversionProgress.isRunning {
            // A rip is the only thing that ticks, so only it drives a clock.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                if let secure = model.secureRipProgress {
                    secureReadingBody(secure)
                } else {
                    rippingBody
                }
            }
        } else if let cd = model.currentAudioCD ?? model.mountedCDs.first {
            // A disc in the drive is worth showing even while the browser is
            // on the library, or DUB says NOTHING TO DUB with one sitting there.
            insertedBody(cd)
        } else {
            emptyBody
        }
    }

    // MARK: - Disc in the drive, not ripping
    //
    // This state didn't exist: the screen was reachable only *during* a rip, so
    // a disc sitting in the drive showed a zero-width bar and dashes. It is the
    // more useful of the two — it answers "is this the right pressing?", which
    // is what decides whether you press RIP.

    private func insertedBody(_ cd: AudioCDInfo) -> some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .dub)) {
            NPTitles(title: discTitle(cd), sub: discSubtitle(cd))
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                NPClock(now: String(format: "%02d", cd.tracks.count), tot: "TRK")
                Text(runtime(cd))
                    .font(CarbonFont.mono(11, weight: .semibold))
                    .foregroundStyle(oledMuted)
            }
            .fixedSize()
        } ticker: {
            DSPTicker(prefix: tickerPrefix, path: AttributedString(destinationPath))
        } cells: {
            OLEDCells([
                OLEDCellData(key: "Disc", value: "CDDA", sub: "44.1 kHz · 16-bit"),
                OLEDCellData(key: "Tracks", value: "\(cd.tracks.count)", sub: "On Disc"),
                OLEDCellData(key: "Length", value: runtime(cd), sub: "Total"),
                OLEDCellData(key: "Output", value: outputLabel, sub: outputSub),
                OLEDCellData(key: "Status", value: statusValue, sub: statusSub,
                             valueColor: statusColor)
            ])
        }
    }

    // MARK: - Downloading a stream
    //
    // `conversionProgress` carries the download as jobsCompleted = percent out
    // of jobsTotal = 100 (see `downloadStream`), so `done` reads straight as a
    // percentage here and no separate progress field is needed.

    private var downloadingStream: StreamSource? {
        guard let id = model.downloadingStreamID else { return nil }
        return model.streams.first { $0.id == id }
    }

    private func downloadingBody(_ stream: StreamSource) -> some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .dub)) {
            NPTitles(title: "DOWNLOAD",
                     sub: stream.channel.isEmpty ? stream.title : "\(stream.channel) · \(stream.title)")
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(done)")
                        .font(CarbonFont.display(34, weight: .thin)).foregroundStyle(oledFG)
                    Text("%")
                        .font(CarbonFont.mono(12, weight: .semibold)).foregroundStyle(oledFGo(0.4))
                }
                ScanBar(style: .orange(min(max(Double(done) / 100, 0), 1))).frame(width: 150)
            }
            .fixedSize()
        } ticker: {
            DSPTicker(prefix: String(format: "DOWNLOADING · %02d%%", done),
                      path: AttributedString(destinationPath))
        } cells: {
            OLEDCells([
                OLEDCellData(key: "Source", value: stream.provider.rawValue.uppercased(), sub: "Stream"),
                OLEDCellData(key: "Format", value: "M4A", sub: "AAC · As published"),
                OLEDCellData(key: "Chapters", value: chapterCount(stream), sub: "Marked"),
                OLEDCellData(key: "Elapsed", value: elapsedLabel, sub: "This Download"),
                OLEDCellData(key: "Status", value: "PULLING", sub: "yt-dlp", valueColor: theme.cyan)
            ])
        }
    }

    /// Chapters are what a download can be divided into later; "—" when the
    /// stream has none rather than a misleading zero.
    private func chapterCount(_ stream: StreamSource) -> String {
        guard let chapters = stream.chapters, !chapters.isEmpty else { return "—" }
        return "\(chapters.count)"
    }

    // MARK: - Ripping

    private var rippingBody: some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .dub)) {
            NPTitles(title: "CD-RIP", sub: rippingSubtitle)
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                NPClock(now: String(format: "%02d", min(done + 1, max(total, 1))),
                        tot: "/ \(String(format: "%02d", total))")
                ScanBar(style: .orange(progress)).frame(width: 150)
            }
            .fixedSize()
        } ticker: {
            DSPTicker(
                prefix: String(format: "RIPPING · %02d / %02d", min(done + 1, max(total, 1)), total),
                path: AttributedString(model.conversionProgress.currentFilename ?? destinationPath)
            )
        } cells: {
            OLEDCells([
                OLEDCellData(key: "Disc", value: "CDDA", sub: "44.1 kHz · 16-bit"),
                OLEDCellData(key: "Output", value: outputLabel, sub: outputSub),
                OLEDCellData(key: "Speed", value: speedLabel, sub: "Measured"),
                OLEDCellData(key: "Elapsed", value: elapsedLabel, sub: "This Disc"),
                OLEDCellData(key: "Remain", value: total > done ? "\(total - done) TRK" : "—",
                             sub: "Remaining")
            ])
        }
    }

    // MARK: - Secure Mode's read phase
    //
    // Before a Secure Mode rip converts anything it reads the disc raw, every
    // track at least twice. That can take longer than the conversion, and
    // showing it as RIPPING 01/14 with no speed would look stuck, so the screen
    // says which track, which pass, and how much re-reading the disc has
    // needed: the number that tells you whether it is in good shape.

    private func secureReadingBody(_ secure: SecureDiscRip.Progress) -> some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .dub)) {
            NPTitles(title: "SECURE READ", sub: rippingSubtitle)
        } readout: {
            VStack(alignment: .trailing, spacing: 6) {
                NPClock(now: String(format: "%02d", secure.trackOrdinal),
                        tot: "/ \(String(format: "%02d", secure.trackCount))")
                ScanBar(style: .orange(BusySecureRead(secure).overall)).frame(width: 150)
            }
            .fixedSize()
        } ticker: {
            DSPTicker(
                prefix: String(format: "SECURE READ · TRACK %d/%d · %@ · %02d%%",
                               secure.trackOrdinal, secure.trackCount,
                               securePhaseLabel(secure.track.phase),
                               Int((secure.track.fraction * 100).rounded(.down))),
                path: AttributedString(destinationPath)
            )
        } cells: {
            OLEDCells([
                OLEDCellData(key: "Disc", value: "CDDA", sub: "Raw sectors"),
                OLEDCellData(key: "Mode", value: "SECURE", sub: securePhaseSub(secure.track.phase),
                             valueColor: theme.cyan),
                OLEDCellData(key: "Re-reads", value: "\(secure.discRereads)", sub: "Sectors so far",
                             valueColor: secure.discRereads > 0 ? theme.sun : oledFG),
                OLEDCellData(key: "Elapsed", value: elapsedLabel, sub: "This Disc"),
                secure.trackCount > secure.trackOrdinal
                    ? OLEDCellData(key: "Remain", value: "\(secure.trackCount - secure.trackOrdinal) TRK", sub: "To read")
                    : OLEDCellData(key: "Remain", value: "LAST", sub: "Track")
            ])
        }
    }

    private func securePhaseLabel(_ phase: SecureRipEngine.Phase) -> String {
        switch phase {
        case .pass1: return "PASS 1"
        case .pass2: return "PASS 2"
        case .retry: return "RE-READ"
        }
    }

    private func securePhaseSub(_ phase: SecureRipEngine.Phase) -> String {
        switch phase {
        case .pass1: return "Pass 1 of 2"
        case .pass2: return "Pass 2 of 2"
        case .retry: return "Re-reading"
        }
    }

    private var emptyBody: some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .dub)) {
            NPTitles(title: "NOTHING TO DUB", sub: "Insert an audio CD, or download a stream for offline listening")
        } readout: {
            EmptyView()
        } ticker: {
            DSPTicker(prefix: "DUB", path: AttributedString(destinationPath))
        } cells: {
            OLEDCells([
                OLEDCellData(key: "Disc", value: "—", sub: "None"),
                OLEDCellData(key: "Tracks", value: "—", sub: "On Disc"),
                OLEDCellData(key: "Length", value: "—", sub: "Total"),
                OLEDCellData(key: "Output", value: outputLabel, sub: outputSub),
                OLEDCellData(key: "Status", value: "IDLE", sub: "Waiting")
            ])
        }
    }

    // MARK: - Copy

    private func discTitle(_ cd: AudioCDInfo) -> String {
        if let release = model.cdMatchedRelease {
            return release.title.uppercased()
        }
        return cd.hasUsableNames ? cd.name.uppercased() : "AUDIO CD"
    }

    private func discSubtitle(_ cd: AudioCDInfo) -> String {
        if let release = model.cdMatchedRelease {
            var parts = [release.artist]
            if let year = release.year { parts.append(String(year)) }
            parts.append("\(cd.tracks.count) tracks")
            return parts.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        switch model.cdDetectionState {
        case .looking:  return "Identifying disc…"
        case .choosing: return "\(model.cdDiscMatches.count) releases match — pick one"
        case .notFound: return "Not in the MusicBrainz database"
        case .failed:   return "Couldn't identify this disc"
        default:        return "Audio CD · 44.1 kHz · 16-bit PCM"
        }
    }

    private var tickerPrefix: String {
        model.cdMatchedRelease != nil ? "READY TO RIP ·" : "CD ·"
    }

    private var statusValue: String {
        switch model.cdDetectionState {
        case .identified: return "READY"
        case .looking:    return "ID…"
        case .choosing:   return "PICK"
        case .notFound:   return "NO ID"
        case .failed:     return "ERR"
        default:          return "IDLE"
        }
    }

    private var statusSub: String {
        model.cdMatchedRelease != nil ? "Identified" : "Not identified"
    }

    private var statusColor: Color {
        switch model.cdDetectionState {
        case .identified:        return oledFG
        case .notFound, .failed: return onAirRed
        default:                 return oledMuted
        }
    }

    /// Total runtime straight off the table of contents — no need to read audio.
    private func runtime(_ cd: AudioCDInfo) -> String {
        guard let toc = cd.toc else { return "—" }
        let seconds = Int(toc.trackDurationsInSeconds.reduce(0, +).rounded())
        return SleepMode.clockLabel(seconds)
    }

    /// The real output format, not a hardcoded "FLAC".
    private var outputLabel: String {
        model.conversionSelection.outputFormat.rawValue.uppercased()
    }

    private var outputSub: String {
        let encoding = model.conversionSelection.encoding.normalized()
        if let bitrate = encoding.bitrateKbps {
            return "\(bitrate) kbps"
        }
        return encoding.bitDepth.map { "Lossless · \($0)-bit" } ?? "Lossless"
    }

    /// The real destination, not a hardcoded "~/Music/CrateDigger Library/".
    private var destinationPath: String {
        model.conversionDestinationDisplayPath
    }

    private var rippingSubtitle: String {
        if let release = model.cdMatchedRelease {
            return "\(release.artist) · \(release.title)"
        }
        return "Audio CD · 44.1 kHz · 16-bit PCM"
    }

    private var elapsedLabel: String {
        let elapsed = Int(model.conversionProgress.elapsed)
        return elapsed > 0 ? SleepMode.clockLabel(elapsed) : "—"
    }

    /// Measured, not the old fixed "8.2×": audio actually written divided by
    /// wall-clock time. Blank until there is enough of both to mean anything.
    private var speedLabel: String {
        let elapsed = model.conversionProgress.elapsed
        guard elapsed > 2, done > 0, let cd = model.currentAudioCD, let toc = cd.toc else { return "—" }
        let durations = toc.trackDurationsInSeconds
        let audioWritten = durations.prefix(done).reduce(0, +)
        guard audioWritten > 0 else { return "—" }
        return String(format: "%.1f×", audioWritten / elapsed)
    }

    private var progress: Double {
        total > 0 ? Double(done) / Double(total) : 0
    }
}

// MARK: - DEVICES pane

private struct DevicesPane: View {
    @EnvironmentObject private var model: LibraryViewModel
    @Environment(\.carbon) private var theme

    private var profiles: [ExternalDeviceProfile] { PreferencesStore.shared.savedExternalDeviceProfiles }

    var body: some View {
        // A *running* sync owns the pane. A finished one steps aside for the
        // device itself and lives on in its Last Sync cell — it used to be
        // wiped by the next source change, so coming back to DEV after playing
        // something else said nothing about the sync at all.
        if let sync = model.deviceSyncProgress, sync.isRunning {
            syncBody(sync)
        } else if let device = model.iPodHeldByFirmware {
            firmwareBody(device)
        } else if let c = connected {
            deviceBody(profile: c.profile, device: c.device)
        } else if let sync = model.deviceSyncProgress {
            syncBody(sync)
        } else {
            emptyBody
        }
    }

    // MARK: Sync readout (SYNC → DEVICE / SYNC COMPLETE)

    private func syncBody(_ sync: DeviceSyncProgressSnapshot) -> some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .devices)) {
            HStack(alignment: .bottom, spacing: 18) {
                DevGlyph()
                NPTitles(
                    title: sync.isRunning
                        ? "SYNC → \(sync.profileName.uppercased())"
                        : sync.wasCancelled ? "SYNC STOPPED" : "SYNC COMPLETE",
                    sub: sync.isRunning
                        ? "\(sync.isRemoving ? "Removing" : "Copying") \(min(sync.completed + 1, sync.total)) of \(sync.total)"
                        : "\(sync.completed) track\(sync.completed == 1 ? "" : "s")"
                            + (sync.failed > 0 ? " · \(sync.failed) failed" : "")
                            + " · \(sync.profileName)",
                    titleSize: 40
                )
            }
        } readout: {
            // Bar-beside-the-numbers, 150pt — the same readout shape as SCAN /
            // CD / capacity, so the pane's geometry never shifts mid-sync.
            VStack(alignment: .trailing, spacing: 4) {
                NPClock(now: "\(sync.completed)", tot: "OF \(sync.total)")
                ScanBar(style: .orange(sync.total > 0 ? Double(sync.completed) / Double(sync.total) : 0))
                    .frame(width: 150)
            }
            .fixedSize()
        } ticker: {
            DSPTicker(
                prefix: "SYNC",
                path: AttributedString(sync.currentRelativePath ?? "—"),
                leadingInset: 62
            )
        } cells: {
            // Every pane ends with the OLEDCells rail — it pins the bottom of
            // the glass so panes never resize as state flips (the old OLED
            // size-jump bug). Never put anything else in this slot.
            OLEDCells([
                OLEDCellData(key: sync.isQueueOnly ? "Queue" : "Sync", value: "\(sync.total)", sub: "Tracks", valueColor: theme.cyan),
                OLEDCellData(key: sync.doneWord, value: "\(sync.completed)",
                             sub: sync.isRunning ? (sync.isRemoving ? "Removing" : "Copying") : sync.isQueueOnly ? "Done" : "Tracks",
                             valueColor: theme.orange),
                OLEDCellData(key: "Failed", value: sync.failed > 0 ? "\(sync.failed)" : "—",
                             sub: sync.failed > 0 ? sync.failedNote : "None"),
                OLEDCellData(key: "Device", value: sync.profileName.uppercased(), sub: "Target")
            ])
        }
    }

    /// A saved device profile whose configured root is *currently mounted* — the
    /// pane only shows a device that is actually connected and set up in Settings.
    /// Prefers the device the user is browsing.
    private var connected: (profile: ExternalDeviceProfile, device: MountedDevice)? {
        let mounted = model.mountedDevices
        guard !mounted.isEmpty, !profiles.isEmpty else { return nil }
        if case .device(let path) = model.currentSource,
           let dev = mounted.first(where: { $0.volumeURL.path == path }),
           let p = model.deviceProfile(for: dev) {
            return (p, dev)
        }
        for dev in mounted { if let p = model.deviceProfile(for: dev) { return (p, dev) } }
        return nil
    }

    // MARK: Firmware run

    /// Asks the iPod nothing: the run has it, unmounts it, and it may hang.
    private func firmwareBody(_ device: MountedDevice) -> some View {
        let isSilent = model.isIPodSilent
        let isRestarting = model.firmwareRestart != nil
        return OLEDPaneScaffold(picture: model.busyPicture(on: .devices)) {
            HStack(alignment: .bottom, spacing: 18) {
                DevGlyph()
                NPTitles(title: device.name.uppercased(),
                         sub: FirmwareSheetText.paneLine(isSilent: isSilent, isRestarting: isRestarting), titleSize: 40)
            }
        } readout: {
            EmptyView()
        } ticker: {
            DSPTicker(prefix: "FIRMWARE", path: AttributedString(isSilent ? FirmwareSheetText.silentTicker
                                                                    : isRestarting ? FirmwareSheetText.restartTicker
                                                                    : model.firmwareRunTicker), leadingInset: 62)
        } cells: {
            OLEDCells([
                OLEDCellData(key: "Firmware", value: isRestarting ? "READY" : "BUSY",
                             sub: isRestarting ? "Not switched yet" : "Changing", valueColor: theme.orange),
                OLEDCellData(key: "Device", value: device.name.uppercased(), sub: "Target"),
                OLEDCellData(key: "Music", value: "SAFE", sub: "Not touched"),
                isSilent ? OLEDCellData(key: "Cable", value: "UNPLUG", sub: "Then restart it")
                    : isRestarting ? OLEDCellData(key: "iPod", value: "RESTART", sub: "By hand")
                    : OLEDCellData(key: "Eject", value: "WAIT", sub: "Until it is done")
            ])
        }
    }

    // MARK: Connected device

    private func deviceBody(profile: ExternalDeviceProfile, device: MountedDevice) -> some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .devices)) {
            HStack(alignment: .bottom, spacing: 18) {
                DevGlyph()
                NPTitles(title: device.name.uppercased(),
                         sub: "\(profile.kind.title) · Mounted · \(device.volumeURL.path)",
                         titleSize: 40)
            }
        } readout: {
            capacityReadout(for: device).fixedSize()
        } ticker: {
            // What is left to do on the iPod outranks the music folder
            // (`pendingIPodStep`: "NEXT ON IPOD · UPDATE ART CACHE"), and so
            // do the plays waiting on it, which a click imports.
            // Anything SYNC has to do outranks both, and a click starts it.
            // A firmware run that was cut off comes before everything: the iPod
            // may not start.
            let step = model.pendingIPodStep[profile.id]?.components(separatedBy: " · ") ?? []
            let work = model.syncWork(for: profile)
            if model.firmwareStates[profile.id]?.situation?.isUnfinished == true {
                Button(action: { model.openFirmwareSheet(.finish, profileID: profile.id) }) {
                    DSPTicker(prefix: "TO DO", path: tickerPath(FirmwareText.unfinishedTicker, key: "SEE"),
                              leadingInset: 62)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isDeviceBusy)
                .carbonTip("See what is left to do for the firmware on \(device.name). Nothing starts by itself.")
            } else if work.hasMoreThanQueue, let line = work.line {
                Button(action: { model.syncDevice(profileID: profile.id) }) {
                    DSPTicker(prefix: "TO DO", path: tickerPath(line, key: "SYNC"), leadingInset: 62)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isDeviceBusy)
                .carbonTip(work.hasKeepWork
                    ? "Bring \(device.name) in step with what is ticked for it. You see what would be removed first."
                    : "Bring the plays on \(device.name) into your library, and copy what is queued for it.")
            } else if let plays = DevicePlayText.notice(newPlays: model.devicePlays[profile.id]?.newPlays ?? 0) {
                Button(action: { model.importDevicePlays(profileID: profile.id) }) {
                    DSPTicker(prefix: step.first ?? "ON IPOD",
                              path: tickerPath(plays, after: step.dropFirst().joined(separator: " · "), key: "IMPORT"),
                              leadingInset: 62)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isDeviceBusy)
                .carbonTip("Bring the plays on \(device.name) into your library. You see them first.")
            } else if let prefix = step.first {
                DSPTicker(prefix: prefix, path: AttributedString(step.dropFirst().joined(separator: " · ")),
                          leadingInset: 62)
            } else if let line = firmwareTicker(for: profile) {
                Button(action: { PreferencesWindowController.showDevice(profile.id) }) {
                    DSPTicker(prefix: "NEW FIRMWARE", path: line, leadingInset: 62)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .carbonTip("See what is new in Preferences ▸ Devices.")
            } else {
                DSPTicker(prefix: "MUSIC DIR", path: musicDirPath(profile, device), leadingInset: 62)
            }
        } cells: {
            OLEDCells(cells(for: profile, device: device))
        }
    }

    /// "PODBOX 23 DEC AVAILABLE", when the last check found a newer build.
    private func firmwareTicker(for profile: ExternalDeviceProfile) -> AttributedString? {
        guard let record = model.firmwareStates[profile.id]?.currentRecord,
              let line = FirmwareText.ticker(record.answer, release: record.release) else { return nil }
        var out = AttributedString(line)
        out.foregroundColor = theme.orange
        return out
    }

    /// "38 NEW PLAYS · IMPORT": what waits and the key that sees to it, after
    /// the step left on the iPod when there is one.
    private func tickerPath(_ what: String, after step: String = "", key name: String) -> AttributedString {
        var out = AttributedString(step.isEmpty ? "" : step + " · ")
        out.append(AttributedString(what + " · "))
        var key = AttributedString(name)
        key.foregroundColor = theme.orange
        out.append(key)
        return out
    }

    // MARK: Empty state (nothing connected / configured)

    private var emptyBody: some View {
        OLEDPaneScaffold(picture: model.busyPicture(on: .devices)) {
            HStack(alignment: .bottom, spacing: 18) {
                DevGlyph().opacity(0.4)
                NPTitles(title: "NO DEVICE", sub: emptySub, titleSize: 40)
            }
        } readout: {
            NPClock(now: "—", tot: "GB FREE").fixedSize()
        } ticker: {
            EmptyView()
        } cells: {
            OLEDCells([
                OLEDCellData(key: "Kind", value: "—", sub: "No Device", valueColor: theme.cyan),
                OLEDCellData(key: "Transfer", value: "—", sub: "—"),
                OLEDCellData(key: "Format", value: "—", sub: "—"),
                OLEDCellData(key: "Artwork", value: "—", sub: "—"),
                OLEDCellData(key: "Profiles", value: "\(profiles.count)", sub: "Saved")
            ])
        }
    }

    private var emptySub: String {
        profiles.isEmpty
            ? "Add a device profile in Settings, then connect it"
            : "Connect a saved device — none mounted right now"
    }

    // MARK: Readout (capacity)

    @ViewBuilder
    private func capacityReadout(for device: MountedDevice) -> some View {
        if let cap = capacity(of: device) {
            let freeGB = Double(cap.free) / 1_000_000_000
            let totalGB = Double(cap.total) / 1_000_000_000
            let usedFrac = 1 - Double(cap.free) / Double(cap.total)
            // Three rows where every other pane's readout is one, so the big
            // number runs smaller here — the glass has a fixed height and this
            // stack has to fit it alongside the ticker.
            VStack(alignment: .trailing, spacing: 4) {
                NPClock(now: String(format: "%.1f", freeGB), tot: "GB FREE", nowSize: 26)
                Text("OF \(Int(totalGB.rounded())) GB · \(Int((usedFrac * 100).rounded()))% USED")
                    .font(CarbonFont.mono(9.5, weight: .semibold))
                    .tracking(1.9).textCase(.uppercase)
                    .foregroundStyle(oledMuted)
                ScanBar(style: .orange(usedFrac)).frame(width: 150)
            }
        } else {
            NPClock(now: "—", tot: "GB FREE")
        }
    }

    private func capacity(of device: MountedDevice) -> (free: Int64, total: Int64)? {
        guard let free = device.volumeURL.volumeFreeBytes,
              let total = (try? device.volumeURL.resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity,
              total > 0
        else { return nil }
        return (free, Int64(total))
    }

    // MARK: Ticker (music dir + template)

    private func musicDirPath(_ profile: ExternalDeviceProfile, _ device: MountedDevice) -> AttributedString {
        let sub = profile.musicDirectorySubpath.isEmpty ? "" : profile.musicDirectorySubpath + "/"
        var out = AttributedString("/\(device.name)/")
        out.foregroundColor = oledFGo(0.5)
        if !sub.isEmpty {
            var leaf = AttributedString(sub)
            leaf.foregroundColor = theme.orange
            out.append(leaf)
        }
        var tmpl = AttributedString(" · \(templateString(profile))")
        tmpl.foregroundColor = oledFGo(0.5)
        out.append(tmpl)
        return out
    }

    private func templateString(_ p: ExternalDeviceProfile) -> String {
        switch p.transferSettings.folderStructureMode {
        case .flat:           return "FLAT"
        case .sourceRelative: return "SOURCE"
        case .metadataTemplate:
            let tokens = p.transferSettings.templateConfig.tokenOrder.filter { !$0.isDisabled }
            guard !tokens.isEmpty else { return "FLAT" }
            return tokens.map { "{\($0.title.uppercased())}" }.joined(separator: "/")
        }
    }

    // MARK: Cells

    private func cells(for profile: ExternalDeviceProfile, device: MountedDevice) -> [OLEDCellData] {
        let s = profile.transferSettings
        let transfer = s.mode == .copyOriginals ? ("COPY", "Originals") : ("CONVERT", "During Copy")
        let fmt = s.outputFormat.fileExtension.uppercased()
        let fmtSub = s.outputFormat.isLossless ? "Lossless" : "\(s.bitrateKbps ?? 192) kbps"
        // Copy mode writes the files as they are, so their art is kept
        // whatever the stored mode says.
        let artwork = DeviceArtworkReadout.cell(
            mode: s.mode == .copyOriginals ? .preserve : s.artworkMode,
            maxDimension: s.artworkMaxDimension,
            folderArt: profile.usesFolderCoverArt
        )
        // A PodBox iPod says so, with its model; anything else reads its profile kind.
        let kind = model.firmware(for: device).flatMap { $0.flavour == .podBox ? ("PODBOX", $0.modelName) : nil }
            ?? kindCell(profile.kind)
        return [
            OLEDCellData(key: "Kind", value: kind.0, sub: kind.1, valueColor: theme.cyan),
            OLEDCellData(key: "Transfer", value: transfer.0, sub: transfer.1),
            OLEDCellData(key: "Format", value: fmt, sub: fmtSub),
            OLEDCellData(key: "Artwork", value: artwork.0, sub: artwork.1),
            statusCell(for: profile)
        ]
    }

    /// The rail's last cell answers what you came to the pane for while standing
    /// on a device: what the last sync did, or what is still waiting for it.
    /// "How many profiles are saved" is the answer when neither applies.
    private func statusCell(for profile: ExternalDeviceProfile) -> OLEDCellData {
        if let sync = model.deviceSyncProgress, sync.profileName == profile.name {
            return OLEDCellData(
                key: "Last Sync",
                value: "\(sync.completed)",
                sub: sync.failed > 0 ? "\(sync.failed) failed" : sync.doneWord,
                valueColor: sync.failed > 0 ? theme.orange : theme.cyan
            )
        }
        if let queued = model.syncQueueCounts[profile.id], queued > 0 {
            return OLEDCellData(key: "Queue", value: "\(queued)", sub: "Waiting", valueColor: theme.orange)
        }
        return OLEDCellData(key: "Profiles", value: "\(profiles.count)", sub: "Saved")
    }

    private func kindCell(_ kind: ExternalDeviceKind) -> (String, String) {
        switch kind {
        case .rockboxIPod:            return ("ROCKBOX", "iPod")
        case .sdCard:                 return ("SD CARD", "Player")
        case .directFilePlayer:       return ("PLAYER", "Direct")
        case .genericExternalStorage: return ("STORAGE", "External")
        }
    }
}

/// The connected player drawn as lit display segments (like the cassette/CD
/// glyphs on 90s Sony FL displays) — NOT an image: an outlined body, a
/// cyan-tinted screen, a click-wheel with a glowing orange hub, and a
/// dock-connector bar below.
private struct DevGlyph: View {
    @Environment(\.carbon) private var theme

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(theme.cyan.opacity(0.14))
                    .overlay(RoundedRectangle(cornerRadius: 2.5, style: .continuous).stroke(oledFGo(0.65), lineWidth: 1))
                    .frame(width: 30, height: 21)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 7)

                ZStack {
                    Circle().stroke(oledFGo(0.65), lineWidth: 1).frame(width: 27, height: 27)
                    Circle().fill(theme.orange).frame(width: 8, height: 8)
                        .shadow(color: theme.orange.opacity(0.6), radius: 5)
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 8)
            }
            .frame(width: 44, height: 74)
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(oledFGo(0.8), lineWidth: 1.5)
            )
            .shadow(color: oledFGo(0.16), radius: 9)

            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(oledFGo(0.5))
                .frame(width: 14, height: 3)
        }
        // Scaled down so the DEV headline matches the NPTitles height of every
        // other pane — the glass has fixed geometry and must never grow when
        // panes swap. (The old repeatForever connector pulse is gone too: an
        // infinite CA animation keeps WindowServer compositing at ~12% GPU.)
        .scaleEffect(0.70)
        .frame(width: 31, height: 56)
    }
}

// MARK: - Byte / free-space helpers

enum OLEDByte {
    static func string(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024) }
        if mb >= 1 { return String(format: "%.0f MB", mb) }
        return String(format: "%.0f KB", Double(bytes) / 1024)
    }

    static func freeSpace(forPath path: String) -> String? {
        URL(fileURLWithPath: path).volumeFreeBytes.map(string)
    }
}
