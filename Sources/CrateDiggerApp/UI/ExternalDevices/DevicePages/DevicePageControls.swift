import CrateDiggerCore
import SwiftUI

// What the settings on the device pages are made of.

/// Drawn only: the row it stands in is the button.
struct DeviceTick: View {
    @Environment(\.carbon) private var theme
    let isOn: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3.5, style: .continuous)
        shape
            .fill(isOn ? theme.orange : theme.paper)
            .overlay { if !isOn { shape.strokeBorder(theme.pageInks.edge, lineWidth: 1) } }
            .overlay {
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .black)).foregroundStyle(theme.pageInks.onAccent)
                }
            }
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }
}

/// A slide switch. `set` is told what it was turned to.
struct DeviceSwitch: View {
    @Environment(\.carbon) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    let isOn: Bool
    var canChange = true
    let set: (Bool) -> Void

    var body: some View {
        Button(action: press) {
            Capsule()
                .fill(isOn ? theme.orange : theme.pageInks.track)
                .overlay(Capsule().strokeBorder(isOn ? Color.black.opacity(0.12) : theme.pageInks.edge, lineWidth: 1))
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(LinearGradient(colors: [.white, Color(white: 0.86)], startPoint: .top, endPoint: .bottom))
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5))
                        .depthShadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .padding(2.5)
                }
                .frame(width: 34, height: 20)
                .opacity(canChange ? 1 : 0.5)
                .animation(CarbonMotion.layout(CarbonMotion.state, reduceMotion: reduceMotion), value: isOn)
                .contentShape(Rectangle())
        }
        .buttonStyle(.carbonHover)
        .deviceKeyFocus(press)
        .disabled(!canChange)
        // A button that only says "On" is not known as something to switch.
        .accessibilityRepresentation {
            Toggle(label, isOn: Binding(get: { isOn }, set: set)).disabled(!canChange)
        }
    }

    private func press() {
        ClickPlayer.shared.play(.key)
        set(!isOn)
    }
}

/// One of a few: a groove with a raised key on the chosen one.
struct DeviceChoice<Value: Hashable & Sendable>: View {
    @Environment(\.carbon) private var theme
    @Environment(\.interfaceStyle) private var interfaceStyle
    let label: String
    let options: [DevicePageChoice<Value>]
    let selection: Value
    var canChange = true
    let choose: (Value) -> Void

    var body: some View {
        let groove = CarbonGeometry.styledShape(7, for: interfaceStyle)
        HStack(spacing: 2) { ForEach(options, content: key) }
            .padding(2)
            .background(groove.fill(theme.pageInks.track))
            .overlay(groove.strokeBorder(theme.hair, lineWidth: 1))
            .fixedSize()
            .opacity(canChange ? 1 : 0.5)
            .disabled(!canChange)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }

