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
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 30)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Device pages")
    }

    private func row(isTight: Bool) -> some View {
        HStack(spacing: isTight ? 3 : 5) {
            ForEach(keys, id: \.self) { page in
                DevicePageKey(page: page, isOpen: page == open, isWaiting: waiting.contains(page), isTight: isTight) {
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
    let action: () -> Void

    /// Two keys do not stretch over the whole panel.
    private static let maxWidth: CGFloat = 132

    var body: some View {
        Button {
            ClickPlayer.shared.play(.key)
            action()
        } label: {
            HStack(spacing: isTight ? 3 : 6) {
                Text(page.title.uppercased())
                    .font(CarbonFont.mono(isTight ? 8 : 9, weight: .bold))
                    .tracking(isTight ? 0.3 : 1.2)
                    .foregroundStyle(isOpen ? theme.keyPrint(theme.ink) : theme.keyPrint(theme.quietInk))
                if isWaiting {
                    Circle()
                        .fill(theme.orange)
                        .frame(width: 5, height: 5)
                        .shadow(color: theme.orange.opacity(0.7), radius: 2.5)
                }
            }
            .fixedSize()
            .padding(.horizontal, isTight ? 4 : 9)
            .frame(maxWidth: Self.maxWidth, maxHeight: .infinity)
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
        .accessibilityLabel(page.title)
        .accessibilityValue(isWaiting ? "Something is waiting" : "")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

// MARK: - Inside a page

/// A framed group of rows, with a small heading over it when it has a title.
struct DeviceBoard<Content: View>: View {
    @Environment(\.carbon) private var theme
    @Environment(\.interfaceStyle) private var interfaceStyle
    var title: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = CarbonGeometry.styledShape(8, for: interfaceStyle)
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title.uppercased())
                    .font(CarbonFont.mono(9.5, weight: .bold))
                    .tracking(2)
                    .foregroundStyle(theme.quietInk)
                    .padding(.horizontal, 2)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content() }
                .background(shape.fill(theme.well.opacity(theme.isDark ? 0.55 : 0.45)))
                .overlay(shape.strokeBorder(theme.hair, lineWidth: 1))
        }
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
            KeyButton(style: !isOn ? .disabled : lit ? .selected : .normal, action: action) { Text(title.uppercased()) }
                .disabled(!isOn)
                .accessibilityLabel(title)
        }
    }
}

/// Where something is on the device, as Core writes it: "Settings ▸ Library".
struct DeviceMenuPath: View {
    @Environment(\.carbon) private var theme
    let path: String

    private var steps: [String] { path.components(separatedBy: " ▸ ") }

    var body: some View {
        // One text, so that a long path wraps like any other line.
        steps.dropFirst().reduce(Text(steps.first ?? "")) { line, step in
            line + Text("  ") + Text(Image(systemName: "chevron.right")).font(.system(size: 7, weight: .semibold))
                + Text("  " + step)
        }
        .font(CarbonFont.sans(11))
        .foregroundStyle(theme.quietInk)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(steps.joined(separator: ", then "))
    }
}

extension CarbonTheme {
    /// The accent for small symbols and words: on the light cards the accent
    /// itself is too pale to read.
    var quietAccent: Color {
        guard !isDark else { return orange }
        return Color(nsColor: NSColor(orangeLo).blended(withFraction: 0.11, of: NSColor(ink)) ?? NSColor(orangeLo))
    }

    /// `ink3` for words that have to be read: on the light cards and keys
    /// `ink3` itself is under 4.5 to 1.
    var quietInk: Color {
        guard !isDark else { return ink3 }
        return Color(nsColor: NSColor(ink3).blended(withFraction: 0.22, of: NSColor(ink)) ?? NSColor(ink3))
    }
}
