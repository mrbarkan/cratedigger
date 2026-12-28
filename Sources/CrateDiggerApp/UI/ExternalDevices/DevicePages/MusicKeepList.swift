import CrateDiggerCore
import SwiftUI

/// Everything that can be ticked for the device, by kind, with a filter.
struct MusicKeepList: View {
    @Environment(\.carbon) private var theme
    @ObservedObject var library: MusicListsModel
    let rules: DeviceKeepRules
    let noun: String
    let isLocked: Bool
    let height: CGFloat
    let press: (DevicePagePress) -> Void

    @State private var filter = ""
    @State private var onlyTicked = false
    @State private var headHeight: CGFloat = 0

    /// Kept free at both sides, where the scrolling would cut the ring off a
    /// tick that has the focus.
    private static let focusRoom: CGFloat = 4

    var body: some View {
        let choices = library.lists.choices(rules, filter: filter, onlyTicked: onlyTicked)
        VStack(alignment: .leading, spacing: 0) {
            head(tickedCount: choices.tickedCount)
                .padding(.bottom, 12)
                .background(GeometryReader { Color.clear.preference(key: HeadHeight.self, value: $0.size.height) })
            if let line = choices.emptyLine {
                HStack(spacing: 12) {
                    DeviceNote(line, size: 12)
                    if choices.canShowAll { DeviceTextKey(title: "Show All") { onlyTicked = false } }
                }
            } else {
                DevicePageScroll(height: max(0, height - headHeight)) {
                    MusicKeepRows(columns: choices.columns, wide: choices.wide, isLocked: isLocked, press: press).equatable()
                        .padding(.horizontal, Self.focusRoom)
                }
                .padding(.horizontal, -Self.focusRoom)
                // A new search begins at its top.
                .id("\(filter)\(onlyTicked)")
            }
            Spacer(minLength: 0)
        }
        .frame(height: height, alignment: .top)
        .onPreferenceChange(HeadHeight.self) { headHeight = $0 }
        .task(id: library.libraryVersion) { press(.readArtists) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keep on this \(noun)")
    }

    private func head(tickedCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Keep on this \(noun)")
                        .font(CarbonFont.sans(18, weight: .bold))
                        .foregroundStyle(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Text(tickedCount == 0 ? "Nothing ticked" : "\(tickedCount.formatted()) ticked")
                        .font(CarbonFont.mono(11, weight: .bold))
                        .foregroundStyle(tickedCount == 0 ? theme.pageInks.quiet : theme.pageInks.accent)
                }
                DeviceNote(MusicPageValues.lead, size: 12)
            }
            HStack(spacing: 10) {
                DeviceField(prompt: "Find a list or an artist", icon: "magnifyingglass", text: $filter)
                DeviceChoice(label: "Show", options: [.init(value: false, title: "All"), .init(value: true, title: "Ticked")],
                             selection: onlyTicked) { onlyTicked = $0 }
            }
        }
    }
}

private struct HeadHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Drawn again only when a row or a tick changes, not with every line beside it.
private struct MusicKeepRows: View, Equatable {
    let columns: [[DeviceKeepChoices.Group]]
    let wide: [DeviceKeepChoices.Group]
    let isLocked: Bool
    let press: (DevicePagePress) -> Void

    static func == (one: Self, other: Self) -> Bool {
        one.columns == other.columns && one.wide == other.wide && one.isLocked == other.isLocked
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if columns.contains(where: { !$0.isEmpty }) { lists }
            ForEach(wide) { group in
                LazyVStack(alignment: .leading, spacing: Self.rowSpacing) {
                    DeviceHeading(group.title).padding(.bottom, 4)
                    ForEach(group.blocks) { block in
                        HStack(alignment: .top, spacing: Self.columnSpacing) {
                            column(block.left)
                            column(block.right)
                        }
                        // The names go down and then across in each block.
                        .padding(.bottom, 10)
                    }
                }
            }
        }
        .padding(.bottom, 20)
    }

    private static let rowSpacing: CGFloat = 2, columnSpacing: CGFloat = 28

    private var lists: some View {
        HStack(alignment: .top, spacing: Self.columnSpacing) {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, groups in
                LazyVStack(alignment: .leading, spacing: Self.rowSpacing) {
                    ForEach(groups) { group in
                        DeviceHeading(group.title)
                            .padding(.top, group.id == groups.first?.id ? 0 : 12)
                            .padding(.bottom, 4)
                        ForEach(group.rows, content: row)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func column(_ rows: [DeviceKeepChoices.Row]) -> some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) { ForEach(rows, content: row) }
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row(_ row: DeviceKeepChoices.Row) -> some View {
        MusicKeepRow(row: row, isLocked: isLocked) { press(.tick(row, !row.isTicked)) }
    }
}

private struct MusicKeepRow: View {
    @Environment(\.carbon) private var theme
    let row: DeviceKeepChoices.Row
    let isLocked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: 9) {
                DeviceTick(isOn: row.isTicked)
                Image(systemName: row.source.symbol)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.pageInks.quiet)
                    .frame(width: 15)
                Text(verbatim: row.source.name)
                    .font(CarbonFont.sans(12.5, weight: row.isTicked ? .semibold : .regular))
                    .foregroundStyle(row.isTicked ? theme.ink : theme.pageInks.unticked)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if let songs = row.songs {
                    Text(songs.formatted()).font(CarbonFont.mono(10)).foregroundStyle(theme.pageInks.quiet)
                }
            }
            .frame(height: 23)
            .contentShape(Rectangle())
            .opacity(isLocked ? 0.6 : 1)
        }
        .buttonStyle(.carbonHover)
        .deviceKeyFocus(inRows: true, press)
        .disabled(isLocked)
        .accessibilityLabel(row.source.name)
        .accessibilityValue([row.isTicked ? "Ticked" : "Not ticked", row.songs.map(songs)]
            .compactMap { $0 }.joined(separator: ", "))
        .isDeviceTick()
    }

    private func press() {
        ClickPlayer.shared.play(.key)
        toggle()
    }
}

private extension View {
    /// Known to VoiceOver as something to switch.
    @ViewBuilder
    func isDeviceTick() -> some View {
        if #available(macOS 14, *) { accessibilityAddTraits(.isToggle) } else { self }
    }
}

extension DeviceKeepSource {
    var symbol: String {
        switch self {
        case .artist: return "person"
        case .list(let list):
            switch list.kind {
            case .playlist: return "music.note.list"
            case .crate: return "shippingbox"
            case .smartCrate: return "gearshape"
            }
        }
    }
}
