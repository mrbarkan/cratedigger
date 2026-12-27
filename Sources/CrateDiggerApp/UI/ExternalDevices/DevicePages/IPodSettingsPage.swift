import CrateDiggerCore
import SwiftUI

/// What is set on the iPod itself, to read, and where in its menus to change it.
struct IPodSettingsPage: View {
    @EnvironmentObject private var pages: DevicePagesModel

    var body: some View {
        if let values = pages.overview, let settings = values.settings {
            let id = values.profile.id
            IPodSettingsContent(settings: settings,
                                boundFor: pages.boundForSetting.flatMap { $0.profileID == id ? $0.id : nil },
                                isUp: { pages.settingIsUp(profileID: id) }, press: { pages.press(.page($0)) })
                // The filter belongs to one device.
                .id(id)
        }
    }
}

private struct IPodSettingsContent: View {
    @Environment(\.carbon) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let settings: PlayerSettingsValues
    /// The row to bring up, and what to say once it is.
    let boundFor: String?
    let isUp: () -> Void
    let press: (DevicePageAction) -> Void

    @State private var filter = ""
    @State private var onlyChanged = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let message = settings.message { DeviceMessageBoard(message: message, main: message.key?.action, press: press) }
            head
            GeometryReader { room in
                ScrollViewReader { scroller in
                    DevicePageScroll(height: room.size.height) { page(width: room.size.width) }
                        // A new search begins at its top.
                        .id("\(filter)\(onlyChanged)")
                        .onAppear { bringUp(boundFor, in: scroller) }
                        .onChange(of: boundFor) { bringUp($0, in: scroller) }
                }
            }
        }
        .padding(.horizontal, DevicePageMetrics.inset)
        .padding(.top, 18)
    }

    private var head: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(settings.title)
                    .font(CarbonFont.sans(18, weight: .bold))
                    .foregroundStyle(theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if !settings.lead.isEmpty { DeviceNote(settings.lead, size: 12) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !settings.groups.isEmpty {
                DeviceField(prompt: "Find a setting", icon: "magnifyingglass", text: $filter).frame(width: 190)
                DeviceChoice(label: "Show", options: [.init(value: false, title: "All"), .init(value: true, title: "Changed")],
                             selection: onlyChanged) { onlyChanged = $0 }
            }
        }
    }

    private func page(width: CGFloat) -> some View {
        let shown = settings.filtered(filter, onlyChanged: onlyChanged)
        let menuNote = settings.menuNote(for: shown)
        return VStack(alignment: .leading, spacing: 14) {
            if settings.newerNote != nil || menuNote != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let newer = settings.newerNote { DeviceNote(newer) }
                    if let menuNote {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            IPodHiddenMark()
                            DeviceNote(menuNote)
                        }
                    }
                }
            }
            if let line = settings.nothingFound(filter, onlyChanged: onlyChanged) {
                HStack(spacing: 14) {
                    Text(verbatim: line).font(CarbonFont.sans(12.5)).foregroundStyle(theme.ink).lineLimit(2)
                    DeviceTextKey(title: "Show All", action: showAll)
                }
                .padding(.top, 6)
            } else {
                boards(shown, columns: width >= Self.wide ? 3 : 2)
                VStack(alignment: .leading, spacing: 3) {
                    if let update = settings.updateLine { DeviceNote(update, size: 11) }
                    if let source = settings.source { DeviceNote(source, size: 11) }
                }
            }
        }
        .padding(.bottom, 18)
    }

    /// Three columns, as in a window of 1200.
    private static let wide: CGFloat = 800

    private func boards(_ shown: [PlayerSettingsValues.Group], columns count: Int) -> some View {
        let columns = settings.columns(shown, count: count)
        return HStack(alignment: .top, spacing: 20) {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, groups in
                VStack(spacing: 16) { ForEach(groups, content: board) }
                    .frame(maxWidth: .infinity, alignment: .top)
                    // Read down a column, not across all of them.
                    .accessibilityElement(children: .contain)
            }
        }
    }

    private func board(_ group: PlayerSettingsValues.Group) -> some View {
        DeviceBoard(title: group.title) {
            ForEach(group.rows) { row in
                if row.id != group.rows.first?.id { DeviceRowLine(inset: 14) }
                IPodSettingRow(row: row, advice: settings.advice(for: row),
                               howToSee: row.isHiddenInMenus ? settings.menuNote : nil, hiddenHint: settings.hiddenHint)
                    .id(row.id)
            }
        }
    }

    private func showAll() {
        filter = ""
        onlyChanged = false
    }

    private func bringUp(_ id: String?, in scroller: ScrollViewProxy) {
        guard let id else { return }
        showAll()
        // Once all rows are in place.
        DispatchQueue.main.async {
            withAnimation(CarbonMotion.layout(CarbonMotion.panel, reduceMotion: reduceMotion)) {
                scroller.scrollTo(id, anchor: .center)
            }
            isUp()
        }
    }
}

private struct IPodSettingRow: View {
    @Environment(\.carbon) private var theme
    let row: PlayerSettingsValues.Row
    /// Why it stops something from working.
    let advice: String?
    /// Where the iPod hides the row: under the pointer, and aloud.
    let howToSee: String?
    let hiddenHint: String

    /// The page says to open Settings first.
    private var path: String { row.path.dropFirst().joined(separator: " ▸ ") }
    private var spokenPath: String? { row.path.isEmpty ? nil : row.path.joined(separator: ", then ") + "." }
    private var isChanged: Bool { row.mark == .changed }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // A long value goes under the name.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    name.lineLimit(1)
                    Spacer(minLength: 0)
                    if isChanged { changedWord.lineLimit(1) }
                    value.lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    value
                    if isChanged { changedWord }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let howToSee { IPodHiddenMark().help(howToSee) }
                if !path.isEmpty { DeviceMenuPath(path: path) }
            }
            if let note = row.note { DeviceNote(note, size: 11) }
            if let advice {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.pageInks.accent)
                    Text(verbatim: advice)
                        .font(CarbonFont.sans(11.5))
                        .foregroundStyle(theme.ink)
                        .lineLimit(4)
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.name, row.value, isChanged ? "changed" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue([advice, spokenPath, row.note].compactMap { $0 }.joined(separator: " "))
        .accessibilityHint(howToSee == nil ? "" : hiddenHint)
        .accessibilityAddTraits(.isStaticText)
    }

    private var name: some View {
        Text(verbatim: row.name).font(CarbonFont.sans(12.5, weight: .medium)).foregroundStyle(theme.ink)
    }

    /// Some themes' fonts have no bold to see, so a changed value says it.
    private var changedWord: some View {
        Text(verbatim: "changed").font(CarbonFont.sans(10)).foregroundStyle(theme.pageInks.quiet)
    }

    private var value: some View {
        Text(verbatim: row.value)
            .font(CarbonFont.sans(12.5, weight: isChanged ? .bold : .regular))
            .foregroundStyle(isChanged ? theme.ink : theme.pageInks.quiet)
    }
}

/// On a row the iPod hides, and on the line that says how to see it there.
private struct IPodHiddenMark: View {
    @Environment(\.carbon) private var theme

    var body: some View {
        Image(systemName: "eye.slash")
            .font(.system(size: 9))
            .foregroundStyle(theme.pageInks.quiet)
            .accessibilityHidden(true)
    }
}
