import CrateDiggerCore
import SwiftUI

/// The first page of a device: what it is, how it is, what is waiting on it
/// and what the next Sync would do.
struct OverviewPage: View {
    @EnvironmentObject private var pages: DevicePagesModel

    var body: some View {
        if let values = pages.overview {
            GeometryReader { room in page(values, height: room.size.height) }
        }
    }

    private static let deviceWidth: CGFloat = 292, gap: CGFloat = 34

    private func page(_ values: DeviceOverviewValues, height: CGFloat) -> some View {
        // As beside a bar of two rows in a window of 1200 by 820.
        let isLow = height < 430
        let margin: CGFloat = isLow ? 15 : 22
        return DevicePageScroll(height: height, fadesFrom: DevicePageMetrics.inset + Self.deviceWidth + Self.gap / 2) {
            HStack(alignment: .top, spacing: Self.gap) {
                OverviewDevice(values: values, room: height - 2 * margin, isLow: isLow, press: pages.press)
                    .frame(width: Self.deviceWidth, alignment: .leading)
                    // Else VoiceOver goes across, from one column to the other.
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(values.profile.name)
                    .accessibilitySortPriority(1)
                VStack(alignment: .leading, spacing: 16) {
                    OverviewLine(line: values.overview.line, note: values.glance.note)
                    if !values.overview.cards.isEmpty { OverviewCards(values: values, press: pages.press) }
                    if let next = values.nextSync { OverviewNextSync(next: next, press: pages.press) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("What is waiting")
            }
            .padding(.horizontal, DevicePageMetrics.inset)
            .padding(.vertical, margin)
        }
    }
}

// MARK: - The device

private struct OverviewDevice: View {
    @Environment(\.carbon) private var theme
    let values: DeviceOverviewValues
    /// The height there is for this column without scrolling.
    let room: CGFloat
    let isLow: Bool
    let press: (DevicePagePress) -> Void

    private var spacing: CGFloat { isLow ? 12 : 18 }
    private var rowHeight: CGFloat { isLow ? 28 : 33 }

    /// As large as fits, so that the keys under it are on screen.
    private var pictureHeight: CGFloat {
        let rows = CGFloat(values.glance.rows.count) * (rowHeight + 1)
        // The reason under them takes up to three lines.
        let keys: CGFloat = values.glance.videoLimit == nil ? 30 : 82
        return min(212, max(88, room - rows - keys - 2 * spacing))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack(spacing: 20) {
                picture
                name
            }
            if !values.glance.rows.isEmpty { rows }
            keys
        }
    }

    private var picture: some View {
        DevicePicture(profile: values.profile, height: pictureHeight)
            .shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.22), radius: 10, y: 6)
            .saturation(values.isConnected ? 1 : 0)
            .opacity(values.isConnected ? 1 : 0.45)
            .accessibilityHidden(true)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(values.profile.name)
                .font(CarbonFont.sans(26, weight: .bold))
                .foregroundStyle(theme.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text(values.glance.model)
                .font(CarbonFont.sans(13))
                .foregroundStyle(theme.ink2)
            HStack(spacing: 7) {
                DeviceLamp(isLit: values.isConnected)
                Text(values.glance.status)
                    .font(CarbonFont.sans(12.5, weight: .medium))
                    .foregroundStyle(theme.ink)
            }
            .padding(.top, 5)
        }
        .accessibilityElement(children: .combine)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(values.glance.rows) { row in
                if row.id != values.glance.rows.first?.id { DeviceRowLine() }
                HStack {
                    Text(row.name)
                        .foregroundStyle(theme.pageInks.quiet)
                    Spacer()
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(row.value)
                            .fontWeight(.medium)
                            .foregroundStyle(theme.ink)
                        if let asOf = row.asOf {
                            Text(asOf)
                                .font(CarbonFont.sans(10.5))
                                .foregroundStyle(theme.pageInks.quiet)
                        }
                    }
                }
                .font(CarbonFont.sans(12))
                .lineLimit(1)
                .frame(height: rowHeight)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var keys: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                if values.glance.sendsVideos {
                    DeviceTextKey(title: "Send Videos…", isOn: values.canUseDevice, minWidth: 138) { press(.sendVideos) }
                        .modifier(SendVideosTip(isShown: values.glance.videoLimit == nil))
                }
                DeviceTextKey(title: "Eject", isOn: values.canUseDevice) { press(.eject) }
            }
            if let limit = values.glance.videoLimit {
                Text(limit)
                    .font(CarbonFont.sans(11))
                    .foregroundStyle(theme.pageInks.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// What Send Videos… does. Not where the reason under the key says that they
/// only go to a folder on the Mac.
private struct SendVideosTip: ViewModifier {
    private static let text = "Converts videos to the form PodBox plays and puts them in Movies, TV Shows or Music Videos on the iPod."
    let isShown: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isShown {
            content.carbonTip(Self.text).accessibilityHint(Self.text)
        } else {
            content
        }
    }
}

/// The picture the owner chose, else the one of its kind.
struct DevicePicture: View {
    @Environment(\.carbon) private var theme
    let profile: ExternalDeviceProfile
    let height: CGFloat

    var body: some View {
        if let icon = profile.pictureID {
            IPodIcon(id: icon, height: height)
        } else {
            Image(systemName: profile.symbolName)
                .font(.system(size: height * 0.42, weight: .light))
                .foregroundStyle(theme.ink2)
                .frame(width: height * 0.62, height: height)
        }
    }
}

// MARK: - How it is

private struct OverviewLine: View {
    @Environment(\.carbon) private var theme
    let line: String
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(line)
                .font(CarbonFont.sans(18, weight: .bold))
                .foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
            if let note {
                Text(note)
                    .font(CarbonFont.sans(12))
                    .foregroundStyle(theme.ink2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct OverviewCards: View {
    let values: DeviceOverviewValues
    let press: (DevicePagePress) -> Void

    var body: some View {
        let cards = values.overview.cards
        let keys = cards.compactMap(\.key)
        DeviceBoard {
            ForEach(cards) { card in
                if card.id != cards.first?.id { DeviceRowLine(inset: 52) }
                OverviewCard(card: card, isLive: values.isLive(card), keys: keys, press: press)
            }
        }
    }
}

private struct OverviewCard: View {
    @Environment(\.carbon) private var theme
    let card: DeviceCard
    let isLive: Bool
    /// Of all cards.
    let keys: [String]
    let press: (DevicePagePress) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.pageInks.accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title)
                    .font(CarbonFont.sans(13, weight: .semibold))
                    .foregroundStyle(theme.ink)
                Text(card.text)
                    .font(CarbonFont.sans(11.5))
                    .foregroundStyle(theme.ink2)
                if let path = card.menuPath { DeviceMenuPath(path: path) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let key = card.key, let action = card.action {
                DeviceTextKey(title: key, isOn: isLive, peers: keys, minWidth: 116) { press(.card(action)) }
                    .accessibilityHint(card.title)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 62)
    }

    private var symbol: String {
        switch card.level {
        case .cutOffFirmware: return "exclamationmark.triangle"
        case .knownByName: return "questionmark.circle"
        case .syncCannotRemove: return "minus.circle"
        case .featureStopped: return "exclamationmark.circle"
        case .firmwareUpdate: return "arrow.down.circle"
        case .playsWaiting: return "headphones"
        case .firstTry: return card.action == .openPage(.artwork) ? "person.crop.square" : "music.note.list"
        case .stepOnIPod: return "arrow.clockwise"
        }
    }
}

// MARK: - Next Sync

private struct OverviewNextSync: View {
    @Environment(\.carbon) private var theme
    let next: DeviceNextSync
    let press: (DevicePagePress) -> Void

    var body: some View {
        DeviceBoard(title: "Next Sync") {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    if !next.figures.isEmpty {
                        // Beside each other where there is room.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 26) { figures }
                            VStack(alignment: .leading, spacing: 6) { figures }
                        }
                    }
                    if let line = next.line {
                        Text(line)
                            .font(CarbonFont.sans(11.5))
                            .foregroundStyle(theme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DeviceTextKey(title: next.figures.isEmpty ? "Open Music" : "See the List", minWidth: 116) { press(.card(.openPage(.music))) }
            }
            .padding(14)
        }
    }

    private var figures: some View {
        ForEach(next.figures, id: \.text) { figure in
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(figure.amount)
                    .font(CarbonFont.mono(15, weight: .bold))
                    .foregroundStyle(theme.ink)
                Text(figure.text)
                    .font(CarbonFont.sans(11.5))
                    .foregroundStyle(theme.ink2)
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
        }
    }
}
