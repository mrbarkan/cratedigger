import CrateDiggerCore
import SwiftUI

/// What a page draws in place of the browser's columns. It observes
/// `DevicePagesModel` and not `LibraryViewModel`, so playback does not draw
/// it again.
struct DevicePageContent: View {
    let page: DevicePage

    var body: some View {
        switch page {
        case .overview: OverviewPlaceholder()
        // Browse is the browser itself; the others are not built yet.
        case .browse, .music, .artwork, .firmware, .settings, .setup: EmptyView()
        }
    }
}

/// The line and the cards as plain text, until the Overview page is built.
private struct OverviewPlaceholder: View {
    @Environment(\.carbon) private var theme
    @EnvironmentObject private var pages: DevicePagesModel

    var body: some View {
        if let overview = pages.overview?.overview {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(overview.line)
                        .font(CarbonFont.sans(18, weight: .bold))
                        .foregroundStyle(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(overview.cards) { card in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.title)
                                .font(CarbonFont.sans(13, weight: .semibold))
                                .foregroundStyle(theme.ink)
                            Text(card.text)
                                .font(CarbonFont.sans(12))
                                .foregroundStyle(theme.quietInk)
                            if let path = card.menuPath {
                                Text(path)
                                    .font(CarbonFont.sans(12, weight: .medium))
                                    .foregroundStyle(theme.quietInk)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
        }
    }
}
