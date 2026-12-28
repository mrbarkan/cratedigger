import CrateDiggerCore
import SwiftUI

/// For VoiceOver.
func songs(_ count: Int) -> String { "\(count.formatted()) \(count == 1 ? "song" : "songs")" }

/// What the next Sync does for the ticks, list by list. How much that is in all
/// stands beside Sync, in the bar under the page.
struct MusicNextSyncBoard: View {
    @Environment(\.carbon) private var theme
    let next: MusicPageValues.NextSync
    let main: DevicePageAction?
    let press: (DevicePageAction) -> Void
    /// To the card of the first removal.
    let showRemovalTry: () -> Void

    /// The lists of the last comparison stay, dimmed, until the next one is
    /// there, so that nothing under them moves with each tick.
    @State private var last: MusicPageValues.NextSync?
    @State private var showsAll = false
    private static let few = 5

    var body: some View {
        let shown = next.isComparing ? last ?? next : next, isOld = shown != next
        DeviceBoard(title: "Next Sync") {
            VStack(alignment: .leading, spacing: 8) { content(shown) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .opacity(isOld ? 0.45 : 1)
                .animation(CarbonMotion.state, value: isOld)
        }
        .onAppear { keep(next) }
        .onChange(of: next, perform: keep)
    }

    private func keep(_ next: MusicPageValues.NextSync) {
        if !next.isComparing { last = next.adds.isEmpty && next.removals.isEmpty ? nil : next }
    }

    @ViewBuilder
    private func content(_ next: MusicPageValues.NextSync) -> some View {
        let rows = rows(of: next)
        if !rows.isEmpty {
            VStack(spacing: 6) { ForEach(showsAll ? rows : Array(rows.prefix(Self.few))) { row($0) } }
            if rows.count > Self.few {
                DeviceLinkKey(title: showsAll ? "Show Fewer" : "Show All \(rows.count.formatted())") { showsAll.toggle() }
            }
        }
        if let line = next.line { message(line) }
        ForEach(next.unsent, id: \.self) { DeviceNote($0) }
        if let heldBack = next.heldBack {
            Button(action: pressHeldBack) {
                Text(verbatim: heldBack)
                    .font(CarbonFont.sans(12, weight: .semibold))
                    .foregroundStyle(theme.pageInks.accent)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.carbonHover)
            .deviceKeyFocus(pressHeldBack)
            .accessibilityHint("Shows how to try it")
        }
        ForEach(next.stops, id: \.text) { stop in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // As on the card of the Overview.
                Image(systemName: "minus.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.pageInks.accent)
                    .accessibilityHidden(true)
                message(stop)
            }
        }
    }

    private func pressHeldBack() {
        ClickPlayer.shared.play(.key)
        showRemovalTry()
    }

    private struct Row: Identifiable {
        let id: String
        let amount, symbol, name: String
        let note: String?
        /// Under the name.
        var rest: String?
        let spoken: String
    }

    private func rows(of next: MusicPageValues.NextSync) -> [Row] {
        next.adds.map {
            Row(id: "+\($0.id.symbol)/\($0.id.name)", amount: "+\($0.songs.formatted())", symbol: $0.id.symbol, name: $0.id.name,
                note: nil, spoken: "\($0.id.name), \(songs($0.songs)) to add")
        } + next.removals.map {
            Row(id: "-\($0.artist)\u{0}\($0.album)", amount: "\u{2212}\($0.songs.formatted())", symbol: "square.stack",
                name: "\($0.album), \($0.artist)", note: $0.why, rest: $0.rest, spoken: "\($0.album) by \($0.artist), "
                    + "\(songs($0.songs)) to remove. \($0.why)." + ($0.rest.map { " " + $0 } ?? ""))
        }
    }

    private func row(_ row: Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.amount)
                .font(CarbonFont.mono(11, weight: .bold))
                .foregroundStyle(theme.ink)
                .frame(minWidth: 34, alignment: .leading)
            Image(systemName: row.symbol)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.pageInks.quiet)
                .frame(width: 15)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: row.name)
                    .font(CarbonFont.sans(12))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let rest = row.rest { DeviceNote(rest) }
            }
            Spacer(minLength: 4)
            if let note = row.note { DeviceNote(note).fixedSize() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(.isStaticText)
    }

    private func message(_ message: DevicePageMessage) -> some View {
        // Beside a long key there is little room for words.
        let isLong = (message.key?.title.count ?? 0) > 12
        let layout = isLong ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(verbatim: message.text)
                .font(CarbonFont.sans(12))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let key = message.key { DeviceActionKey(key: key, main: main, press: press) }
        }
    }
}

/// What was played on the iPod, on its way to the library.
struct MusicPlaysBoard: View {
    let plays: MusicPageValues.Plays
    let main: DevicePageAction?
    let isReasonSaid: Bool
    let press: (DevicePagePress) -> Void

    var body: some View {
        DeviceBoard(title: "Plays") {
            DeviceSettingRow(title: plays.waiting ?? "Plays on the iPod",
                             note: isReasonSaid ? plays.text : plays.whyNot ?? plays.text, isNoteBelow: true) {
                DeviceActionKey(key: plays.importPlays, main: main, whyNot: plays.whyNot) { press(.page($0)) }
            }
            if let logOff = plays.logOff {
                DeviceRowLine(inset: 14)
                DeviceNoteRow(note: logOff)
            }
            if let last = plays.lastImport, let undo = plays.undo {
                DeviceRowLine(inset: 14)
                DeviceSettingRow(title: "Last import", note: last) {
                    DeviceLinkKey(title: undo.title, isOn: undo.isOn, spoken: "Undo the last import") { press(.page(undo.action)) }
                }
            }
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: plays.onSync.title, note: plays.onSync.caption) {
                DeviceSwitch(label: plays.onSync.title, isOn: plays.onSync.isOn, canChange: plays.onSync.canChange) {
                    press(.bringPlaysBackOnSync($0))
                }
            }
        }
    }
}

/// The ticked lists written as playlists, and those made on the iPod.
struct MusicPlaylistsBoard: View {
    @Environment(\.carbon) private var theme
    let playlists: MusicPageValues.Playlists
    let main: DevicePageAction?
    let isReasonSaid: Bool
    let press: (DevicePageAction) -> Void

    var body: some View {
        DeviceBoard(title: "Playlists on the iPod") {
            DeviceSettingRow(title: "Your ticked lists",
                             note: isReasonSaid ? playlists.text : playlists.whyNot ?? playlists.text, isNoteBelow: true) {
                if let write = playlists.write {
                    DeviceActionKey(key: write, main: main, whyNot: playlists.whyNot, press: press)
                }
            }
            if !playlists.made.isEmpty {
                DeviceRowLine(inset: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Made on the iPod").font(CarbonFont.sans(12.5, weight: .medium)).foregroundStyle(theme.ink)
                    DeviceNote(isReasonSaid ? MusicPageValues.Playlists.madeText
                               : playlists.madeWhyNot ?? MusicPageValues.Playlists.madeText).padding(.bottom, 4)
                    ForEach(playlists.made) { made in
                        HStack(spacing: 9) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.pageInks.quiet)
                                .accessibilityHidden(true)
                            Text(verbatim: made.name).font(CarbonFont.sans(12.5)).foregroundStyle(theme.ink).lineLimit(1)
                            Spacer(minLength: 8)
                            DeviceLinkKey(title: made.importIt.title, isOn: made.importIt.isOn) { press(made.importIt.action) }
                                .accessibilityLabel("Import \(made.name)")
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
    }
}
