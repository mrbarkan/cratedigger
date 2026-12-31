import CrateDiggerCore
import SwiftUI

/// The parts of the Firmware page, in the order of the links on top of it.
enum FirmwarePart: CaseIterable {
    case inUse, others, keptSafe

    var title: String {
        switch self {
        case .inUse: return "In use"
        case .others: return "Others"
        case .keptSafe: return "Kept safe"
        }
    }

    /// The part being read. `frames` are where they are now, from the top of a
    /// page `height` high. At rest it is the first, however much is in view.
    static func shown(_ frames: [FirmwarePart: CGRect], height: CGFloat) -> FirmwarePart {
        guard let first = frames[.inUse], first.minY < -1 else { return .inUse }
        // The last one may be too short to come up.
        if let last = frames[.keptSafe], last.maxY <= height + 1 { return .keptSafe }
        return allCases.last { (frames[$0]?.minY ?? .infinity) <= height * 0.4 } ?? .inUse
    }
}

/// What runs on the iPod, the others there are, and the copies kept safe.
struct FirmwarePage: View {
    @EnvironmentObject private var pages: DevicePagesModel

    var body: some View {
        if let values = pages.overview, let firmware = values.firmware {
            GeometryReader { room in
                FirmwarePageContent(firmware: firmware, room: room.size,
                                    isBoundForTry: pages.boundForFirmwareTry == values.profile.id,
                                    tryIsUp: { pages.firmwareTryIsUp(profileID: values.profile.id) }, press: pages.press)
            }
            // What is opened and chosen belongs to one device.
            .id(values.profile.id)
        }
    }
}

private struct FirmwarePageContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let firmware: FirmwarePageValues
    let room: CGSize
    let isBoundForTry: Bool
    let tryIsUp: () -> Void
    let press: (DevicePagePress) -> Void

    @State private var part = FirmwarePart.inUse
    /// While a link is on its way, what it passes does not count.
    @State private var linkedAt = Date.distantPast

    private static let linksHeight: CGFloat = 38, tryID = "try"
    private var height: CGFloat { max(0, room.height - Self.linksHeight) }
    private var noun: String { firmware.isIPod ? "iPod" : "device" }
    private var isTryShown: Bool { firmware.firstTry?.isShown == true }

    var body: some View {
        ScrollViewReader { scroller in
            VStack(spacing: 0) {
                FirmwareLinks(part: part) { show($0, in: scroller) }
                    .frame(height: Self.linksHeight)
                DevicePageScroll(height: height) {
                    VStack(alignment: .leading, spacing: 16) {
                        inUse.firmwarePart(.inUse)
                        others.firmwarePart(.others)
                        FirmwareCopiesView(firmware: firmware, noun: noun, press: press).firmwarePart(.keptSafe)
                    }
                    .padding(.horizontal, DevicePageMetrics.inset)
                }
            }
            .onPreferenceChange(FirmwarePartFrames.self) { follow($0) }
            // After Check Again the card is there a moment later.
            .onChange(of: isBoundForTry && isTryShown) { if $0 { showTry(in: scroller) } }
            .onAppear { if isBoundForTry && isTryShown { showTry(in: scroller) } }
            .onDisappear { tryIsUp() }
        }
        .task(id: uncounted) { if !uncounted.isEmpty { press(.countFirmwareSizes) } }
    }

    private var inUse: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !firmware.messages.isEmpty { FirmwareMessages(messages: firmware.messages, press: press) }
            if let inUse = firmware.inUse {
                FirmwareInUseView(inUse: inUse, sketch: firmware.guide.first(where: \.isInUse)?.id,
                                  isRunning: firmware.isRunning, press: press)
            }
            if let first = firmware.firstTry, first.isShown {
                FirmwareTryCard(first: first, press: press).id(Self.tryID)
            }
        }
    }

    private var others: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !firmware.others.isEmpty { FirmwareOthers(title: firmware.othersTitle, others: firmware.others, press: press) }
            FirmwaresToTry(firmware: firmware, press: press)
        }
    }

    // MARK: Scrolling

    private func show(_ target: FirmwarePart, in scroller: ScrollViewProxy) {
        linkedAt = Date()
        part = target
        scroll(to: target, in: scroller)
    }

    private func showTry(in scroller: ScrollViewProxy) {
        // Once the steps are in place.
        DispatchQueue.main.async {
            scroll(to: Self.tryID, in: scroller)
            tryIsUp()
        }
    }

    private func scroll(to id: some Hashable, in scroller: ScrollViewProxy) {
        withAnimation(CarbonMotion.layout(CarbonMotion.panel, reduceMotion: reduceMotion)) { scroller.scrollTo(id, anchor: .top) }
    }

    private func follow(_ frames: [FirmwarePart: CGRect]) {
        guard Date().timeIntervalSince(linkedAt) > 0.7 else { return }
        let next = FirmwarePart.shown(frames, height: height)
        if next != part { part = next }
    }

    /// The others whose size is not known yet.
    private var uncounted: [String] {
        firmware.state == .unplugged || firmware.isHeld ? [] : firmware.others.filter { $0.size == nil }.map(\.id)
    }
}

