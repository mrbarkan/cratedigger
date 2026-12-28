import CrateDiggerCore
import SwiftUI

/// Something the owner tries once before CrateDigger does all of it: the steps,
/// and the key for having seen that it works.
struct DeviceTryCardView: View {
    @Environment(\.carbon) private var theme
    let card: DeviceTryCard
    let main: DevicePageAction?
    /// The page already says why nothing can be done now.
    let isReasonSaid: Bool
    let press: (DevicePageAction) -> Void
    /// nil until the owner opens or closes them.
    @State private var showsSteps: Bool?

    /// Open while the page waits for this one.
    private var isOpen: Bool {
        showsSteps ?? (main == .passTry(card.id) || main == .startTry(card.id))
    }

    var body: some View {
        DeviceBoard {
            if card.isPassed { passed } else { waiting }
        }
    }

    private var passed: some View {
        HStack(alignment: .center, spacing: 12) {
            icon("checkmark.circle")
            title.frame(maxWidth: .infinity, alignment: .leading)
            if let again = card.again {
                DeviceLinkKey(title: again.title, isOn: again.isOn, spoken: card.againSpoken) { press(again.action) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 40)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(card.title)
                .font(CarbonFont.sans(12.5, weight: .semibold))
                .foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
            DeviceNote(card.text)
        }
    }

    private var waiting: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                icon("hand.raised")
                title.frame(maxWidth: .infinity, alignment: .leading)
                DeviceLinkKey(title: isOpen ? "Hide Steps" : "Show Steps") { showsSteps = !isOpen }
                    .padding(.top, -4)
            }
            if isOpen { steps }
            keys
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(card.steps.enumerated()), id: \.offset) { number, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(number + 1)")
                        .font(CarbonFont.mono(10.5, weight: .bold))
                        .foregroundStyle(theme.pageInks.accent)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: step.text)
                            .font(CarbonFont.sans(12))
                            .foregroundStyle(theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if let path = step.menuPath { DeviceMenuPath(path: path) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var keys: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if let first = card.first { DeviceActionKey(key: first, main: main, whyNot: card.whyNot, press: press) }
                DeviceActionKey(key: card.passed, main: main, whyNot: card.whyNot, press: press)
            }
            if let whyNot = card.whyNot, !isReasonSaid { DeviceNote(whyNot) }
        }
        .padding(.leading, 30)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(theme.pageInks.accent)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}
