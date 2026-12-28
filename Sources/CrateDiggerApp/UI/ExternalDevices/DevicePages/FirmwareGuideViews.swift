import CrateDiggerCore
import SwiftUI

// MARK: - What is a firmware

/// In two short paragraphs, with a drawing of what the firmwares on the device
/// share.
struct FirmwareExplained: View {
    @Environment(\.carbon) private var theme
    let firmware: FirmwarePageValues
    let isWide: Bool
    let getToKnow: () -> Void

    var body: some View {
        // Nothing to draw without a firmware.
        let isWide = isWide && firmware.inUse != nil
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 30))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) { heading; whichOne }
                    VStack(alignment: .leading, spacing: 0) { heading; whichOne }
                }
                ForEach(FirmwareGuide.whatIsAFirmware(canChange: firmware.canChange), id: \.self) { DeviceNote($0, size: 12) }
            }
            .frame(maxWidth: isWide ? 320 : 640, alignment: .leading)
            if let inUse = firmware.inUse {
                VStack(alignment: .leading, spacing: 12) {
                    drawing(inUse)
                    if firmware.isIPod { FirmwareClaim(said: FirmwareGuide.applesSoftware, isQuiet: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 6)
    }

    private var heading: some View {
        Text("What is a firmware?")
            .font(CarbonFont.sans(16, weight: .bold))
            .foregroundStyle(theme.ink)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    private var whichOne: some View { DeviceLinkKey(title: "Which one is for me?", icon: "chevron.down", action: getToKnow) }

    private func drawing(_ inUse: FirmwarePageValues.InUse) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            onTheMusic(inUse)
            if firmware.isIPod { applesSoftware.frame(width: 132) }
        }
    }

    /// Two beside the one in use fit; the list above has them all, with their keys.
    private func onTheMusic(_ inUse: FirmwarePageValues.InUse) -> some View {
        let others = firmware.others.prefix(2)
        return VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 10) {
                FirmwareCartridge(name: inUse.name, mark: inUse.mark, word: firmware.inUseWord, isInUse: true,
                                  isLit: firmware.isRunning)
                ForEach(others) { FirmwareCartridge(name: $0.name, mark: $0.mark, isInUse: false) }
            }
            .padding(.horizontal, 12)
            HStack(spacing: 10) {
                Image(systemName: "music.note").font(.system(size: 13, weight: .semibold)).accessibilityHidden(true)
                Text("Your music").font(CarbonFont.sans(13, weight: .semibold))
                Spacer(minLength: 0)
                if firmware.canChange {
                    Text(others.isEmpty ? "Stays when you add another" : "The same for all").font(CarbonFont.sans(11.5))
                }
            }
            .foregroundStyle(oledFG)
            .padding(.horizontal, 16)
            .frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.oledSurface))
            .accessibilityElement(children: .combine)
        }
    }

    /// It stands by itself: what is on the iPod for the others is not in its lists.
    private var applesSoftware: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Apple's own software")
                .font(CarbonFont.sans(12.5, weight: .bold))
                .foregroundStyle(theme.ink)
            DeviceRowLine().padding(.vertical, 3)
            DeviceNote(FirmwareGuide.applesSoftwareShort.text, size: 11)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(shape.strokeBorder(theme.hair, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .combine)
    }
}

