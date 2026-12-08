import AppKit
import CrateDiggerCore
import SwiftUI

/// The smart crate editor: a name, what a rule is asked of (tracks or
/// albums), how the rules combine, the rules themselves, an optional limit,
/// and a live count of what the crate would hold.
///
/// Everything is a draft until Save: Cancel writes nothing. What a rule and a
/// crate do when edited (a field change starts the rule over, unfinished
/// rules are left out of the count and the file) is Core's
/// (`SmartCrateEditing`), as is the wording of the count.
final class SmartCrateEditorSheetController: ThemedSheetHostingController {
    private let original: SmartCrate?
    private let model: LibraryViewModel
    private let maxRulesHeight: CGFloat

    init(original: SmartCrate?, model: LibraryViewModel, maxRulesHeight: CGFloat) {
        self.original = original
        self.model = model
        self.maxRulesHeight = maxRulesHeight
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        setThemedRoot(SmartCrateEditorView(original: original, model: model, maxRulesHeight: maxRulesHeight) { [weak self] in
            self?.dismiss(nil)
        })
    }

    /// Presents the editor on `host`'s window: a new crate when `original` is nil.
    @MainActor
    static func present(original: SmartCrate?, model: LibraryViewModel, from host: NSViewController) {
        // The sheet's fixed parts take about 380 pt; the rules get the rest.
        let height = max(140, DeviceReviewSheetController.maxListHeight(for: host.view.window) - 120)
        host.presentAsSheet(SmartCrateEditorSheetController(original: original, model: model, maxRulesHeight: height))
    }
}

// MARK: - The draft

/// One rule row. The ID keeps a row's controls its own while rows above it
/// come and go; the text is what is in a number box, which is not always a
/// number yet.
private struct EditorRule: Identifiable, Equatable {
    let id = UUID()
    var rule: SmartRule
    var numberText: String

    init(_ rule: SmartRule) {
        self.rule = rule
        if case .number(let value) = rule.value {
            numberText = RuleNumberText.text(for: value, field: rule.field)
        } else {
            numberText = ""
        }
    }
}

// MARK: - SwiftUI body

private struct SmartCrateEditorView: View {
    @Environment(\.carbon) private var theme
    let original: SmartCrate?
    /// For its actions only: the sheet observes nothing of the view model.
    let model: LibraryViewModel
    let maxRulesHeight: CGFloat
    let onClose: () -> Void

    @State private var name: String
    @State private var scope: SmartCrate.Scope
    @State private var match: MatchMode
    @State private var rows: [EditorRule]
    @State private var limitOn: Bool
    @State private var limit: SmartCrate.Limit
    @State private var limitText: String

    @State private var summary: SmartCrateSummary?
    @State private var formats: [RuleChoice] = []
    @State private var saveFailure: String?
    /// The name the crate's file has now. It starts as the one the editor was
    /// opened on and follows a rename that went through before a failed
    /// write, so the next Save starts from where the file really is.
    @State private var storedName: String?
    @FocusState private var focus: Box?

    /// The boxes that take typing. A number box shows what was typed while it
    /// has the focus and what was stored once it loses it.
    private enum Box: Hashable {
        case name
        case number(UUID)
        case limit
    }

    private static let sheetWidth: CGFloat = 660
    private static let keyWidth: CGFloat = 64

    init(original: SmartCrate?, model: LibraryViewModel, maxRulesHeight: CGFloat, onClose: @escaping () -> Void) {
        self.original = original
        self.model = model
        self.maxRulesHeight = maxRulesHeight
        self.onClose = onClose
        let crate = original ?? SmartCrate(name: "", rules: [SmartRule.starter(for: .genre)])
        let limit = crate.limit ?? SmartCrate.Limit(count: 50, by: .playCount)
        _name = State(initialValue: crate.name)
        _scope = State(initialValue: crate.scope)
        _match = State(initialValue: crate.match)
        _rows = State(initialValue: crate.rules.map(EditorRule.init))
        _limitOn = State(initialValue: crate.limit != nil)
        _limit = State(initialValue: limit)
        _limitText = State(initialValue: String(limit.count))
        _storedName = State(initialValue: original?.name)
    }