private struct FirmwarePartFrames: PreferenceKey {
    static let defaultValue: [FirmwarePart: CGRect] = [:]
    static func reduce(value: inout [FirmwarePart: CGRect], nextValue: () -> [FirmwarePart: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    /// Tells the links where this part is, and gives them something to go to.
    func firmwarePart(_ part: FirmwarePart) -> some View {
        padding(.top, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: FirmwarePartFrames.self, value: [part: proxy.frame(in: .named("page"))])
            })
            .id(part)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(part.title)
    }
}

// MARK: - The links

private struct FirmwareLinks: View {
    @Environment(\.carbon) private var theme
    let part: FirmwarePart
    let show: (FirmwarePart) -> Void

    var body: some View {
        HStack(spacing: 22) {
            ForEach(FirmwarePart.allCases, id: \.self, content: link)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DevicePageMetrics.inset)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) { DeviceRowLine() }
    }

    private func link(_ item: FirmwarePart) -> some View {
        let isOn = item == part
        func press() {
            ClickPlayer.shared.play(.key)
            show(item)
        }
        return Button(action: press) {
            // Both weights, so that the others stay where they are.
            ZStack {
                Text(item.title).font(CarbonFont.sans(12, weight: .bold)).opacity(isOn ? 1 : 0)
                Text(item.title).font(CarbonFont.sans(12, weight: .medium)).opacity(isOn ? 0 : 1)
            }
            .foregroundStyle(isOn ? theme.ink : theme.pageInks.quiet)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) { Capsule().fill(theme.orange).frame(height: 2).opacity(isOn ? 1 : 0) }
            .animation(CarbonMotion.state, value: isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(.carbonHover)
        .deviceKeyFocus(press)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Kept safe

private struct FirmwareCopiesView: View {
    @Environment(\.carbon) private var theme
    let firmware: FirmwarePageValues
    let noun: String
    let press: (DevicePagePress) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FirmwarePartTitle("Kept safe", note: !firmware.canChange ? nil
                : "A copy goes to this Mac before each change.")
            if let copies = firmware.copies {
                DeviceBoard {
                    ForEach(copies.rows) { row in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: row.name)
                                .font(CarbonFont.sans(12.5, weight: .semibold))
                                .foregroundStyle(theme.ink)
                            DeviceNote(row.line)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .accessibilityElement(children: .combine)
                        DeviceRowLine()
                    }
                    HStack(spacing: 8) {
                        DeviceNote(copies.line)
                        Spacer(minLength: 10)
                        DeviceTextKey(title: "Show in Finder") { press(.showFirmwareCopies) }
                        if let back = copies.putBack {
                            DeviceTextKey(title: back.title, isOn: back.isOn) { press(.card(back.action)) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            } else {
                DeviceNote(firmware.noCopiesLine, size: 12)
            }
            // Not while a change is unfinished: that is seen to first.
            if let first = firmware.firstTry, first.isPassed, firmware.canChange, firmware.state != .cutOff {
                HStack(spacing: 10) {
                    DeviceNote("This \(noun) passed the check before the first change.")
                    DeviceLinkKey(title: FirmwarePageValues.Try.againKey, isOn: first.canTakeBack) { press(.takeBackFirmwareTry) }
                        .accessibilityHint(FirmwarePageValues.Try.againHint)
                        .carbonTip(FirmwarePageValues.Try.againHint)
                }
            }
        }
        .padding(.bottom, 24)
    }
}

/// The heading of a part, with a line beside it where there is room and it is
/// not to be under it, as the longer one of another part is.
struct FirmwarePartTitle: View {
    @Environment(\.carbon) private var theme
    let title: String
    let note: String?
    let isNoteBelow: Bool

    init(_ title: String, note: String?, isNoteBelow: Bool = false) {
        self.title = title
        self.note = note
        self.isNoteBelow = isNoteBelow
    }

    var body: some View {
        if isNoteBelow {
            below
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    heading
                    Spacer(minLength: 0)
                    if let note { DeviceNote(note).fixedSize() }
                }
                below
            }
        }
    }

    private var below: some View {
        VStack(alignment: .leading, spacing: 4) {
            heading
            if let note { DeviceNote(note) }
        }
    }

    private var heading: some View {
        Text(title)
            .font(CarbonFont.sans(18, weight: .bold))
            .foregroundStyle(theme.ink)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }
}