/// A firmware standing on the music, with what is its own.
private struct FirmwareCartridge: View {
    @Environment(\.carbon) private var theme
    let name: String
    let mark: String?
    var word: String?
    let isInUse: Bool
    var isLit = false

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: name)
                    .font(CarbonFont.sans(13, weight: .bold))
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if isInUse { DeviceLamp(isLit: isLit) }
            }
            if let mark { DeviceNote(mark, size: 11) }
            DeviceRowLine().padding(.vertical, 3)
            Text("Own settings, plays and music list")
                .font(CarbonFont.sans(11))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let word {
                Text(word)
                    .font(CarbonFont.sans(11.5, weight: .semibold))
                    .foregroundStyle(theme.ink)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(isInUse ? theme.pageInks.inUse : theme.well.opacity(theme.isDark ? 0.55 : 0.45)))
        .overlay(shape.strokeBorder(isInUse ? theme.cyan.opacity(0.8) : theme.hair, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Get to know

/// One line of the guide. Resting the pointer on it tells which page it is from.
private struct FirmwareClaim: View {
    @Environment(\.carbon) private var theme
    let said: FirmwareGuide.Said
    var icon: String?
    var isQuiet = false

    var body: some View {
        Group {
            if let icon {
                FirmwarePoint(text: said.text, icon: icon)
            } else {
                Text(verbatim: said.text)
                    .font(CarbonFont.sans(isQuiet ? 11.5 : 12.5))
                    .foregroundStyle(isQuiet ? theme.pageInks.quiet : theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("From \(said.page.shownAddress)")
        .carbonTip("From \(said.page.shownAddress)")
    }
}

extension URL {
    /// "rockbox.org".
    var shownHost: String { (host ?? "").replacingOccurrences(of: "www.", with: "") }
    /// "github.com/anthonyfletcher/podbox".
    var shownAddress: String { shownHost + (path == "/" ? "" : path) }
}

/// The four firmwares by what one wants from them.
struct FirmwareGuideView: View {
    @Environment(\.carbon) private var theme
    let firmware: FirmwarePageValues
    /// "iPod" or "device".
    let noun: String
    let press: (DevicePagePress) -> Void
    /// Brings the name and the keys of the one that was chosen into view.
    let didChoose: () -> Void
    @AppStorage("cratedigger.ui.showHoverTips") private var showsTips = true
    /// nil until the owner chose: the first one that is not in use.
    @State private var chosen: String?

    private static let cardsWidth: CGFloat = 262
    /// From the left of the page.
    static let cardsEnd = DevicePageMetrics.inset + cardsWidth

    private var shown: String { chosen ?? firmware.guide.first { !$0.isInUse }?.id ?? "podbox" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FirmwarePartTitle("What would you like your \(noun) to be?",
                              note: firmware.canChange ? "Your music stays where it is, and you can switch back." : nil)
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 7) { ForEach(firmware.guide, content: chooser) }
                    .frame(width: Self.cardsWidth)
                // As tall as the longest of the four, so that nothing under it
                // moves when another is chosen.
                ZStack(alignment: .topLeading) {
                    ForEach(firmware.guide) { row in
                        if let entry = FirmwareGuide.entry(id: row.id) {
                            FirmwareDetail(entry: entry, row: row, isRunning: firmware.isRunning, word: firmware.inUseWord,
                                           noun: noun, press: press)
                                .opacity(row.id == shown ? 1 : 0)
                                .allowsHitTesting(row.id == shown)
                                .disabled(row.id != shown)
                                .accessibilityHidden(row.id != shown)
                        }
                    }
                }
                .background(shape.fill(theme.well.opacity(theme.isDark ? 0.55 : 0.45)))
                .overlay(shape.strokeBorder(theme.hair, lineWidth: 1))
            }
            .fixedSize(horizontal: false, vertical: true)
            DeviceNote("Read on the projects' own pages on \(FirmwarePageValues.guideReadOn)."
                       + (showsTips ? " Rest the pointer on a line to see which page it is from." : ""))
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    @ViewBuilder
    private func chooser(_ row: FirmwarePageValues.GuideRow) -> some View {
        if let entry = FirmwareGuide.entry(id: row.id) {
            let isOn = row.id == shown
            Button { choose(row.id) } label: {
                HStack(spacing: 11) {
                    FirmwareSketch(id: row.id, width: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.wish)
                            .font(CarbonFont.sans(12.5, weight: .semibold))
                            .foregroundStyle(theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            Text(entry.name).font(CarbonFont.sans(11.5)).foregroundStyle(theme.pageInks.quiet)
                            if row.isInUse { DeviceLamp(isLit: firmware.isRunning, size: 6) }
                            if let word = word(row) { DeviceNote(word, size: 11).fixedSize() }
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isOn ? theme.pageInks.accent : theme.pageInks.quiet)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .frame(height: 63)
                .background(shape.fill(theme.well.opacity(isOn ? 0 : theme.isDark ? 0.55 : 0.45)))
                .overlay(shape.strokeBorder(isOn ? theme.orange : theme.hair, lineWidth: isOn ? 1.5 : 1))
                .contentShape(shape)
            }
            .buttonStyle(.carbonHover)
            .deviceKeyFocus { choose(row.id) }
            .accessibilityLabel("\(entry.name). \(entry.wish)")
            .accessibilityValue(word(row) ?? "")
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    private func choose(_ id: String) {
        ClickPlayer.shared.play(.key)
        chosen = id
        didChoose()
    }

    private func word(_ row: FirmwarePageValues.GuideRow) -> String? {
        row.isInUse ? firmware.inUseWord : row.isOnIt ? "On this \(noun)" : nil
    }
}

private struct FirmwareDetail: View {
    @Environment(\.carbon) private var theme
    let entry: FirmwareGuide.Entry
    let row: FirmwarePageValues.GuideRow
    let isRunning: Bool
    let word: String
    let noun: String
    let press: (DevicePagePress) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                FirmwareSketchPicture(id: entry.id, width: 136)
                VStack(alignment: .leading, spacing: 7) {
                    Text(entry.name)
                        .font(CarbonFont.sans(21, weight: .bold))
                        .foregroundStyle(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    FirmwareClaim(said: entry.what)
                    keys.padding(.top, 3)
                    if let whyNot = row.whyNot { FirmwareWhyNot(whyNot: whyNot, press: press) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .top, spacing: 24) {
                points("Good at", entry.goodAt, "checkmark")
                points("Good to know", entry.goodToKnow, "circle.fill")
            }
            VStack(alignment: .leading, spacing: 5) {
                DeviceHeading("Runs on")
                FirmwareClaim(said: entry.models, isQuiet: true)
                if let tried = row.triedHere { DeviceNote(tried) }
            }
            DeviceRowLine()
            facts
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var keys: some View {
        HStack(spacing: 8) {
            if row.isInUse {
                DeviceLamp(isLit: isRunning)
                Text(word).font(CarbonFont.sans(12.5, weight: .semibold)).foregroundStyle(theme.ink)
            }
            let page = entry.handWritten == nil ? "Open Its Page" : "Open \(entry.homepage.shownHost)"
            // CrateDigger cannot fetch this one, or put the first one on.
            let isPageKey = row.isPageNext || entry.handWritten != nil
            if isPageKey {
                DeviceTextKey(title: page, lit: row.isPageNext) { press(.openAddress(entry.homepage)) }
                    .accessibilityHint(entry.name)
            }
            if let key = row.key {
                DeviceTextKey(title: key.title, isOn: key.isOn, lit: !row.isPageNext) { press(.card(key.action)) }
            }
            if !isPageKey {
                DeviceLinkKey(title: page, icon: "arrow.up.right") { press(.openAddress(entry.homepage)) }
                    .accessibilityHint(entry.name)
                    .padding(.leading, row.key != nil || row.isInUse ? 4 : 0)
            }
        }
    }

    private func points(_ title: String, _ claims: [FirmwareGuide.Said], _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            DeviceHeading(title).padding(.bottom, 1)
            ForEach(claims, id: \.text) { FirmwareClaim(said: $0, icon: icon) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var facts: some View {
        if let version = row.version {
            HStack(alignment: .bottom, spacing: 24) {
                fact("Version", version.name)
                fact("Released", version.released)
                if let size = version.size { fact("Download", size) }
                Spacer(minLength: 0)
                DeviceNote(version.readLine)
            }
        } else {
            DeviceNote("Its newest version was not looked up yet.")
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            DeviceNote(name, size: 10.5)
            Text(verbatim: value).font(CarbonFont.sans(12, weight: .semibold)).foregroundStyle(theme.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Compare

/// The four side by side. The names stay on top while the rows scroll.
struct FirmwareCompareView: View {
    @Environment(\.carbon) private var theme
    /// `FirmwareGuide.Entry.id`.
    let inUse: String?
    let isRunning: Bool
    /// "In use".
    let word: String

    private static let titleWidth: CGFloat = 112, namesHeight: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            FirmwarePartTitle("Side by side", note: "What each project says about itself. The screens are sketches, not photos.")
            VStack(spacing: 0) {
                Color.clear.frame(height: Self.namesHeight).accessibilityHidden(true)
                ForEach(FirmwareGuide.compare) { row in
                    DeviceRowLine()
                    cells(row)
                }
            }
            .accessibilityElement(children: .contain)
            .background(shape.fill(theme.well.opacity(theme.isDark ? 0.55 : 0.45)))
            .overlay {
                GeometryReader { table in
                    let gone = -table.frame(in: .named("page")).minY
                    names.offset(y: min(max(0, gone), table.size.height - Self.namesHeight))
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(theme.hair, lineWidth: 1))
            .accessibilityElement(children: .contain)
        }
    }

    private var names: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.titleWidth)
            ForEach(FirmwareGuide.entries) { entry in
                HStack(spacing: 8) {
                    FirmwareSketch(id: entry.id, width: 34)
                    Text(entry.name).font(CarbonFont.sans(13, weight: .bold)).foregroundStyle(theme.ink)
                    if entry.id == inUse { DeviceLamp(isLit: isRunning, size: 6) }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(entry.id == inUse ? theme.pageInks.inUse : .clear)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(entry.name + (entry.id == inUse ? ", " + word.lowercased() : ""))
                .accessibilityAddTraits(.isHeader)
            }
        }
        .frame(height: Self.namesHeight)
        .background(theme.paper)
        .overlay(alignment: .bottom) { DeviceRowLine() }
    }

    private func cells(_ row: FirmwareGuide.Row) -> some View {
        HStack(spacing: 0) {
            Text(row.title)
                .font(CarbonFont.sans(11.5, weight: .semibold))
                .foregroundStyle(theme.ink)
                .padding(.leading, 12)
                .frame(width: Self.titleWidth, alignment: .leading)
                // Said with each cell.
                .accessibilityHidden(true)
            ForEach(FirmwareGuide.entries) { entry in
                let said = row.cells[entry.id]
                Text(verbatim: row.text(for: entry.id))
                    .font(CarbonFont.sans(11.5))
                    .foregroundStyle(said == nil ? theme.pageInks.quiet : theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(entry.id == inUse ? theme.pageInks.inUse : .clear)
                    .accessibilityLabel("\(entry.name), \(row.title): \(row.text(for: entry.id))")
                    .carbonTip(said.map { "From \($0.page.shownAddress)" } ?? "")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
