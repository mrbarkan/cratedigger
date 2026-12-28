import CrateDiggerCore
import SwiftUI

/// The keys of a device's pages, along the top of the browser panel.
struct DevicePageKeys: View {
    @Environment(\.carbon) private var theme
    let keys: [DevicePage]
    let open: DevicePage
    /// Their keys carry a lamp.
    let waiting: Set<DevicePage>
    let choose: (DevicePage) -> Void

    var body: some View {
        // Seven keys are tight beside INSPECTOR, where Browse is shown.
        ViewThatFits(in: .horizontal) {
            row(isTight: false)
            row(isTight: true)
            // A theme with a wide font: the print shrinks before a key is lost.
            row(isTight: true, shrinks: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 30)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Device pages")
    }

    /// A few keys do not stretch over the whole panel.
    private static let keyWidth: CGFloat = 132

    private func row(isTight: Bool, shrinks: Bool = false) -> some View {
        let layout = shrinks ? AnyLayout(ShrinkingRow(spacing: 3)) : AnyLayout(HStackLayout(spacing: isTight ? 3 : 5))
        return layout {
            ForEach(keys, id: \.self) { page in
                DevicePageKey(page: page, isOpen: page == open, isWaiting: waiting.contains(page), isTight: isTight,
                              shrinks: shrinks) {
                    choose(page)
                }
                if page == .browse {
                    Rectangle()
                        .fill(theme.ink4.opacity(0.35))
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, isTight ? 2 : 5)
                }
            }
        }
        .frame(maxWidth: CGFloat(keys.count) * Self.keyWidth)
    }
}

/// Keys that each give up the same share of their width, so that no print is
/// much smaller than the others.
private struct ShrinkingRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions(by: CGSize(width: ideal(subviews), height: 30)).width,
               height: proposal.height ?? 30)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let gaps = spacing * CGFloat(subviews.count - 1)
        let share = (bounds.width - gaps) / max(1, ideal(subviews) - gaps)
        var x = bounds.minX
        for subview in subviews {
            let width = subview.sizeThatFits(.unspecified).width * share
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    private func ideal(_ subviews: Subviews) -> CGFloat {
        subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(spacing * CGFloat(subviews.count - 1), +)
    }
}

/// A header key with a lit bar while its page is open, as DISPLAY has one for
/// its screen.
private struct DevicePageKey: View {
    @Environment(\.carbon) private var theme
    let page: DevicePage
    let isOpen: Bool
    let isWaiting: Bool
    let isTight: Bool
    let shrinks: Bool
    let action: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: isTight ? 3 : 6) {
                Text(page.title.uppercased())
                    .font(CarbonFont.mono(isTight ? 8 : 9, weight: .bold))
                    .tracking(isTight ? 0.3 : 1.2)
                    .foregroundStyle(isOpen ? theme.pageInks.openPageKey : theme.pageInks.pageKey)
                    .lineLimit(1)
                    .minimumScaleFactor(shrinks ? 0.5 : 1)
                if isWaiting {
                    Circle()
                        .fill(theme.orange)
                        .frame(width: 5, height: 5)
                        .shadow(color: theme.orange.opacity(0.7), radius: 2.5)
                }
            }
            .fixedSize(horizontal: !shrinks, vertical: true)
            .padding(.horizontal, isTight ? 4 : 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                Capsule(style: .continuous)
                    .fill(theme.orange)
                    .frame(height: 3)
                    .shadow(color: theme.orange.opacity(0.7), radius: 3)
                    .padding(.horizontal, isTight ? 8 : 14)
                    .padding(.bottom, 2)
                    .opacity(isOpen ? 1 : 0)
                    .animation(isOpen ? CarbonMotion.state : CarbonMotion.lampOff, value: isOpen)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.chassisKey)
        .deviceKeyFocus(press)
        .accessibilityLabel(page.title)
        .accessibilityValue(isWaiting ? "Something is waiting" : "")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private func press() {
        ClickPlayer.shared.play(.key)
        action()
    }
}

// MARK: - Inside a page

/// How far what is on a page, and the bar under it, stay from the sides.
enum DevicePageMetrics {
    static let inset: CGFloat = 24
}

/// A framed group of rows, with a small heading over it when it has a title.
struct DeviceBoard<Content: View>: View {
    @Environment(\.carbon) private var theme
    @Environment(\.interfaceStyle) private var interfaceStyle
    var title: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = CarbonGeometry.styledShape(8, for: interfaceStyle)
        VStack(alignment: .leading, spacing: 7) {
            if let title { DeviceHeading(title).padding(.horizontal, 2) }
            VStack(spacing: 0) { content() }
                .background(shape.fill(theme.well.opacity(theme.isDark ? 0.55 : 0.45)))
                .overlay(shape.strokeBorder(theme.hair, lineWidth: 1))
        }
    }
}

