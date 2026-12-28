import CrateDiggerCore
import SwiftUI

/// What happens to album covers.
struct ArtworkCoversBoard: View {
    let covers: ArtworkPageValues.Covers
    let pressPage: (DevicePageAction) -> Void
    let change: (ArtworkPageChange) -> Void

    var body: some View {
        DeviceBoard {
            DeviceSettingRow(title: "Covers in the songs", note: covers.offLine?.text ?? covers.note, isNoteBelow: true) {
                DeviceChoice(label: "Covers in the songs", options: covers.choices, selection: covers.chosen,
                             canChange: covers.offLine == nil) { change(.coverMode($0)) }
            }
            if let key = covers.offLine?.key {
                DeviceLinkKey(title: key.title, isOn: key.isOn) { pressPage(key.action) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.top, -6)
                    .padding(.bottom, 4)
            }
            if let warning = covers.warning { ArtworkWarning(text: warning) }
            if !covers.sizes.isEmpty {
                DeviceRowLine(inset: 14)
                DeviceSettingRow(title: "How large at most") {
                    DevicePopUp(label: "How large at most", options: covers.sizes, selection: covers.chosenSize) {
                        change(.coverSize($0))
                    }
                }
            }
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: covers.coverFile.title, note: covers.coverFile.caption) {
                DeviceSwitch(label: covers.coverFile.title, isOn: covers.coverFile.isOn, canChange: covers.coverFile.canChange) {
                    change(.coverFile($0))
                }
            }
        }
    }
}

private struct ArtworkWarning: View {
    @Environment(\.carbon) private var theme
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.pageInks.accent)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(CarbonFont.sans(11.5))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
    }
}

/// Left to do on the iPod before new covers and pictures show there.
struct ArtworkStepBoard: View {
    @Environment(\.carbon) private var theme
    let path: String

    var body: some View {
        DeviceBoard {
            VStack(alignment: .leading, spacing: 3) {
                Text(ArtworkPageValues.stepText)
                    .font(CarbonFont.sans(12))
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                DeviceMenuPath(path: path)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .accessibilityElement(children: .combine)
        }
    }
}

/// What the choices put on the device, for one made-up song.
struct ArtworkExampleBoard: View {
    @Environment(\.carbon) private var theme
    let rows: [ArtworkExampleRow]
    let noun: String
    /// It has a column of its own, so it gets a heading like the other one.
    let isColumn: Bool

    private var title: String { "What lands on the \(noun)" }

    var body: some View {
        if isColumn {
            VStack(alignment: .leading, spacing: 14) {
                FirmwarePartTitle(title, note: "An example, with the choices made here.", isNoteBelow: true)
                board(title: nil)
            }
        } else {
            board(title: title)
        }
    }

    private func board(title: String?) -> some View {
        DeviceBoard(title: title) {
            VStack(alignment: .leading, spacing: 4) { ForEach(rows, content: row) }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
    }

    private func row(_ row: ArtworkExampleRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol(row.kind))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(theme.pageInks.quiet)
                .frame(width: 16)
            Text(verbatim: row.name)
                .font(CarbonFont.sans(12, weight: row.kind == .folder ? .regular : .medium))
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            if let note = row.note { DeviceNote(note).multilineTextAlignment(.trailing) }
        }
        .padding(.leading, CGFloat(row.depth) * 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.kind == .folder ? "Folder \(row.name)" : [row.name, row.note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isStaticText)
    }

    private func symbol(_ kind: ArtworkExampleRow.Kind) -> String {
        switch kind {
        case .folder: return "folder"
        case .song: return "music.note"
        case .cover: return "photo"
        case .picture: return "person.crop.square"
        }
    }
}

/// Artist pictures: where they go, the one that goes first, and those that
/// CrateDigger added.
struct ArtworkPicturesView: View {
    let pictures: ArtworkPageValues.Pictures
    let firstTry: DeviceTryCard?
    let notes: [PodBoxNote]
    let main: DevicePageAction?
    /// The page already says why nothing can be done now.
    let isReasonSaid: Bool
    let pressPage: (DevicePageAction) -> Void
    let change: (ArtworkPageChange) -> Void

    /// The try is what comes next; else the choices come first.
    private var isTryNext: Bool { main == .startTry(.picture) || main == .passTry(.picture) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FirmwarePartTitle("Artist pictures", note: ArtworkPageValues.Pictures.lead, isNoteBelow: true)
            if !notes.isEmpty { DeviceNotesBoard(notes: notes) }
            if isTryNext { card }
            VStack(alignment: .leading, spacing: 6) {
                board
                removal
            }
            if !isTryNext { card }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Artist pictures")
    }

    @ViewBuilder
    private var card: some View {
        if let firstTry {
            DeviceTryCardView(card: firstTry, main: main, isReasonSaid: isReasonSaid, press: pressPage)
                .id(DevicePageSpot.Part.firstTry(.picture))
        }
    }

    private var board: some View {
        DeviceBoard {
            DeviceSettingRow(title: "Where they go", note: pictures.note, isNoteBelow: true) {
                DeviceChoice(label: "Where they go", options: pictures.choices, selection: pictures.chosen) { change(.pictures($0)) }
            }
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: pictures.finds.title, note: pictures.finds.caption) {
                DeviceSwitch(label: pictures.finds.title, isOn: pictures.finds.isOn, canChange: pictures.finds.canChange) {
                    change(.finds($0))
                }
            }
            DeviceRowLine(inset: 14)
            DeviceSettingRow(title: "See all pictures", note: ArtworkPageValues.Pictures.openText) {
                DeviceActionKey(key: pictures.open, main: main, press: pressPage)
            }
        }
    }

    private var removal: some View {
        HStack(spacing: 12) {
            DeviceNote(isReasonSaid ? ArtworkPageValues.Pictures.yoursStay : pictures.whyNot ?? ArtworkPageValues.Pictures.yoursStay)
                .frame(maxWidth: .infinity, alignment: .leading)
            DeviceLinkKey(title: pictures.remove.title, isOn: pictures.remove.isOn) { pressPage(pictures.remove.action) }
                .accessibilityHint(pictures.whyNot ?? "")
        }
        .padding(.horizontal, 2)
    }
}