    private func key(_ option: DevicePageChoice<Value>) -> some View {
        let isOn = option.value == selection
        func press() {
            guard !isOn else { return }
            ClickPlayer.shared.play(.key)
            choose(option.value)
        }
        return Button(action: press) {
            // Both weights, so that the others stay where they are.
            ZStack {
                Text(option.title).font(CarbonFont.sans(11.5, weight: .semibold)).opacity(isOn ? 1 : 0)
                Text(option.title).font(CarbonFont.sans(11.5, weight: .medium)).opacity(isOn ? 0 : 1)
            }
            .foregroundStyle(isOn ? theme.ink : theme.pageInks.onTrack)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 22)
            .background {
                if isOn {
                    CarbonGeometry.styledShape(5, for: interfaceStyle)
                        .fill(theme.pageInks.chosen)
                        .depthShadow(color: .black.opacity(theme.isDark ? 0.5 : 0.18), radius: 1.5, y: 1)
                }
            }
            .overlay(alignment: .bottom) {
                if isOn { Capsule().fill(theme.orange).frame(height: 2).padding(.horizontal, 11).padding(.bottom, 1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.carbonHover)
        .deviceKeyFocus(press)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One of many: a key with the chosen one on it, which opens the list.
struct DevicePopUp<Value: Hashable & Sendable>: View {
    @Environment(\.carbon) private var theme
    @Environment(\.interfaceStyle) private var interfaceStyle
    let label: String
    let options: [DevicePageChoice<Value>]
    let selection: Value
    /// Off, it still has to say what is chosen.
    var canChange = true
    let choose: (Value) -> Void

    private var chosen: String { options.first { $0.value == selection }?.title ?? "" }

    var body: some View {
        let shape = CarbonGeometry.styledShape(6, for: interfaceStyle)
        Menu {
            Picker(label, selection: Binding(get: { selection }, set: { if $0 != selection { choose($0) } })) {
                ForEach(options) { Text(verbatim: $0.title).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: chosen).font(CarbonFont.sans(11.5, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .bold)).opacity(canChange ? 1 : 0.4)
            }
            .foregroundStyle(canChange ? theme.ink : theme.pageInks.quiet)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(shape.fill(canChange ? theme.pageInks.chosen : theme.paper))
            .overlay(shape.strokeBorder(theme.pageInks.edge.opacity(canChange ? 0.6 : 0.3), lineWidth: 1))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), \(chosen)")
        }
        // A borderless menu draws its label as a black template.
        .menuStyle(.button)
        .buttonStyle(.carbonHover)
        .menuIndicator(.hidden)
        .fixedSize()
        .deviceKeyFocus(openList)
        .disabled(!canChange)
    }

    /// From the keyboard, under the key that has the focus.
    private func openList() {
        guard let view = NSApp.keyWindow?.firstResponder as? DeviceKeyFocusView else { return }
        let menu = NSMenu()
        for option in options {
            let item = DevicePopUpItem(option.title) { if option.value != selection { choose(option.value) } }
            item.state = option.value == selection ? .on : .off
            menu.addItem(item)
        }
        let chosen = menu.items.first { $0.state == .on }
        menu.popUp(positioning: chosen, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY : 0), in: view)
    }
}

private final class DevicePopUpItem: NSMenuItem {
    private let choose: () -> Void

    init(_ title: String, choose: @escaping () -> Void) {
        self.choose = choose
        super.init(title: title, action: #selector(pick), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func pick() { choose() }
}

/// A field to type in. Escape empties it, unless it holds something saved.
struct DeviceField: View {
    /// For a text that is saved: Escape puts it back as it was, and leaving
    /// the field saves it, as Return does.
    struct Saved {
        let restore: () -> Void
        let commit: () -> Void
    }

    @Environment(\.carbon) private var theme
    @Environment(\.interfaceStyle) private var interfaceStyle
    let prompt: String
    var icon: String?
    @Binding var text: String
    var saved: Saved?
    /// Off, it still has to say what is in it.
    var canChange = true
    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = CarbonGeometry.styledShape(6, for: interfaceStyle)
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.pageInks.quiet)
                    .opacity(canChange ? 1 : 0.4)
                    .accessibilityHidden(true)
            }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(CarbonFont.sans(12))
                .foregroundStyle(theme.ink)
                .accessibilityLabel(prompt)
                .focused($isFocused)
                .onExitCommand { if let saved { saved.restore() } else { text = "" } }
                .onSubmit { saved?.commit() }
                .onChange(of: isFocused) { isIn in if !isIn { saved?.commit() } }
                .opacity(canChange ? 1 : 0)
                // The system draws its own prompt, and the text of a field that
                // is off, too faint to read.
                .overlay(alignment: .leading) {
                    if text.isEmpty || !canChange {
                        Text(verbatim: text.isEmpty ? prompt : text)
                            .font(CarbonFont.sans(12))
                            .foregroundStyle(theme.pageInks.quiet)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            if !text.isEmpty, saved == nil {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.pageInks.quiet)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.carbonHover)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(shape.fill(theme.paper))
        .overlay(shape.strokeBorder(theme.pageInks.edge.opacity(canChange ? 0.6 : 0.3), lineWidth: 1))
        .disabled(!canChange)
    }
}

/// One setting on a board: its name, a short line where it helps, and the
/// control.
struct DeviceSettingRow<Control: View>: View {
    @Environment(\.carbon) private var theme
    let title: String
    var note: String?
    /// A long note has the whole width, under the control.
    var isNoteBelow = false
    @ViewBuilder let control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(CarbonFont.sans(12.5, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let note, !isNoteBelow { DeviceNote(note) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control()
            }
            if let note, isNoteBelow { DeviceNote(note) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 40)
    }
}

/// A key as Core has it. `main`: the one of its page that is lit.
struct DeviceActionKey: View {
    let key: DevicePageKey
    let main: DevicePageAction?
    /// Said of a key that is off.
    var whyNot: String?
    let press: (DevicePageAction) -> Void

    var body: some View {
        DeviceTextKey(title: key.title, isOn: key.isOn, lit: key.action == main) { press(key.action) }
            .accessibilityHint(key.isOn ? "" : whyNot ?? "")
    }
}

/// What a page has to say first, with the key that sees to it.
struct DeviceMessageBoard: View {
    @Environment(\.carbon) private var theme
    let message: DevicePageMessage
    let main: DevicePageAction?
    let press: (DevicePageAction) -> Void

    var body: some View {
        DeviceBoard {
            HStack(spacing: 12) {
                Image(systemName: message.key == nil ? "info.circle" : "exclamationmark.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.pageInks.accent)
                    .accessibilityHidden(true)
                Text(verbatim: message.text)
                    .font(CarbonFont.sans(12.5))
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let key = message.key { DeviceActionKey(key: key, main: main, press: press) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 40)
        }
    }
}

/// What PodBox's settings on the iPod mean for this page.
struct DeviceNotesBoard: View {
    let notes: [PodBoxNote]

    var body: some View {
        DeviceBoard(title: "Good to know") {
            ForEach(notes) { note in
                if note.id != notes.first?.id { DeviceRowLine(inset: 14) }
                DeviceNoteRow(note: note)
            }
        }
    }
}

/// One of them, on whichever board it is about.
struct DeviceNoteRow: View {
    @Environment(\.carbon) private var theme
    let note: PodBoxNote

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: note.text)
                .font(CarbonFont.sans(12))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let path = note.menuPath { DeviceMenuPath(path: path) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}