    /// The crate as the controls stand, unfinished rules included.
    private var draft: SmartCrate {
        SmartCrate(name: name, match: match, rules: rows.map(\.rule), scope: scope, limit: limitOn ? limit : nil)
    }

    /// What the count is of: the finished rules, whatever the name box says,
    /// so typing a name counts nothing again.
    private var countedDraft: SmartCrate {
        var crate = draft.finished
        crate.name = "draft"
        return crate
    }

    private var nameCheck: CrateNameValidation {
        model.validateSmartCrateName(name, currentName: storedName)
    }

    private var canSave: Bool {
        nameCheck.isValid && SmartCrateSidebar.canSave(draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 16)
            nameRow
                .padding(.bottom, 12)
            scopeRow
                .padding(.bottom, 16)
            rulesHeader
                .padding(.bottom, 8)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach($rows) { $row in
                        ruleRow($row)
                    }
                }
                .padding(.trailing, 6)
            }
            .frame(maxHeight: maxRulesHeight)
            .fixedSize(horizontal: false, vertical: true)
            Button {
                rows.append(EditorRule(.starter(for: .genre)))
            } label: {
                Label("Add Rule", systemImage: "plus")
            }
            .controlSize(.small)
            .padding(.top, 8)
            limitRow
                .padding(.top, 16)
            Divider()
                .padding(.vertical, 14)
            actionBar
        }
        .padding(20)
        .frame(width: Self.sheetWidth)
        .background(theme.chassis)
        .onAppear { if original == nil { focus = .name } }
        .onChange(of: focus) { _ in settleBoxes() }
        .task { formats = await model.smartCrateFormatChoices() }
        // Counted as the rules change, after a pause in the typing, off the
        // main actor. A newer edit cancels the count of an older one.
        .task(id: countedDraft) {
            let crate = countedDraft
            guard SmartCrateSidebar.canSave(crate) else {
                summary = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if let counted = await model.smartCrateSummary(for: crate) { summary = counted }
        }
    }

    // MARK: Header, name, scope

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(original == nil ? "New Smart Crate" : "Edit Smart Crate")
                .font(CarbonFont.sans(22, weight: .bold))
                .foregroundStyle(theme.ink)
            Text("A smart crate holds whatever in your library fits its rules, and keeps itself up to date as you add, tag and play.")
                .font(CarbonFont.sans(12.5))
                .foregroundStyle(theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var nameRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                key("Name")
                TextField("Hi-Res albums, Not played this year…", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(CarbonFont.sans(13))
                    .focused($focus, equals: .name)
            }
            // Nothing typed yet is not a mistake to point at.
            if !name.isEmpty, case .invalid(let reason) = nameCheck {
                note(reason, lit: true)
                    .padding(.leading, Self.keyWidth + 10)
            }
        }
    }

    private var scopeRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                key("Holds")
                Picker("", selection: $scope) {
                    ForEach(SmartCrate.Scope.allCases, id: \.self) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 0)
            }
            note(scope == .albums
                 ? "An album matches on its average, or when most of its tracks do. A matched album brings all its tracks."
                 : "Each track is asked the rules by itself.",
                 lit: false)
                .padding(.leading, Self.keyWidth + 10)
        }
    }

    // MARK: Rules

    private var rulesHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            key("Rules")
            Text("Match")
                .font(CarbonFont.sans(12.5))
                .foregroundStyle(theme.ink2)
            Picker("", selection: $match) {
                ForEach(MatchMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text("of these rules")
                .font(CarbonFont.sans(12.5))
                .foregroundStyle(theme.ink2)
            Spacer(minLength: 0)
        }
    }

    private func ruleRow(_ row: Binding<EditorRule>) -> some View {
        let rule = row.wrappedValue.rule
        return HStack(alignment: .center, spacing: 8) {
            Picker("", selection: Binding(
                get: { rule.field },
                set: { row.wrappedValue = EditorRule(rule.changing(field: $0)) })) {
                ForEach(RuleFieldKind.allCases, id: \.self) { kind in
                    Section {
                        ForEach(RuleField.allCases.filter { $0.kind == kind }, id: \.self) { field in
                            Text(field.title).tag(field)
                        }
                    }
                }
            }
            .labelsHidden()
            .frame(width: 150)

            Picker("", selection: Binding(
                get: { rule.op },
                set: { row.wrappedValue = EditorRule(rule.changing(op: $0)) })) {
                ForEach(rule.field.kind.operators, id: \.self) { op in
                    Text(op.title).tag(op)
                }
            }
            .labelsHidden()
            .frame(width: 150)

            valueControl(row)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                rows.removeAll { $0.id == row.wrappedValue.id }
            } label: {
                Image(systemName: "minus.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.ink3)
            }
            .buttonStyle(.plain)
            .help("Remove this rule")
            .accessibilityLabel("Remove the \(rule.field.title) rule")
        }
    }

    @ViewBuilder
    private func valueControl(_ row: Binding<EditorRule>) -> some View {
        let rule = row.wrappedValue.rule
        switch rule.field.valueKind(for: rule.op) {
        case .none:
            EmptyView()
        case .text:
            TextField("", text: Binding(
                get: { if case .text(let text) = rule.value { return text } else { return "" } },
                set: { row.wrappedValue.rule.value = .text($0) }))
                .textFieldStyle(.roundedBorder)
                .font(CarbonFont.sans(12.5))
        case .number:
            HStack(spacing: 6) {
                TextField(RuleNumberText.placeholder(for: rule.field), text: Binding(
                    get: { row.wrappedValue.numberText },
                    set: { text in
                        row.wrappedValue.numberText = text
                        // Not a number yet: the rule is unfinished, and left
                        // out of the count and the file until it is one.
                        row.wrappedValue.rule.value = .number(RuleNumberText.value(from: text, field: rule.field) ?? .nan)
                    }))
                    .textFieldStyle(.roundedBorder)
                    .font(CarbonFont.mono(12))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 120)
                    .focused($focus, equals: .number(row.wrappedValue.id))
                    .onSubmit { settleBoxes(all: true) }
                if let unit = RuleNumberText.unit(for: rule.field) { unitLabel(unit) }
            }
        case .date:
            DatePicker("", selection: Binding(
                get: { if case .date(let date) = rule.value { return date } else { return Date() } },
                set: { row.wrappedValue.rule.value = .date($0) }),
                       displayedComponents: .date)
                .labelsHidden()
                .fixedSize()
        case .days:
            let days = Binding<Int>(
                get: { if case .days(let days) = rule.value { return days } else { return 30 } },
                set: { row.wrappedValue.rule.value = .days(min(max($0, 0), 36_500)) })
            HStack(spacing: 6) {
                TextField("", value: days, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .font(CarbonFont.mono(12))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                Stepper("", value: days, in: 0...36_500)
                    .labelsHidden()
                unitLabel(rule.op.unit ?? "days")
            }
        case .choice:
            let current: String = { if case .text(let text) = rule.value { return text } else { return "" } }()
            Picker("", selection: Binding(
                get: { current },
                set: { row.wrappedValue.rule.value = .text($0) })) {
                ForEach(choices(for: rule.field, including: current)) { choice in
                    Text(choice.title).tag(choice.value)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 220, alignment: .leading)
        }
    }

    /// A quality rule's menu never changes; a format rule's is what the
    /// library holds, plus what the rule already names.
    private func choices(for field: RuleField, including current: String) -> [RuleChoice] {
        if let fixed = field.fixedChoices { return fixed }
        var all = formats
        if !current.isEmpty, !SmartCrateNameValidator.collides(current, with: all.map(\.value)) {
            all.insert(RuleChoice(value: current, title: current), at: 0)
        }
        if current.isEmpty { all.insert(RuleChoice(value: "", title: "Choose a format"), at: 0) }
        return all
    }

    // MARK: Limit

    private var limitRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                key("Limit")
                Toggle("Keep only the first", isOn: $limitOn)
                    .toggleStyle(.checkbox)
                    .font(CarbonFont.sans(12.5))
                    .fixedSize()
                Group {
                TextField("", text: Binding(
                    get: { limitText },
                    set: { text in
                        limitText = text
                        if let count = RuleNumberText.count(from: text) { limit.count = count }
                    }))
                    .textFieldStyle(.roundedBorder)
                    .font(CarbonFont.mono(12))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                    .focused($focus, equals: .limit)
                    .onSubmit { settleBoxes(all: true) }
                unitLabel(scope == .albums ? "albums by" : "tracks by")
                Picker("", selection: $limit.by) {
                    ForEach(RuleField.limitFields, id: \.self) { field in
                        Text(field.title).tag(field)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
                Picker("", selection: $limit.descending) {
                    Text(limit.by.kind.limitOrderTitle(descending: true)).tag(true)
                    Text(limit.by.kind.limitOrderTitle(descending: false)).tag(false)
                }
                .labelsHidden()
                .frame(width: 130)
                }
                .disabled(!limitOn)
                Spacer(minLength: 0)
            }
            if limitOn, rows.isEmpty {
                note("A limit narrows what the rules match. With no rule it matches nothing.", lit: true)
                    .padding(.leading, Self.keyWidth + 10)
            }
        }
    }

    // MARK: Buttons

    private var actionBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(SmartCrateSidebar.editorReadout(for: draft, summary: summary))
                    .font(CarbonFont.mono(11.5, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let saveFailure {
                    note(saveFailure, lit: true)
                }
            }
            Spacer(minLength: 12)
            Button("Cancel") { onClose() }
                .keyboardShortcut(.cancelAction)
            Button("Save") { save() }
                .keyboardShortcut(.defaultAction)
                .tint(theme.orange)
                .disabled(!canSave)
        }
    }

    private func save() {
        guard canSave else { return }
        switch model.saveSmartCrate(draft.finished, replacing: storedName) {
        case .saved:
            onClose()
        case .failed(let reason, let storedAs):
            saveFailure = reason
            storedName = storedAs
        }
    }

    /// Every number box that does not have the focus (or every one, on
    /// Return) shows the value it stored: "44.1" becomes "44100", a rating of
    /// "0" becomes "1", and a limit of "abc" goes back to the count it kept.
    /// A box whose text is not a number yet is left as typed: that rule is
    /// unfinished, and the count line says so.
    private func settleBoxes(all: Bool = false) {
        for index in rows.indices where all || focus != .number(rows[index].id) {
            guard case .number(let value) = rows[index].rule.value, value.isFinite else { continue }
            let shown = RuleNumberText.text(for: value, field: rows[index].rule.field)
            if rows[index].numberText != shown { rows[index].numberText = shown }
        }
        if all || focus != .limit, limitText != String(limit.count) { limitText = String(limit.count) }
    }

    // MARK: Pieces

    private func key(_ label: String) -> some View {
        Text(label.uppercased())
            .font(CarbonFont.mono(9, weight: .semibold))
            .tracking(1.6)
            .foregroundStyle(theme.ink3)
            .frame(width: Self.keyWidth, alignment: .leading)
    }

    private func unitLabel(_ text: String) -> some View {
        Text(text)
            .font(CarbonFont.sans(12))
            .foregroundStyle(theme.ink2)
            .fixedSize()
    }

    private func note(_ text: String, lit: Bool) -> some View {
        Text(text)
            .font(CarbonFont.sans(11.5))
            .foregroundStyle(lit ? theme.orange : theme.ink3)
            .fixedSize(horizontal: false, vertical: true)
    }
}
