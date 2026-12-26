import SwiftUI

/// What is on a page, scrolled when it is longer than the panel. It fades at
/// the bottom while there is more, in place of the scroll bar.
struct DevicePageScroll<Content: View>: View {
    @Environment(\.carbon) private var theme
    /// Of the panel.
    let height: CGFloat
    /// Where the fade begins, from the left: a column that fits stays clear.
    var fadesFrom: CGFloat = 0
    @ViewBuilder let content: () -> Content
    @State private var below: CGFloat = 0

    private static var fade: CGFloat { 34 }
    /// Gone once the end is reached.
    private var strength: Double { min(1, below / Self.fade) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content()
                .background(GeometryReader { proxy in
                    // No more than the fade needs, so that a long page is not drawn again with every step.
                    Color.clear.preference(key: ContentBelow.self,
                                           value: min(Self.fade, max(0, proxy.frame(in: .named("page")).maxY - height)))
                })
        }
        .coordinateSpace(name: "page")
        .onPreferenceChange(ContentBelow.self) { below = $0 }
        .mask {
            HStack(spacing: 0) {
                Color.black.frame(width: fadesFrom)
                VStack(spacing: 0) {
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

private struct ContentBelow: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
