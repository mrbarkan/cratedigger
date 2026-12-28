import SwiftUI

/// What is on a page, scrolled when it is longer than the panel. It fades
/// where there is more, in place of the scroll bar.
struct DevicePageScroll<Content: View>: View {
    @Environment(\.carbon) private var theme
    /// Of the panel.
    let height: CGFloat
    /// Where the fade begins, from the left: a column that fits stays clear.
    var fadesFrom: CGFloat = 0
    @ViewBuilder let content: () -> Content
    @State private var more = MoreContent()

    private static var fade: CGFloat { 34 }
    private static var topFade: CGFloat { 16 }
    /// Less than this is no more than the space under the last row.
    private static var least: CGFloat { 8 }
    /// Gone once the end is reached.
    private var strength: Double { more.below < Self.least ? 0 : min(1, more.below / Self.fade) }
    private var topStrength: Double { min(1, more.above / Self.topFade) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content()
                .background(GeometryReader { proxy in
                    // No more than the fade needs, so that a long page is not drawn again with every step.
                    let frame = proxy.frame(in: .named("page"))
                    Color.clear.preference(key: MoreContentKey.self, value: MoreContent(
                        above: min(Self.topFade, max(0, -frame.minY)), below: min(Self.fade, max(0, frame.maxY - height))))
                })
        }
        .coordinateSpace(name: "page")
        .onPreferenceChange(MoreContentKey.self) { more = $0 }
        .mask {
            HStack(spacing: 0) {
                Color.black.frame(width: fadesFrom)
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(1 - topStrength), .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.topFade)
                    Color.black
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black.opacity(1 - strength), location: 0.55)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                }
            }
        }
        .overlay(alignment: .bottom) {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(theme.pageInks.quiet)
                .padding(.bottom, 3)
                .padding(.leading, fadesFrom)
                .opacity(strength)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct MoreContent: Equatable {
    var above: CGFloat = 0, below: CGFloat = 0
}

private struct MoreContentKey: PreferenceKey {
    static let defaultValue = MoreContent()
    static func reduce(value: inout MoreContent, nextValue: () -> MoreContent) {
        let next = nextValue()
        value = MoreContent(above: max(value.above, next.above), below: max(value.below, next.below))
    }
}