/// The small print over a group.
struct DeviceHeading: View {
    @Environment(\.carbon) private var theme
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(CarbonFont.mono(9.5, weight: .bold))
            .tracking(2)
            .foregroundStyle(theme.pageInks.quiet)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The hairline between two rows.
struct DeviceRowLine: View {
    @Environment(\.carbon) private var theme
    var inset: CGFloat = 0

    var body: some View {
        Rectangle().fill(theme.hair).frame(height: 1).padding(.leading, inset)
    }
}

/// A key inside a page, as wide as the longest of `peers`, so that keys under
/// each other line up.
struct DeviceTextKey: View {
    @Environment(\.carbon) private var theme
    @Environment(\.carbonGeometry) private var geometry
    let title: String
    var isOn = true
    /// In the accent: the one key of a row that matters most.
    var lit = false
    var peers: [String] = []
    var minWidth: CGFloat = 86
    let action: () -> Void

    var body: some View {
        ZStack {
            ForEach(peers + [title], id: \.self) { name in
                Text(name.uppercased())
                    .font(CarbonFont.mono(9, weight: .bold))
                    .tracking(1.2)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 14)
            }
        }
        .frame(minWidth: minWidth)
        .frame(height: geometry.keyHeight)
        .hidden()
        .overlay {
            KeyButton(style: !isOn ? .disabled : lit ? .selected : .normal, action: action) {
                if lit, isOn {
                    // Not every theme's own print can be read on its accent.
                    Text(title.uppercased()).foregroundStyle(theme.pageInks.onAccent)
                } else {
                    Text(title.uppercased())
                }
            }
                .deviceKeyFocus {
                    ClickPlayer.shared.play(.key)
                    action()
                }
                .disabled(!isOn)
                .accessibilityLabel(title)
        }
    }
}

/// A quieter key inside a page: words in the accent.
struct DeviceLinkKey: View {
    @Environment(\.carbon) private var theme
    let title: String
    var icon: String?
    var isOn = true
    /// Said in place of the title, where several keys have the same.
    var spoken: String?
    /// Beside others that matter more.
    var isQuiet = false
    let action: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: 5) {
                Text(title).font(CarbonFont.sans(12, weight: .semibold))
                if let icon { Image(systemName: icon).font(.system(size: 8.5, weight: .bold)).accessibilityHidden(true) }
            }
            .foregroundStyle(!isOn ? theme.pageInks.quiet : isQuiet ? theme.pageInks.second : theme.pageInks.accent)
            // Else it reads as one more note.
            .opacity(isOn ? 1 : 0.55)
            .lineLimit(1)
            .fixedSize()
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.carbonHover)
        .deviceKeyFocus(press)
        .disabled(!isOn)
        .accessibilityLabel(spoken ?? title)
    }

    private func press() {
        ClickPlayer.shared.play(.key)
        action()
    }
}

/// Small print of a page.
struct DeviceNote: View {
    @Environment(\.carbon) private var theme
    let text: String
    var size: CGFloat = 11.5

    init(_ text: String, size: CGFloat = 11.5) {
        self.text = text
        self.size = size
    }

    var body: some View {
        Text(verbatim: text)
            .font(CarbonFont.sans(size))
            .foregroundStyle(theme.pageInks.quiet)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Lit beside what is connected or in use.
struct DeviceLamp: View {
    @Environment(\.carbon) private var theme
    var isLit = true
    var size: CGFloat = 7
    /// Something is still to be done: the accent, as on the key of a page.
    var isWaiting = false

    var body: some View {
        Circle()
            .fill(isWaiting ? theme.orange : isLit ? theme.cyan : theme.ink4)
            .frame(width: size, height: size)
            .shadow(color: (isWaiting ? theme.orange : theme.cyan).opacity(isWaiting || isLit ? 0.7 : 0), radius: 3)
            .accessibilityHidden(true)
    }
}

/// Where something is on the device, as Core writes it: "Settings ▸ Library".
struct DeviceMenuPath: View {
    @Environment(\.carbon) private var theme
    let path: String

    private var steps: [String] { path.components(separatedBy: " ▸ ") }
    private var unbroken: [String] { steps.map { $0.replacingOccurrences(of: " ", with: "\u{A0}") } }

    var body: some View {
        // One text, so that a long path wraps like any other line: only after a
        // chevron, which stays with the step before it.
        unbroken.dropFirst().reduce(Text(unbroken.first ?? "")) { line, step in
            line + Text("\u{A0}\u{2060}\u{A0}\u{2060}")
                + Text(Image(systemName: "chevron.right")).font(.system(size: 7, weight: .semibold))
                + Text("  " + step)
        }
        .font(CarbonFont.sans(11))
        .foregroundStyle(theme.pageInks.quiet)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(steps.joined(separator: ", then "))
    }
}
